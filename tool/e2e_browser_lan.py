"""Sends a file from the web page to a waiting desktop peer.

Usage: e2e_browser_lan.py <code> <file> <chromium|firefox> [get]
With get, downloads into <file> instead.
"""
import functools, http.server, os, sys, threading
from playwright.sync_api import sync_playwright

code, path, kind = sys.argv[1:4]
docs = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "docs")
handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory=docs)
handler.log_message = lambda *a: None
server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler)
threading.Thread(target=server.serve_forever, daemon=True).start()
with sync_playwright() as p:
    browser = getattr(p, kind).launch()
    page = browser.new_page()
    getting = sys.argv[4:] == ["get"]
    page.goto(f"http://127.0.0.1:{server.server_port}/#{'get=' if getting else ''}{code}")
    if getting:
        page.click("#accept", timeout=60000)
        try:
            with page.expect_download(timeout=90000) as download:
                page.click(".save", timeout=90000)
            download.value.save_as(path)
        finally:
            print("page says:", page.text_content("#title"), "|", page.text_content("#detail"), flush=True)
        browser.close()
        sys.exit(0)
    page.set_input_files("#picker", path)
    page.click("#send")
    page.wait_for_selector("#again:visible", timeout=100000)
    title = page.text_content("#title")
    print("page says:", title, "|", page.text_content("#detail"), flush=True)
    browser.close()
sys.exit(0 if title.startswith("Sent 1 file") else 1)
