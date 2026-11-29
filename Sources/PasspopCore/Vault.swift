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
}

/// The decrypted contents of the vault file.
public struct Vault: Codable, Equatable, Sendable {
    static let keptPreviousPasswords = 5
    /// `audit` reports passwords with fewer characters than this.
    public static let shortPassword = 12

    public var entries: [Entry] = []

    public init() {}

    /// Services in alphabetical order, each with its accounts in alphabetical order.
    public var grouped: [(service: String, entries: [Entry])] {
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
    public mutating func add(service: String, account: String, password: String) throws -> Entry {
        let service = service.trimmingCharacters(in: .whitespacesAndNewlines)
        let account = account.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !service.isEmpty, !account.isEmpty else { throw PasspopError.invalid("service and account cannot be empty.") }
        guard !password.isEmpty else { throw PasspopError.invalid("the password cannot be empty.") }
        guard !contains(service: service, account: account) else {
            throw PasspopError.exists(service: service, account: account)
        }
        // Reuse the spelling already stored, so "GitHub" and "github" stay one group.
        let stored = entries.first { same($0.service, service) }?.service ?? service
        let now = Date()
        let entry = Entry(
            id: UUID(), service: stored, account: account, password: password,
            createdAt: now, updatedAt: now, previousPasswords: [])
        entries.append(entry)
        return entry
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
