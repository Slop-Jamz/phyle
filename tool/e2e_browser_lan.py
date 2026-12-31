"""Sends a file from the web page to a waiting desktop peer.

Usage: e2e_browser_lan.py <code> <file>
"""
import functools, http.server, os, sys, threading
from playwright.sync_api import sync_playwright

code, path = sys.argv[1:3]
docs = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "docs")
handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory=docs)
handler.log_message = lambda *a: None
server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler)
threading.Thread(target=server.serve_forever, daemon=True).start()
with sync_playwright() as p:
    browser = p.chromium.launch()
    page = browser.new_page()
    page.goto(f"http://127.0.0.1:{server.server_port}/#{code}")
    page.set_input_files("#picker", path)
    page.click("#send")
    page.wait_for_selector("#again:visible", timeout=100000)
    title = page.text_content("#title")
    print("page says:", title)
    browser.close()
sys.exit(0 if title.startswith("Sent 1 file") else 1)
