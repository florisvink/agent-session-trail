#!/usr/bin/env bash
# Runs the parsers headlessly against your real agent data and prints a summary.
# Usage: ./scripts/check-parsers.sh [--recent]
set -euo pipefail

cd "$(dirname "$0")/.."
OUT="$(mktemp -d)/parser-check"
trap 'rm -rf "$(dirname "$OUT")"' EXIT

swiftc -O -o "$OUT" \
  Sources/AgentTrail/Models.swift \
  Sources/AgentTrail/SessionStore.swift \
  Sources/AgentTrail/Sources/*.swift \
  scripts/parser-check/main.swift \
  -lsqlite3

"$OUT" "$@"
