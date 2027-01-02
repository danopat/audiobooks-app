#!/usr/bin/env python3
"""Uses the app on a connected Android emulator the way a person would, and
checks what the phone and the server say about it.

Start a server with tool/seed_server.sh first, then:
  python3 tool/phone_test.py <apk> <results folder>

Needs an emulator without Google Play, where adb can become root.
"""
import json
import os
import re
import subprocess
import sys
import tempfile
import time
import traceback
import urllib.request
import xml.etree.ElementTree as ET

APK, OUT = sys.argv[1], sys.argv[2]
SERVER = os.environ.get("ABS_URL", "http://127.0.0.1:13378")
FROM_PHONE = os.environ.get("ABS_URL_FROM_PHONE", "10.0.2.2:13378")
APP = "com.danopat.audiobooks_app"
results = []
shots = 0


def adb(*args, check=False, binary=False, timeout=60):
    r = subprocess.run(["adb", *args], capture_output=True, timeout=timeout)
    if check and r.returncode:
        raise RuntimeError(f"adb {args}: {r.stderr.decode()}")
    return r.stdout if binary else r.stdout.decode(errors="replace")


def shell(command, **kw):
    return adb("shell", command, **kw)


def shot(name):
    global shots
    shots += 1
    with open(f"{OUT}/{shots:02}-{name}.png", "wb") as f:
        f.write(adb("exec-out", "screencap", "-p", binary=True))


# What is on the screen


def nodes():
    for _ in range(4):
        text = shell(
            "CLASSPATH=/data/local/tmp/reader.jar app_process / ScreenReader 2>&1"
        )
        if text.startswith("<?xml"):
            return [n.attrib for n in ET.fromstring(text).iter("node")]
        time.sleep(1)
    print(text[:1500])
    return []


def build_reader():
    sdk = os.environ["ANDROID_HOME"]
    tools = f"{sdk}/build-tools/{sorted(os.listdir(sdk + '/build-tools'))[-1]}"
    here = os.path.dirname(os.path.abspath(__file__))
    with tempfile.TemporaryDirectory() as tmp:
        platform = f"{sdk}/platforms/android-36/android.jar"
        subprocess.run(
            ["javac", "-nowarn", "--release", "11", "-cp", platform, "-d", tmp,
             f"{here}/ScreenReader.java"], check=True)
        subprocess.run(
            [f"{tools}/d8", "--lib", platform, "--output", f"{tmp}/reader.jar",
             f"{tmp}/ScreenReader.class"], check=True)
        adb("push", f"{tmp}/reader.jar", "/data/local/tmp/reader.jar", check=True)


def label(n):
    return " ".join(
        x for x in (n.get("text"), n.get("content-desc"), n.get("hint")) if x
    )


def find(pattern, clickable=None, wait=15):
    end = time.time() + wait
    while True:
        found = [
            n
            for n in nodes()
            if re.search(pattern, label(n))
            and (clickable is None or n.get("clickable") == "true")
        ]
        if found:
            return found[0]
        if time.time() > end:
            return None


def center(n):
    x1, y1, x2, y2 = map(int, re.findall(r"\d+", n.get("bounds")))
    return (x1 + x2) // 2, (y1 + y2) // 2


def tap(pattern, wait=15):
    n = find(pattern, wait=wait)
    if n is None:
        raise AssertionError(
            f"nothing on screen says {pattern!r}; there is: "
            + " | ".join(filter(None, map(label, nodes())))[:900]
        )
    x, y = center(n)
    shell(f"input tap {x} {y}")
    time.sleep(1.2)
    return n


def type_in(index, text):
    fields = [n for n in nodes() if n.get("class") == "android.widget.EditText"]
    x, y = center(fields[index])
    shell(f"input tap {x} {y}")
    time.sleep(1)
    shell(f"input text '{text}'")
    time.sleep(0.5)


# What the phone and the server say


def media():
    """What [read_media] finds, which can be nothing for a moment."""
    for _ in range(3):
        if m := read_media():
            return m
        time.sleep(0.5)
    return None


def read_media():
    """State, position in seconds, speed and allowed actions of the app's session."""
    dump = shell("dumpsys media_session")
    part = dump[dump.find(f"package={APP}") :] if f"package={APP}" in dump else ""
    m = re.search(
        r"state=PlaybackState \{state=(\w+)(?:\((\d+)\))?, position=(-?\d+), "
        r"buffered position=-?\d+, speed=([\d.]+), updated=(\d+), actions=(\d+)",
        part,
    )
    if not m:
        return None
    state = int(m[2] or m[1])
    position, speed = int(m[3]) / 1000, float(m[4])
    up = float(shell("cat /proc/uptime").split()[0])
    if state == 3:
        position += (up - int(m[5]) / 1000) * speed
    return {"playing": state == 3, "state": state, "position": position,
            "speed": speed, "actions": int(m[6])}


def sounding():
    """Whether Android's mixer has a started player that belongs to the app."""
    uid = re.search(r"uid:(\d+)", shell(f"pm list packages -U {APP}"))[1]
    dump = shell("dumpsys audio")
    return bool(re.search(rf"u/pid:{uid}/\d+.*state:started", dump))


_token = None


def server(path):
    global _token
    if _token is None:
        r = urllib.request.Request(
            SERVER + "/login",
            json.dumps({"username": "root", "password": "testpass"}).encode(),
            {"content-type": "application/json", "x-return-tokens": "true"},
        )
        _token = json.load(urllib.request.urlopen(r))["user"]["accessToken"]
    r = urllib.request.Request(
        SERVER + path, headers={"authorization": f"Bearer {_token}"}
    )
    return json.load(urllib.request.urlopen(r))


def progress(title):
    lib = server("/api/libraries")["libraries"][0]["id"]
    items = server(f"/api/libraries/{lib}/items?minified=1&limit=0")["results"]
    item = next(i for i in items if i["media"]["metadata"]["title"] == title)
    try:
        return server(f"/api/me/progress/{item['id']}")
    except urllib.error.HTTPError:
        return None


def until(what, f, wait=20):
    end = time.time() + wait
    while time.time() < end:
        v = f()
        if v:
            return v
        time.sleep(1)
    raise AssertionError(f"{what} did not happen in {wait} s")


def near(a, b, slack, what):
    assert abs(a - b) <= slack, f"{what}: {a:.1f} instead of {b:.1f}"


def step(name):
    def run(f):
        t = time.time()
        try:
            note = f() or ""
            ok = True
        except Exception as e:  # noqa: BLE001 - every step reports
            note, ok = f"{type(e).__name__}: {e}", False
            traceback.print_exc()
        shot(re.sub(r"\W+", "-", name.lower()))
        results.append((ok, name, note))
        print(f"{'PASS' if ok else 'FAIL'}  {name}  ({time.time() - t:.0f} s)  {note}",
              flush=True)

    return run


def launch():
    shell(f"monkey -p {APP} -c android.intent.category.LAUNCHER 1")
    time.sleep(4)


def play_key():
    shell(
        "cmd media_session dispatch play-pause"
    )


os.makedirs(OUT, exist_ok=True)
adb("root")
time.sleep(3)
adb("wait-for-device")
build_reader()
adb("install", "-r", APK, check=True, timeout=180)
shell(f"pm grant {APP} android.permission.POST_NOTIFICATIONS")
adb("logcat", "-c")
launch()


@step("Sign in")
def _():
    until("the sign-in form", lambda: find("Sign in", wait=1), 60)
    type_in(0, FROM_PHONE)
    type_in(1, "root")
    type_in(2, "testpass")
    shell("input keyevent 111")  # closes the keyboard
    time.sleep(1)
    tap("^Sign in$")
    assert find("Listening", wait=40), "the home screen did not open"
    assert find("New in your library"), "the library did not load"


if not results[0][0]:
    with open(f"{OUT}/logcat.txt", "w") as f:
        f.write(adb("logcat", "-d"))
    sys.exit("Nothing else can be tried without signing in")


@step("Stream a book")
def _():
    tap("^Library")
    tap("Moby-Dick")
    tap("^Play$")
    until("playback", lambda: (media() or {}).get("playing"), 30)
    a = media()["position"]
    time.sleep(5)
    m = media()
    near(m["position"] - a, 5, 2.5, "seconds played in five seconds")
    assert sounding(), "the phone's mixer has nothing playing"
    return f"at {m['position']:.1f} s"


@step("Lock screen cannot drag the position")
def _():
    a = media()["actions"]
    assert not a & (1 << 8), "the session allows seeking"


@step("Notification with controls")
def _():
    note = shell("dumpsys notification --noredact")
    part = note[note.find(f"pkg={APP}") :][:6000]
    assert "com.danopat.audiobooks_app.playback" in part, "no notification"
    assert "actions=3" in part or "actions={" in part, part[:600]
    services = shell(f"dumpsys activity services {APP}")
    assert "isForeground=true" in services, "Android may stop it in the background"
    shell("cmd statusbar expand-notifications")
    time.sleep(3)
    shot("notification-shade")
    shell("cmd statusbar collapse")
    time.sleep(1)


@step("Player shows the book")
def _():
    tap("left in chapter")
    assert find("Close player"), "the player did not open"
    assert find("Speed$"), "no speed button"


@step("Tap on the bar does not jump, dragging its knob does")
def _():
    # Flutter reports only the knob of a slider, not the whole bar.
    def knob():
        return center(
            next(n for n in nodes() if n.get("class") == "android.widget.SeekBar")
        )

    width = int(re.findall(r"(\d+)x\d+", shell("wm size"))[-1])
    _, y = knob()
    before = media()["position"]
    shell(f"input tap {width * 3 // 4} {y}")
    time.sleep(2)
    near(media()["position"], before + 3, 5, "position after a tap")
    x, y = knob()
    shell(f"input swipe {x} {y} {width // 2} {y} 400")
    time.sleep(3)
    near(media()["position"], 150, 20, "position after dragging to the middle")


@step("Way back after a jump")
def _():
    tap("^Go back to")
    time.sleep(1)
    assert media()["position"] < 60, f"at {media()['position']:.0f} s"


@step("Jump to a chapter in another file")
def _():
    tap("^Chapters")
    tap("Chapter 3")
    time.sleep(3)
    near(media()["position"], 604, 6, "position")
    time.sleep(10)  # Shorter stays are left out of the history.
    assert media()["playing"], "stopped after the jump"


@step("Plays on from one file into the next")
def _():
    tap("^Chapters")
    tap("Chapter 5")
    for _ in range(3):
        tap("^Back 15 seconds")
    at = media()["position"]
    assert at < 1200, f"at {at:.0f} s"
    time.sleep(1205 - at if at > 1140 else 50)
    m = media()
    assert m["playing"] and m["position"] > 1200, str(m)


@step("Speed")
def _():
    tap("^Speed|^1x")
    tap("^2x")
    shell("input keyevent 4")
    time.sleep(2)
    a = media()
    time.sleep(5)
    b = media()
    near(b["position"] - a["position"], 10, 3, "seconds of book in five seconds")
    assert b["speed"] == 2, str(b)
    tap("^Speed|^2x")
    tap("^1x")
    shell("input keyevent 4")
    time.sleep(1)


@step("Louder voices")
def _():
    tap("^Speed|^1x")
    tap("^Louder$")
    shell("input keyevent 4")
    time.sleep(2)
    effects = shell("dumpsys media.audio_flinger")
    assert re.search(r"Loudness", effects), "no loudness effect in the mixer"
    assert media()["playing"], "stopped"


@step("Shorter pauses keep playing")
def _():
    tap("^Speed|^1x")
    tap("^Shorten pauses")
    shell("input keyevent 4")
    a = media()["position"]
    time.sleep(5)
    near(media()["position"] - a, 5, 2.5, "seconds played in five seconds")


@step("History leads back to an earlier place")
def _():
    before = media()["position"]
    tap("^History")
    shot("history")
    tap("^Chapter 3")
    time.sleep(2)
    assert abs(media()["position"] - before) > 60, "did not move"
    tap("^Go back to")
    time.sleep(1)
    near(media()["position"], before, 15, "position after going back")


@step("Headphone button pauses and plays")
def _():
    shell("input keyevent 85")
    until("the pause", lambda: not media()["playing"])
    shell("input keyevent 85")
    until("playback", lambda: media()["playing"])


@step("Keeps playing with the screen off")
def _():
    shell("input keyevent 223")
    time.sleep(40)
    m = media()
    shell("input keyevent 224; wm dismiss-keyguard")
    time.sleep(2)
    assert m["playing"], str(m)


@step("Position reaches the server")
def _():
    shell("input keyevent 85")
    time.sleep(3)
    here = media()["position"]
    there = until("a position on the server", lambda: progress("Moby-Dick"))
    near(there["currentTime"], here, 3, "server's position")


@step("Pocket: the screen goes off when covered")
def _():
    def power():
        return shell("dumpsys power")

    assert "PROXIMITY_SCREEN_OFF" in power(), "the app does not ask for it"
    adb("emu", "sensor", "set", "proximity", "0")
    time.sleep(3)
    dark = "Display Power: state=OFF" in power() or "mProximityPositive=true" in power()
    adb("emu", "sensor", "set", "proximity", "1")
    time.sleep(3)
    lit = "Display Power: state=ON" in power() or "mWakefulness=Awake" in power()
    assert dark, "the screen stayed on"
    assert lit, "the screen did not come back"


@step("Pocket guard ends when the app goes away")
def _():
    shell("input keyevent 3")
    time.sleep(3)
    held = [
        line for line in shell("dumpsys power").splitlines()
        if "PROXIMITY_SCREEN_OFF_WAKE_LOCK" in line and "audiobooks" in line
    ]
    launch()
    assert not held, held[0]


@step("Widget has the book")
def _():
    prefs = shell(f"cat /data/data/{APP}/shared_prefs/HomeWidgetPreferences.xml")
    assert "Moby-Dick" in prefs, prefs[:500]


@step("Play button of the widget starts the closed app")
def _():
    before = progress("Moby-Dick")["currentTime"]
    shell("input keyevent 3")
    # Ended as the phone ends apps, not by force, which also turns off the
    # receiver that the widget and headphones start the app through.
    time.sleep(3)
    shell(f"kill -9 $(pidof {APP})")
    time.sleep(3)
    assert not shell(f"pidof {APP}").strip(), "the app still runs"
    play_key()
    m = until("playback", lambda: (media() or {}).get("playing") and media(), 40)
    time.sleep(3)
    near(media()["position"], before, 30, "position")
    assert "isForeground=true" in shell(f"dumpsys activity services {APP}")
    return str(m)


@step("Sleep timer listens for a shake")
def _():
    launch()
    tap("left in chapter")
    tap("^Sleep")
    shot("sleep-sheet")
    tap("In 10 minutes")
    assert media()["playing"]
    tap("^Sleep|^9:")
    tap("Turn off the timer")


@step("Download goes on in the background")
def _():
    shell("input keyevent 4")
    tap("^Library")
    if not find("Dracula", wait=3):
        shell("input keyevent 4")
    adb("emu", "network", "speed", "15000:15000")
    tap("Dracula")
    tap("^Download")
    shell("input keyevent 3")
    notified = False
    for _ in range(12):
        note = shell("dumpsys notification --noredact")
        notified = notified or "Downloading audiobooks" in note
    files = f"ls -l /data/data/{APP}/files/books/*/"
    until("both files", lambda: shell(files + " | grep -c mp3").strip() == "2", 240)
    adb("emu", "network", "speed", "full")
    assert notified, "no notification while downloading"
    return shell(files).strip().replace("\n", "; ")


@step("Downloaded book plays without the server")
def _():
    shell("svc wifi disable; svc data disable")
    time.sleep(4)
    launch()
    until("the download to show", lambda: find("Remove download", wait=1), 30)
    tap("^Play$|^Resume")
    until("playback", lambda: media()["playing"], 30)
    a = media()["position"]
    time.sleep(5)
    near(media()["position"] - a, 5, 2.5, "seconds played in five seconds")


@step("Offline listening is sent later")
def _():
    shell("input keyevent 85")
    time.sleep(2)
    here = media()["position"]
    assert progress("Dracula") is None, "the phone was not offline"
    shell("svc wifi enable; svc data enable")
    time.sleep(12)
    shell("input keyevent 3")
    time.sleep(2)
    launch()
    there = until("the position", lambda: progress("Dracula"), 40)
    near(there["currentTime"], here, 3, "server's position")


@step("Next book of a series downloads by itself")
def _():
    tap("^Library")
    if not find("A Study in Scarlet", wait=3):
        shell("input keyevent 4")
    tap("A Study in Scarlet")
    tap("^Play$|^Resume")
    until("playback", lambda: media()["playing"], 30)
    files = f"ls /data/data/{APP}/files/books/*/ | grep -c mp3"
    # Both parts of Dracula, and then one more file.
    until("a third file", lambda: shell(files).strip() == "3", 150)


@step("Nothing crashed")
def _():
    log = adb("logcat", "-d")
    with open(f"{OUT}/logcat.txt", "w") as f:
        f.write(log)
    bad = [
        line for line in log.splitlines()
        if re.search(r"FATAL EXCEPTION|E/flutter|E flutter|ANR in " + APP
                     + r"|W System.err: java", line)
    ]
    assert not bad, " // ".join(bad[:8])


failed = [r for r in results if not r[0]]
with open(f"{OUT}/summary.md", "w") as f:
    for ok, name, note in results:
        f.write(f"- {'✅' if ok else '❌'} {name}{': ' + note if note else ''}\n")
print(f"\n{len(results) - len(failed)} passed, {len(failed)} failed")
sys.exit(bool(failed))
