#!/bin/bash
# Runs the tests, builds the release binary and installs it. Run it outside the Claude Code sandbox.
# Usage: scripts/install.sh [directory]    The directory defaults to ~/.local/bin and must be on PATH.
set -euo pipefail
cd "$(dirname "$0")/.."

bin="${1:-$HOME/.local/bin}"

swift test
swift build -c release --product passpop
mkdir -p "$bin"
# `install` replaces the file. A plain cp over a signed binary can get the next run killed.
install -m 755 "$(swift build -c release --show-bin-path)/passpop" "$bin/passpop"
echo "Installed passpop $("$bin/passpop" version) at $bin/passpop"
