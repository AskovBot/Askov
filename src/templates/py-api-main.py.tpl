"""{{NAME}} — a small Python REST API using only the standard library.

Run:
    python3 main.py

The API listens on PORT (default 3000).
"""

import json
import os
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse, unquote

NAME = "{{NAME}}"
PORT = int(os.environ.get("PORT", "3000"))
STARTED_AT = time.time()


class Handler(BaseHTTPRequestHandler):
    def send_json(self, status, data):
        body = json.dumps(data).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):  # noqa: N802 - http.server naming
        path = urlparse(self.path).path
        if path == "/":
            self.send_json(200, {"name": NAME, "status": "ok"})
            return
        if path == "/api/health":
            self.send_json(200, {"status": "ok", "uptimeSeconds": int(time.time() - STARTED_AT)})
            return
        if path.startswith("/hello/"):
            name = unquote(path[len("/hello/"):])
            if name:
                self.send_json(200, {"message": f"Hello, {name}!"})
                return
        self.send_json(404, {"error": "Not found"})

    def log_message(self, *args):  # keep the console quiet
        pass


if __name__ == "__main__":
    server = ThreadingHTTPServer(("0.0.0.0", PORT), Handler)
    print(f"{NAME} listening on http://localhost:{PORT}/")
    server.serve_forever()
