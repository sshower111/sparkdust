"""Talks to the server the way an AI app does. Every idea in here is made up. Run: python3 mac/test_ideas_mcp.py"""
import json
import os
import subprocess
import sys
import tempfile
import unittest

SERVER = os.path.join(os.path.dirname(os.path.abspath(__file__)), "ideas_mcp.py")
META = {"io.modelcontextprotocol/protocolVersion": "2026-07-28", "io.modelcontextprotocol/clientInfo": {"name": "test", "version": "1"},
        "io.modelcontextprotocol/clientCapabilities": {}}


class ServerTest(unittest.TestCase):
    def setUp(self):
        self.vault = tempfile.TemporaryDirectory()
        self.folder = os.path.join(self.vault.name, "Sparkdust")
        self.write("../Diary/Private.md", "secret plans")
        self.write("Garden/2026-12-11 Tomatoes.md", "---\ndate: 2026-12-11\n---\n\n# Tomatoes\n\n> Left side.\n\nThe left side gets sun until two.")
        self.write("App Ideas/2026-12-20 Rest timer.md", "# Rest timer\n\nTimes the rest between sets. Café mode, 3 €.")
        self.write("2026-12-21 Untidied.md", "just words about the sun")
        self.write(".hidden/2026-12-22 No.md", "secret")
        os.symlink(os.path.join(self.vault.name, "Diary"), os.path.join(self.folder, "Way out"))
        os.symlink(os.path.join(self.vault.name, "Diary", "Private.md"), os.path.join(self.folder, "Link.md"))
        self.before = self.snapshot()
        self.server = subprocess.Popen([sys.executable, SERVER, self.folder], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, encoding="utf-8")

    def tearDown(self):
        self.server.stdin.close()
        self.assertEqual(self.server.wait(timeout=5), 0)
        self.server.stdout.close()
        self.assertEqual(self.before, self.snapshot(), "Something in the vault changed")
        self.vault.cleanup()

    def write(self, path, text):
        full = os.path.normpath(os.path.join(self.folder, path))
        os.makedirs(os.path.dirname(full), exist_ok=True)
        with open(full, "w", encoding="utf-8") as file:
            file.write(text)

    def snapshot(self):
        return sorted((os.path.join(place, name), os.lstat(os.path.join(place, name)).st_mtime_ns)
                      for place, folders, files in os.walk(self.vault.name) for name in files + folders)

    def send(self, line):
        self.server.stdin.write(line + "\n")
        self.server.stdin.flush()

    def ask(self, method, params=None, new=True):
        params = dict(params or {}, **({"_meta": META} if new else {}))
        self.send(json.dumps({"jsonrpc": "2.0", "id": 7, "method": method, "params": params}))
        answer = json.loads(self.server.stdout.readline())
        self.assertEqual((answer["jsonrpc"], answer["id"]), ("2.0", 7))
        return answer

    def use(self, name, **arguments):
        result = self.ask("tools/call", {"name": name, "arguments": arguments})["result"]
        return result["content"][0]["text"], result["isError"]

    def test_apps_with_the_current_protocol(self):
        found = self.ask("server/discover")["result"]
        self.assertIn("2026-07-28", found["supportedVersions"])
        self.assertEqual(found["resultType"], "complete")
        self.assertEqual(found["_meta"]["io.modelcontextprotocol/serverInfo"]["name"], "sparkdust-ideas")
        tools = self.ask("tools/list")["result"]
        self.assertEqual([tool["name"] for tool in tools["tools"]], ["search_ideas", "open_idea", "list_topics"])
        self.assertTrue(all(tool["annotations"]["readOnlyHint"] for tool in tools["tools"]))
        self.assertIn("ttlMs", tools)
        wrong = {"_meta": dict(META, **{"io.modelcontextprotocol/protocolVersion": "1900-01-01"})}
        self.assertEqual(self.ask("tools/list", wrong, new=False)["error"]["code"], -32022)

    def test_apps_with_the_older_handshake(self):
        hello = {"protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": {"name": "old", "version": "1"}}
        self.assertEqual(self.ask("initialize", hello, new=False)["result"]["protocolVersion"], "2025-06-18")
        self.send('{"jsonrpc": "2.0", "method": "notifications/initialized"}')  # Gets no answer.
        self.assertEqual(self.ask("ping", new=False)["result"], {})
        self.assertNotIn("resultType", self.ask("tools/list", new=False)["result"])

    def test_searching(self):
        text, failed = self.use("search_ideas", query="tomatoes sun")
        self.assertFalse(failed)
        self.assertTrue(text.startswith("- Garden/2026-12-11 Tomatoes.md\n  Left side."), text)
        self.assertIn("2026-12-21 Untidied.md", text)
        self.assertTrue(self.use("search_ideas")[0].startswith("- 2026-12-21"))
        self.assertIn("2 more", self.use("search_ideas", limit=1)[0])
        self.assertNotIn("Garden", self.use("search_ideas", topic="app ideas")[0])
        self.assertIn("No ideas found", self.use("search_ideas", query="zebra")[0])
        self.assertIn("No ideas found", self.use("search_ideas", query="secret")[0])

    def test_opening(self):
        self.assertIn("Café mode, 3 €", self.use("open_idea", path="App Ideas/2026-12-20 Rest timer.md")[0])
        self.assertEqual(self.use("list_topics")[0], "- (no topic): 1\n- App Ideas: 1\n- Garden: 1")

    def test_nothing_outside_the_folder(self):
        for path in ["../Diary/Private.md", self.vault.name + "/Diary/Private.md", "Way out/Private.md", "Link.md",
                     ".hidden/2026-12-22 No.md", "Garden", "", "..", "Garden/../../Diary/Private.md", "a\0b.md"]:
            text, failed = self.use("open_idea", path=path)
            self.assertTrue(failed, path)
            self.assertNotIn("secret", text)

    def test_mistakes_do_not_stop_it(self):
        self.send("not json")
        self.assertEqual(json.loads(self.server.stdout.readline())["error"]["code"], -32700)
        self.send("[]")
        self.assertEqual(json.loads(self.server.stdout.readline())["error"]["code"], -32600)
        self.assertEqual(self.ask("files/delete")["error"]["code"], -32601)
        self.assertEqual(self.ask("tools/call", {"name": "delete_idea"})["error"]["code"], -32602)
        self.assertEqual(self.ask("tools/call", {"name": "paths"})["error"]["code"], -32602)
        for arguments in [{"limit": 0}, {"limit": True}, {"query": 5}, {"other": "x"}]:
            self.assertTrue(self.use("search_ideas", **arguments)[1], arguments)
        self.assertTrue(self.use("open_idea")[1])
        self.assertFalse(self.use("list_topics")[1])


if __name__ == "__main__":
    unittest.main()
