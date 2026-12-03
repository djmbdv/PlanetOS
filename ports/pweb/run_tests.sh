#!/usr/bin/env bash
# Builds pweb.dlib + pweb_test.elf and runs the PWeb WebKit-engine test suite in PlanetOS QEMU.
set -euo pipefail

PORT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$PORT/../.." && pwd)"

bash "$PORT/build.sh"

cd "$ROOT"
python3 - <<'PY'
import pty, os, select, time, sys

pid, fd = pty.fork()
if pid == 0:
    os.execvp("./run-qemu.sh", ["./run-qemu.sh", "--headless", "--add=pweb_test.elf"])

buf = b""
sent = False
done = False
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
        if not sent and b"PlanetOS Shell" in buf:
            time.sleep(0.5)
            os.write(fd, b"pweb_test.elf\n")
            sent = True
        elif sent and not done and b"PWeb Test Suite:" in buf:
            time.sleep(0.5)
            os.write(fd, b"exit\n")
            done = True

os.close(fd)
os.waitpid(pid, 0)
if b"ALL PWEB TESTS PASSED" not in buf:
    sys.stderr.write("\nERROR: PWeb test suite did not pass.\n")
    sys.exit(1)
PY
