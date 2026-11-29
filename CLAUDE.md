# passpop

Local-only password manager for the owner's own Mac. No network, no telemetry, as little third-party code as possible: that is the point of the project.

## HANDOFF.md

`HANDOFF.md` is the project's state between sessions: what is built, what is verified, design, open decisions, roadmap, owner to-do, session log. Read it before planning or changing anything. Update it before the session ends, following the rules at its end.

## Layout

`PasspopCore` holds all vault logic. `passpop` (CLI) and `PasspopApp` (SwiftUI) are thin shells over it: put behaviour in the core and test it there. The file format is documented at the top of `Sources/PasspopCore/VaultStore.swift`; changing it needs a new `version`.

## Secrets

The real vault is `~/.passpop/`. Inspect it by presence only: existence, sizes, permissions.

Run the binaries against a throwaway directory: `PASSPOP_DIR="$TMPDIR/pp" passpop ...`. `get` without `--print` overwrites the real clipboard, so pass `--print` in checks.

## Dependencies and crypto

Each dependency is a trust decision. Use the Swift standard library and Apple's frameworks (CryptoKit, Security, LocalAuthentication, SwiftUI), and ask the owner before adding any package. For crypto, use CryptoKit primitives the way `VaultStore` already does.

## Sandbox

Inside the Claude Code sandbox:

- `swift build` and `swift test` fail. Run `./scripts/sandbox-test.sh` instead: it builds all three targets with `swiftc` and runs the tests.
- Foundation's atomic writes fail (`Data.write(options: .atomic)`, `FileManager.createFile`), and `FileManager.default.temporaryDirectory` is not writable. Write with POSIX `open` and `rename` as `VaultStore.save` does, and take temporary paths from `$TMPDIR`.
- The Secure Enclave and Touch ID are unreachable (`SecureEnclave.isAvailable` is false), and apps cannot be launched. Give the owner the command to run with `!`, and report the result as unverified until they have.
