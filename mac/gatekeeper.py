"""Stands between the iPhone and the AI on this Mac.

Tailscale passes requests from your own devices to this program, which only listens on this Mac.
It lets two things through: asking the chosen model to tidy a note, and writing up a recording with Whisper.
Pulling, deleting or listing models is refused. Recordings are only held in memory and never saved.
"""
import array
import http.client
import io
import json
import os
import shutil
import subprocess
import sys
import threading
import urllib.parse
import wave
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

MODEL = "gemma4:12b"
OLLAMA_PORT = 11434
LARGEST = 4_000_000  # Room for four screenshots.

WHISPER = shutil.which("whisper-cli", path="/opt/homebrew/bin:/usr/local/bin")
WHISPER_MODEL = os.path.expanduser("~/Library/Application Support/Sparkdust/models/ggml-large-v3-turbo.bin")
RATE = 16_000  # Samples a second. The phone sends plain 16-bit mono sound.
LONGEST_RECORDING = 2 * 60 * 60 * RATE * 2
one_at_a_time = threading.Lock()


def pieces(sound, shortest=12, longest=28):
    """Cuts a long recording at its quietest moments. In one go, Whisper skips parts of it."""
    step = RATE // 10
    loudness = [sum(map(abs, sound[at:at + step])) / step for at in range(0, len(sound), step)]
    # Whisper makes up words for a piece in which nobody speaks.
    quiet = max(loudness, default=0) / 20
    start = 0
    while start < len(loudness):
        end = len(loudness)
        if end - start > longest * 10:
            # What is left for the last piece is never just a fraction of a word.
            end = min(range(start + shortest * 10, min(start + longest * 10, end - 30)), key=lambda at: sum(loudness[at - 1:at + 2])) + 1
        if max(loudness[start:end]) > quiet:
            yield sound[start * step:end * step]
        start = end


def write_up(sound, likely_words):
    """What is said in the recording. The likely words help Whisper to spell names."""
    texts = []
    for piece in pieces(sound):
        file = io.BytesIO()
        with wave.open(file, "wb") as wav:
            wav.setnchannels(1)
            wav.setsampwidth(2)
            wav.setframerate(RATE)
            wav.writeframes(piece.tobytes())
        command = [WHISPER, "--model", WHISPER_MODEL, "--language", "en", "--no-prints", "--no-timestamps",
                   "--suppress-nst", "--output-txt", "--file", "-", "--prompt", likely_words]
        done = subprocess.run(command, input=file.getvalue(), capture_output=True, timeout=120, check=True)
        texts.append(" ".join(done.stdout.decode("utf-8", "replace").split()))
    return " ".join(filter(None, texts))


class Gatekeeper(BaseHTTPRequestHandler):
    timeout = 30

    def do_POST(self):
        length = self.headers.get("content-length", "")
        length = int(length) if length.isascii() and length.isdigit() else -1
        if self.path == "/api/chat" and 0 <= length <= LARGEST:
            self.tidy(length)
        # Web pages can't send this type without asking first, and nobody here says yes.
        elif self.path == "/transcribe" and self.headers.get("content-type") == "audio/l16" and 0 < length <= LONGEST_RECORDING:
            self.transcribe(length)
        else:
            self.reply(403, b'{"error": "not allowed"}')

    def tidy(self, length):
        try:
            body = self.rfile.read(length)
            allowed = json.loads(body).get("model") == MODEL
        except (ValueError, AttributeError):
            allowed = False
        if not allowed:
            return self.reply(403, b'{"error": "not allowed"}')
        try:
            ollama = http.client.HTTPConnection("127.0.0.1", OLLAMA_PORT, timeout=120)
            ollama.request("POST", "/api/chat", body, {"content-type": "application/json"})
            answer = ollama.getresponse()
        except (OSError, http.client.HTTPException):
            return self.reply(503, b'{"error": "Ollama is not running"}')
        # Every word goes on right away, so the phone can show the answer while it is being written.
        # The end of the connection is the end of the answer, and the app notices if a part is missing.
        self.send_response(answer.status)
        self.send_header("content-type", answer.getheader("content-type", "application/json"))
        self.end_headers()
        try:
            while part := answer.read1(65536):
                self.wfile.write(part)
        except (OSError, http.client.HTTPException):
            pass
        finally:
            # If the phone is gone, this also stops the AI.
            ollama.close()

    def transcribe(self, length):
        body = self.rfile.read(length)
        if len(body) != length or length % 2:
            return self.reply(400, b'{"error": "the recording is incomplete"}')
        if not WHISPER or not os.path.exists(WHISPER_MODEL):
            return self.reply(501, b'{"error": "Whisper is not installed"}')
        sound = array.array("h", body)
        if sys.byteorder == "big":
            sound.byteswap()
        likely_words = urllib.parse.unquote(self.headers.get("x-likely-words", ""))
        try:
            with one_at_a_time:
                text = write_up(sound, likely_words.replace("\0", ""))
            self.reply(200, json.dumps({"text": text}).encode())
        except (OSError, subprocess.SubprocessError):
            self.reply(500, b'{"error": "Whisper could not write up the recording"}')

    def reply(self, status, body):
        self.send_response(status)
        self.send_header("content-type", "application/json")
        self.send_header("content-length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *_):
        pass  # Nothing about the ideas is written down.


if __name__ == "__main__":
    ThreadingHTTPServer(("127.0.0.1", 11435), Gatekeeper).serve_forever()
