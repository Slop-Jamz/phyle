"""Opens a real browser, takes its hidden address, and has Phyle look it up."""
import http.server, subprocess, sys, threading
from playwright.sync_api import sync_playwright


class Page(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200)
        self.end_headers()
        self.wfile.write(b"<p>test</p>")


server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Page)
threading.Thread(target=server.serve_forever, daemon=True).start()
with sync_playwright() as p:
    browser = p.chromium.launch(channel="msedge" if sys.platform == "win32" else None)
    page = browser.new_page()
    page.goto(f"http://127.0.0.1:{server.server_port}/")
    candidate = page.evaluate("""() => new Promise((found) => {
        const pc = window.pc = new RTCPeerConnection();
        pc.createDataChannel('x');
        pc.onicecandidate = (e) => e.candidate?.candidate.includes('.local') && found(e.candidate.candidate);
        pc.createOffer().then((offer) => pc.setLocalDescription(offer));
        setTimeout(() => found('none'), 10000);
    })""")
    print("browser says:", candidate, flush=True)
    code = 1 if candidate == "none" else subprocess.run(
        ["dart", "run", "tool/mdns_check.dart", candidate], shell=sys.platform == "win32", timeout=90).returncode
    browser.close()
sys.exit(code)
