"""Demó webhook-fogadó: kiírja a kapott értesítéseket (stdout). A docker-compose `demo` profilja indítja.

Használat: docker compose --profile demo up -d  és  WEBHOOK_URL=http://webhook-sink:9000/ az .env-ben.
Megtekintés: docker compose logs -f webhook-sink
"""

import json
from http.server import BaseHTTPRequestHandler, HTTPServer


class Handler(BaseHTTPRequestHandler):
    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("content-length", 0)))
        try:
            body = json.dumps(json.loads(body))
        except ValueError:
            body = body.decode(errors="replace")
        print(f"WEBHOOK {body}", flush=True)
        self.send_response(204)
        self.end_headers()

    def log_message(self, *args):  # a hozzáférési napló helyett csak a WEBHOOK sorok kellenek
        pass


if __name__ == "__main__":
    HTTPServer(("0.0.0.0", 9000), Handler).serve_forever()