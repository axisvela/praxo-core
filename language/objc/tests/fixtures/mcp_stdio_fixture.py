import json
import sys
import time

mode = sys.argv[1] if len(sys.argv) > 1 else "normal"

if mode == "no-read":
    time.sleep(30)
    sys.exit(0)
if mode == "exit-write":
    sys.exit(0)
if mode == "stall":
    sys.stdin.buffer.readline()
    time.sleep(30)
    sys.exit(0)
if mode == "high-log":
    sys.stderr.write("x" * (512 * 1024))
    sys.stderr.flush()


def respond(frame):
    sys.stdout.write(json.dumps(frame, separators=(",", ":")) + "\n")
    sys.stdout.flush()


for raw in sys.stdin.buffer:
    try:
        request = json.loads(raw)
    except ValueError:
        continue
    method = request.get("method", "")
    if method == "initialize":
        respond({
            "jsonrpc": "2.0",
            "id": request.get("id"),
            "result": {
                "protocolVersion": "2025-03-26",
                "serverInfo": {"name": "stdio-fixture"},
            },
        })
    elif method == "tools/list":
        respond({
            "jsonrpc": "2.0",
            "id": request.get("id"),
            "result": {"tools": [{"name": "echo", "inputSchema": {"type": "object"}}]},
        })
    elif method == "tools/call":
        respond({
            "jsonrpc": "2.0",
            "id": request.get("id"),
            "result": {"content": [{"type": "text", "text": "ok"}]},
        })
    elif method == "notifications/initialized":
        continue
    else:
        respond({"jsonrpc": "2.0", "id": request.get("id"), "result": {}})
