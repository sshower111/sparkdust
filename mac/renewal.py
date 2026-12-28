"""Keeps Sparkdust working on an iPhone with a free Apple account, where an installed app stops opening after 7 days.

python3 mac/renewal.py approve <device id>   keeps a copy of the version that was just built for the iPhone, and turns renewal on
python3 mac/renewal.py off                   turns it off
python3 mac/renewal.py status                says how long the app still opens
python3 mac/renewal.py now                   renews right away

Once an hour this Mac looks if it is time. It then builds the approved copy again with a new permission from Apple and
installs it over the old one. Changes in the project never reach the iPhone this way, and the ideas stay where they are.
"""
import datetime
import fcntl
import json
import os
import plistlib
import shutil
import subprocess
import sys
import tempfile

APP = "dev.ideacapture.IdeaCapture"
LABEL = "dev.ideacapture.renewal"
PROJECT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
HOME = os.path.expanduser("~/Library/Application Support/Sparkdust/renewal")
AGENT = os.path.expanduser(f"~/Library/LaunchAgents/{LABEL}.plist")
PROFILES = os.path.expanduser("~/Library/Developer/Xcode/UserData/Provisioning Profiles")
BUILT = "Build/Products/Debug-iphoneos/IdeaCapture.app"
PARTS = ["App", "Config", "IdeaCore", "IdeaCapture.xcodeproj", "project.yml"]
ENVIRONMENT = {**os.environ, "DEVELOPER_DIR": "/Applications/Xcode.app/Contents/Developer", "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"}


class Later(Exception):
    """Nothing is wrong, but now is not the moment."""


class Trouble(Exception):
    """It didn't work. The next hour brings another try."""


def is_due(hours_left, hour):
    """First at night, when nobody is using the app. If the iPhone wasn't there then, at any time."""
    return hours_left <= 72 or (hours_left <= 96 and 1 <= hour < 6)


def is_in_use(files, is_running, hours_left, hour, now):
    """An install closes the app, so it never happens while an idea is recorded or tidied."""
    changes = [datetime.datetime.fromisoformat(file["metadata"]["lastModDate"].replace("Z", "+00:00")) for file in files]
    if any((now - change).total_seconds() < 15 * 60 for change in changes):
        return True
    # iOS keeps apps around that nobody looks at. So this only counts in the daytime, and not on the last day.
    return is_running and hours_left > 24 and not 1 <= hour < 6


def run(*command, timeout=120):
    try:
        return subprocess.run(command, capture_output=True, timeout=timeout, env=ENVIRONMENT, stdin=subprocess.DEVNULL)
    except subprocess.TimeoutExpired:
        raise Trouble(f"{os.path.basename(command[0])} took too long")


def ask_phone(device, *question):
    with tempfile.TemporaryDirectory() as folder:
        file = os.path.join(folder, "answer.json")
        done = run("/usr/bin/xcrun", "devicectl", *question, "--device", device, "--json-output", file)
        if done.returncode:
            raise Later("the iPhone can't be reached")
        with open(file) as answer:
            return json.load(answer)["result"]


def idea_files(device):
    files = ask_phone(device, "device", "info", "files", "--domain-type", "appDataContainer", "--domain-identifier", APP)["files"]
    return [file for file in files if "/Ideas/" in file["relativePath"]]


def check_phone(device, hours_left):
    """The ideas on the iPhone, unless this is a bad moment."""
    files = idea_files(device)
    processes = ask_phone(device, "device", "info", "processes")["runningProcesses"]
    is_running = any("/IdeaCapture.app/" in process.get("executable", "") for process in processes)
    now = datetime.datetime.now(datetime.timezone.utc)
    if is_in_use(files, is_running, hours_left, datetime.datetime.now().hour, now):
        raise Later("the app is in use")
    return {file["relativePath"] for file in files}


def read_profile(file):
    done = run("/usr/bin/security", "cms", "-D", "-i", file)
    try:
        return plistlib.loads(done.stdout)
    except plistlib.InvalidFileException:
        raise Trouble("a permission file can't be read")


def expiry(profile):
    return profile["ExpirationDate"].replace(tzinfo=datetime.timezone.utc)


def build(source, target):
    """Builds with a new permission. Xcode only asks Apple for one if the old one isn't there."""
    aside = tempfile.mkdtemp(dir=HOME)
    moved = []
    is_new = False
    try:
        for name in os.listdir(PROFILES) if os.path.isdir(PROFILES) else []:
            file = os.path.join(PROFILES, name)
            if name.endswith(".mobileprovision") and read_profile(file)["Entitlements"].get("application-identifier", "").endswith("." + APP):
                shutil.move(file, os.path.join(aside, name))
                moved.append(name)
        done = run("/usr/bin/xcrun", "xcodebuild", "-project", os.path.join(source, "IdeaCapture.xcodeproj"), "-scheme", "IdeaCapture",
                   "-destination", "generic/platform=iOS", "-derivedDataPath", target, "-allowProvisioningUpdates", "build", timeout=1200)
        if done.returncode:
            errors = [line for line in done.stdout.decode("utf-8", "replace").splitlines() if "error:" in line]
            raise Trouble("the app could not be built: " + (errors or ["no reason given"])[0][-300:])
        app = os.path.join(target, BUILT)
        ends = expiry(read_profile(os.path.join(app, "embedded.mobileprovision")))
        is_new = True
        return app, ends
    finally:
        if not is_new:
            for name in moved:
                shutil.move(os.path.join(aside, name), os.path.join(PROFILES, name))
        shutil.rmtree(aside)


def renew(state, is_forced=False):
    now = datetime.datetime.now(datetime.timezone.utc)
    ends = datetime.datetime.fromisoformat(state["ends"])
    hours_left = (ends - now).total_seconds() / 3600
    if not is_forced and not is_due(hours_left, datetime.datetime.now().hour):
        return None
    device = state["device"]
    check_phone(device, hours_left)
    app, new_ends = build(os.path.join(HOME, "source"), os.path.join(HOME, "build"))
    if new_ends <= ends:
        raise Trouble("Apple gave no longer permission")
    # Building takes a while, so it looks again right before the install.
    before = check_phone(device, hours_left)
    done = run("/usr/bin/xcrun", "devicectl", "device", "install", "app", "--device", device, app, timeout=300)
    if done.returncode:
        raise Trouble("the iPhone did not take the app")
    state["ends"] = new_ends.isoformat()
    save(state)
    missing = before - {file["relativePath"] for file in idea_files(device)}
    if missing:
        raise Trouble(f"{len(missing)} idea files are gone from the iPhone")
    return f"renewed until {new_ends.astimezone():%B %d, %H:%M}, with all {len(before)} idea files in place"


def load():
    try:
        with open(os.path.join(HOME, "state.json")) as file:
            return json.load(file)
    except FileNotFoundError:
        sys.exit("Renewal is off.")


def save(state):
    file = os.path.join(HOME, "state.json")
    with open(file + ".new", "w") as new:
        json.dump(state, new)
    os.replace(file + ".new", file)


def log(text):
    line = f"{datetime.datetime.now():%Y-%m-%d %H:%M} {text}"
    print(line)
    file = os.path.join(HOME, "log.txt")
    lines = []
    if os.path.exists(file):
        with open(file) as old:
            lines = old.read().splitlines()[-200:]
    with open(file, "w") as new:
        new.write("\n".join(lines + [line]) + "\n")


def warn(state, reason):
    """A message on the Mac, once a day, when the app is about to stop opening."""
    today = str(datetime.date.today())
    left = datetime.datetime.fromisoformat(state["ends"]) - datetime.datetime.now(datetime.timezone.utc)
    if left > datetime.timedelta(hours=48) or state.get("warned") == today:
        return
    state["warned"] = today
    save(state)
    text = f"Sparkdust soon stops opening on your iPhone, because {reason}. Connect the iPhone to this Mac with its cable."
    script = "on run argv\ndisplay notification (item 1 of argv) with title \"Sparkdust\"\nend run"
    run("/usr/bin/osascript", "-e", script, text)


def approve(device):
    app = os.path.join(PROJECT, "build-device", BUILT)
    if not os.path.exists(app):
        sys.exit("Build and install the app first.")
    built = max(os.path.getmtime(os.path.join(app, name)) for name in os.listdir(app))
    os.makedirs(HOME, exist_ok=True)
    new, source = os.path.join(HOME, "source.new"), os.path.join(HOME, "source")
    shutil.rmtree(new, ignore_errors=True)
    for part in PARTS:
        origin, copy = os.path.join(PROJECT, part), os.path.join(new, part)
        if os.path.isdir(origin):
            shutil.copytree(origin, copy, ignore=shutil.ignore_patterns(".build", "xcuserdata", ".DS_Store"))
        else:
            os.makedirs(new, exist_ok=True)
            shutil.copy2(origin, copy)
    for folder in ("App/Sources", "App/Resources", "Config", "IdeaCore/Sources"):
        for place, _, names in os.walk(os.path.join(new, folder)):
            for name in names:
                if os.path.getmtime(os.path.join(place, name)) > built:
                    shutil.rmtree(new)
                    sys.exit(f"{name} was changed after the app was built, so this is not the version on the iPhone.")
    shutil.rmtree(source, ignore_errors=True)
    os.rename(new, source)
    save({"device": device, "ends": expiry(read_profile(os.path.join(app, "embedded.mobileprovision"))).isoformat()})
    shutil.copy2(os.path.abspath(__file__), os.path.join(HOME, "renewal.py"))
    with open(AGENT, "wb") as file:
        plistlib.dump({"Label": LABEL, "ProgramArguments": ["/usr/bin/python3", "-I", os.path.join(HOME, "renewal.py"), "check"],
                       "StartInterval": 3600, "ProcessType": "Background"}, file)
    run("/bin/launchctl", "bootout", f"gui/{os.getuid()}/{LABEL}")
    if run("/bin/launchctl", "bootstrap", f"gui/{os.getuid()}", AGENT).returncode:
        sys.exit("The hourly check could not be turned on.")
    log("this version is approved, and renewal is on")


def off():
    run("/bin/launchctl", "bootout", f"gui/{os.getuid()}/{LABEL}")
    if os.path.exists(AGENT):
        os.remove(AGENT)
    print("Renewal is off.")


def check(is_forced=False):
    state = load()
    with open(os.path.join(HOME, "lock"), "w") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            sys.exit("Another renewal is running.")
        try:
            done = renew(state, is_forced)
            if done:
                log(done)
        except (Later, Trouble) as reason:
            log(f"not renewed: {reason}")
            warn(state, reason)
            if is_forced:
                sys.exit(1)


if __name__ == "__main__":
    command = sys.argv[1:]
    if len(command) == 2 and command[0] == "approve":
        approve(command[1])
    elif command == ["off"]:
        off()
    elif command == ["status"]:
        print(f"Sparkdust opens until {datetime.datetime.fromisoformat(load()['ends']).astimezone():%A, %B %d, %H:%M}.")
    elif command in (["check"], ["now"]):
        check(is_forced=command == ["now"])
    else:
        sys.exit(__doc__)
