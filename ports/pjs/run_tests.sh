#!/usr/bin/env bash
# Builds pjs.dlib + pjs-run.elf + pjs-test.elf and runs all suites inside PlanetOS QEMU.
set -euo pipefail

PORT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$PORT/../.." && pwd)"

bash "$PORT/build.sh"

cd "$ROOT"
python3 - <<'PY'
import pty, os, select, time, sys

pid, fd = pty.fork()
if pid == 0:
    os.execvp("./run-qemu.sh", ["./run-qemu.sh", "--headless", "--add=pjs-run.elf", "--add=pjs-test.elf"])

buf = b""
step = 0
cmd_time = 0.0
start = time.time()

while time.time() - start < 90:
    r, _, _ = select.select([fd], [], [], 0.5)
    if fd in r:
        try:
            data = os.read(fd, 4096)
        except OSError:
            break
        if not data:
            break
        sys.stdout.buffer.write(data)
        sys.stdout.buffer.flush()
        buf += data
        if step == 0 and b"PlanetOS Shell" in buf:
            time.sleep(0.5)
            os.write(fd, b"pjs-test.elf --test\n")
            step = 1
            cmd_time = time.time()
        elif step == 1 and b"PJS Regression Suite:" in buf:
            time.sleep(0.3)
            os.write(fd, b"pjs-test.elf --test262\n")
            step = 2
            cmd_time = time.time()
        elif step == 2 and b"Test262 ES7 Conformance Suite:" in buf:
            time.sleep(0.3)
            os.write(fd, b"pjs-test.elf --node-test\n")
            step = 3
            cmd_time = time.time()
        elif step == 3 and b"PJS Node Extension Suite:" in buf:
            time.sleep(0.3)
            os.write(fd, b"pjs-run.elf -p \"require('node:path').join('/a','b')\"\n")
            step = 4
            cmd_time = time.time()
        elif step == 4 and (b"/a/b" in buf or time.time() - cmd_time > 10):
            time.sleep(0.5)
            os.write(fd, b"exit\n")
            step = 5
    elif step >= 1 and step < 5 and time.time() - cmd_time > 20:
        os.write(fd, b"exit\n")
        step = 5

os.close(fd)
_, status = os.waitpid(pid, 0)

text = buf.decode("utf-8", errors="replace")
if ("ALL TESTS PASSED" not in text
    or "ALL TEST262 PASSED" not in text
    or "ALL NODE TESTS PASSED" not in text
    or "/a/b" not in text):
    sys.stderr.write("\nERROR: PJS regression, test262, or node suite did not pass.\n")
    sys.exit(1)
PY
