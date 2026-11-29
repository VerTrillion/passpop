#!/bin/bash
# End-to-end check of the CLI against the real Secure Enclave, in a throwaway directory.
# It uses --no-touch-id so it runs without prompts. Run it outside the Claude Code sandbox.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build --product passpop
passpop="$(swift build --show-bin-path)/passpop"
PASSPOP_DIR="$(mktemp -d)"
export PASSPOP_DIR
trap 'rm -rf "$PASSPOP_DIR"' EXIT

expect() {
  [ "$1" = "$2" ] || { echo "FAIL: expected '$2', got '$1'"; exit 1; }
}

# Piped, `init` prints its text; the recovery key is the third line.
recovery_key="$("$passpop" init --no-touch-id </dev/null | sed -n 3p)"

echo pw1 | "$passpop" add github me@example.com
echo pw2 | "$passpop" add GitHub work@example.com
echo pw3 | "$passpop" add aws root
expect "$("$passpop" ls)" $'aws (1)\n  root\ngithub (2)\n  me@example.com\n  work@example.com'
expect "$("$passpop" get aws --print)" pw3
expect "$("$passpop" get github me@example.com --print)" pw1

echo pw4 | "$passpop" edit github me@example.com
expect "$("$passpop" get github me@example.com --print)" pw4
expect "$("$passpop" get github me@example.com --print --previous)" pw1

echo y | "$passpop" rm github work@example.com
expect "$("$passpop" get github --print)" pw4

# The recovery key makes a new device slot, as it would on a new Mac.
echo "$recovery_key" | "$passpop" recover --no-touch-id
expect "$("$passpop" get github --print)" pw4

if grep -q -e github -e pw4 "$PASSPOP_DIR/vault"; then
  echo "FAIL: the vault file shows names or passwords"
  exit 1
fi

echo "OK: end-to-end passed"
