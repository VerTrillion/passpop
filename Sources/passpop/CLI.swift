import Foundation
import PasspopCore

@main
enum CLI {
    /// The one place the version is written; `scripts/make-app.sh` reads it from this line.
    static let version = "2.1.0"

    static let usage = """
        usage: passpop <command>

          init [--no-touch-id]                       create the vault and show the recovery key
          add <service> <account> [--generate[=N]] [--group=<name>]
                                                     add an account; asks for the password
          get <service> [account] [--print] [--previous]
                                                     copy a password to the clipboard
          ls                                         list groups, services and their accounts
          edit <service> [account] [--generate[=N]]  change a password
          rm <service> [account]                     delete an account
          group <name> <service> [account]           put an account in a group
          ungroup <service> [account]                take an account out of its group
          touchid on|off                             ask for Touch ID on every command, or never
          recover [--no-touch-id]                    open the vault with the recovery key on a new or wiped Mac
          import <file.csv>                          add the logins exported by a browser or another manager
          audit                                      list reused and short passwords
          export                                     write every login as plain CSV, to move elsewhere

        The account is needed only when a service has more than one.
        """

    static func main() {
        do {
            try run(Array(CommandLine.arguments.dropFirst()))
        } catch {
            FileHandle.standardError.write(Data("passpop: \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }

    static func run(_ arguments: [String]) throws {
        guard let command = arguments.first else { return print(usage) }
        let flags = arguments.dropFirst().filter { $0.hasPrefix("--") }
        let names = arguments.dropFirst().filter { !$0.hasPrefix("--") }
        let store = VaultStore()

        switch command {
        case "init":
            try check(names, count: 0...0, flags, allowed: ["--no-touch-id"])
            let recoveryKey = try store.create(touchID: !flags.contains("--no-touch-id"))
            Terminal.showOnce(
                """
                Recovery key

                \(recoveryKey.formatted)

                Write it down and keep it away from this Mac. It is shown only now.
                On a new or wiped Mac it opens the vault, together with a copy of
                \(store.file.path)
                Without it, a dead Mac means every password is lost.
                """)
            print("Vault created at \(store.file.path).")

        case "add":
            try check(names, count: 2...2, flags, allowed: ["--generate", "--group"])
            let group = flags.first { $0.hasPrefix("--group") }.map { String($0.dropFirst("--group=".count)) }
            guard group != "" else { throw PasspopError.invalid("--group takes a name, like --group=work.") }
            let key = try store.unlock()
            // Checked before asking for a password, so a duplicate fails early.
            guard !(try store.read(key: key).contains(service: names[0], account: names[1])) else {
                throw PasspopError.exists(service: names[0], account: names[1])
            }
            let generated = try generatedPassword(flags)
            let password = try generated ?? Terminal.newPassword()
            let entry = try store.update(key: key) {
                try $0.add(service: names[0], account: names[1], password: password, group: group)
            }
            print("Added \(entry.service) / \(entry.account)\(entry.group.map { " to \($0)" } ?? "").")
            if generated != nil { try copy(password, what: "The generated password") }

        case "get":
            try check(names, count: 1...2, flags, allowed: ["--print", "--previous"])
            let entry = try store.read(key: try store.unlock())
                .find(service: names[0], account: names.dropFirst().first)
            var secret = entry.password
            if flags.contains("--previous") {
                guard let previous = entry.previousPasswords.first else {
                    throw PasspopError.invalid("\(entry.service) / \(entry.account) has no previous password.")
                }
                secret = previous
            }
            if flags.contains("--print") {
                print(secret)
            } else {
                try copy(secret, what: "\(entry.service) / \(entry.account)")
            }

        case "ls":
            try check(names, count: 0...0, flags, allowed: [])
            let sections = try store.read(key: try store.unlock()).sections()
            if sections.isEmpty { print("No accounts yet. Add one with `passpop add <service> <account>`.") }
            for section in sections {
                // A group is a bracketed heading with its services indented; the rest prints as before groups.
                let indent = section.group == nil ? "" : "  "
                if let group = section.group { print("[\(group)]") }
                for service in section.services {
                    print("\(indent)\(service.service) (\(service.entries.count))")
                    for entry in service.entries { print("\(indent)  \(entry.account)") }
                }
            }

        case "edit":
            try check(names, count: 1...2, flags, allowed: ["--generate"])
            let key = try store.unlock()
            let entry = try store.read(key: key).find(service: names[0], account: names.dropFirst().first)
            let generated = try generatedPassword(flags)
            let password = try generated ?? Terminal.newPassword()
            try store.update(key: key) { try $0.setPassword(password, for: entry.id) }
            print("Changed \(entry.service) / \(entry.account). `get --previous` still returns the old password.")
            if generated != nil { try copy(password, what: "The generated password") }

        case "rm":
            try check(names, count: 1...2, flags, allowed: [])
            let key = try store.unlock()
            let entry = try store.read(key: key).find(service: names[0], account: names.dropFirst().first)
            guard Terminal.confirm("Delete \(entry.service) / \(entry.account)? [y/N] ") else {
                return print("Nothing deleted.")
            }
            try store.update(key: key) { $0.remove(id: entry.id) }
            print("Deleted \(entry.service) / \(entry.account).")

        case "group", "ungroup":
            // `group` takes the group's name first; what follows names the account, as in every other command.
            let target = Array(names.dropFirst(command == "group" ? 1 : 0))
            try check(target, count: 1...2, flags, allowed: [])
            let key = try store.unlock()
            let entry = try store.read(key: key).find(service: target[0], account: target.dropFirst().first)
            let group = try store.update(key: key) { try $0.setGroup(command == "group" ? names[0] : nil, for: entry.id) }
            print("\(entry.service) / \(entry.account) is now in \(group ?? "no group").")

        case "touchid":
            try check(names, count: 1...1, flags, allowed: [])
            guard ["on", "off"].contains(names[0]) else { throw PasspopError.invalid(usage) }
            try store.replaceDeviceSlot(key: try store.unlock(), touchID: names[0] == "on")
            print(names[0] == "on" ? "Every command now asks for Touch ID." : "Commands no longer ask for Touch ID.")

        case "recover":
            try check(names, count: 0...0, flags, allowed: ["--no-touch-id"])
            guard store.exists else { throw PasspopError.noVault(path: store.file.path) }
            let typed = try Terminal.readSecret(prompt: "Recovery key: ")
            let key = try store.unlock(recoveryKey: try RecoveryKey(parsing: typed))
            try store.replaceDeviceSlot(key: key, touchID: !flags.contains("--no-touch-id"))
            print("This Mac can open the vault again.")

        case "import":
            try check(names, count: 1...1, flags, allowed: [])
            // Read before unlocking, so a wrong path fails without a Touch ID prompt.
            guard let text = try? String(contentsOfFile: names[0], encoding: .utf8) else {
                throw PasspopError.io("cannot read \(names[0]) as UTF-8 text.")
            }
            let result = try store.update(key: try store.unlock()) { try $0.importCSV(text) }
            print("Imported \(result.added) \(result.added == 1 ? "account" : "accounts").")
            if !result.skipped.isEmpty {
                print("Skipped \(result.skipped.count) already in the vault; their passwords are unchanged:")
                for label in result.skipped { print("  \(label)") }
            }
            if result.unusable > 0 { print("Skipped \(result.unusable) rows without a password or a site.") }
            print("Delete \(names[0]) now: it holds every password in plain text.")

        case "audit":
            try check(names, count: 0...0, flags, allowed: [])
            let vault = try store.read(key: try store.unlock())
            let audit = vault.audit
            if audit.reused.isEmpty && audit.short.isEmpty {
                print("No reused or short passwords in \(vault.entries.count) accounts.")
            }
            if !audit.reused.isEmpty {
                print("Same password on more than one account:")
                for group in audit.reused { print("  " + group.joined(separator: ", ")) }
            }
            if !audit.short.isEmpty {
                print("Shorter than \(Vault.shortPassword) characters:")
                for label in audit.short { print("  \(label)") }
            }

        case "export":
            try check(names, count: 0...0, flags, allowed: [])
            // A full dump must not end up in the terminal's scrollback.
            guard isatty(STDOUT_FILENO) == 0 else {
                throw PasspopError.invalid(
                    "export writes every password in plain text. Send it to a file: passpop export > logins.csv")
            }
            print(try store.read(key: try store.unlock()).csv, terminator: "")

        case "__clear-clipboard":  // the helper that `copy` leaves behind
            sleep(UInt32(SecretClipboard.clearAfter))
            SecretClipboard.clear(ifUnchangedSince: Int(names.first ?? "") ?? -1)

        case "version", "--version":
            print(version)

        case "help", "--help", "-h":
            print(usage)

        default:
            throw PasspopError.invalid("unknown command '\(command)'.\n\n\(usage)")
        }
    }

    /// Rejects unknown flags and a wrong number of names, so a typo never turns into a silent default.
    static func check(_ names: [String], count: ClosedRange<Int>, _ flags: [String], allowed: [String]) throws {
        let known = flags.allSatisfy { flag in allowed.contains { flag == $0 || flag.hasPrefix($0 + "=") } }
        guard known, count.contains(names.count) else { throw PasspopError.invalid(usage) }
    }

    /// nil without `--generate`; the default length for a bare `--generate`.
    static func generatedPassword(_ flags: [String]) throws -> String? {
        guard let flag = flags.first(where: { $0.hasPrefix("--generate") }) else { return nil }
        guard let value = flag.split(separator: "=").dropFirst().first else { return try PasswordGenerator.generate() }
        guard let length = Int(value) else {
            throw PasspopError.invalid("--generate takes a number, like --generate=24.")
        }
        return try PasswordGenerator.generate(length: length)
    }

    static func copy(_ secret: String, what: String) throws {
        let changeCount = try SecretClipboard.write(secret)
        // This process exits now, so a detached copy of it waits and clears.
        // shortcut: the helper dies with the terminal window, so closing it within 30 seconds skips the clear.
        let helper = Process()
        helper.executableURL = Bundle.main.executableURL
        helper.arguments = ["__clear-clipboard", String(changeCount)]
        helper.standardInput = FileHandle.nullDevice
        helper.standardOutput = FileHandle.nullDevice
        helper.standardError = FileHandle.nullDevice
        try helper.run()
        print("\(what) is on the clipboard for \(SecretClipboard.clearAfter) seconds.")
    }
}
