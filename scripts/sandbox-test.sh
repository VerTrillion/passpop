#!/bin/bash
# Builds the CLI and the app and runs the tests, with swiftc alone.
# Why: `swift build` and `swift test` fail inside the Claude Code sandbox, because SwiftPM writes
# files atomically and the sandbox blocks the temporary directory Foundation uses for that.
# Outside the sandbox use `swift build` and `swift test`.
set -euo pipefail
cd "$(dirname "$0")/.."

out="${TMPDIR:-/tmp}/passpop-sandbox-build"
mkdir -p "$out"
export CLANG_MODULE_CACHE_PATH="$out/module-cache"

dev="$(xcode-select -p)"
common=(-swift-version 6 -target "$(uname -m)-apple-macosx14.0" -parse-as-library)
testing=(
  -F "$dev/Library/Developer/Frameworks"
  -plugin-path "$dev/usr/lib/swift/host/plugins/testing"
  -Xlinker -rpath -Xlinker "$dev/Library/Developer/Frameworks"
  -Xlinker -rpath -Xlinker "$dev/Library/Developer/usr/lib"
)

swiftc "${common[@]}" -wmo -enable-testing -module-name PasspopCore \
  -emit-module -emit-module-path "$out/PasspopCore.swiftmodule" \
  -c Sources/PasspopCore/*.swift -o "$out/PasspopCore.o"

swiftc "${common[@]}" -module-name passpop -I "$out" \
  Sources/passpop/*.swift "$out/PasspopCore.o" -o "$out/passpop"

swiftc "${common[@]}" -module-name PasspopApp -I "$out" \
  Sources/PasspopApp/*.swift "$out/PasspopCore.o" -o "$out/PasspopApp"

cat > "$out/Runner.swift" <<'EOF'
import Testing
@main struct Runner { static func main() async { await Testing.__swiftPMEntryPoint() as Never } }
EOF
swiftc "${common[@]}" -module-name PasspopCoreTests -I "$out" "${testing[@]}" \
  Tests/PasspopCoreTests/*.swift "$out/Runner.swift" "$out/PasspopCore.o" -o "$out/tests"

"$out/tests"
echo "Built $out/passpop and $out/PasspopApp"
