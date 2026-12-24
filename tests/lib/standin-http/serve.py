"""A stand-in for magneto's install-gate stand-in (apps/<app>/image/standin/answer.sh), for the skills' tests.

Usage: python3 -I serve.py PORT_FILE MODE APP TITLE [PATH...]

MODE stopped or setup answers as the stand-in does (magneto WORDS 34): GET or HEAD of / and of each PATH get 200 and
the page, anything else 503 with Retry-After: 30 and the page's title as text, and every answer has the header
X-Clouve-Standin: APP. MODE serving answers as the app would: 200 and a page, with no such header. It listens on
127.0.0.1, on a port the system picks, writes the port to PORT_FILE and serves until it is killed.
"""
import http.server
import sys

port_file, mode, app, title = sys.argv[1:5]
paths = {"/"} | set(sys.argv[5:])
if mode == "stopped":
    head = f"{title} needs Clouve support"
    text = ("This site is stopped while Clouve support takes a look. Nothing on it has been removed. If you run this "
            "site, contact Clouve support, or ask the AI Assistant why it stopped.")
elif mode == "setup":
    head = f"{title} is being set up"
    text = f"This takes a few minutes. The page will show {title} when it's ready."
else:
    head = f"{title} sign-in"
    text = f"The {title} test app."
page = f"<!doctype html>\n<html lang=\"en\"><head><title>{head}</title></head><body><main><h1>{head}</h1><p>{text}</p></main></body></html>\n".encode()
busy = f"{head}\n".encode()


class Answer(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def answer(self, send_body):
        path = self.path.split("?", 1)[0]
        if mode == "serving" or path in paths:
            code, body, kind, more = 200, page, "text/html; charset=utf-8", {}
        else:
            code, body, kind, more = 503, busy, "text/plain; charset=utf-8", {"Retry-After": "30"}
        self.send_response(code)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("Connection", "close")
        if mode != "serving":
            self.send_header("X-Clouve-Standin", app)
        for k, v in more.items():
            self.send_header(k, v)
        self.end_headers()
        if send_body:
            self.wfile.write(body)
        self.close_connection = True

    def do_GET(self):
        self.answer(True)

    def do_HEAD(self):
        self.answer(False)

    def log_message(self, *args):
        pass


server = http.server.HTTPServer(("127.0.0.1", 0), Answer)
with open(port_file, "w") as f:
    f.write(f"{server.server_address[1]}\n")
server.serve_forever()
