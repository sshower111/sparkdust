"""Stands between the iPhone and the AI on this Mac.

Tailscale passes requests from your own devices to this program, which only listens on this Mac.
It lets three things through: asking the chosen model something, writing up a recording with Whisper,
and keeping notes in your Obsidian vault. Pulling, deleting or listing models is refused.
Recordings are only held in memory and never saved. Notes are only added, never changed or deleted,
and only inside the vault's Sparkdust folder. Outside of it, the phone just learns the names of notes, to link to them.
"""
import array
import base64
import binascii
import http.client
import io
import json
import os
import shutil
import subprocess
import sys
import tempfile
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

# A file with nothing but the path of your vault. Without it, notes can't be kept on this Mac.
VAULT_FILE = os.path.expanduser("~/Library/Application Support/Sparkdust/vault")
HOME = "Sparkdust"


class NoVault(Exception):
    pass


def vault():
    try:
        with open(VAULT_FILE, encoding="utf-8") as file:
            path = os.path.realpath(os.path.expanduser(file.read().strip()))
    except OSError:
        raise NoVault
    # An empty file would otherwise stand for the folder this program runs in.
    if path == os.path.realpath("") or not os.path.isdir(path):
        raise NoVault
    return path


def markdown_files(folder):
    """Hidden folders such as .obsidian and .git are left out, and links are never followed."""
    for place, folders, files in os.walk(folder):
        folders[:] = [name for name in folders if not name.startswith(".")]
        for name in files:
            path = os.path.join(place, name)
            if name.lower().endswith(".md") and not name.startswith(".") and not os.path.islink(path):
                yield path


def names():
    """What a new note can be filed under and linked to: names only, the newest first."""
    root = vault()
    home = os.path.join(root, HOME)
    topics = []
    if os.path.isdir(home) and not os.path.islink(home):
        topics = sorted(entry.name for entry in os.scandir(home) if entry.is_dir(follow_symlinks=False) and not entry.name.startswith("."))
    changed = {}
    for path in markdown_files(root):
        name = os.path.basename(path)[:-3]
        try:
            changed[name] = max(changed.get(name, 0), os.path.getmtime(path))
        except OSError:
            pass  # Just deleted.
    return {"vault": os.path.basename(root), "topics": topics, "notes": sorted(changed, key=changed.get, reverse=True)[:1000]}


def ideas():
    """The notes in the Sparkdust folder, the newest first by name, which starts with the date."""
    root = vault()
    home = os.path.join(root, HOME)
    found = [] if os.path.islink(home) else sorted(markdown_files(home), key=os.path.basename, reverse=True)
    notes = []
    for path in found[:2000]:
        try:
            if os.path.getsize(path) < 1_000_000:
                with open(path, encoding="utf-8") as file:
                    notes.append({"path": os.path.relpath(path, root), "markdown": file.read()})
        except (OSError, UnicodeDecodeError):
            pass
    return {"ideas": notes}


def is_plain(name):
    """A single file or folder name that can't lead anywhere else."""
    return isinstance(name, str) and 0 < len(name.encode()) <= 240 and name[0] not in ". " and not any(c in "/\\:" or ord(c) < 32 for c in name)


def add(folder, name, kind, data):
    """Adds a file under the first name that is free, and returns its path in the vault.

    When the phone didn't get the answer, it sends the same note again, which must not become a second one."""
    if not (folder == "" or is_plain(folder)) or not is_plain(name) or kind not in ("md", "jpg"):
        raise ValueError
    root = vault()
    home = os.path.join(root, HOME)
    place = os.path.join(home, folder) if folder else home
    if os.path.islink(home) or os.path.islink(place):
        raise ValueError  # It could lead out of the vault.
    os.makedirs(place, exist_ok=True)
    # Written under a hidden name first, so Obsidian and Git never see half a note.
    handle, draft = tempfile.mkstemp(prefix=".sparkdust-", dir=place)
    try:
        with os.fdopen(handle, "wb") as file:
            file.write(data)
            file.flush()
            os.fsync(file.fileno())
        os.chmod(draft, 0o644)
        attempt = 1
        while True:
            path = os.path.join(place, f"{name}.{kind}" if attempt == 1 else f"{name} {attempt}.{kind}")
            try:
                os.link(draft, path)  # Unlike renaming, this never replaces a file.
                return os.path.relpath(path, root)
            except FileExistsError:
                if os.path.isfile(path):
                    with open(path, "rb") as file:
                        if file.read() == data:
                            return os.path.relpath(path, root)
                attempt += 1
    finally:
        os.unlink(draft)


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
        elif self.path in ("/vault/names", "/vault/ideas", "/vault/add") and self.is_the_app() and 0 <= length <= LARGEST:
            self.keep_notes(length)
        else:
            self.reply(403, b'{"error": "not allowed"}')

    def is_the_app(self):
        """Keeps web pages in a browser away from the notes. They can't send this type without asking first,
        and a page that pretends to be this Mac still has its own address in the host."""
        host = self.headers.get("host", "").rsplit(":", 1)[0].lower().rstrip(".")
        return self.headers.get("content-type") == "application/json" and (host in ("localhost", "127.0.0.1") or host.endswith(".ts.net"))

    def keep_notes(self, length):
        body = self.rfile.read(length)
        try:
            if self.path == "/vault/names":
                answer = names()
            elif self.path == "/vault/ideas":
                answer = ideas()
            else:
                note = json.loads(body)
                answer = {"path": add(note["folder"], note["name"], note["type"], base64.b64decode(note["data"], validate=True))}
            self.reply(200, json.dumps(answer).encode())
        except NoVault:
            self.reply(404, b'{"error": "no vault"}')
        except (ValueError, KeyError, TypeError, binascii.Error):
            self.reply(400, b'{"error": "not a note"}')
        except OSError:
            self.reply(500, b'{"error": "the vault can\'t be used"}')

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
