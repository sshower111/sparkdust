"""Stands between the iPhone and Ollama on this Mac.

Tailscale passes requests from your own devices to this program, which only listens on this Mac.
It lets one thing through: asking the chosen model to tidy a note. Pulling, deleting or listing models is refused.
"""
import http.client
import json
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

MODEL = "gemma4:12b"
LARGEST = 1_000_000


class Gatekeeper(BaseHTTPRequestHandler):
    timeout = 30

    def do_POST(self):
        length = self.headers.get("content-length", "")
        if self.path != "/api/chat" or not length.isdigit() or int(length) > LARGEST:
            return self.reply(403, b'{"error": "not allowed"}')
        try:
            body = self.rfile.read(int(length))
            allowed = json.loads(body).get("model") == MODEL
        except (ValueError, AttributeError):
            allowed = False
        if not allowed:
            return self.reply(403, b'{"error": "not allowed"}')
        try:
            ollama = http.client.HTTPConnection("127.0.0.1", 11434, timeout=120)
            ollama.request("POST", "/api/chat", body, {"content-type": "application/json"})
            answer = ollama.getresponse()
            self.reply(answer.status, answer.read())
        except (OSError, http.client.HTTPException):
            self.reply(503, b'{"error": "Ollama is not running"}')

    def reply(self, status, body):
        self.send_response(status)
        self.send_header("content-type", "application/json")
        self.send_header("content-length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *_):
        pass  # Nothing about the ideas is written down.


ThreadingHTTPServer(("127.0.0.1", 11435), Gatekeeper).serve_forever()
