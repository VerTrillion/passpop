# HANDOFF

State of the project between sessions. Read it before planning or changing anything. Update it before the session ends (rules at the bottom).

Last updated: 2026-12-18 (session 5)

## Premise

The owner does not trust third-party password managers (breach risk, data resale). Passpop keeps passwords on one Mac, with no network and as little third-party code as possible.

The owner accepts losing to an attacker who runs code on the Mac at the moment a password is used, or who holds the Mac unlocked. Everything short of that should fail.

Daily use must need no typing: `passpop get <name>` and nothing more, unless it cannot be avoided.

## Current state

`main` is tagged `v2.2.0` and pushed. Changes reach `main` by pull request: the assistant pushes a branch, opens the PR and merges it with `gh pr merge`. A rule on this Mac blocks the assistant from pushing `main` itself.

- **One Swift package, no dependencies, three targets:**
  - `PasspopCore`: vault model, file format v2, device and recovery slots, safe writes, clipboard, password generator, CSV import and export, audit.
  - `passpop`, the CLI: `init`, `add`, `get`, `ls`, `edit`, `rm`, `group`, `ungroup`, `touchid on|off`, `recover`, `import`, `audit`, `export`.
  - `PasspopApp`, the SwiftUI app: unlock, services with account counts under their groups, search, add, rename, change password or group (the Service and Group fields have a menu of the names in use), delete, copy of the account or the password, reveal, auto-lock, and a Settings window with the Touch ID switch.
- **Verified in the sandbox:** 28 tests pass and all three targets compile without warnings (`scripts/sandbox-test.sh`). The CLI's error paths behave, those of `group`, `ungroup` and `add --group` included.
- **Verified by the owner on this Mac, 2026-11-29:** the M0 spike in both modes; `swift build` in debug and release; `scripts/e2e.sh`, including `import`, `audit` and `export` (`OK: end-to-end passed`); `init`, `add`, `get` and `rm` on the real vault; `scripts/make-app.sh`. On 2026-12-01: `scripts/install.sh`, so `swift test` under SwiftPM (25 tests pass) and the release install. The owner reported that the Touch ID prompt, the 30-second clipboard clear, the app, and the Touch ID switch in Settings (off and on) work as they should. The real vault was made by the debug binary and now opens from the installed release binary, so the device slot does not depend on the binary.
- **Seen in the owner's screenshot of the app, 2026-12-14:** a group as a sidebar section with its service under it, and the Group field in the edit sheet. After renaming and the name menus were added, the owner said the app is fine as it is; which of the items below were tried was not said.
- **Verified by the owner on this Mac, 2026-12-14:** `scripts/e2e.sh` with its `group` lines and `scripts/install.sh` (so `swift test` under SwiftPM with Swift 6.4.2) both passed. After the release the owner rebuilt the CLI and the app as `2.1.0`, and reported that sidebar sections collapse and the app icon shows in the Dock.
- **Not verified:** the account row of 2.2.0 (copy buttons beside each field; the notice names the field copied). Built in the sandbox only. Also the Group field in the add sheet; renaming in the edit sheet (the Service and Account fields, the refusal of a taken name, the sidebar following the account); the menu beside the Service and Group fields (that it lists the names, that "New …" empties and focuses the field, and that the rows line up with the others). The owner said the app is fine and will report problems. Also the version line that `scripts/make-app.sh` now reads from the CLI source; and `import` with a real export file (the tests and `e2e.sh` use hand-written ones).
- This Mac holds a real vault in `~/.passpop/`, with Touch ID on. The owner keeps real accounts in it (seen in the owner's screenshot of the app, 2026-12-14). FileVault is on. The app and the CLI at `~/.local/bin/passpop` were rebuilt with groups on 2026-12-14.
- Go v1 and the release pipeline are deleted. The last Go commit is `78a40c0`.
- Toolchains on this Mac: Swift 6.4.2, Xcode.app, macOS 26.6, Apple Silicon. `xcode-select` points to Xcode.app; under the Command Line Tools `swift test` fails with `no such module 'Testing'`.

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

- An entry is `service`, `account`, `password`, two timestamps, the last five previous passwords and an optional `group`. No `url`, `notes` or `tags` yet; optional fields can be added later without a format change.
- A group is one level deep and belongs to the account, not to the service: one service can have a work account in a group and a personal one outside. It is a label for listing only. `service` plus `account` stays the key in the whole vault, so `get`, `edit` and `rm` ignore groups. A group exists while an account names it; there is no list of groups to manage. Its name ignores case, like a service's.
- The app's edit sheet renames an account: its service, its account name, or both. Entries are held by `id`, so the password, its history and the group stay. A name another account has is refused, a service that exists keeps its stored spelling, and `updatedAt` is left alone because it dates the password.
- Lookup ignores case. The account can be left out when a service has one.
- `init` refuses to overwrite a vault. There is no re-init; the owner moves the directory away by hand.
- `add` refuses a duplicate; `edit` changes a password and `get --previous` returns the old one.
- Passwords come from a hidden prompt, from stdin when piped, or from `--generate[=N]`. Never from arguments.
- The recovery key is 64 hex characters in 16 groups. `init` shows it on the terminal's alternate screen, so it stays out of the scrollback.
- One previous version of the vault is kept as `vault.bak`.
- The clipboard copy is concealed, stays on this Mac, and is cleared after 30 seconds if unchanged. The CLI leaves a helper process behind to do the clearing.
- The app unlocks once per session and locks on sleep, screen lock, user switch, quit, or 120 seconds in the background. It does not create vaults; it tells the user to run `passpop init`.
- Changing the Touch ID mode unlocks first, in the CLI and in the app. Turning Touch ID off therefore takes one last touch; nobody at an unlocked app can downgrade it silently.
- `import` reads a CSV by its header names (Chrome, Safari, Firefox, Bitwarden, 1Password). The service is the site's host, so all accounts of one site form one service; the name column is the fallback. A `group` or `folder` column becomes the group. A login without a user name gets the account `no-username`. It never changes an existing account and lists the ones it skipped.
- `audit` names accounts that share a password or have one shorter than 12 characters. It prints no password.
- `export` writes plain CSV, with the group as a fifth column, and refuses to print to a terminal. There is no separate encrypted export: the vault file is the encrypted backup, and it opens with the recovery key.
- `PASSPOP_DIR` overrides the data directory, for tests and trials.
- CLI arguments are parsed by hand, so the package has no dependencies.

Out of scope by design: sync, cloud, sharing, browser autofill, online breach checks.

## Open v1 findings

IDs are stable; the fixed ones are named in the session log. One remains.

- **S7** secrets are held as strings that cannot be zeroed. Still true in Swift. Accepted under the premise.

## Releasing

No binary is published. A release is a git tag; users build from source with `scripts/install.sh`.

To release: change `version` in `Sources/passpop/CLI.swift` (the only place it is written) in the PR, merge it, then tag the merge commit `vX.Y.Z` and push the tag.

## Open decisions

None.

## Roadmap

- **M0. Spike.** Done.
- **M1. Vault core with tests.** Done.
- **M2. CLI.** Done. The owner's on-device check passed and the Go code is deleted.
- **M3. Entry model.** Service and account grouping, search (app), password history and groups are in. Add `url` or `notes` only if the owner asks.
- **M4. GUI.** Done. The owner used the app and its Settings window and reported both work.
- **M5. Keeping data safe.** Done in the CLI: `import`, `audit`, `export`, checked on the device by `scripts/e2e.sh`. Released as tag `v2.0.0`.
- **2.1.0.** Groups, renaming, name menus and the app icon. Released as tag `v2.1.0` on 2026-12-14.
- **2.2.0.** Copy the account name in the app. Tagged `v2.2.0` on 2026-12-18.
- **Later, owner's call.** Import and audit in the app, TOTP codes (puts the second factor beside the password), menu bar quick access.

## In progress

Nothing. The next steps are the owner's.

## Owner to-do

Outside the Claude Code sandbox.

1. Run `./scripts/install.sh` and `./scripts/make-app.sh` after every change to the source.
2. Keep a copy of `~/.passpop/vault` off this Mac, and the recovery key with it in mind: restoring needs both.

## Known limits

- The CLI's clipboard helper dies with its terminal window; closing the window within 30 seconds skips the clear.
- The message after a cancelled Touch ID prompt suggests `passpop recover`. Its wording has not been seen on a real prompt. The app's Settings window shows the same message when the owner cancels the prompt there.
- Install with `scripts/install.sh`, which uses `install`. A plain `cp` over the installed binary can leave macOS with a stale code signature for that file, and the next run is killed.
- `import` drops notes, URLs and one-time-code secrets, and keeps subdomains apart (`accounts.example.com` and `mail.example.com` are two services).
- `audit` treats "weak" as "short". It has no list of common passwords.
- The app has no import, audit or export.
- A binary built before groups (`v2.0.0`, or an app left running) opens a vault with groups, but its next write drops every group. Rebuild the CLI and the app together.
- `group` and the app's edit sheet change one account at a time. Nothing renames a group or a whole service, and a service with several accounts cannot change in case only.
- The CLI cannot rename an account; only the app can. `Vault.rename` is there for a `rename` command.
- The app does not complete a name while it is typed; the menu is the only help. SwiftUI's `textInputSuggestions` would do it but needs macOS 15, and the package supports 14.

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
- 2026-11-29: The owner said to commit everything. The assistant committed on a new branch, `swift-rewrite`; the owner then had it merged into `main`.
- 2026-11-29: Release by git tag only, no published binary. Reason: a downloaded binary needs a paid Developer ID and notarization to pass Gatekeeper, and building from source fits the premise.
- 2026-11-29: The owner had the GitHub release `v1.0.0` deleted: it offered the Go binaries, which keep the key in plaintext. The git tag `v1.0.0` stays as a marker of the Go source.
- 2026-11-29: These notes are in English to match the README. Assistant's choice; switch if the owner prefers Thai.
- 2026-12-14: The owner asked for a group above the service, to keep one employer's accounts together, and approved the assistant's proposal: one level, an optional label on the account, the key unchanged, no new format version. Nested folders and tags were turned down as more than one person's vault needs.
- 2026-12-14: The owner approved renaming an account in the app's edit sheet. A CLI command was left out: the request came from the app.
- 2026-12-18: Changes go to `main` by pull request, and the assistant may merge its own PRs. The owner chose this over lifting the rule that blocks pushing `main`, which applies to every project on this Mac.
- 2026-12-18: The owner asked for a button to copy the account name and left the design to the assistant, with leave to merge. Chosen: each field gets its buttons beside it (account: copy; password: copy, show), and the row's right edge keeps only edit and delete. Reason: a copy button beside its field says what it copies; two identical icons together at the right edge would not. The account goes through the same concealed, 30-second clipboard as the password: simpler, and harmless. No CLI change.
- 2026-12-14: The owner asked for a dropdown of existing services and groups with a "create new" entry, or a better idea. Approved: the text field stays and gets a menu beside it, because a new service is the common case when adding and typing it must take no extra step. Completion while typing and `NSComboBox` were put off.

## Session log

- 2026-11-29, session 1: Reviewed the Go v1 code and reproduced its main flaws. Owner answered D1 to D6 and ran the on-device checks. Built the Swift package (`5448fcc`), which fixes v1 findings S1 to S6, R1 to R7, B5 and B6; the same commit fixes a `.gitignore` line that hid `Sources/passpop/`. Deleted the release pipeline (`19fe2cd`) and Go v1 (`bdec0cd`). Added the Touch ID switch in the app's Settings (`5f5d3bf`) and `import`, `audit`, `export` (`614c1dc`). The owner then checked both on the device; all passed. Merged into `main` and tagged `v2.0.0` (which fixes B4: the version is written in one place); the push is the owner's. GitHub release `v1.0.0` deleted.
- 2026-12-01, session 2: `scripts/install.sh` failed under the Command Line Tools (`no such module 'Testing'`) ; the owner switched `xcode-select` to Xcode.app and it passed. `v2.0.0` installed. No code change.
- 2026-12-09, session 3: Added an app icon, a white keyhole on a violet tile. `scripts/make-icon.swift` draws it with CoreGraphics and writes the `.icns` itself; `scripts/make-app.sh` builds it into the bundle.
- 2026-12-14, session 4: Added groups: `Entry.group`, `Vault.sections` and `setGroup` in the core, `group`, `ungroup`, `add --group` and a grouped `ls` in the CLI, sidebar sections and a Group field in the app, a `group` column in CSV. Added renaming: `Vault.rename`, and Service and Account fields in the app's edit sheet, after which the sidebar follows the account. Added `NameField`, a text field with a menu of the names in use, for Service and Group in both sheets. Repaired `scripts/sandbox-test.sh`, which had stopped working: it now finds `Testing` under Xcode.app and passes `-disable-sandbox`, because Swift 6.4 runs macro plugins in a sandbox that cannot start inside the Claude Code one. Committed on the branch `groups-and-rename` and pushed. The owner ran `scripts/e2e.sh` and `scripts/install.sh`; both passed. Version raised to `2.1.0` (minor: new features, same file format); the owner merged, tagged `v2.1.0`, pushed and reinstalled both binaries.

- 2026-12-18, session 5: Added a copy button for the account name in the app and moved the password's copy and show buttons beside the password. `AppModel.copy` takes the field's name for its notice. Version `2.2.0`; the owner pushed `main` and the tag `v2.2.0`. Switched to pull requests for later changes.

## Updating this file

- Update it before ending a session and whenever the owner decides something.
- Keep "Current state" true to the code and "In progress" true to the working tree.
- When a finding is fixed, delete it and name its ID and commit in the session log. Never renumber IDs.
- When a decision is answered, move it to "Decisions made" with the date and the reason.
- Write absolute dates. One line per session in the log.
- Keep the file under about 200 lines; cut what git history already records.
