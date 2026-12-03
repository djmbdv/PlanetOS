#!/usr/bin/env bash
# Builds PJS and runs the ES7 regression test suite inside PlanetOS QEMU.
set -euo pipefail

PORT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$PORT/../.." && pwd)"

bash "$PORT/build.sh"

cd "$ROOT"
python3 - <<'PY'
import pty, os, select, time, sys

pid, fd = pty.fork()
if pid == 0:
    os.execvp("./run-qemu.sh", ["./run-qemu.sh", "--headless", "--add=pjs.elf"])

buf = b""
sent_cmd = False
sent_t262 = False
sent_exit = False
cmd_time = 0.0
start = time.time()

while time.time() - start < 60:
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
        if not sent_cmd and b"PlanetOS Shell" in buf:
            time.sleep(0.5)
            os.write(fd, b"pjs.elf --test\n")
            sent_cmd = True
            cmd_time = time.time()
        elif sent_cmd and not sent_t262 and b"PJS Regression Suite:" in buf:
            time.sleep(0.3)
            os.write(fd, b"pjs.elf --test262\n")
            sent_t262 = True
            cmd_time = time.time()
        elif sent_t262 and not sent_exit and (b"Test262 ES7 Conformance Suite:" in buf or time.time() - cmd_time > 10):
            time.sleep(0.5)
            os.write(fd, b"exit\n")
            sent_exit = True
    elif sent_cmd and not sent_exit and time.time() - cmd_time > 15:
        os.write(fd, b"exit\n")
        sent_exit = True

os.close(fd)
_, status = os.waitpid(pid, 0)

text = buf.decode("utf-8", errors="replace")
if "ALL TESTS PASSED" not in text or "ALL TEST262 PASSED" not in text:
    sys.stderr.write("\nERROR: PJS regression or test262 suite did not pass.\n")
    sys.exit(1)
PY
