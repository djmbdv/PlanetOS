#!/usr/bin/env bash
# Automated smoke test for the Linux x86-64 (64-bit) Plan target and stdlib/linux_sys.plan.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PLANC="${PLANC:-$ROOT/planc/build/planc}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

echo "[1/3] Compiling linux_demo without --glib..."
"$ROOT/tools/build_linux_app.sh" -o "$TMP/linux_demo_bare" "$ROOT/user/linux_demo.plan"

echo "[2/3] Verifying ELF64 x86-64 binary and running bare demo..."
file "$TMP/linux_demo_bare" | grep -q "ELF 64-bit"
file "$TMP/linux_demo_bare" | grep -q "x86-64"
"$TMP/linux_demo_bare" alpha beta

echo "[3/3] Compiling and running linux_demo with --glib..."
"$ROOT/tools/build_linux_app.sh" --glib -o "$TMP/linux_demo_glib" "$ROOT/user/linux_demo.plan"
"$TMP/linux_demo_glib" --from-glib

echo "PASS: Linux x86-64 target tests succeeded."
