# HANDOFF

State of the project between sessions. Read it before planning or changing anything. Update it before the session ends (rules at the bottom).

Last updated: 2026-11-29 (session 1)

## Premise

The owner does not trust third-party password managers (breach risk, data resale). Passpop keeps passwords on one Mac, with no network and as little third-party code as possible.

The owner accepts losing to an attacker who runs code on the Mac at the moment a password is used, or who holds the Mac unlocked. Everything short of that should fail.

Daily use must need no typing: `passpop get <name>` and nothing more, unless it cannot be avoided.

## Current state

All work is committed on branch `swift-rewrite`. It is not merged into `main` and not pushed.

- **One Swift package, no dependencies, three targets:**
  - `PasspopCore`: vault model, file format v2, device and recovery slots, safe writes, clipboard, password generator, CSV import and export, audit.
  - `passpop`, the CLI: `init`, `add`, `get`, `ls`, `edit`, `rm`, `touchid on|off`, `recover`, `import`, `audit`, `export`.
  - `PasspopApp`, the SwiftUI app: unlock, services with account counts, search, add, change password, delete, copy, reveal, auto-lock, and a Settings window with the Touch ID switch.
- **Verified in the sandbox:** 25 tests pass and all three targets compile without warnings (`scripts/sandbox-test.sh`). The CLI's error paths behave.
- **Verified by the owner on this Mac, 2026-11-29:** the M0 spike in both modes; `swift build` in debug and release; `scripts/e2e.sh`, including `import`, `audit` and `export` (`OK: end-to-end passed`); `init`, `add`, `get` and `rm` on the real vault; `scripts/make-app.sh`. The owner reported that the Touch ID prompt, the 30-second clipboard clear, the app, and the Touch ID switch in Settings (off and on) work as they should. The real vault was made by the debug binary and now opens from the installed release binary, so the device slot does not depend on the binary.
- **Not verified:** `swift test` under SwiftPM (the tests have only run through `scripts/sandbox-test.sh`), and `import` with a real export file (the tests and `e2e.sh` use hand-written ones).
- This Mac holds a real vault in `~/.passpop/`, empty since the owner deleted the trial entry. The owner switched Touch ID off and on while testing; the assistant does not know which mode it was left in. FileVault is on. The CLI is installed at `~/.local/bin/passpop`.
- Go v1 and the release pipeline are deleted. The last Go commit is `78a40c0`.
- Toolchains on this Mac: Swift 6.3.2, Xcode.app, macOS 26.6, Apple Silicon.

## Design

The owner approved the direction on 2026-11-29: Swift, a Secure Enclave device slot, a recovery key.

### How the vault works

- **Vault file**, `~/.passpop/vault`. Every entry lives in one JSON document, encrypted whole with the **vault key** (256 random bits). Without that key the file shows nothing, not even names.
- **Slots.** The vault key is never stored in the clear. The file holds two copies of it, each encrypted for one way of unlocking.
  - **Device slot:** encrypted to a P-256 key that lives in this Mac's Secure Enclave. The chip unwraps and never releases its key. The disk holds only a key blob that no other Mac's chip can use.
  - **Recovery slot:** encrypted with the **recovery key**, 256 random bits shown once at `init`. The owner keeps it offline. It is never written to the Mac.
- **`passpop get gmail`:** read the file, ask the Secure Enclave to unwrap the vault key, decrypt in memory, copy the password, exit.
- **Touch ID or silent** is a property of the device slot's key. Switching makes a new device key and a new slot; the vault key, the passwords and the recovery key stay the same. So the mode can change at any time, in both directions.
- **Restore** on a new or wiped Mac needs both a copy of the vault file (any backup) and the recovery key; `passpop recover` then makes a new device slot. A dead Mac plus a lost recovery key loses everything.

The exact format is documented at the top of `Sources/PasspopCore/VaultStore.swift`.

### What the owner types

- Daily: nothing. One touch per CLI command, or one per app session, while Touch ID is on.
- Touch ID unavailable (lid closed, sensor fault): the Mac login password, in a system dialog.
- New or wiped Mac: the recovery key, once.

### Choices made while building

The assistant's; the owner can overrule any of them.

- An entry is `service`, `account`, `password`, two timestamps and the last five previous passwords. No `url`, `notes` or `tags` yet; optional fields can be added later without a format change.
- Lookup ignores case. The account can be left out when a service has one.
- `init` refuses to overwrite a vault. There is no re-init; the owner moves the directory away by hand.
- `add` refuses a duplicate; `edit` changes a password and `get --previous` returns the old one.
- Passwords come from a hidden prompt, from stdin when piped, or from `--generate[=N]`. Never from arguments.
- The recovery key is 64 hex characters in 16 groups. `init` shows it on the terminal's alternate screen, so it stays out of the scrollback.
- One previous version of the vault is kept as `vault.bak`.
- The clipboard copy is concealed, stays on this Mac, and is cleared after 30 seconds if unchanged. The CLI leaves a helper process behind to do the clearing.
- The app unlocks once per session and locks on sleep, screen lock, user switch, quit, or 120 seconds in the background. It does not create vaults; it tells the user to run `passpop init`.
- Changing the Touch ID mode unlocks first, in the CLI and in the app. Turning Touch ID off therefore takes one last touch; nobody at an unlocked app can downgrade it silently.
- `import` reads a CSV by its header names (Chrome, Safari, Firefox, Bitwarden, 1Password). The service is the site's host, so all accounts of one site form one group; the name column is the fallback. A login without a user name gets the account `no-username`. It never changes an existing account and lists the ones it skipped.
- `audit` names accounts that share a password or have one shorter than 12 characters. It prints no password.
- `export` writes plain CSV and refuses to print to a terminal. There is no separate encrypted export: the vault file is the encrypted backup, and it opens with the recovery key.
- `PASSPOP_DIR` overrides the data directory, for tests and trials.
- CLI arguments are parsed by hand, so the package has no dependencies.

Out of scope by design: sync, cloud, sharing, browser autofill, online breach checks.

## Open v1 findings

IDs are stable; the fixed ones are named in the session log. Two remain.

- **S7** secrets are held as strings that cannot be zeroed. Still true in Swift. Accepted under the premise.
- **B4** the version is hard-coded, in `Sources/passpop/CLI.swift` and `scripts/make-app.sh`. Settle it with the release decision.

## Open decisions

- **How to release** (follows D5). Today the owner builds from source and installs with `install`. The assistant recommends keeping that and publishing no binary: a downloaded binary would need a paid Developer ID and notarization to pass Gatekeeper, and building from source fits the premise. Mark the state with a `v2.0.0` tag and set the version string (B4). The owner has not answered.
- **The v1.0.0 release on GitHub** still offers the Go binaries, with the plaintext key in `~/.zshrc`. The assistant recommends deleting it or marking it as superseded. The owner has not answered.
- **Merge and push.** `swift-rewrite` waits for the owner to merge it into `main` and to push.

## Roadmap

- **M0. Spike.** Done.
- **M1. Vault core with tests.** Done.
- **M2. CLI.** Done. The owner's on-device check passed and the Go code is deleted.
- **M3. Entry model.** Service and account grouping, search (app) and password history are in. Add `url` or `notes` only if the owner asks.
- **M4. GUI.** Done. The owner used the app and its Settings window and reported both work.
- **M5. Keeping data safe.** Done in the CLI: `import`, `audit`, `export`, checked on the device by `scripts/e2e.sh`. Left: the release decision.
- **Later, owner's call.** Import and audit in the app, TOTP codes (puts the second factor beside the password), menu bar quick access.

## In progress

Nothing. The next steps are the owner's.

## Owner to-do

Outside the Claude Code sandbox.

1. `swift test`. Expect 25 passing tests.
2. Merge when satisfied: `git checkout main`, then `git merge --ff-only swift-rewrite`. Push when wanted.
3. Decide how to release (see "Open decisions").
4. After any rebuild, reinstall: `swift build -c release`, then `install -m 755 .build/release/passpop ~/.local/bin/passpop`.

## Known limits

- The CLI's clipboard helper dies with its terminal window; closing the window within 30 seconds skips the clear.
- The message after a cancelled Touch ID prompt suggests `passpop recover`. Its wording has not been seen on a real prompt. The app's Settings window shows the same message when the owner cancels the prompt there.
- Reinstall with `install`, as above. A plain `cp` over the installed binary can leave macOS with a stale code signature for that file, and the next run is killed.
- `import` drops notes, URLs and one-time-code secrets, and keeps subdomains apart (`accounts.example.com` and `mail.example.com` are two services).
- `audit` treats "weak" as "short". It has no list of common passwords.
- The app has no import, audit or export.

## Decisions made

- 2026-11-29: D1, all Swift (core library, CLI, SwiftUI app). Reason: Touch ID, Secure Enclave, clipboard flags and auto-lock are first-party APIs, so third-party code stays near zero.
- 2026-11-29: D2, recovery by a random recovery key kept offline. No master passphrase.
- 2026-11-29: D3, macOS only for now; follows from Swift.
- 2026-11-29: D4, no v1 migration. No v1 data exists on any machine.
- 2026-11-29: D5, release pipeline deleted now. How to release is decided after everything else is done.
- 2026-11-29: D6, Touch ID stays on for now. The owner wants to be able to change it later, from the app too; `passpop touchid on|off` and the app's Settings do that.
- 2026-11-29: The owner asked the assistant to build whatever needs no owner input while away. M1, M2 and M4 were built on that instruction.
- 2026-11-29: Go v1 deleted after `scripts/e2e.sh` passed on the owner's Mac, as M2 planned.
- 2026-11-29: The owner left the order of M5 to the assistant. Order taken: import (an empty vault is of no use), audit (needs data), export.
- 2026-11-29: The owner will not import or export real data for now. The commands stay; nothing more is built on them until the owner asks.
- 2026-11-29: The owner said to commit everything. The assistant committed on a new branch, `swift-rewrite`, not on `main`; that choice is the assistant's.
- 2026-11-29: These notes are in English to match the README. Assistant's choice; switch if the owner prefers Thai.

## Session log

- 2026-11-29, session 1: Reviewed the Go v1 code and reproduced its main flaws. Owner answered D1 to D6 and ran the on-device checks. Built the Swift package (`5448fcc`), which fixes v1 findings S1 to S6, R1 to R7, B5 and B6; the same commit fixes a `.gitignore` line that hid `Sources/passpop/`. Deleted the release pipeline (`19fe2cd`) and Go v1 (`bdec0cd`). Added the Touch ID switch in the app's Settings (`5f5d3bf`) and `import`, `audit`, `export` (`614c1dc`). The owner then checked both on the device; all passed.

## Updating this file

- Update it before ending a session and whenever the owner decides something.
- Keep "Current state" true to the code and "In progress" true to the working tree.
- When a finding is fixed, delete it and name its ID and commit in the session log. Never renumber IDs.
- When a decision is answered, move it to "Decisions made" with the date and the reason.
- Write absolute dates. One line per session in the log.
- Keep the file under about 200 lines; cut what git history already records.
