import CryptoKit
import Darwin
import Foundation

/// The vault file on disk. Format, version 2:
///
/// - `sealed`: the JSON of `Vault`, AES-256-GCM under the vault key (256 random bits).
/// - `device`: the vault key wrapped for a P-256 key in this Mac's Secure Enclave (ECDH, HKDF-SHA256, AES-GCM).
/// - `recovery`: the vault key wrapped under the recovery key (HKDF-SHA256, AES-GCM).
///
/// The vault key is never stored in the clear.
struct Envelope: Codable {
    static let formatName = "passpop-vault"
    static let currentVersion = 2

    var format = Envelope.formatName
    var version = Envelope.currentVersion
    var device: DeviceSlot
    var recovery: RecoverySlot
    var sealed: Data
}

struct DeviceSlot: Codable {
    var touchID: Bool
    var keyBlob: Data
    var ephemeralPublicKey: Data
    var wrappedKey: Data
}

struct RecoverySlot: Codable {
    var wrappedKey: Data
}

public struct VaultStore: Sendable {
    public let directory: URL

    /// `PASSPOP_DIR` if set (for tests and trials), else `~/.passpop`.
    public static var defaultDirectory: URL {
        if let override = ProcessInfo.processInfo.environment["PASSPOP_DIR"], !override.isEmpty {
            return URL(fileURLWithPath: override)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".passpop")
    }

    public init(directory: URL = VaultStore.defaultDirectory) {
        self.directory = directory
    }

    public var file: URL { directory.appendingPathComponent("vault") }
    var backup: URL { directory.appendingPathComponent("vault.bak") }

    public var exists: Bool { FileManager.default.fileExists(atPath: file.path) }

    /// Whether the device slot asks for Touch ID. Readable without unlocking.
    public var usesTouchID: Bool {
        get throws { try loadEnvelope().device.touchID }
    }

    // MARK: Create and unlock

    /// Creates an empty vault and returns the recovery key. This is the only time the recovery key exists here.
    public func create(touchID: Bool, keys: DeviceKeys = .secureEnclave) throws -> RecoveryKey {
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return try withLock {
            guard !exists else { throw PasspopError.alreadyInitialized(path: file.path) }
            let vaultKey = SymmetricKey(size: .bits256)
            let recoveryKey = RecoveryKey()
            try save(
                Envelope(
                    device: try Self.makeDeviceSlot(vaultKey: vaultKey, touchID: touchID, keys: keys),
                    recovery: RecoverySlot(
                        wrappedKey: try Self.seal(
                            vaultKey.withUnsafeBytes { Data($0) }, key: Self.recoveryWrapKey(recoveryKey),
                            context: .recovery)),
                    sealed: try Self.sealVault(Vault(), key: vaultKey)))
            return recoveryKey
        }
    }

    /// The vault key, unwrapped by this Mac's device key. This is the step that asks for Touch ID.
    public func unlock(keys: DeviceKeys = .secureEnclave) throws -> SymmetricKey {
        let slot = try loadEnvelope().device
        do {
            let device = try keys.restore(slot.keyBlob)
            let ephemeral = try P256.KeyAgreement.PublicKey(rawRepresentation: slot.ephemeralPublicKey)
            let secret = try device.sharedSecretFromKeyAgreement(with: ephemeral)
            let wrapKey = Self.deviceWrapKey(secret, ephemeral: ephemeral, device: device.publicKey)
            return SymmetricKey(data: try Self.open(slot.wrappedKey, key: wrapKey, context: .device))
        } catch {
            throw PasspopError.deviceUnlockFailed(reason: error.localizedDescription)
        }
    }

    public func unlock(recoveryKey: RecoveryKey) throws -> SymmetricKey {
        let slot = try loadEnvelope().recovery
        do {
            return SymmetricKey(
                data: try Self.open(slot.wrappedKey, key: Self.recoveryWrapKey(recoveryKey), context: .recovery))
        } catch {
            throw PasspopError.wrongRecoveryKey
        }
    }

    // MARK: Read and change

    public func read(key: SymmetricKey) throws -> Vault {
        try Self.openVault(try loadEnvelope().sealed, key: key)
    }

    /// Loads the newest vault, applies `change`, and saves, all under the file lock.
    @discardableResult
    public func update<T>(key: SymmetricKey, _ change: (inout Vault) throws -> T) throws -> T {
        try withLock {
            var envelope = try loadEnvelope()
            var vault = try Self.openVault(envelope.sealed, key: key)
            let result = try change(&vault)
            envelope.sealed = try Self.sealVault(vault, key: key)
            try save(envelope)
            return result
        }
    }

    /// Makes a new device key on this Mac and points the device slot at it.
    public func replaceDeviceSlot(key: SymmetricKey, touchID: Bool, keys: DeviceKeys = .secureEnclave) throws {
        try withLock {
            var envelope = try loadEnvelope()
            // Refuse to wrap a key that does not open the vault.
            _ = try Self.openVault(envelope.sealed, key: key)
            envelope.device = try Self.makeDeviceSlot(vaultKey: key, touchID: touchID, keys: keys)
            try save(envelope)
        }
    }

    // MARK: Files

    private func loadEnvelope() throws -> Envelope {
        guard let data = FileManager.default.contents(atPath: file.path) else {
            throw PasspopError.noVault(path: file.path)
        }
        guard let envelope = try? JSONDecoder().decode(Envelope.self, from: data) else {
            throw PasspopError.damaged
        }
        guard envelope.format == Envelope.formatName, envelope.version == Envelope.currentVersion else {
            throw PasspopError.unsupportedFormat
        }
        return envelope
    }

    /// Writes beside the vault, syncs, then renames over it, so a crash leaves the old file or the new one.
    private func save(_ envelope: Envelope) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(envelope)

        let temporary = directory.appendingPathComponent("vault.tmp")
        try? FileManager.default.removeItem(at: temporary)  // left by an interrupted write
        let descriptor = Darwin.open(temporary.path, O_CREAT | O_WRONLY | O_EXCL, 0o600)
        guard descriptor >= 0 else {
            throw PasspopError.io("cannot write \(temporary.path): \(String(cString: strerror(errno)))")
        }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        try handle.write(contentsOf: data)
        try handle.synchronize()
        try handle.close()

        // shortcut: keeps one previous version, add rotation if one proves too few.
        if exists {
            try? FileManager.default.removeItem(at: backup)
            try FileManager.default.copyItem(at: file, to: backup)
        }
        guard Darwin.rename(temporary.path, file.path) == 0 else {
            throw PasspopError.io("cannot replace \(file.path): \(String(cString: strerror(errno)))")
        }
    }

    /// One writer at a time across the CLI and the app.
    private func withLock<T>(_ body: () throws -> T) throws -> T {
        let descriptor = Darwin.open(directory.appendingPathComponent("lock").path, O_CREAT | O_RDWR, 0o600)
        guard descriptor >= 0 else {
            throw PasspopError.io("cannot lock \(directory.path): \(String(cString: strerror(errno)))")
        }
        defer { Darwin.close(descriptor) }  // closing releases the lock
        guard flock(descriptor, LOCK_EX) == 0 else {
            throw PasspopError.io("cannot lock \(directory.path): \(String(cString: strerror(errno)))")
        }
        return try body()
    }

    // MARK: Crypto

    /// Each sealed box is bound to its role, so one cannot be passed off as another.
    private enum Context: String {
        case vault = "passpop-v2 vault"
        case device = "passpop-v2 device slot"
        case recovery = "passpop-v2 recovery slot"
    }

    private static func seal(_ plaintext: Data, key: SymmetricKey, context: Context) throws -> Data {
        try AES.GCM.seal(plaintext, using: key, authenticating: Data(context.rawValue.utf8)).combined!
    }

    private static func open(_ box: Data, key: SymmetricKey, context: Context) throws -> Data {
        try AES.GCM.open(AES.GCM.SealedBox(combined: box), using: key, authenticating: Data(context.rawValue.utf8))
    }

    private static func sealVault(_ vault: Vault, key: SymmetricKey) throws -> Data {
        try seal(try JSONEncoder().encode(vault), key: key, context: .vault)
    }

    private static func openVault(_ sealed: Data, key: SymmetricKey) throws -> Vault {
        guard let plaintext = try? open(sealed, key: key, context: .vault),
            let vault = try? JSONDecoder().decode(Vault.self, from: plaintext)
        else { throw PasspopError.damaged }
        return vault
    }

    private static func makeDeviceSlot(vaultKey: SymmetricKey, touchID: Bool, keys: DeviceKeys) throws -> DeviceSlot {
        let device = try keys.create(touchID)
        // Wrapping needs only the device key's public half, so it never asks for Touch ID.
        let ephemeral = P256.KeyAgreement.PrivateKey()
        let secret = try ephemeral.sharedSecretFromKeyAgreement(with: device.publicKey)
        let wrapKey = deviceWrapKey(secret, ephemeral: ephemeral.publicKey, device: device.publicKey)
        return DeviceSlot(
            touchID: touchID,
            keyBlob: device.blob,
            ephemeralPublicKey: ephemeral.publicKey.rawRepresentation,
            wrappedKey: try seal(vaultKey.withUnsafeBytes { Data($0) }, key: wrapKey, context: .device))
    }

    private static func deviceWrapKey(
        _ secret: SharedSecret, ephemeral: P256.KeyAgreement.PublicKey, device: P256.KeyAgreement.PublicKey
    ) -> SymmetricKey {
        secret.hkdfDerivedSymmetricKey(
            using: SHA256.self, salt: Data(),
            sharedInfo: Data(Context.device.rawValue.utf8) + ephemeral.rawRepresentation + device.rawRepresentation,
            outputByteCount: 32)
    }

    private static func recoveryWrapKey(_ recoveryKey: RecoveryKey) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: recoveryKey.bytes),
            info: Data(Context.recovery.rawValue.utf8), outputByteCount: 32)
    }
}
