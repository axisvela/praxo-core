import json
import sys
import time
from http.server import BaseHTTPRequestHandler, HTTPServer


LOG_PATH = sys.argv[1]

OPENAI_JSON = json.dumps({
    "choices": [{"message": {"content": "openai-default"}, "finish_reason": "stop"}]
}).encode("utf-8")
ANTHROPIC_JSON = json.dumps({
    "content": [{"type": "text", "text": "anthropic-default"}],
    "stop_reason": "end_turn",
}).encode("utf-8")
GEMINI_JSON = json.dumps({
    "candidates": [{
        "content": {"parts": [{"text": "gemini-default"}]},
        "finishReason": "STOP",
    }]
}).encode("utf-8")
OPENAI_SSE = (
    'data: {"choices":[{"delta":{"content":"openai-"}}]}\n\n'
    'data: {"choices":[{"delta":{"content":"stream"}}]}\n\n'
    'data: {"choices":[{"delta":{},"finish_reason":"stop"}]}\n\n'
    'data: [DONE]\n\n'
).encode("utf-8")
ANTHROPIC_SSE = (
    'data: {"type":"message_start","message":{"usage":{"input_tokens":2}}}\n\n'
    'data: {"type":"content_block_delta","index":0,'
    '"delta":{"type":"text_delta","text":"anthropic-stream"}}\n\n'
    'data: {"type":"message_delta","delta":{"stop_reason":"end_turn"},'
    '"usage":{"output_tokens":1}}\n\n'
    'data: {"type":"message_stop"}\n\n'
).encode("utf-8")
GEMINI_SSE = (
    'data: {"candidates":[{"content":{"parts":[{"text":"gemini-stream"}]},'
    '"finishReason":"STOP"}]}\n\n'
).encode("utf-8")


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.0"

    def log_message(self, format, *args):
        return

    def do_POST(self):
        length = int(self.headers.get("Content-Length", "0"))
        body = self.rfile.read(length) if length else b""
        entry = {
            "method": self.command,
            "path": self.path,
            "headers": {key.lower(): value for key, value in self.headers.items()},
            "body": body.decode("utf-8", "replace"),
        }
        with open(LOG_PATH, "a", encoding="utf-8") as log:
            log.write(json.dumps(entry) + "\n")
        path = self.path

        if path.startswith("/stall"):
            time.sleep(1.0)
            try:
                self.respond(200, "application/json", OPENAI_JSON)
            except (BrokenPipeError, ConnectionResetError):
                pass
            return
        if path.startswith("/redirect"):
            self.send_response(302)
            self.send_header("Location", "/target")
            self.send_header("Content-Length", "8")
            self.end_headers()
            self.wfile.write(b"redirect")
            return
        if path.startswith("/target"):
            self.respond(200, "application/json", b"{}")
            return
        if path.startswith("/oversize-stream"):
            self.stream(200, "text/event-stream", 64 * 1024 * 1024 + 1)
            return
        if path.startswith("/oversize-normal"):
            self.stream(200, "application/json", 16 * 1024 * 1024 + 1)
            return
        if path.startswith("/error-oversize"):
            self.stream(500, "text/plain", 1024 * 1024)
            return
        if path.endswith("/chat/completions"):
            try:
                stream = json.loads(body.decode("utf-8")).get("stream") is True
            except Exception:
                stream = False
            if stream:
                self.respond(200, "text/event-stream", OPENAI_SSE)
            else:
                self.respond(200, "application/json", OPENAI_JSON)
            return
        if "/v1/messages" in path:
            try:
                stream = json.loads(body.decode("utf-8")).get("stream") is True
            except Exception:
                stream = False
            if stream:
                self.respond(200, "text/event-stream", ANTHROPIC_SSE)
            else:
                self.respond(200, "application/json", ANTHROPIC_JSON)
            return
        if ":streamGenerateContent" in path:
            self.respond(200, "text/event-stream", GEMINI_SSE)
            return
        if ":generateContent" in path:
            self.respond(200, "application/json", GEMINI_JSON)
            return
        if path.endswith("/events"):
            self.respond(201, "application/json", b"{}")
            return
        if path.startswith("/otel"):
            self.respond(200, "application/json", b"{}")
            return
        self.respond(404, "text/plain", b"not found")

    def respond(self, status, content_type, payload):
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(payload)))
        self.end_headers()
        self.wfile.write(payload)

    def stream(self, status, content_type, total):
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(total))
        self.end_headers()
        chunk = b"x" * 65536
        remaining = total
        try:
            while remaining > 0:
                part = chunk if remaining >= len(chunk) else chunk[:remaining]
                self.wfile.write(part)
                self.wfile.flush()
                remaining -= len(part)
        except (BrokenPipeError, ConnectionResetError):
            return


def main():
    server = HTTPServer(("127.0.0.1", 0), Handler)
    print(server.server_address[1], flush=True)
    server.serve_forever()


if __name__ == "__main__":
    main()
