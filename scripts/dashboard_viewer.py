#!/usr/bin/env python3
"""dashboard_viewer.py — stdlib HTTP server that serves dashboard.md (PRD §10).

A dumb mtime-polling viewer (preserved from the reference dashboard-viewer.py):
it does NOT parse the dashboard or read queue YAML — it serves the raw markdown
and an mtime endpoint, and the browser re-renders on change. No third-party deps.

  GET /              -> the viewer HTML (client-side markdown render)
  GET /api/dashboard -> raw dashboard.md text
  GET /api/mtime     -> {"mtime": <float>} for polling

Binds 127.0.0.1 (localhost only). Port: $PORT or 8765.
Generate dashboard.md with scripts/dashboard.py.
"""
import http.server
import json
import os
import sys

PORT = int(os.environ.get("PORT", "8765"))
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DASHBOARD_PATH = os.path.join(ROOT, "dashboard.md")

HTML_PAGE = """<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>jaosua-agents dashboard</title>
  <script src="https://cdn.jsdelivr.net/npm/marked/marked.min.js"></script>
  <style>
    :root {
      --bg: #0d1117; --surface: #161b22; --border: #30363d;
      --text: #c9d1d9; --heading: #e6edf3; --accent: #58a6ff;
      --code-bg: #1c2128; --muted: #8b949e;
    }
    * { box-sizing: border-box; margin: 0; padding: 0; }
    html, body {
      background: var(--bg); color: var(--text);
      font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Helvetica, Arial, sans-serif;
      font-size: 14px; line-height: 1.6; height: 100%;
    }
    #app { max-width: 900px; margin: 0 auto; padding: 16px 20px 40px; }
    #status-bar {
      position: fixed; top: 0; left: 0; right: 0;
      background: var(--surface); border-bottom: 1px solid var(--border);
      padding: 4px 12px; font-size: 11px; color: var(--muted); z-index: 100;
      display: flex; justify-content: space-between; align-items: center;
    }
    #status-bar .dot {
      display: inline-block; width: 7px; height: 7px; border-radius: 50%;
      background: #3fb950; margin-right: 5px; vertical-align: middle;
    }
    #status-bar .dot.stale { background: #f85149; }
    #content { margin-top: 32px; }
    #content h1, #content h2, #content h3 {
      color: var(--heading); border-bottom: 1px solid var(--border);
      padding-bottom: 6px; margin: 20px 0 10px;
    }
    #content h1 { font-size: 1.5em; }
    #content h2 { font-size: 1.25em; }
    #content ul { margin: 6px 0 6px 20px; }
    #content li { margin: 2px 0; }
    #content code {
      background: var(--code-bg); padding: 1px 5px; border-radius: 4px;
      font-family: "SFMono-Regular", Consolas, Menlo, monospace; font-size: 0.9em;
    }
    #content a { color: var(--accent); text-decoration: none; }
    #content em { color: var(--muted); }
  </style>
</head>
<body>
  <div id="status-bar">
    <span><span class="dot" id="dot"></span><span id="status-text">Connecting...</span></span>
    <span id="last-updated"></span>
  </div>
  <div id="app">
    <div id="content"><em>Loading...</em></div>
  </div>
  <script>
    let lastMtime = null;
    const dot = document.getElementById('dot');
    const statusText = document.getElementById('status-text');
    const lastUpdated = document.getElementById('last-updated');
    const contentEl = document.getElementById('content');

    async function fetchMtime() {
      const res = await fetch('/api/mtime');
      const data = await res.json();
      return data.mtime;
    }
    async function render() {
      const res = await fetch('/api/dashboard');
      contentEl.innerHTML = marked.parse(await res.text());
    }
    function setStatus(ok, text) {
      dot.className = 'dot' + (ok ? '' : ' stale');
      statusText.textContent = text;
    }
    async function poll() {
      try {
        const mtime = await fetchMtime();
        if (mtime !== lastMtime) {
          lastMtime = mtime;
          await render();
          lastUpdated.textContent = 'Updated ' + new Date().toLocaleTimeString();
        }
        setStatus(true, 'Live');
      } catch (e) {
        setStatus(false, 'Connection error');
      }
    }
    poll();
    setInterval(poll, 1500);
  </script>
</body>
</html>
"""


class DashboardHandler(http.server.BaseHTTPRequestHandler):
    def log_message(self, fmt, *args):
        pass  # quiet access log

    def _send(self, body, content_type, status=200):
        if isinstance(body, str):
            body = body.encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Cache-Control", "no-cache")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path == "/":
            self._send(HTML_PAGE, "text/html; charset=utf-8")
        elif self.path == "/api/dashboard":
            try:
                text = open(DASHBOARD_PATH, "r", encoding="utf-8").read()
            except FileNotFoundError:
                self.send_error(404, "dashboard.md not found (run scripts/dashboard.py)")
                return
            self._send(text, "text/plain; charset=utf-8")
        elif self.path == "/api/mtime":
            try:
                mtime = os.stat(DASHBOARD_PATH).st_mtime
            except FileNotFoundError:
                self.send_error(404, "dashboard.md not found (run scripts/dashboard.py)")
                return
            self._send(json.dumps({"mtime": mtime}), "application/json")
        else:
            self.send_error(404)


def main():
    try:
        server = http.server.HTTPServer(("127.0.0.1", PORT), DashboardHandler)
    except OSError as e:
        # 48=macOS EADDRINUSE, 98=Linux EADDRINUSE.
        if e.errno in (48, 98):
            print("Error: port %d already in use" % PORT, file=sys.stderr)
        else:
            print("Error: %s" % e, file=sys.stderr)
        sys.exit(1)
    print("dashboard viewer at http://127.0.0.1:%d (serving %s)" % (PORT, DASHBOARD_PATH))
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\nStopped.")
        server.server_close()


if __name__ == "__main__":
    main()
