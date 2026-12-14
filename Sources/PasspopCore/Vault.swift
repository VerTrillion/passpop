import Foundation

public struct Entry: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var service: String
    public var account: String
    public var password: String
    public var createdAt: Date
    public var updatedAt: Date
    /// Newest first.
    public var previousPasswords: [String]
    /// The group this account is listed under, or nil. Optional, so a vault written before groups still opens.
    public var group: String?
}

/// The decrypted contents of the vault file.
public struct Vault: Codable, Equatable, Sendable {
    static let keptPreviousPasswords = 5
    /// `audit` reports passwords with fewer characters than this.
    public static let shortPassword = 12

    public var entries: [Entry] = []

    public init() {}

    /// Services in alphabetical order, each with its accounts in alphabetical order.
    public var grouped: [(service: String, entries: [Entry])] { Self.byService(entries) }

    /// What the app's sidebar and `ls` show: the accounts in no group first, then the groups in alphabetical
    /// order, each with its services. A group belongs to the account, so one service can sit in several.
    /// With `search`, only the services whose group, name or one account contains it.
    public func sections(matching search: String = "")
        -> [(group: String?, services: [(service: String, entries: [Entry])])]
    {
        Dictionary(grouping: entries, by: \.group)
            .map { group, entries in
                let services = Self.byService(entries).filter { service in
                    search.isEmpty
                        || [group ?? "", service.service].contains { $0.localizedCaseInsensitiveContains(search) }
                        || service.entries.contains { $0.account.localizedCaseInsensitiveContains(search) }
                }
                return (group: group, services: services)
            }
            .filter { !$0.services.isEmpty }
            .sorted { ($0.group ?? "").lowercased() < ($1.group ?? "").lowercased() }
    }

    /// The names in use, each once and in alphabetical order, for the app to offer when one is typed.
    public var services: [String] { grouped.map(\.service) }
    public var groups: [String] { sections().compactMap(\.group) }

    private static func byService(_ entries: [Entry]) -> [(service: String, entries: [Entry])] {
        Dictionary(grouping: entries, by: \.service)
            .map { (service: $0.key, entries: $0.value.sorted { $0.account.lowercased() < $1.account.lowercased() }) }
            .sorted { $0.service.lowercased() < $1.service.lowercased() }
    }

    public func contains(service: String, account: String) -> Bool {
        entries.contains { same($0.service, service) && same($0.account, account) }
    }

    /// The one entry a service and an optional account name. Without an account the service must have exactly one.
    public func find(service: String, account: String? = nil) throws -> Entry {
        let matches = entries.filter { same($0.service, service) }
        guard !matches.isEmpty else { throw PasspopError.noSuchService(service) }
        if let account {
            guard let entry = matches.first(where: { same($0.account, account) }) else {
                throw PasspopError.noSuchAccount(service: service, account: account)
            }
            return entry
        }
        guard matches.count == 1 else {
            throw PasspopError.ambiguous(service: matches[0].service, accounts: matches.map(\.account).sorted())
        }
        return matches[0]
    }

    @discardableResult
    public mutating func add(service: String, account: String, password: String, group: String? = nil) throws -> Entry {
        let service = service.trimmingCharacters(in: .whitespacesAndNewlines)
        let account = account.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !service.isEmpty, !account.isEmpty else { throw PasspopError.invalid("service and account cannot be empty.") }
        guard !password.isEmpty else { throw PasspopError.invalid("the password cannot be empty.") }
        guard !contains(service: service, account: account) else {
            throw PasspopError.exists(service: service, account: account)
        }
        // Reuse the spelling already stored, so "GitHub" and "github" stay one service.
        let stored = entries.first { same($0.service, service) }?.service ?? service
        let now = Date()
        let entry = Entry(
            id: UUID(), service: stored, account: account, password: password,
            createdAt: now, updatedAt: now, previousPasswords: [], group: storedGroup(group))
        entries.append(entry)
        return entry
    }

    /// Changes an account's service, its account name, or both. The password, its history and the group stay.
    /// Refuses a name another account already has. The same names again change nothing.
    @discardableResult
    public mutating func rename(id: UUID, service: String, account: String) throws -> Entry {
        let service = service.trimmingCharacters(in: .whitespacesAndNewlines)
        let account = account.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !service.isEmpty, !account.isEmpty else { throw PasspopError.invalid("service and account cannot be empty.") }
        guard let index = entries.firstIndex(where: { $0.id == id }) else {
            throw PasspopError.invalid("that account no longer exists.")
        }
        // The account itself does not count, so its own name can change in case only.
        let others = entries.filter { $0.id != id }
        guard !others.contains(where: { same($0.service, service) && same($0.account, account) }) else {
            throw PasspopError.exists(service: service, account: account)
        }
        // As in `add`: the spelling already stored wins, so the service stays one.
        entries[index].service = others.first { same($0.service, service) }?.service ?? service
        entries[index].account = account
        return entries[index]
    }

    /// Moves an account to a group; nil or an empty name takes it out of its group. Returns the group as stored.
    @discardableResult
    public mutating func setGroup(_ group: String?, for id: UUID) throws -> String? {
        guard let index = entries.firstIndex(where: { $0.id == id }) else {
            throw PasspopError.invalid("that account no longer exists.")
        }
        entries[index].group = storedGroup(group)
        return entries[index].group
    }

    /// A group's name as it is stored: trimmed, in the spelling already in use, nil when empty.
    private func storedGroup(_ group: String?) -> String? {
        guard let group = group?.trimmingCharacters(in: .whitespacesAndNewlines), !group.isEmpty else { return nil }
        return entries.lazy.compactMap(\.group).first { same($0, group) } ?? group
    }

    public mutating func setPassword(_ password: String, for id: UUID) throws {
        guard !password.isEmpty else { throw PasspopError.invalid("the password cannot be empty.") }
        guard let index = entries.firstIndex(where: { $0.id == id }) else {
            throw PasspopError.invalid("that account no longer exists.")
        }
        guard entries[index].password != password else { return }
        entries[index].previousPasswords.insert(entries[index].password, at: 0)
        entries[index].previousPasswords = Array(entries[index].previousPasswords.prefix(Self.keptPreviousPasswords))
        entries[index].password = password
        entries[index].updatedAt = Date()
    }

    public mutating func remove(id: UUID) {
        entries.removeAll { $0.id == id }
    }

    /// Passwords worth changing. Accounts are named as "service / account"; no password leaves the vault.
    public var audit: Audit {
        let sorted = grouped.flatMap(\.entries)
        func label(_ entry: Entry) -> String { "\(entry.service) / \(entry.account)" }
        return Audit(
            reused: Dictionary(grouping: sorted, by: \.password).values
                .filter { $0.count > 1 }
                .map { $0.map(label) }
                .sorted { $0[0] < $1[0] },
            // shortcut: weak means short only, add a common-password list if short ones prove not to be the problem.
            short: sorted.filter { $0.password.count < Self.shortPassword }.map(label))
    }

    private func same(_ a: String, _ b: String) -> Bool {
        a.lowercased() == b.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

public struct Audit: Equatable, Sendable {
    /// Groups of accounts that share one password.
    public var reused: [[String]]
    /// Accounts whose password is shorter than `Vault.shortPassword` characters.
    public var short: [String]
}
