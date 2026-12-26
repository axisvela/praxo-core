import concurrent.futures
import json
import os
from pathlib import Path
import queue
import shutil
import socket
import subprocess
import threading


def run(script=None, cwd=None, env=None):
    script = Path(script or (Path(__file__).resolve().parent / "spec04" / "spec04_coordinator.R")).resolve()
    executable = os.environ.get("RSCRIPT") or shutil.which("Rscript") or "D:/dev/R/bin/Rscript.exe"
    with socket.socket() as probe:
        probe.bind(("127.0.0.1", 0))
        port = probe.getsockname()[1]
    process = subprocess.Popen(
        [executable, "--vanilla", str(script), str(port)],
        cwd=cwd, env=env, stdin=subprocess.DEVNULL,
        stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, encoding="utf-8",
    )
    ready = queue.Queue()
    reader = threading.Thread(target=lambda: ready.put(process.stdout.readline()), daemon=True)
    reader.start()
    try:
        assert ready.get(timeout=30).strip() == "READY", "coordinator did not start"
        barrier = threading.Barrier(24)

        def submit(index):
            barrier.wait(timeout=15)
            with socket.create_connection(("127.0.0.1", port), timeout=30) as connection:
                connection.sendall(json.dumps({"id": f"child-{index}"}).encode() + b"\n")
                with connection.makefile("r", encoding="utf-8") as stream:
                    return json.loads(stream.readline())["reason"]

        with concurrent.futures.ThreadPoolExecutor(max_workers=24) as pool:
            results = list(pool.map(submit, range(24)))
        output, errors = process.communicate(timeout=60)
        assert process.returncode == 0, errors + output
        observed = json.loads(output.strip().splitlines()[-1])
        assert results.count("admitted") == observed["admitted"] == 5
        assert results.count("budget-denied") == observed["denied"] == 19
        assert observed["completed"] == observed["entries"] == observed["toolEffects"] == 5
        assert observed["modelEffects"] == 10
        assert observed["consumed"] == {"childRuns": 5, "modelCalls": 10, "toolCalls": 5}
        print("concurrent admission passed: 24 simultaneous loopback requests; " + json.dumps(observed))
    finally:
        if process.poll() is None:
            process.kill()
            process.communicate(timeout=10)


if __name__ == "__main__":
    run()
