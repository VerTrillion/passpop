import CryptoKit
import Foundation
import Testing

@testable import PasspopCore

/// Stands in for the Secure Enclave, which tests cannot reach.
struct SoftwareKey: DeviceKey {
    let key: P256.KeyAgreement.PrivateKey
    var blob: Data { key.rawRepresentation }
    var publicKey: P256.KeyAgreement.PublicKey { key.publicKey }
    func sharedSecretFromKeyAgreement(with publicKeyShare: P256.KeyAgreement.PublicKey) throws -> SharedSecret {
        try key.sharedSecretFromKeyAgreement(with: publicKeyShare)
    }
}

let software = DeviceKeys(
    create: { _ in SoftwareKey(key: P256.KeyAgreement.PrivateKey()) },
    restore: { SoftwareKey(key: try P256.KeyAgreement.PrivateKey(rawRepresentation: $0)) })

func newStore() -> VaultStore {
    // $TMPDIR first: inside the Claude Code sandbox FileManager's temporary directory is not writable.
    let base =
        ProcessInfo.processInfo.environment["TMPDIR"].map { URL(fileURLWithPath: $0) }
        ?? FileManager.default.temporaryDirectory
    return VaultStore(directory: base.appendingPathComponent("passpop-test-\(UUID())"))
}

func permissions(_ url: URL) throws -> Int {
    try #require(try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int)
}

@Suite struct VaultStoreTests {
    @Test func roundTripThroughDeviceSlot() throws {
        let store = newStore()
        _ = try store.create(touchID: true, keys: software)
        let key = try store.unlock(keys: software)
        try store.update(key: key) { try $0.add(service: "github", account: "me@example.com", password: "s3cret-pw") }

        let vault = try store.read(key: try store.unlock(keys: software))
        #expect(try vault.find(service: "github").password == "s3cret-pw")
        #expect(try store.usesTouchID)
    }

    @Test func recoveryKeyUnlocksAndAWrongOneDoesNot() throws {
        let store = newStore()
        let recoveryKey = try store.create(touchID: false, keys: software)
        try store.update(key: try store.unlock(keys: software)) {
            try $0.add(service: "gmail", account: "a", password: "pw")
        }

        let typed = try RecoveryKey(parsing: recoveryKey.formatted.uppercased())
        #expect(try store.read(key: try store.unlock(recoveryKey: typed)).entries.count == 1)
        #expect(throws: PasspopError.wrongRecoveryKey) { try store.unlock(recoveryKey: RecoveryKey()) }
    }

    @Test func aDifferentDeviceKeyCannotUnlock() throws {
        let store = newStore()
        _ = try store.create(touchID: true, keys: software)
        let stranger = DeviceKeys(
            create: software.create, restore: { _ in SoftwareKey(key: P256.KeyAgreement.PrivateKey()) })
        #expect(throws: PasspopError.self) { try store.unlock(keys: stranger) }
    }

    @Test func recoverReplacesTheDeviceSlot() throws {
        let store = newStore()
        let recoveryKey = try store.create(touchID: true, keys: software)
        let oldFile = try Data(contentsOf: store.file)

        let key = try store.unlock(recoveryKey: recoveryKey)
        try store.replaceDeviceSlot(key: key, touchID: false, keys: software)

        #expect(try store.usesTouchID == false)
        #expect(try store.read(key: try store.unlock(keys: software)).entries.isEmpty)
        #expect(try Data(contentsOf: store.file) != oldFile)
        // The recovery key still works afterwards.
        _ = try store.unlock(recoveryKey: recoveryKey)
    }

    @Test func replacingTheDeviceSlotNeedsTheRealVaultKey() throws {
        let store = newStore()
        _ = try store.create(touchID: true, keys: software)
        #expect(throws: PasspopError.damaged) {
            try store.replaceDeviceSlot(key: SymmetricKey(size: .bits256), touchID: false, keys: software)
        }
    }

    @Test func aModifiedFileIsRejected() throws {
        let store = newStore()
        _ = try store.create(touchID: true, keys: software)
        let key = try store.unlock(keys: software)
        try store.update(key: key) { try $0.add(service: "bank", account: "a", password: "pw") }

        var envelope = try JSONDecoder().decode(Envelope.self, from: try Data(contentsOf: store.file))
        envelope.sealed[envelope.sealed.count / 2] ^= 0x01
        try JSONEncoder().encode(envelope).write(to: store.file)

        #expect(throws: PasspopError.damaged) { try store.read(key: key) }
    }

    @Test func theFileShowsNoNamesOrPasswords() throws {
        let store = newStore()
        _ = try store.create(touchID: true, keys: software)
        try store.update(key: try store.unlock(keys: software)) {
            try $0.add(service: "veryrecognisableservice", account: "veryrecognisableaccount", password: "veryrecognisablepw")
        }
        let raw = String(decoding: try Data(contentsOf: store.file), as: UTF8.self)
        #expect(!raw.contains("veryrecognisable"))
    }

    @Test func filesAreOwnerOnly() throws {
        let store = newStore()
        _ = try store.create(touchID: true, keys: software)
        try store.update(key: try store.unlock(keys: software)) { try $0.add(service: "s", account: "a", password: "p") }

        #expect(try permissions(store.directory) == 0o700)
        #expect(try permissions(store.file) == 0o600)
        #expect(try permissions(store.backup) == 0o600)
    }

    @Test func savingKeepsThePreviousVersionAndSurvivesALeftoverTemporaryFile() throws {
        let store = newStore()
        _ = try store.create(touchID: true, keys: software)
        let key = try store.unlock(keys: software)
        let before = try Data(contentsOf: store.file)

        // An interrupted write leaves a partial temporary file and an untouched vault.
        try Data("partial".utf8).write(to: store.directory.appendingPathComponent("vault.tmp"))
        #expect(try store.read(key: key).entries.isEmpty)

        try store.update(key: key) { try $0.add(service: "s", account: "a", password: "p") }
        #expect(try Data(contentsOf: store.backup) == before)
        #expect(try store.read(key: key).entries.count == 1)
        #expect(!FileManager.default.fileExists(atPath: store.directory.appendingPathComponent("vault.tmp").path))
    }

    @Test func createRefusesToOverwrite() throws {
        let store = newStore()
        _ = try store.create(touchID: true, keys: software)
        #expect(throws: PasspopError.alreadyInitialized(path: store.file.path)) {
            try store.create(touchID: true, keys: software)
        }
    }

    @Test func aMissingVaultSaysSo() throws {
        let store = newStore()
        #expect(throws: PasspopError.noVault(path: store.file.path)) { try store.unlock(keys: software) }
    }

    @Test func anEmptyOrForeignFileIsReportedNotCrashedOn() throws {
        let store = newStore()
        _ = try store.create(touchID: true, keys: software)
        try Data().write(to: store.file)
        #expect(throws: PasspopError.damaged) { try store.unlock(keys: software) }
    }
}

@Suite struct VaultTests {
    @Test func oneServiceHoldsSeveralAccounts() throws {
        var vault = Vault()
        try vault.add(service: "GitHub", account: "work@example.com", password: "1")
        try vault.add(service: "github", account: "me@example.com", password: "2")
        try vault.add(service: "aws", account: "root", password: "3")

        #expect(vault.grouped.map(\.service) == ["aws", "GitHub"])
        #expect(vault.grouped[1].entries.map(\.account) == ["me@example.com", "work@example.com"])
        #expect(try vault.find(service: "GITHUB", account: "Me@Example.com").password == "2")
        #expect(try vault.find(service: "aws").password == "3")
    }

    @Test func aServiceWithSeveralAccountsNeedsTheAccountNamed() throws {
        var vault = Vault()
        try vault.add(service: "github", account: "b", password: "1")
        try vault.add(service: "github", account: "a", password: "2")

        #expect(throws: PasspopError.ambiguous(service: "github", accounts: ["a", "b"])) {
            try vault.find(service: "github")
        }
        #expect(throws: PasspopError.noSuchAccount(service: "github", account: "c")) {
            try vault.find(service: "github", account: "c")
        }
        #expect(throws: PasspopError.noSuchService("gitlab")) { try vault.find(service: "gitlab") }
    }

    @Test func addRefusesDuplicatesAndEmptyValues() throws {
        var vault = Vault()
        try vault.add(service: "github", account: "me", password: "1")
        #expect(throws: PasspopError.exists(service: "GitHub", account: "ME")) {
            try vault.add(service: "GitHub", account: "ME", password: "2")
        }
        #expect(throws: PasspopError.self) { try vault.add(service: " ", account: "me", password: "2") }
        #expect(throws: PasspopError.self) { try vault.add(service: "x", account: "me", password: "") }
        #expect(vault.entries.count == 1)
    }

    @Test func changingAPasswordKeepsTheLastFive() throws {
        var vault = Vault()
        let id = try vault.add(service: "s", account: "a", password: "p0").id
        for round in 1...7 { try vault.setPassword("p\(round)", for: id) }
        try vault.setPassword("p7", for: id)  // unchanged, so nothing is recorded

        let entry = try vault.find(service: "s")
        #expect(entry.password == "p7")
        #expect(entry.previousPasswords == ["p6", "p5", "p4", "p3", "p2"])
    }

    @Test func removeDeletesOnlyThatAccount() throws {
        var vault = Vault()
        let id = try vault.add(service: "s", account: "a", password: "1").id
        try vault.add(service: "s", account: "b", password: "2")
        vault.remove(id: id)
        #expect(vault.entries.map(\.account) == ["b"])
    }

    @Test func renameKeepsEverythingElseAndRefusesATakenName() throws {
        var vault = Vault()
        let id = try vault.add(service: "github", account: "me", password: "p1", group: "Work").id
        try vault.setPassword("p2", for: id)
        try vault.add(service: "GitLab", account: "me", password: "other")
        try vault.add(service: "github", account: "second", password: "third")

        // The names another account has are refused, and nothing changes.
        #expect(throws: PasspopError.exists(service: "gitlab", account: "ME")) {
            try vault.rename(id: id, service: "gitlab", account: "ME")
        }
        #expect(throws: PasspopError.self) { try vault.rename(id: id, service: " ", account: "me") }
        #expect(throws: PasspopError.self) { try vault.rename(id: UUID(), service: "x", account: "y") }
        #expect(try vault.find(service: "github", account: "me").id == id)

        // Its own name may change in case only; a service that exists keeps its stored spelling.
        #expect(try vault.rename(id: id, service: "GITLAB", account: " Me2 ").service == "GitLab")
        let renamed = try vault.find(service: "gitlab", account: "me2")
        #expect(renamed.id == id)
        #expect(renamed.account == "Me2")
        #expect(renamed.password == "p2")
        #expect(renamed.previousPasswords == ["p1"])
        #expect(renamed.group == "Work")
        #expect(try vault.rename(id: id, service: "gitlab", account: "ME2").account == "ME2")
        #expect(vault.entries.count == 3)
    }

    @Test func aGroupHoldsAccountsOfSeveralServices() throws {
        var vault = Vault()
        try vault.add(service: "google", account: "work@example.com", password: "1", group: " Aican ")
        try vault.add(service: "google", account: "me@example.com", password: "2")
        let odoo = try vault.add(service: "odoo", account: "admin", password: "3").id
        #expect(try vault.setGroup("AICAN", for: odoo) == "Aican")  // the spelling already stored

        // The group is the account's, so "google" is listed both outside every group and inside one.
        let sections = vault.sections()
        #expect(sections.map(\.group) == [nil, "Aican"])
        #expect(sections[0].services.map(\.service) == ["google"])
        #expect(sections[1].services.map(\.service) == ["google", "odoo"])
        #expect(sections[1].services[0].entries.map(\.account) == ["work@example.com"])
        #expect(vault.services == ["google", "odoo"])  // once, though "google" is in two sections
        #expect(vault.groups == ["Aican"])
        // Lookup does not involve the group.
        #expect(try vault.find(service: "google", account: "work@example.com").group == "Aican")

        #expect(vault.sections(matching: "aic").flatMap(\.services).map(\.service) == ["google", "odoo"])
        #expect(vault.sections(matching: "ADMIN").flatMap(\.services).map(\.service) == ["odoo"])
        #expect(vault.sections(matching: "me@").map(\.group) == [nil])
        #expect(vault.sections(matching: "nothing").isEmpty)

        #expect(try vault.setGroup("  ", for: odoo) == nil)
        #expect(vault.sections().map { $0.services.map(\.service) } == [["google", "odoo"], ["google"]])
        #expect(throws: PasspopError.self) { try vault.setGroup("x", for: UUID()) }
    }

    @Test func aVaultWithoutGroupsKeepsTheOldShape() throws {
        var vault = Vault()
        try vault.add(service: "s", account: "a", password: "p")
        // No key is written for an account in no group, and a missing key reads as no group,
        // so the file format needs no new version.
        let json = try JSONEncoder().encode(vault)
        #expect(!String(decoding: json, as: UTF8.self).contains("group"))
        #expect(try JSONDecoder().decode(Vault.self, from: json).entries.map(\.group) == [nil])
    }
}

@Suite struct TransferTests {
    @Test func csvFieldsMayHoldCommasQuotesAndLineBreaks() {
        #expect(CSV.parse("a,\"b,\"\"c\"\"\nd\",e\r\n\nf,\n") == [["a", "b,\"c\"\nd", "e"], ["f", ""]])
        #expect(CSV.parse("a,b") == [["a", "b"]])
        #expect(CSV.parse("").isEmpty)
    }

    @Test func importGroupsAccountsBySite() throws {
        var vault = Vault()
        try vault.add(service: "github.com", account: "old", password: "kept")
        // Chrome's columns; Safari titles look like the fourth row's.
        let result = try vault.importCSV(
            """
            name,url,username,password,note
            GitHub,https://www.github.com/login,me,"p,1",
            GitHub work,https://github.com/session,work,p2,
            github.com,https://github.com/,OLD,other,
            router (admin),,,p3,
            nopassword,https://example.com,me,,
            """)

        #expect(result == ImportResult(added: 3, skipped: ["github.com / OLD"], unusable: 1))
        #expect(vault.grouped.map(\.service) == ["github.com", "router (admin)"])
        #expect(try vault.find(service: "github.com", account: "me").password == "p,1")
        #expect(try vault.find(service: "github.com", account: "old").password == "kept")
        #expect(try vault.find(service: "router (admin)").account == Vault.noUsername)
    }

    @Test func importFindsColumnsByHeader() throws {
        var bitwarden = Vault()
        _ = try bitwarden.importCSV(
            "\u{FEFF}folder,name,login_uri,login_username,login_password\n"
                + ",Mail,,me, p w \nWork,Shop,\"https://shop.example.com,https://pay.example.com\",me,p\n")
        #expect(try bitwarden.find(service: "Mail", account: "me").password == " p w ")
        #expect(try bitwarden.find(service: "Mail", account: "me").group == nil)
        #expect(try bitwarden.find(service: "shop.example.com").password == "p")
        #expect(try bitwarden.find(service: "shop.example.com").group == "Work")

        var firefox = Vault()
        _ = try firefox.importCSV("url,username,password\nhttps://accounts.example.com,me,p\n")
        #expect(try firefox.find(service: "accounts.example.com").password == "p")

        var vault = Vault()
        #expect(throws: PasspopError.self) { try vault.importCSV("site,secret\nexample.com,p\n") }
        #expect(throws: PasspopError.self) { try vault.importCSV("") }
    }

    @Test func exportReadsBackAsTheSameAccounts() throws {
        var vault = Vault()
        try vault.add(service: "My \"bank\", local", account: "me", password: "a\"b,c")
        try vault.add(service: "github", account: "me", password: "p2", group: "Work, \"dev\"")

        var copy = Vault()
        #expect(try copy.importCSV(vault.csv).added == 2)
        #expect(copy.grouped.flatMap(\.entries).map(\.group) == ["Work, \"dev\"", nil])
        #expect(copy.grouped.flatMap(\.entries).map(\.password) == vault.grouped.flatMap(\.entries).map(\.password))
        #expect(try copy.find(service: "My \"bank\", local").password == "a\"b,c")
    }

    @Test func auditFindsReusedAndShortPasswords() throws {
        var vault = Vault()
        try vault.add(service: "github", account: "me", password: "same-long-password")
        try vault.add(service: "aws", account: "root", password: "same-long-password")
        try vault.add(service: "mail", account: "me", password: "short")
        try vault.add(service: "bank", account: "me", password: "unique-long-password")

        #expect(vault.audit == Audit(reused: [["aws / root", "github / me"]], short: ["mail / me"]))
        #expect(Vault().audit == Audit(reused: [], short: []))
    }
}

@Suite struct KeyTests {
    @Test func recoveryKeyFormatsAndParses() throws {
        let key = RecoveryKey()
        #expect(key.formatted.split(separator: "-").map(\.count) == Array(repeating: 4, count: 16))
        #expect(try RecoveryKey(parsing: key.formatted) == key)
        #expect(try RecoveryKey(parsing: key.formatted.replacingOccurrences(of: "-", with: " ")) == key)
        #expect(RecoveryKey() != key)
    }

    @Test func recoveryKeyRejectsBadInput() {
        #expect(throws: PasspopError.badRecoveryKey) { try RecoveryKey(parsing: "abcd-1234") }
        #expect(throws: PasspopError.badRecoveryKey) { try RecoveryKey(parsing: String(repeating: "z", count: 64)) }
    }

    @Test func generatedPasswordsHaveEveryClass() throws {
        for length in [8, 20, 64] {
            let password = try PasswordGenerator.generate(length: length)
            #expect(password.count == length)
            for oneClass in PasswordGenerator.classes {
                #expect(password.contains(where: oneClass.contains))
            }
        }
        #expect(try PasswordGenerator.generate() != PasswordGenerator.generate())
        #expect(throws: PasspopError.self) { try PasswordGenerator.generate(length: 3) }
    }
}
