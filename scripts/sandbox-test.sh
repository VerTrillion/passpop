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
# -disable-sandbox: since Swift 6.4 the compiler runs its macro plugins in a sandbox of its own, which cannot
# start inside the Claude Code sandbox; every macro (@Observable, @State, #expect) then fails to expand.
common=(-swift-version 6 -target "$(uname -m)-apple-macosx14.0" -parse-as-library -disable-sandbox)
# The Testing framework, its libraries and its macro plugin: Xcode.app's layout, else the Command Line Tools'.
if [ -d "$dev/Platforms/MacOSX.platform" ]; then
  frameworks="$dev/Platforms/MacOSX.platform/Developer/Library/Frameworks"
  libraries="$dev/Platforms/MacOSX.platform/Developer/usr/lib"
  plugins="$dev/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift/host/plugins/testing"
else
  frameworks="$dev/Library/Developer/Frameworks"
  libraries="$dev/Library/Developer/usr/lib"
  plugins="$dev/usr/lib/swift/host/plugins/testing"
fi
testing=(
  -F "$frameworks"
  -plugin-path "$plugins"
  -Xlinker -rpath -Xlinker "$frameworks"
  -Xlinker -rpath -Xlinker "$libraries"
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
