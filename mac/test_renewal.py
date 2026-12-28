"""Run: python3 mac/test_renewal.py. Nothing here touches an iPhone, Apple or the real permission files."""
import datetime
import io
import json
import os
import plistlib
import shutil
import tempfile
import types
import unittest
from contextlib import redirect_stdout
from unittest import mock

import renewal

NOW = datetime.datetime.now(datetime.timezone.utc)


def profile(days, app=renewal.APP):
    return plistlib.dumps({"ExpirationDate": (NOW + datetime.timedelta(days=days)).replace(tzinfo=None), "Entitlements": {"application-identifier": "TEAM." + app}})


def write(path, data):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as file:
        file.write(data)


class WhenTest(unittest.TestCase):
    def test_the_night_comes_first(self):
        self.assertFalse(renewal.is_due(120, 3))
        self.assertTrue(renewal.is_due(90, 3))
        self.assertFalse(renewal.is_due(90, 14))
        self.assertTrue(renewal.is_due(70, 14))
        self.assertTrue(renewal.is_due(-5, 14))

    def test_a_recording_is_never_interrupted(self):
        def file(minutes):
            return [{"metadata": {"lastModDate": (NOW - datetime.timedelta(minutes=minutes)).strftime("%Y-%m-%dT%H:%M:%S.000Z")}}]
        self.assertTrue(renewal.is_in_use(file(2), False, 1, 3, NOW))
        self.assertFalse(renewal.is_in_use(file(60), False, 60, 14, NOW))
        self.assertTrue(renewal.is_in_use(file(60), True, 60, 14, NOW))
        self.assertFalse(renewal.is_in_use(file(60), True, 60, 3, NOW))
        self.assertFalse(renewal.is_in_use(file(60), True, 20, 14, NOW))
        self.assertFalse(renewal.is_in_use([], False, 60, 14, NOW))


class RenewTest(unittest.TestCase):
    """Runs everything with a pretend iPhone and a pretend Xcode."""

    def setUp(self):
        self.folder = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.folder)
        for name in ("HOME", "PROFILES"):
            patch = mock.patch.object(renewal, name, os.path.join(self.folder, name))
            patch.start()
            self.addCleanup(patch.stop)
            os.makedirs(os.path.join(self.folder, name))
        self.old = os.path.join(renewal.PROFILES, "old.mobileprovision")
        self.other = os.path.join(renewal.PROFILES, "other.mobileprovision")
        write(self.old, profile(2))
        write(self.other, profile(2, "com.example.other"))
        self.new_days, self.build_works, self.install_works, self.is_there = 7, True, True, True
        self.changed = NOW - datetime.timedelta(hours=5)
        self.ideas = ["a.json", "b.json"]
        self.ideas_after = self.ideas
        self.commands = []
        patch = mock.patch.object(renewal, "run", self.run_command)
        patch.start()
        self.addCleanup(patch.stop)
        renewal.save({"device": "PHONE", "ends": (NOW + datetime.timedelta(days=2)).isoformat()})

    def run_command(self, *command, timeout=0):
        answer = lambda code=0, out=b"": types.SimpleNamespace(returncode=code, stdout=out)
        if command[0].endswith("security"):
            with open(command[-1], "rb") as file:
                return answer(out=file.read())
        if command[0].endswith("osascript"):
            self.commands.append("message")
        elif "xcodebuild" in command:
            self.commands.append("build")
            self.assertFalse(os.path.exists(self.old), "Xcode would use the old permission again")
            if not self.build_works:
                return answer(65, b"x.swift:1: error: No Account for Team\n")
            write(os.path.join(command[command.index("-derivedDataPath") + 1], renewal.BUILT, "embedded.mobileprovision"), profile(self.new_days))
            write(os.path.join(renewal.PROFILES, "new.mobileprovision"), profile(self.new_days))
        elif "install" in command:
            self.commands.append("install")
            return answer(0 if self.install_works else 1)
        else:
            if not self.is_there:
                return answer(1)
            ideas = self.ideas_after if "install" in self.commands else self.ideas
            files = [{"relativePath": "Library/Application Support/Ideas/" + name, "metadata": {"lastModDate": self.changed.isoformat()}} for name in ideas]
            with open(command[command.index("--json-output") + 1], "w") as file:
                json.dump({"result": {"files": files, "runningProcesses": [{"executable": "file:///other"}]}}, file)
        return answer()

    def check(self, **how):
        said = io.StringIO()
        with redirect_stdout(said):
            try:
                renewal.check(**how)
            except SystemExit:
                pass
        return said.getvalue()

    def days_left(self):
        return round((datetime.datetime.fromisoformat(renewal.load()["ends"]) - NOW).total_seconds() / 86400)

    def test_renews(self):
        self.assertIn("all 2 idea files in place", self.check())
        self.assertEqual((self.commands, self.days_left()), (["build", "install"], 7))
        self.assertFalse(os.path.exists(self.old))
        self.assertTrue(os.path.exists(self.other))
        # And then it rests.
        self.assertEqual(self.check(), "")
        self.assertEqual(self.commands, ["build", "install"])

    def test_the_old_permission_comes_back_when_building_fails(self):
        self.build_works = False
        self.assertIn("No Account for Team", self.check())
        self.assertEqual((self.commands, self.days_left()), (["build", "message"], 2))
        self.assertTrue(os.path.exists(self.old))
        # The message comes once a day, not every hour.
        self.check()
        self.assertEqual(self.commands, ["build", "message", "build"])

    def test_waits_while_the_app_is_in_use(self):
        self.changed = NOW
        self.assertIn("in use", self.check())
        self.assertIn("in use", self.check(is_forced=True))
        self.assertNotIn("build", self.commands)

    def test_waits_for_the_iphone(self):
        self.is_there = False
        self.assertIn("can't be reached", self.check())
        self.assertNotIn("build", self.commands)

    def test_an_old_permission_is_not_installed(self):
        self.new_days = 2
        renewal.save({"device": "PHONE", "ends": (NOW + datetime.timedelta(days=2.5)).isoformat()})
        self.assertIn("no longer permission", self.check())
        self.assertNotIn("install", self.commands)

    def test_a_failed_install_is_tried_again(self):
        self.install_works = False
        self.assertIn("did not take", self.check())
        self.assertEqual(self.days_left(), 2)

    def test_missing_ideas_are_reported(self):
        self.ideas_after = ["a.json"]
        self.assertIn("1 idea files are gone", self.check())


if __name__ == "__main__":
    unittest.main()
