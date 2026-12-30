"""Drives the real release APK in an emulator, against a desktop peer.

Usage: e2e_android.py <apk> <desktop peer executable> <output folder>
"""
import hashlib, os, re, subprocess, sys, time
import xml.etree.ElementTree as ET

APK, PEER, OUT = sys.argv[1:4]
APP = "app.phyle"
SIZE = 20 * 1024 * 1024
os.makedirs(OUT, exist_ok=True)


def adb(*args, check=True, binary=False):
    r = subprocess.run(["adb", *args], capture_output=True, timeout=120)
    if check and r.returncode:
        raise RuntimeError(f"adb {args}: {r.stderr.decode()} {r.stdout.decode()}")
    return r.stdout if binary else r.stdout.decode(errors="replace")


class Node:
    def __init__(self, e):
        self.text = (e.get("text") or "") + "\n" + (e.get("content-desc") or "")
        self.cls, self.enabled = e.get("class"), e.get("enabled") == "true"
        self.clickable = e.get("clickable") == "true"
        x1, y1, x2, y2 = map(int, re.findall(r"-?\d+", e.get("bounds")))
        self.x, self.y, self.h = (x1 + x2) // 2, (y1 + y2) // 2, y2 - y1


def nodes():
    for _ in range(5):
        adb("shell", "uiautomator", "dump", "/sdcard/ui.xml", check=False)
        try:
            root = ET.fromstring(adb("exec-out", "cat", "/sdcard/ui.xml", binary=True))
            return [Node(e) for e in root.iter("node")]
        except (ET.ParseError, RuntimeError):
            time.sleep(1)
    return []


def find(pattern, timeout=30, clickable=None, required=True):
    end = time.time() + timeout
    while True:
        seen = nodes()
        for n in seen:
            if re.search(pattern, n.text) and n.h > 0 and (clickable is None or n.clickable == clickable):
                return n
        if time.time() > end:
            if required:
                raise RuntimeError(f"{pattern!r} not on screen: {[n.text.strip() for n in seen if n.text.strip()]}")
            return None
        time.sleep(0.5)


def tap(n):
    adb("shell", "input", "tap", str(n.x), str(n.y))
    time.sleep(1)


def shot(name):
    with open(f"{OUT}/{name}.png", "wb") as f:
        f.write(adb("exec-out", "screencap", "-p", binary=True))


def sha(data):
    return hashlib.sha256(data).hexdigest()


def peer(mode, code, path):
    return subprocess.Popen(
        ["xvfb-run", "-a", PEER], stdout=open(f"{OUT}/peer-{mode}.log", "w"), stderr=subprocess.STDOUT,
        env={**os.environ, "PEER_MODE": mode, "PEER_CODE": code, "PEER_PATH": path, "LIBGL_ALWAYS_SOFTWARE": "1"},
    )


def desktop_to_phone():
    tap(find(r"^\s*Receive\b"))
    code = re.search(r"[A-Z]{4}-\d{4}", find(r"[A-Z]{4}-\d{4}").text)[0]
    shot("2-receive")
    data = os.urandom(SIZE)
    path = f"{OUT}/desktop photo.jpg"
    open(path, "wb").write(data)
    p = peer("send", code, path)
    accept = find(r"^\s*Accept\s*$", 60)
    shot("3-offer")
    tap(accept)
    find(r"Received 1 file", 120)
    shot("4-received")
    if p.wait(30):
        raise RuntimeError("desktop peer failed")
    print(adb("shell", "ls -lR /sdcard/Download /sdcard/Android/data/app.phyle/files 2>&1", check=False))
    pulled = f"{OUT}/pulled.jpg"
    adb("pull", "/sdcard/Download/Phyle/desktop photo.jpg", pulled)
    got = open(pulled, "rb").read()
    assert sha(got) == sha(data), f"file differs: {len(got)} bytes"
    print(f"PASS desktop -> phone: {len(got)} bytes identical, in Download/Phyle")


def phone_to_desktop():
    data = os.urandom(SIZE)
    open(f"{OUT}/phone-file.bin", "wb").write(data)
    adb("push", f"{OUT}/phone-file.bin", "/sdcard/Download/phone-file.bin")
    received = f"{OUT}/received"
    os.makedirs(received, exist_ok=True)
    code = "TEST-" + str(int.from_bytes(os.urandom(2), "big") % 9000 + 1000)
    p = peer("receive", code, received)
    tap(find(r"^\s*Send\nTab|^\s*Send\s*$"))
    tap(find(r"Tap to choose files"))
    time.sleep(2)
    if not find(r"phone-file\.bin", 5, required=False):
        tap(find(r"Show roots"))
        tap(find(r"^\s*Downloads\s*$"))
    shot("5-picker")
    tap(find(r"^\s*phone-file\.bin\s*$"))  # not its "Preview" button
    find(r"Files go directly", 30)
    find(r"phone-file\.bin", 30)
    for _ in range(4):
        field = next((n for n in nodes() if n.cls == "android.widget.EditText"), None)
        if field and field.h > 40:
            break
        adb("shell", "input", "swipe", "540", "1500", "540", "900", "300")
        time.sleep(1)
    tap(field)
    adb("shell", "input", "text", code.replace("-", ""))
    time.sleep(1)
    seen = nodes()
    field = next(n for n in seen if n.cls == "android.widget.EditText")
    button = min((n for n in seen if re.search(r"^\s*Send\s*$", n.text) and n.clickable), key=lambda n: abs(n.y - field.y))
    assert button.enabled, "Send is disabled"
    shot("6-code-typed")
    tap(button)
    find(r"Sent 1 file", 120)
    shot("7-sent")
    if p.wait(30):
        raise RuntimeError("desktop peer failed")
    got = open(f"{received}/phone-file.bin", "rb").read()
    assert sha(got) == sha(data), f"file differs: {len(got)} bytes"
    print(f"PASS phone -> desktop: {len(got)} bytes identical")


adb("install", "-r", APK)
adb("logcat", "-c")
adb("shell", "monkey", "-p", APP, "-c", "android.intent.category.LAUNCHER", "1")
failed = False
try:
    find(r"Tap to choose files", 60)
    shot("1-send")
    for step in (desktop_to_phone, phone_to_desktop):
        try:
            step()
        except Exception as e:
            failed = True
            print(f"FAIL {step.__name__}: {type(e).__name__}: {e}")
            shot(f"fail-{step.__name__}")
finally:
    for name in ("send", "receive"):
        if os.path.exists(f"{OUT}/peer-{name}.log"):
            print(f"--- desktop peer ({name})\n" + open(f"{OUT}/peer-{name}.log").read()[-3000:])
    log = adb("logcat", "-d", check=False)
    open(f"{OUT}/logcat.txt", "w").write(log)
    print("--- app log\n" + "\n".join([l for l in log.splitlines() if re.search(r"flutter |E AndroidRuntime|FATAL|app\.phyle.*(E|died)", l)][-40:]))
sys.exit(failed)
