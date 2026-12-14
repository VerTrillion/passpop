# Passpop

A password manager that stays on one Mac: a command-line tool and a small app over one encrypted vault file. No network, no account, no third-party code.

## How it works

- Every password lives in one file, `~/.passpop/vault`, encrypted whole with AES-256-GCM. Without the key the file shows nothing, not even names.
- The key is wrapped by a key inside this Mac's Secure Enclave. A copy of the vault file is useless on any other machine.
- Each command asks for Touch ID, so nothing reads the vault unnoticed. You type no master password.
- `passpop init` shows a recovery key once. It opens the vault on a new or wiped Mac.

## Requirements

- macOS 14 or later, on a Mac with a Secure Enclave (Apple silicon, or Intel with a T2 chip)
- Swift 6 to build (Xcode 16 or later)

## Install

```bash
git clone https://github.com/VerTrillion/passpop.git
cd passpop
./scripts/install.sh    # tests, builds, installs to ~/.local/bin; pass another directory on your PATH to change it
```

There is no binary to download. You build what you run; run `./scripts/install.sh` again after `git pull` to update.

The app is optional:

```bash
./scripts/make-app.sh
open build/Passpop.app
```

## Use

```bash
passpop init                          # create the vault; write the recovery key down
passpop add github me@example.com     # asks for the password, hidden
passpop add aws root --generate       # makes a 20-character password and copies it
passpop get github                    # the password is on the clipboard for 30 seconds
passpop get github work@example.com   # name the account when a service has several
passpop ls                            # groups, services and their accounts
passpop edit github                   # change the password
passpop get github --previous         # the password before the last change
passpop rm github
passpop group work github             # list the account under the group "work"
passpop ungroup github                # take it out of its group
passpop import logins.csv             # logins exported by a browser or another manager
passpop audit                         # reused and short passwords, by account name
passpop export > logins.csv           # every login as plain CSV, to move elsewhere
```

More:

- `import` reads the CSV that Chrome, Safari, Firefox, Bitwarden and 1Password export. It puts the accounts of one site in one service and takes the user name and the password; a `group` or `folder` column becomes the group; notes and one-time-code secrets are left out. It never changes an account already in the vault. Delete the CSV afterwards: it holds every password in plain text.
- A group is a label on one account, to keep the accounts of one employer or project together. `add --group=work` sets it for a new account. One service can have accounts in several groups, and `get` finds an account by its service and account name as before, whatever its group.
- `--generate=32` sets the length.
- `get --print` writes the password to the terminal instead of the clipboard.
- `passpop touchid off` stops the Touch ID prompt; `passpop touchid on` brings it back. The app has the same switch in Settings. With it off, any program running as you can read the vault.

The app shows each service with its number of accounts, under its group, and can add, rename, change, move to a group, copy, reveal and delete. Where it asks for a service or a group, a menu beside the field lists the ones already in the vault. It unlocks once per session and locks on sleep, screen lock, or two minutes in the background.

## Backup and recovery

- Back up `~/.passpop/vault` any way you like. The file is encrypted, so Time Machine or a USB stick is fine.
- Keep the recovery key on paper, away from the Mac.
- On a new or wiped Mac: put the vault file back in `~/.passpop/`, then run `passpop recover` and type the recovery key.
- A dead Mac and a lost recovery key together lose every password.

## What it protects against

- A copied vault file, from a backup, a stolen disk or a program that grabs files: useless without this Mac's Secure Enclave or the recovery key.
- Programs running as you that try to read the vault quietly: with Touch ID on, every read shows a system prompt.

It does not protect against a program that runs as you at the moment you unlock, or a person who holds the unlocked Mac and can pass Touch ID or type the login password. Keep FileVault on, so a stolen, locked Mac gives nothing.

## Development

```bash
swift build
swift test
./scripts/e2e.sh    # the CLI against the real Secure Enclave, in a throwaway directory
```

`HANDOFF.md` holds the design, the decisions and the roadmap.

## License

MIT © Nuttapong Sudjai
