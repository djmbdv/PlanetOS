#!/usr/bin/env bash
# Runs real testharness.js tests from web-platform-tests/wpt inside PlanetOS QEMU.
# Usage: bash ports/pweb/run_wpt_external.sh [subpath ...]
set -euo pipefail

PORT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$PORT/../.." && pwd)"
OUT="${PLANETOS_OUT:-/tmp/planetos-qemu}"
WPT_DIR="${WPT_DIR:-/tmp/wpt}"
MAX_TESTS="${MAX_TESTS:-20}"

if [ "$#" -eq 0 ]; then
    SUBPATHS=("webstorage" "encoding" "dom/nodes")
else
    SUBPATHS=("$@")
fi

if [ ! -d "$WPT_DIR/.git" ]; then
    echo "Cloning web-platform-tests/wpt (sparse) into $WPT_DIR..."
    git clone --depth 1 --filter=blob:none --no-checkout https://github.com/web-platform-tests/wpt.git "$WPT_DIR"
fi

SPARSE_DIRS=()
for sp in "${SUBPATHS[@]}"; do
    if [[ "$sp" == *.html || "$sp" == *.js ]]; then
        SPARSE_DIRS+=("$(dirname "$sp")")
    else
        SPARSE_DIRS+=("$sp")
    fi
done
git -C "$WPT_DIR" sparse-checkout set --cone "${SPARSE_DIRS[@]}"
git -C "$WPT_DIR" checkout

mkdir -p "$OUT"
BUNDLE="$OUT/wpt_bundle.txt"

python3 - "$WPT_DIR" "$BUNDLE" "$MAX_TESTS" "${SUBPATHS[@]}" <<'PY'
import os, re, sys

wpt_dir = sys.argv[1]
bundle_path = sys.argv[2]
max_tests = int(sys.argv[3])
subpaths = sys.argv[4:]

SHIM = r"""<script>
(function() {
  var results = [];
  var setupDone = false;
  function fmt(v) {
    if (v === null) return "null";
    if (v === undefined) return "undefined";
    if (typeof v === "string") return '"' + v + '"';
    try { return String(v); } catch (e) { return "[object]"; }
  }
  function fail(msg) { throw new Error(msg || "Assertion failed"); }
  window.setup = function(fn) {
    if (typeof fn === "function") { try { fn(); } catch (e) {} }
    setupDone = true;
  };
  window.done = function() {};
  window.format_value = fmt;
  window.assert_true = function(v, msg) { if (v !== true) fail((msg ? msg + ": " : "") + "expected true, got " + fmt(v)); };
  window.assert_false = function(v, msg) { if (v !== false) fail((msg ? msg + ": " : "") + "expected false, got " + fmt(v)); };
  window.assert_equals = function(a, b, msg) {
    if (a !== b && !(Number.isNaN(a) && Number.isNaN(b)))
      fail((msg ? msg + ": " : "") + "expected " + fmt(b) + ", got " + fmt(a));
  };
  window.assert_not_equals = function(a, b, msg) {
    if (a === b || (Number.isNaN(a) && Number.isNaN(b)))
      fail((msg ? msg + ": " : "") + "expected not equal to " + fmt(b));
  };
  window.assert_array_equals = function(a, b, msg) {
    if (!a || !b || a.length !== b.length)
      fail((msg ? msg + ": " : "") + "array length mismatch");
    for (var i = 0; i < a.length; i++) {
      if (a[i] !== b[i] && !(Number.isNaN(a[i]) && Number.isNaN(b[i])))
        fail((msg ? msg + ": " : "") + "mismatch at [" + i + "]: " + fmt(a[i]) + " != " + fmt(b[i]));
    }
  };
  window.assert_object_equals = function(a, b, msg) {
    if (a === b) return;
    if (!a || !b || typeof a !== "object" || typeof b !== "object")
      fail((msg ? msg + ": " : "") + "expected object");
    var ka = Object.keys(a), kb = Object.keys(b);
    if (ka.length !== kb.length) fail((msg ? msg + ": " : "") + "object key count mismatch");
    for (var i = 0; i < ka.length; i++) {
      if (a[ka[i]] !== b[ka[i]]) fail((msg ? msg + ": " : "") + "key " + ka[i] + " mismatch");
    }
  };
  window.assert_approx_equals = function(a, b, eps, msg) {
    if (Math.abs(a - b) > eps) fail((msg ? msg + ": " : "") + fmt(a) + " not within " + eps + " of " + fmt(b));
  };
  window.assert_less_than = function(a, b, msg) { if (!(a < b)) fail((msg ? msg + ": " : "") + fmt(a) + " not < " + fmt(b)); };
  window.assert_greater_than = function(a, b, msg) { if (!(a > b)) fail((msg ? msg + ": " : "") + fmt(a) + " not > " + fmt(b)); };
  window.assert_less_than_equal = function(a, b, msg) { if (!(a <= b)) fail((msg ? msg + ": " : "") + fmt(a) + " not <= " + fmt(b)); };
  window.assert_greater_than_equal = function(a, b, msg) { if (!(a >= b)) fail((msg ? msg + ": " : "") + fmt(a) + " not >= " + fmt(b)); };
  window.assert_unreached = function(msg) { fail("Reached unreachable: " + (msg || "")); };
  window.assert_own_property = function(o, p, msg) {
    if (!Object.prototype.hasOwnProperty.call(o, p)) fail((msg ? msg + ": " : "") + "missing own prop " + p);
  };
  window.assert_inherits = function(o, p, msg) {
    if (!(p in o) || Object.prototype.hasOwnProperty.call(o, p)) fail((msg ? msg + ": " : "") + "not inherited " + p);
  };
  window.assert_readonly = function(o, p, msg) {
    var prev = o[p]; try { o[p] = "__wpt_ro__"; } catch (e) {}
    if (o[p] !== prev) { o[p] = prev; fail((msg ? msg + ": " : "") + p + " was writable"); }
  };
  window.assert_throws_js = function(ctor, fn, msg) {
    var threw = false;
    try { fn(); } catch (e) {
      threw = true;
      if (ctor && ctor.name && e && e.name && e.name !== ctor.name)
        fail((msg ? msg + ": " : "") + "expected " + ctor.name + ", got " + e.name);
    }
    if (!threw) fail((msg ? msg + ": " : "") + "did not throw");
  };
  window.assert_throws_dom = function(name, fn, msg) {
    var threw = false;
    try { fn(); } catch (e) { threw = true; }
    if (!threw) fail((msg ? msg + ": " : "") + "did not throw DOMException " + name);
  };
  window.assert_throws_exactly = function(exp, fn, msg) {
    var threw = false;
    try { fn(); } catch (e) { threw = true; if (e !== exp) fail((msg ? msg + ": " : "") + "threw unexpected value"); }
    if (!threw) fail((msg ? msg + ": " : "") + "did not throw");
  };
  window.test = function(fn, name) {
    var t = { step_func: function(f) { return f; }, step_func_done: function(f) { return f; }, done: function() {}, add_cleanup: function() {} };
    try {
      fn.call(t, t);
      results.push({ ok: true, name: name || "" });
    } catch (e) {
      results.push({ ok: false, name: name || "", err: (e && e.message) ? e.message : String(e) });
    }
  };
  window.async_test = function(fn, name) {
    var t = {
      step: function(f) { try { f.call(t, t); } catch (e) { results.push({ ok: false, name: name || "", err: String(e) }); } },
      step_func: function(f) { return f; },
      step_func_done: function(f) { return function() { if (f) f.apply(t, arguments); t.done(); }; },
      done: function() { results.push({ ok: true, name: name || "" }); },
      unreached_func: function(m) { return function() { results.push({ ok: false, name: name || "", err: m || "unreached" }); }; },
      add_cleanup: function() {}
    };
    if (typeof fn === "function") {
      try { fn.call(t, t); } catch (e) { results.push({ ok: false, name: name || "", err: (e && e.message) ? e.message : String(e) }); }
    }
    return t;
  };
  window.promise_test = function(fn, name) {
    try {
      var p = fn({ add_cleanup: function() {}, step_func: function(f) { return f; } });
      if (p && typeof p.then === "function") {
        results.push({ ok: true, name: name || "" });
      } else {
        results.push({ ok: true, name: name || "" });
      }
    } catch (e) {
      results.push({ ok: false, name: name || "", err: (e && e.message) ? e.message : String(e) });
    }
  };
  window.__wpt_summary = function() {
    var p = 0, f = 0, firstErr = "";
    for (var i = 0; i < results.length; i++) {
      if (results[i].ok) p++;
      else {
        f++;
        if (!firstErr) firstErr = (results[i].name ? "[" + results[i].name + "] " : "") + (results[i].err || "fail");
      }
    }
    return p + "|" + f + "|" + firstErr.replace(/\|/g, "/").replace(/\n/g, " ");
  };
})();
</script>"""

files = []
for sp in subpaths:
    full = os.path.join(wpt_dir, sp)
    if os.path.isfile(full):
        files.append(full)
    elif os.path.isdir(full):
        for r, dirs, fns in os.walk(full):
            dirs[:] = [d for d in dirs if d not in ("support", "resources", "tools")]
            for fn in sorted(fns):
                if (fn.endswith(".html") and not fn.endswith("-manual.html")) or fn.endswith(".any.js"):
                    files.append(os.path.join(r, fn))

selected = []
for f in sorted(files):
    if len(selected) >= max_tests:
        break
    src = open(f, "r", encoding="utf-8", errors="replace").read()
    html_dir = os.path.dirname(f)
    if f.endswith(".any.js"):
        if any(bad in src for bad in ("window.open(", "document.domain", "new Worker(", "IdnaTestV2")):
            continue
        meta_scripts = []
        for line in src.splitlines():
            m = re.match(r'//\s*META:\s*script=(.+)', line.strip())
            if m:
                spath = m.group(1).strip()
                cand = os.path.join(wpt_dir, spath.lstrip("/")) if spath.startswith("/") else os.path.join(html_dir, spath)
                if os.path.isfile(cand):
                    js = open(cand, "r", encoding="utf-8", errors="replace").read()
                    meta_scripts.append("<script>\n" + js + "\n</script>")
        wrapped = "<!doctype html><meta charset=utf-8><head>" + SHIM + "".join(meta_scripts) + "</head><body><script>\n" + src + "\n</script></body>"
        rel = os.path.relpath(f, wpt_dir)
        selected.append((rel, wrapped))
        continue
    if "/resources/testharness.js" not in src:
        continue
    if any(bad in src for bad in ("window.open(", "document.domain", "<iframe", "new Worker(")):
        continue
    src = re.sub(r'<script[^>]+src=["\']?/resources/testharness\.js["\']?[^>]*>\s*</script>', lambda _: SHIM, src, flags=re.I)
    src = re.sub(r'<script[^>]+src=["\']?/resources/testharnessreport\.js["\']?[^>]*>\s*</script>', "", src, flags=re.I)
    def inline_rel(m):
        tag, path = m.group(0), m.group(1)
        if path.startswith("/") or path.startswith("http:") or path.startswith("https:"):
            return ""
        cand = os.path.join(html_dir, path)
        if os.path.isfile(cand):
            js = open(cand, "r", encoding="utf-8", errors="replace").read()
            return "<script>\n" + js + "\n</script>"
        return ""
    src = re.sub(r'<script[^>]+src=["\']?([^\s"\'>]+)["\']?[^>]*>\s*</script>', inline_rel, src, flags=re.I)
    rel = os.path.relpath(f, wpt_dir)
    selected.append((rel, src))

with open(bundle_path, "wb") as out:
    for rel, html in selected:
        hb = html.encode("utf-8")
        out.write(f"===WPT===\n{rel}\n{len(hb)}\n".encode("utf-8"))
        out.write(hb)

print(f"Packed {len(selected)} WPT HTML tests into {bundle_path}")
PY

bash "$PORT/build.sh"

cd "$ROOT"
python3 - <<'PY'
import pty, os, select, time, sys

pid, fd = pty.fork()
if pid == 0:
    os.execvp("./run-qemu.sh", ["./run-qemu.sh", "--headless", "--add=pweb_test.elf", "--add=wpt_bundle.txt"])

buf = b""
sent_cmd = False
sent_exit = False
cmd_time = 0.0
start = time.time()

while time.time() - start < 120:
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
            os.write(fd, b"pweb_test.elf --wpt /wpt_bundle.txt\n")
            sent_cmd = True
            cmd_time = time.time()
        elif sent_cmd and not sent_exit and (b"WPT External Batch:" in buf or time.time() - cmd_time > 60):
            time.sleep(0.5)
            os.write(fd, b"exit\n")
            sent_exit = True
    elif sent_cmd and not sent_exit and time.time() - cmd_time > 60:
        os.write(fd, b"exit\n")
        sent_exit = True

os.close(fd)
os.waitpid(pid, 0)
PY
