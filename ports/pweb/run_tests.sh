#!/usr/bin/env bash
# Builds pweb.dlib + pweb_test.elf + pweb.elf and verifies both in PlanetOS QEMU.
set -euo pipefail

PORT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$PORT/../.." && pwd)"

bash "$PORT/build.sh"

cd "$ROOT"
python3 - <<'PY'
import pty, os, select, time, sys

pid, fd = pty.fork()
if pid == 0:
    os.execvp("./run-qemu.sh", ["./run-qemu.sh", "--headless", "--add=pweb_test.elf", "--add=pweb.elf"])

buf = b""
step = 0
start = time.time()
while time.time() - start < 75:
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
            os.write(fd, b"pweb_test.elf\n")
            step = 1
        elif step == 1 and b"PWeb Test Suite:" in buf:
            time.sleep(0.3)
            os.write(fd, b"pweb.elf --once\n")
            step = 2
        elif step == 2 and b"PlanetOS Shell" in buf.split(b"pweb.elf --once")[-1]:
            time.sleep(0.3)
            os.write(fd, b"exit\n")
            step = 3
        elif step == 2 and b": " in buf.split(b"pweb.elf --once")[-1]:
            time.sleep(0.3)
            os.write(fd, b"exit\n")
            step = 3

os.close(fd)
os.waitpid(pid, 0)
if b"ALL PWEB TESTS PASSED" not in buf:
    sys.stderr.write("\nERROR: PWeb test suite did not pass.\n")
    sys.exit(1)
PY
