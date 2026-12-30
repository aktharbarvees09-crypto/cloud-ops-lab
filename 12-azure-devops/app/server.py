"""Small web app that the pipeline deploys.

APP_VERSION and APP_COLOUR come from the environment. APP_BROKEN=1 makes /health fail,
so the blue-green test can show that a bad release never goes live.
"""

import json
import os
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

VERSION = os.environ.get("APP_VERSION", "dev")
COLOUR = os.environ.get("APP_COLOUR", "blue")
BROKEN = os.environ.get("APP_BROKEN") == "1"


class Handler(BaseHTTPRequestHandler):
    def _send(self, status: int, body: dict) -> None:
        data = json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self) -> None:
        if self.path == "/health":
            if BROKEN:
                self._send(500, {"status": "broken", "version": VERSION})
            else:
                self._send(200, {"status": "ok", "version": VERSION})
        elif self.path == "/":
            self._send(200, {"app": "lab12", "version": VERSION, "colour": COLOUR})
        else:
            self._send(404, {"error": "not found"})

    def log_message(self, format, *args) -> None:  # keep test output readable
        pass


if __name__ == "__main__":
    ThreadingHTTPServer(("0.0.0.0", 8080), Handler).serve_forever()
