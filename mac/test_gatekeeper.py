"""Everything said in here is made up. Run: python3 mac/test_gatekeeper.py
With SPARKDUST_LIVE=1, Whisper also writes up a sentence spoken by one of the Mac's voices."""
import array
import base64
import contextlib
import http.client
import json
import os
import random
import subprocess
import tempfile
import threading
import unittest
import wave
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from unittest import mock

import gatekeeper


def speech(seconds, loud=4000):
    chance = random.Random(1)
    return [chance.randint(-loud, loud) for _ in range(int(seconds * 16_000))]


class PiecesTest(unittest.TestCase):
    def cut(self, samples):
        return list(gatekeeper.pieces(array.array("h", samples)))

    def test_a_short_recording_stays_whole(self):
        self.assertEqual([len(piece) for piece in self.cut(speech(28))], [28 * 16_000])

    def test_a_long_one_is_cut_in_the_pauses_and_nothing_is_lost(self):
        sound = (speech(20) + speech(0.5, loud=300)) * 6
        pieces = self.cut(sound)
        self.assertEqual([sample for piece in pieces for sample in piece], sound)
        end = 0
        for piece in pieces[:-1]:
            end += len(piece)
            self.assertGreaterEqual(end / 16_000 % 20.5, 19.9)

    def test_no_piece_is_too_long_or_tiny(self):
        for seconds in (28.1, 29, 31.4, 57, 90.05):
            lengths = [len(piece) / 16_000 for piece in self.cut(speech(seconds))]
            self.assertAlmostEqual(sum(lengths), seconds, places=3)
            self.assertTrue(all(2.5 < length <= 28 for length in lengths), lengths)

    def test_silence_is_left_out(self):
        self.assertEqual(self.cut([0] * 160_000), [])
        self.assertEqual(self.cut([]), [])
        self.assertLessEqual(sum(map(len, self.cut(speech(20) + speech(60, loud=20)))) / 16_000, 50)


class ServerTest(unittest.TestCase):
    def setUp(self):
        self.server = ThreadingHTTPServer(("127.0.0.1", 0), gatekeeper.Gatekeeper)
        threading.Thread(target=self.server.serve_forever, daemon=True).start()

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()

    def send(self, path, body, method="POST", **headers):
        connection = http.client.HTTPConnection("127.0.0.1", self.server.server_port, timeout=60)
        connection.request(method, path, body, {name.replace("_", "-"): value for name, value in headers.items()})
        answer = connection.getresponse()
        return answer.status, answer.read()

    def test_a_recording_comes_back_as_text(self):
        with mock.patch.object(gatekeeper, "write_up", return_value="Café idea") as write_up, \
             mock.patch.object(gatekeeper, "WHISPER", "whisper-cli"), mock.patch.object(gatekeeper, "WHISPER_MODEL", __file__):
            status, body = self.send("/transcribe", b"\x01\x00\xff\xff", content_type="audio/l16", x_likely_words="Sparkdust%2C%20Caf%C3%A9")
        self.assertEqual((status, json.loads(body)), (200, {"text": "Café idea"}))
        self.assertEqual(write_up.call_args.args, (array.array("h", [1, -1]), "Sparkdust, Café"))

    def test_trouble_with_whisper_is_told(self):
        with mock.patch.object(gatekeeper, "WHISPER", None):
            self.assertEqual(self.send("/transcribe", b"\0\0", content_type="audio/l16")[0], 501)
        with mock.patch.object(gatekeeper, "WHISPER", "/usr/bin/false"), mock.patch.object(gatekeeper, "WHISPER_MODEL", __file__):
            self.assertEqual(self.send("/transcribe", array.array("h", speech(1)).tobytes(), content_type="audio/l16")[0], 500)

    def test_words_are_passed_on_while_the_ai_is_writing(self):
        go_on = threading.Event()

        class SlowAI(BaseHTTPRequestHandler):
            def do_POST(self):
                self.rfile.read(int(self.headers["content-length"]))
                self.send_response(200)
                self.end_headers()
                self.wfile.write(b"first\n")
                go_on.wait(10)
                self.wfile.write(b"second\n")

            def log_message(self, *_):
                pass

        ai = ThreadingHTTPServer(("127.0.0.1", 0), SlowAI)
        threading.Thread(target=ai.serve_forever, daemon=True).start()
        body = json.dumps({"model": gatekeeper.MODEL})
        with mock.patch.object(gatekeeper, "OLLAMA_PORT", ai.server_port):
            connection = http.client.HTTPConnection("127.0.0.1", self.server.server_port, timeout=5)
            connection.request("POST", "/api/chat", body)
            answer = connection.getresponse()
            self.assertEqual(answer.readline(), b"first\n")
            go_on.set()
            self.assertEqual(answer.read(), b"second\n")
        ai.shutdown()
        ai.server_close()
        with mock.patch.object(gatekeeper, "OLLAMA_PORT", ai.server_port):
            self.assertEqual(self.send("/api/chat", body)[0], 503)

    def test_everything_else_is_refused(self):
        for path, body, headers in [
            ("/transcribe", b"\0\0", {"content_type": "text/plain"}), ("/transcribe", b"\0\0", {}), ("/transcribe", b"", {"content_type": "audio/l16"}),
            ("/api/pull", b"{}", {}), ("/api/chat", b'{"model": "other"}', {}), ("/api/chat", b"[]", {}), ("/api/chat", b"no", {}), ("/", b"", {}),
        ]:
            self.assertEqual(self.send(path, body, **headers)[0], 403, (path, body))
        self.assertEqual(self.send("/transcribe", b"\0\0\0", content_type="audio/l16")[0], 400)
        for method in ("GET", "DELETE", "OPTIONS"):
            self.assertEqual(self.send("/transcribe", b"", method)[0], 501)

    def ask(self, what, body=None, **headers):
        headers = {"content_type": "application/json", **headers}
        status, answer = self.send(f"/vault/{what}", json.dumps(body or {}), **headers)
        return status, json.loads(answer)

    def add(self, folder, name, data, kind="md"):
        return self.ask("add", {"folder": folder, "name": name, "type": kind, "data": base64.b64encode(data).decode()})

    @contextlib.contextmanager
    def vault(self):
        with tempfile.TemporaryDirectory() as folder:
            root = os.path.join(os.path.realpath(folder), "My Vault")
            os.mkdir(root)
            setting = os.path.join(folder, "vault")
            with open(setting, "w") as file:
                file.write(root + "\n")
            with mock.patch.object(gatekeeper, "VAULT_FILE", setting):
                yield root

    def files(self, root):
        return sorted(os.path.relpath(os.path.join(place, name), root) for place, _, names in os.walk(root) for name in names)

    def test_a_note_is_added_and_never_replaced(self):
        with self.vault() as root:
            self.assertEqual(self.add("Garden", "2026-12-28 Töpfe", b"one"), (200, {"path": "Sparkdust/Garden/2026-12-28 Töpfe.md"}))
            self.assertEqual(self.add("Garden", "2026-12-28 Töpfe", b"two"), (200, {"path": "Sparkdust/Garden/2026-12-28 Töpfe 2.md"}))
            # The answer got lost, so the phone sends it again.
            self.assertEqual(self.add("Garden", "2026-12-28 Töpfe", b"two"), (200, {"path": "Sparkdust/Garden/2026-12-28 Töpfe 2.md"}))
            self.assertEqual(self.add("", "Loose", b"three"), (200, {"path": "Sparkdust/Loose.md"}))
            self.assertEqual(self.add("Attachments", "Loose", b"\xff\xd8", "jpg"), (200, {"path": "Sparkdust/Attachments/Loose.jpg"}))
            # No drafts are left behind.
            self.assertEqual(self.files(root), ["Sparkdust/Attachments/Loose.jpg", "Sparkdust/Garden/2026-12-28 Töpfe 2.md",
                                                "Sparkdust/Garden/2026-12-28 Töpfe.md", "Sparkdust/Loose.md"])
            with open(os.path.join(root, "Sparkdust/Garden/2026-12-28 Töpfe.md"), "rb") as file:
                self.assertEqual(file.read(), b"one")

    def test_many_notes_at_once_all_get_their_own_name(self):
        with self.vault() as root:
            threads = [threading.Thread(target=self.add, args=("Garden", "Pots", str(number).encode())) for number in range(12)]
            for thread in threads:
                thread.start()
            for thread in threads:
                thread.join()
            self.assertEqual(len(self.files(root)), 12)

    def test_nothing_gets_out_of_the_folder(self):
        with self.vault() as root:
            outside = os.path.join(os.path.dirname(root), "outside")
            os.mkdir(outside)
            for folder, name in [("..", "a"), ("../..", "a"), ("a/b", "a"), ("/tmp", "a"), (".obsidian", "a"), ("Garden", "../a"), ("Garden", ".a"),
                                 ("Garden", ""), ("Garden", "a\0b"), ("Garden", "a/b"), ("Garden", "x" * 300), (None, "a"), ("Garden", 5)]:
                self.assertEqual(self.add(folder, name, b"x")[0], 400, (folder, name))
            self.assertEqual(self.add("Garden", "a", b"x", "sh")[0], 400)
            self.assertEqual(self.ask("add", {"folder": "Garden"})[0], 400)
            self.assertEqual(self.ask("add", {"folder": "", "name": "a", "type": "md", "data": "not base64!"})[0], 400)
            os.mkdir(os.path.join(root, "Sparkdust"))
            os.symlink(outside, os.path.join(root, "Sparkdust", "Link"))
            self.assertEqual(self.add("Link", "a", b"x")[0], 400)
            self.assertEqual(self.files(os.path.dirname(root)), ["vault"])

    def test_the_phone_reads_its_own_notes_and_only_the_names_of_others(self):
        with self.vault() as root:
            self.add("Garden", "2026-12-01 Pots", b"# Pots")
            self.add("Attachments", "2026-12-01 Pots", b"x", "jpg")
            self.add("", "2026-12-02 Loose", b"# Loose")
            for path in ("Diary/Secret.md", ".obsidian/Hidden.md", "Sparkdust/.trash/Gone.md"):
                os.makedirs(os.path.join(root, os.path.dirname(path)), exist_ok=True)
                with open(os.path.join(root, path), "w") as file:
                    file.write("private")
            os.symlink(os.path.join(root, "Diary/Secret.md"), os.path.join(root, "Sparkdust/Link.md"))
            status, names = self.ask("names")
            self.assertEqual((status, names["vault"], names["topics"]), (200, "My Vault", ["Attachments", "Garden"]))
            self.assertEqual(sorted(names["notes"]), ["2026-12-01 Pots", "2026-12-02 Loose", "Secret"])
            self.assertEqual(self.ask("ideas"), (200, {"ideas": [
                {"path": "Sparkdust/2026-12-02 Loose.md", "markdown": "# Loose"}, {"path": "Sparkdust/Garden/2026-12-01 Pots.md", "markdown": "# Pots"}]}))

    def test_web_pages_get_no_notes(self):
        with self.vault() as root:
            for headers in ({"content_type": "text/plain"}, {"host": "evil.example"}, {"host": "evil.example:11435"}, {"host": "localhost.evil.example"}):
                for what in ("names", "ideas", "add"):
                    self.assertEqual(self.ask(what, {"folder": "", "name": "a", "type": "md", "data": ""}, **headers)[0], 403, headers)
            self.assertEqual(self.ask("names", host="mac.example.ts.net")[0], 200)
            self.assertEqual(self.files(root), [])

    def test_without_a_vault_it_says_so(self):
        with self.vault() as root:
            os.rmdir(root)
            self.assertEqual(self.ask("names")[0], 404)
            self.assertEqual(self.add("", "a", b"x")[0], 404)
            with open(gatekeeper.VAULT_FILE, "w"):
                pass
            self.assertEqual(self.ask("names")[0], 404)
        with mock.patch.object(gatekeeper, "VAULT_FILE", "/nowhere"):
            self.assertEqual(self.ask("ideas")[0], 404)

    @unittest.skipUnless(os.environ.get("SPARKDUST_LIVE"), "asks the real Whisper")
    def test_whisper_writes_up_what_was_said(self):
        with tempfile.TemporaryDirectory() as folder:
            file = os.path.join(folder, "said.wav")
            subprocess.run(["say", "-v", "Samantha", "-o", file, "--data-format=LEI16@16000", "Add a calm home screen to Sparkdust, and test it in Obsidian."], check=True)
            with wave.open(file) as wav:
                sound = wav.readframes(wav.getnframes())
        status, body = self.send("/transcribe", sound, content_type="audio/l16", x_likely_words="Sparkdust%2C%20Obsidian")
        self.assertEqual(status, 200)
        for word in ("calm home screen", "Sparkdust", "Obsidian"):
            self.assertIn(word, json.loads(body)["text"])


if __name__ == "__main__":
    unittest.main()
