#!/usr/bin/env bash
# Runs real tests from a tc39/test262 checkout inside PlanetOS QEMU.
# Usage: bash ports/pjs/run_test262_external.sh [subpath ...]
set -euo pipefail

PORT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$PORT/../.." && pwd)"
OUT="${PLANETOS_OUT:-/tmp/planetos-qemu}"
TEST262_DIR="${TEST262_DIR:-/tmp/test262}"
MAX_TESTS="${MAX_TESTS:-40}"

if [ ! -d "$TEST262_DIR/.git" ] && [ ! -d "$TEST262_DIR/test" ]; then
    echo "Cloning tc39/test262 (shallow) into $TEST262_DIR..."
    git clone --depth 1 https://github.com/tc39/test262.git "$TEST262_DIR"
fi

if [ "$#" -eq 0 ]; then
    SUBPATHS=("test/language/expressions/exponentiation" "test/built-ins/Object/is" "test/built-ins/Array/prototype/includes")
else
    SUBPATHS=("$@")
fi

mkdir -p "$OUT"
BUNDLE="$OUT/t262_bundle.txt"

python3 - "$TEST262_DIR" "$BUNDLE" "$MAX_TESTS" "${SUBPATHS[@]}" <<'PY'
import os, re, sys

t262_dir = sys.argv[1]
bundle_path = sys.argv[2]
max_tests = int(sys.argv[3])
subpaths = sys.argv[4:]

harness_dir = os.path.join(t262_dir, "harness")
harness_cache = {}
def load_harness(name):
    if name not in harness_cache:
        p = os.path.join(harness_dir, name)
        harness_cache[name] = open(p, "r", encoding="utf-8", errors="replace").read() if os.path.exists(p) else ""
    return harness_cache[name]

def parse_frontmatter(src):
    m = re.search(r"/\*---(.*?)---\*/", src, re.S)
    if not m:
        return {}, src
    yaml = m.group(1)
    flags = []
    includes = []
    neg_type = ""
    fm = re.search(r"^flags:\s*\[([^\]]*)\]", yaml, re.M)
    if fm:
        flags = [x.strip() for x in fm.group(1).split(",") if x.strip()]
    im = re.search(r"^includes:\s*\[([^\]]*)\]", yaml, re.M)
    if im:
        includes = [x.strip() for x in im.group(1).split(",") if x.strip()]
    nm = re.search(r"^negative:\s*\n(?:\s+\w+:.*\n)*?\s+type:\s*(\S+)", yaml, re.M)
    if nm:
        neg_type = nm.group(1).strip()
    return {"flags": flags, "includes": includes, "neg": neg_type}, src

files = []
for sp in subpaths:
    full = os.path.join(t262_dir, sp)
    if os.path.isfile(full):
        files.append(full)
    elif os.path.isdir(full):
        for r, _, fns in os.walk(full):
            for fn in sorted(fns):
                if fn.endswith(".js") and "_FIXTURE" not in fn:
                    files.append(os.path.join(r, fn))

files = sorted(files)
selected = []
for f in files:
    if len(selected) >= max_tests:
        break
    src = open(f, "r", encoding="utf-8", errors="replace").read()
    meta, body = parse_frontmatter(src)
    flags = meta.get("flags", [])
    if "module" in flags or "raw" in flags:
        continue
    rel = os.path.relpath(f, t262_dir)
    inc_code = ""
    for inc in meta.get("includes", []):
        inc_code += load_harness(inc) + "\n"
    full_code = inc_code + body
    is_async = "1" if "async" in flags else "0"
    neg = meta.get("neg", "")
    selected.append((rel, neg, is_async, full_code))

with open(bundle_path, "wb") as out:
    for rel, neg, is_async, code in selected:
        code_bytes = code.encode("utf-8")
        hdr = f"===TEST262===\n{rel}\n{neg}\n{is_async}\n{len(code_bytes)}\n".encode("utf-8")
        out.write(hdr)
        out.write(code_bytes)

print(f"Packed {len(selected)} test262 cases into {bundle_path}")
PY

bash "$PORT/build.sh"

cd "$ROOT"
python3 - <<'PY'
import pty, os, select, time, sys

pid, fd = pty.fork()
if pid == 0:
    os.execvp("./run-qemu.sh", ["./run-qemu.sh", "--headless", "--add=pjs.elf", "--add=t262_bundle.txt"])

buf = b""
sent_cmd = False
sent_exit = False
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
        if not sent_cmd and b"PlanetOS Shell" in buf:
            time.sleep(0.5)
            os.write(fd, b"pjs.elf --test262-batch /t262_bundle.txt\n")
            sent_cmd = True
            cmd_time = time.time()
        elif sent_cmd and not sent_exit and (b"Test262 External Batch:" in buf or time.time() - cmd_time > 25):
            time.sleep(0.5)
            os.write(fd, b"exit\n")
            sent_exit = True
    elif sent_cmd and not sent_exit and time.time() - cmd_time > 25:
        os.write(fd, b"exit\n")
        sent_exit = True

os.close(fd)
os.waitpid(pid, 0)
PY
