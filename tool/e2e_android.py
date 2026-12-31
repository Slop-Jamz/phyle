"""Drives the real release APK in an emulator, against a desktop peer.

Usage: e2e_android.py <apk> <desktop peer executable> <output folder> [background]
"""
import contextlib, hashlib, os, re, subprocess, sys, time
import xml.etree.ElementTree as ET

APK, PEER, OUT = sys.argv[1:4]
BACKGROUND = sys.argv[4:] == ["background"]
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
        adb("shell", "rm", "-f", "/sdcard/ui.xml", check=False)  # it stays if a new one fails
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


def peer(mode, code, path, limit=None):
    return subprocess.Popen(
        ["xvfb-run", "-a", PEER], stdout=open(f"{OUT}/peer-{mode}.log", "w"), stderr=subprocess.STDOUT,
        env={**os.environ, "PEER_MODE": mode, "PEER_CODE": code, "PEER_PATH": path, "LIBGL_ALWAYS_SOFTWARE": "1",
             **({"PEER_LIMIT": str(limit)} if limit else {})},
    )


def desktop_to_phone(folder="Download/Phyle"):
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
    adb("pull", f"/sdcard/{folder}/desktop photo.jpg", pulled)
    got = open(pulled, "rb").read()
    assert sha(got) == sha(data), f"file differs: {len(got)} bytes"
    print(f"PASS desktop -> phone: {len(got)} bytes identical, in {folder}")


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
    find(r"Files and text go directly", 30)
    find(r"phone-file\.bin", 30)
    send_with_code(code)
    find(r"Sent 1 file", 120)
    shot("7-sent")
    if p.wait(30):
        raise RuntimeError("desktop peer failed")
    got = open(f"{received}/phone-file.bin", "rb").read()
    assert sha(got) == sha(data), f"file differs: {len(got)} bytes"
    print(f"PASS phone -> desktop: {len(got)} bytes identical")


def code_field(seen):
    """The box for the code, which is below the Code tab; not the text box."""
    tab = next((n for n in seen if re.search(r"^\s*Code\s*$", n.text)), None)
    return tab and next((n for n in seen if n.cls == "android.widget.EditText" and n.y > tab.y and n.h > 40), None)


def send_with_code(code):
    for _ in range(5):
        field = code_field(nodes())
        if field:
            break
        if tab := find(r"^\s*Code\s*$", 1, required=False):
            tap(tab)
            continue
        adb("shell", "input", "swipe", "540", "1500", "540", "900", "300")
        time.sleep(1)
    tap(field)
    adb("shell", "input", "keyevent", "KEYCODE_MOVE_END")
    adb("shell", "input", "keyevent", *["KEYCODE_DEL"] * 10)
    adb("shell", "input", "text", code.replace("-", ""))
    time.sleep(1)
    button = find(rf"^\s*Send .+ to {code}\s*$", 10)  # in reach above the keyboard
    shot("6-code-typed")
    tap(button)


def text_round_trip():
    """Web page -> phone -> Copy -> Paste -> desktop."""
    import json
    text = "Hello caf\u00e9 https://example.com/?a=1&b=2\nsecond line"
    tap(find(r"^\s*Receive\nTab"))
    code = re.search(r"[A-Z]{4}-\d{4}", find(r"[A-Z]{4}-\d{4}").text)[0]
    with web_page("chromium") as (page, url):
        page.goto(f"{url}#{code}")
        page.click("#tab-text")
        page.fill("#text", text)
        page.click("#send")
        find(r"wants to send you text", 60)
        shot("8-text-offer")
        tap(find(r"^\s*Accept\s*$"))
        page.wait_for_selector("text=Sent text", timeout=60000)
    find(r"second line", 30)
    shot("9-text-received")
    tap(find(r"^\s*Copy\s*$"))
    print("PASS text: web -> phone")
    time.sleep(12)  # Android covers the Send tab with its own preview of the copy
    received = f"{OUT}/received"
    code = "TEST-" + str(int.from_bytes(os.urandom(2), "big") % 9000 + 1000)
    p = peer("receive", code, received)
    tap(find(r"^\s*Send\nTab"))
    for _ in range(3):
        adb("shell", "input", "swipe", "540", "900", "540", "1700", "200")
    tap(find(r"^\s*Text\s*$"))
    tap(find(r"^\s*Paste\s*$"))
    find(r"second line")
    shot("10-text-pasted")
    send_with_code(code)
    find(r"Sent text", 120)
    if p.wait(30):
        raise RuntimeError("desktop peer failed")
    log = open(f"{OUT}/peer-receive.log").read()
    line = next(l for l in log.splitlines() if l.startswith("peer: text "))
    assert json.loads(line[len("peer: text "):]) == text, line
    print("PASS text: phone -> desktop, pasted from the clipboard")


@contextlib.contextmanager
def web_page(browser_name):
    """The web page in docs/, in a real browser."""
    import functools, http.server, threading
    from playwright.sync_api import sync_playwright

    docs = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "docs")
    handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory=docs)
    handler.log_message = lambda *a: None
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    with sync_playwright() as p:
        # The emulator has a private network of its own, which mDNS cannot
        # cross. e2e_browser_lan.py covers browsers that hide their address.
        shown = os.environ.get("BROWSER_ADDRESS", "shown") == "shown"
        options = {}
        if shown and browser_name == "chromium":
            options["args"] = ["--disable-features=WebRtcHideLocalIpsWithMdns"]
        elif shown:
            options["firefox_user_prefs"] = {"media.peerconnection.ice.obfuscate_host_addresses": False}
        browser = getattr(p, browser_name).launch(**options)
        page = browser.new_page(viewport={"width": 390, "height": 844})
        page.on("console", lambda m: print("browser:", m.text))
        try:
            yield page, f"http://127.0.0.1:{server.server_port}/"
        finally:
            browser.close()
            server.shutdown()


def web_to_phone(browser_name):
    """Someone without the app: the web page in docs/, in a real browser."""
    tap(find(r"^\s*Receive\nTab"))
    code = re.search(r"[A-Z]{4}-\d{4}", find(r"[A-Z]{4}-\d{4}").text)[0]
    big, empty = os.urandom(SIZE), b""
    names = [f"{browser_name} caf\u00e9.bin", f"{browser_name}-empty.txt"]
    for name, data in zip(names, (big, empty)):
        open(f"{OUT}/{name}", "wb").write(data)
    with web_page(browser_name) as (page, url):
        try:
            page.goto(f"{url}#{code}")
            assert page.input_value("#code") == code
            page.set_input_files("#picker", [f"{OUT}/{n}" for n in names])
            page.click("#send")
            accept = find(r"^\s*Accept\s*$", 60)
            shot(f"web-{browser_name}-offer")
            started = time.time()
            tap(accept)
            page.wait_for_selector("text=Sent 2 files", timeout=120000)
            print(f"{browser_name}: {time.time() - started:.1f}s")
            find(r"Received 2 files", 30)
        except Exception:
            page.wait_for_timeout(15000)  # let the page give up and say why
            print("page says:", page.text_content("#detail"))
            raise
        finally:
            page.screenshot(path=f"{OUT}/web-{browser_name}.png")
    for name, data in zip(names, (big, empty)):
        adb("pull", f"/sdcard/Download/Phyle/{name}", f"{OUT}/pulled")
        assert sha(open(f"{OUT}/pulled", "rb").read()) == sha(data), f"{name} differs"
    print(f"PASS {browser_name} -> phone: {names} identical")


def chosen_folder():
    """Settings: another save location, picked in Android's own screen."""
    adb("shell", "mkdir", "-p", "/sdcard/Documents/Inbox")
    tap(find(r"^\s*Settings\nTab"))
    find(r"Default save location")
    shot("12-settings")
    tap(find(r"^\s*Change\s*$"))
    time.sleep(3)
    shot("13-folder-picker")
    tap(find(r"^\s*Documents\s*$"))
    tap(find(r"^\s*Inbox\s*$"))
    tap(find(r"(?i)^\s*use this folder\s*$"))
    tap(find(r"(?i)^\s*allow\s*$"))
    find(r"Documents/Inbox")
    shot("14-folder-chosen")
    desktop_to_phone("Documents/Inbox")


def shared_text():
    """What the Share menu of another app does."""
    adb("shell", "am start -a android.intent.action.SEND -t text/plain"
        " --es android.intent.extra.TEXT 'shared from elsewhere' -n app.phyle/.MainActivity")
    find(r"Files and text go directly")
    find(r"shared from elsewhere")
    shot("15-shared")
    print("PASS shared text is ready to send")


def widgets():
    """Settings > Add puts a widget on the home screen; its buttons work."""
    tap(find(r"^\s*Settings\nTab"))
    for _ in range(6):
        row = find(r"Home screen widget", 1, required=False)
        if row and row.y < 1900:
            break
        adb("shell", "input", "swipe", "540", "1500", "540", "900", "300")
        time.sleep(1)
    add = min((n for n in nodes() if re.search(r"^\s*Add\s*$", n.text)), key=lambda n: abs(n.y - row.y))
    tap(add)
    time.sleep(2)
    shot("16-widget-ask")
    tap(find(r"(?i)^\s*add( to home screen| automatically)?\s*$"))
    time.sleep(2)
    adb("shell", "input", "keyevent", "KEYCODE_HOME")
    time.sleep(2)
    for _ in range(3):  # it may be on another page
        button = find(r"^\s*Paste\s*$|\n\s*Paste\s*$", 3, required=False)
        if button:
            break
        adb("shell", "input", "swipe", "900", "1200", "100", "1200", "200")
        time.sleep(1)
    shot("17-widget")
    for label, expected in (("Receive", r"You can leave Phyle while files arrive"), ("Paste", r"Files and text go directly"),
                            ("Send", r"phone-file\.bin|Show roots")):
        tap(find(rf"^\s*{label}\s*$|\n\s*{label}\s*$"))
        find(expected, 20)
        print(f"PASS widget button {label}")
        if label != "Send":
            adb("shell", "input", "keyevent", "KEYCODE_HOME")
            time.sleep(2)
    shot("18-widget-send")
    adb("shell", "input", "keyevent", "KEYCODE_BACK")


def phone_to_web():
    """The QR code on the phone's Send screen, opened in a browser. Runs
    after sending the file, which is still waiting to go."""
    tap(find(r"^\s*Send\nTab"))
    for _ in range(3):
        adb("shell", "input", "swipe", "540", "900", "540", "1700", "200")
    tap(find(r"^\s*Files\s*$"))
    for _ in range(5):
        browser = find(r"^\s*Browser\s*$", 2, required=False)
        if browser:
            break
        adb("shell", "input", "swipe", "540", "1500", "540", "800", "300")
        time.sleep(1)
    tap(browser)
    tap(find(r"^\s*Show QR code\s*$"))
    code = None
    for _ in range(5):
        seen = " ".join(n.text for n in nodes())
        if m := re.search(r"#get=([A-Z]{4}-\d{4})", seen):
            code = m[1]
            break
        adb("shell", "input", "swipe", "540", "1500", "540", "900", "300")
        time.sleep(1)
    assert code, "no link on screen"
    shot("11-share")
    with web_page("chromium") as (page, url):
        page.goto(f"{url}#get={code}")
        page.click("#accept", timeout=60000)
        page.wait_for_selector("text=Received 1 file", timeout=120000)
        with page.expect_download() as download:
            page.click(".save")
        download.value.save_as(f"{OUT}/web-got.bin")
        page.screenshot(path=f"{OUT}/web-received.png")
    find(r"Sent 1 file to a web browser", 30)
    assert sha(open(f"{OUT}/web-got.bin", "rb").read()) == sha(open(f"{OUT}/phone-file.bin", "rb").read())
    print("PASS phone -> web browser: file identical")


def asks_for_notifications():
    tap(find(r"^\s*Receive\b"))
    tap(find(r"^\s*Allow\s*$"))
    find(r"[A-Z]{4}-\d{4}")
    print("PASS asks once whether it may show notifications")


def service():
    """What Android knows about Phyle's background service, if it runs."""
    seen = adb("shell", "dumpsys", "activity", "services", APP, check=False)
    return "isForeground=true" in seen


def posted():
    """Phyle's notifications, as Android lists them."""
    seen = adb("shell", "dumpsys", "notification", "--noredact", check=False)
    return "\n".join(l for l in seen.splitlines() if "android.title=" in l or "android.text=" in l)


def wait_for_no_service(what):
    end = time.time() + 20
    while service():
        if time.time() > end:
            raise RuntimeError(f"still running in the background {what}")
        time.sleep(1)


def notifications(open_):
    adb("shell", "cmd", "statusbar", "expand-notifications" if open_ else "collapse")
    time.sleep(1.5)


def screen(on):
    adb("shell", "input", "keyevent", "KEYCODE_WAKEUP" if on else "KEYCODE_SLEEP")
    time.sleep(2)
    if on:
        adb("shell", "wm", "dismiss-keyguard")
        time.sleep(1)


def press(title, label):
    """A button of the notification with that title, unfolded if need be."""
    exact = rf"(?i)^\s*({label}\s*)+$"  # text and description
    for _ in range(4):
        if button := find(exact, 2, required=False):
            return tap(button)
        y = find(title, 5).y
        arrows = [n for n in nodes() if re.search(r"(?i)^\s*expand\s*$", n.text) and n.h > 0]
        if arrows:
            tap(min(arrows, key=lambda n: abs(n.y - y)))
    tap(find(exact, 5))


def background_receive():
    """Leave the app to pass on the code, then answer from the notification."""
    tap(find(r"^\s*Receive\nTab"))
    code = re.search(r"[A-Z]{4}-\d{4}", find(r"[A-Z]{4}-\d{4}").text)[0]
    adb("shell", "input", "keyevent", "KEYCODE_HOME")
    time.sleep(45)  # Android freezes an app that was left much sooner
    assert service(), "not listening in the background"
    notifications(True)
    find(rf"Code {code}", 10)
    shot("20-listening")
    notifications(False)
    data = os.urandom(SIZE * 5)
    path = f"{OUT}/background.bin"
    open(path, "wb").write(data)
    p = peer("send", code, path)
    time.sleep(12)
    notifications(True)
    find(r"wants to send you 1 file", 30)
    shot("21-offer-notification")
    press(r"wants to send you 1 file", "accept")
    screen(False)
    if p.wait(120):
        raise RuntimeError("desktop peer failed")
    screen(True)
    notifications(True)
    find(r"Received 1 file", 30)
    shot("22-received-notification")
    notifications(False)
    adb("pull", "/sdcard/Download/Phyle/background.bin", f"{OUT}/pulled")
    assert sha(open(f"{OUT}/pulled", "rb").read()) == sha(data), "file differs"
    print("PASS background: listened, accepted from the notification, received with the screen off")
    notifications(True)
    press(r"Ready to receive", "stop")
    notifications(False)
    wait_for_no_service("after Stop")
    print("PASS background: Stop ends the listening")
    reopen()


def reopen():
    adb("shell", "monkey", "-p", APP, "-c", "android.intent.category.LAUNCHER", "1")
    find(r"^\s*Settings\nTab", 20)


def background_send():
    """A slow transfer that takes most of a minute, with the screen off."""
    received = f"{OUT}/received-background"
    os.makedirs(received, exist_ok=True)
    tap(find(r"^\s*Send\nTab"))
    code = "TEST-" + str(int.from_bytes(os.urandom(2), "big") % 9000 + 1000)
    p = peer("receive", code, received, limit=300_000)
    send_with_code(code)
    # Progress moves all the time, and a moving screen can't be read.
    end = time.time() + 60
    while "Sending to" not in posted():
        if time.time() > end:
            raise RuntimeError("no notification of the transfer")
        time.sleep(1)
    adb("shell", "input", "keyevent", "KEYCODE_HOME")
    time.sleep(3)
    assert service(), "no background service"
    assert "Sending to" in posted(), "no notification after leaving"
    notifications(True)
    shot("23-sending-notification")
    notifications(False)
    screen(False)
    started = time.time()
    if p.wait(150):
        raise RuntimeError("desktop peer failed")
    took = time.time() - started
    screen(True)
    notifications(True)
    find(r"Sent 1 file", 30)
    shot("24-sent-notification")
    notifications(False)
    got = open(f"{received}/phone-file.bin", "rb").read()
    assert sha(got) == sha(open(f"{OUT}/phone-file.bin", "rb").read()), "file differs"
    assert took > 25, f"too quick to say anything: {took:.0f} s"
    wait_for_no_service("after sending")
    print(f"PASS background: went on sending for {took:.0f} s with the screen off, then stopped")
    reopen()


def on_wifi():
    return "Wifi is connected" in adb("shell", "cmd", "wifi", "status", check=False)


def ensure_wifi():
    """The emulator sometimes loses its only network. That says nothing about
    the app, so get it back before a step."""
    if on_wifi():
        return
    print("the emulator lost its Wi-Fi; reconnecting")
    adb("shell", "svc", "wifi", "disable")
    time.sleep(3)
    adb("shell", "svc", "wifi", "enable")
    end = time.time() + 60
    while not on_wifi():
        if time.time() > end:
            return restart()
        time.sleep(2)
    time.sleep(5)


def restart():
    """Its simulated router can die for good."""
    global starts
    print("the emulator's Wi-Fi does not come back; restarting it")
    adb("reboot")
    time.sleep(10)
    adb("wait-for-device")
    end = time.time() + 180
    while adb("shell", "getprop", "sys.boot_completed", check=False).strip() != "1" or not on_wifi():
        if time.time() > end:
            raise RuntimeError("the emulator does not come back")
        time.sleep(3)
    time.sleep(15)
    adb("shell", "svc", "data", "disable")
    adb("logcat", "-G", "16M")
    adb("shell", "wm", "dismiss-keyguard", check=False)
    adb("shell", "monkey", "-p", APP, "-c", "android.intent.category.LAUNCHER", "1")
    find(r"Tap to choose files", 60)
    starts = settle()


def screen_starts():
    # Every start of the app's screen logs this once.
    return adb("logcat", "-d", check=False).count("Using the Impeller rendering backend")


def settle():
    """A new emulator drops its mobile network, and reloads a just installed
    app's screen, while it finishes starting. Wait for 30 quiet seconds."""
    seen, quiet, end = screen_starts(), time.time(), time.time() + 150
    while time.time() - quiet < 30:
        if time.time() > end:
            raise RuntimeError("the app's screen keeps reloading")
        time.sleep(3)
        if (now := screen_starts()) != seen:
            seen, quiet = now, time.time()
    print("settled after", seen, "screen start(s)")
    return seen


def settings():
    """tool/e2e_settings.dart, which stands in for the app and is removed again."""
    apk = os.path.join(os.path.dirname(os.path.abspath(APK)), "settings-test.apk")
    adb("install", "-r", apk)
    launch = ("shell", "monkey", "-p", APP, "-c", "android.intent.category.LAUNCHER", "1")
    adb("logcat", "-c")
    adb(*launch)
    time.sleep(5)
    settle()  # it would run twice at once on a screen that reloads
    adb("shell", "pm", "clear", APP)
    adb("shell", "pm", "grant", APP, "android.permission.POST_NOTIFICATIONS")
    adb("logcat", "-c")
    adb(*launch)
    end, lines = time.time() + 330, []
    while time.time() < end and not any("settings: finished" in l for l in lines):
        time.sleep(3)
        lines = [l.split("flutter : ", 1)[-1] for l in adb("logcat", "-d", check=False).splitlines() if " flutter : " in l]
    lines = lines[next((i for i, l in reversed(list(enumerate(lines))) if "Appearance: Dark" in l), 0):]  # after a reload
    print("\n".join(l for l in lines if re.match("PASS|FAIL|settings|#", l)))
    shot("0-settings-test")
    adb("uninstall", APP)
    return any("settings: finished" in l for l in lines) and not any(l.startswith("FAIL") for l in lines)


adb("shell", "svc", "data", "disable")  # Wi-Fi only
adb("logcat", "-G", "16M")
settings_ok = BACKGROUND or settings()
if not BACKGROUND:
    print("PASS all settings" if settings_ok else "FAIL settings")
adb("install", "-r", APK)
adb("logcat", "-c")
adb("shell", "monkey", "-p", APP, "-c", "android.intent.category.LAUNCHER", "1")
failed = not settings_ok
try:
    find(r"Tap to choose files", 60)
    starts = settle()
    shot("1-send")
    steps = {
        "asks for notifications": asks_for_notifications,
        "web chromium": lambda: web_to_phone("chromium"),
        "web firefox": lambda: web_to_phone("firefox"),
        "desktop to phone": desktop_to_phone,
        "phone to desktop": phone_to_desktop,
        "text round trip": text_round_trip,
        "phone to web": phone_to_web,
        "background send": background_send,
        "background receive": background_receive,
        "chosen folder": chosen_folder,
        "shared text": shared_text,
        "widgets": widgets,
    }
    background = ("asks for notifications", "phone to desktop", "background send", "background receive")
    for name, step in steps.items():
        if BACKGROUND and name not in background or not BACKGROUND and name.startswith("background"):
            continue
        try:
            ensure_wifi()
            try:
                step()
            except Exception as e:
                if on_wifi():
                    raise
                # Shown in the log; only for a network that was really gone.
                print(f"RETRY {name}, which lost the network: {e}"[:300])
                ensure_wifi()
                step()
        except Exception as e:
            failed = True
            print(f"FAIL {name}: {type(e).__name__}: {e}")
            shot("fail-" + name.replace(" ", "-"))
    if screen_starts() != starts:
        failed = True
        print("FAIL the app's screen reloaded during the transfers")
finally:
    for name in ("send", "receive"):
        if os.path.exists(f"{OUT}/peer-{name}.log"):
            print(f"--- desktop peer ({name})\n" + open(f"{OUT}/peer-{name}.log").read()[-3000:])
    log = adb("logcat", "-d", check=False)
    open(f"{OUT}/logcat.txt", "w").write(log)
    print("--- app log\n" + "\n".join([l for l in log.splitlines() if re.search(r"flutter |E AndroidRuntime|FATAL|app\.phyle.*(E|died)", l)][-40:]))
sys.exit(failed)
