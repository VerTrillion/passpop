import CryptoKit
import Foundation
import LocalAuthentication
import Security

/// The key that guards the device slot. In the app it lives in the Secure Enclave; tests use a software key.
public protocol DeviceKey {
    /// What the vault file stores. For a Secure Enclave key, only this Mac's chip can use it.
    var blob: Data { get }
    var publicKey: P256.KeyAgreement.PublicKey { get }
    func sharedSecretFromKeyAgreement(with publicKeyShare: P256.KeyAgreement.PublicKey) throws -> SharedSecret
}

extension SecureEnclave.P256.KeyAgreement.PrivateKey: DeviceKey {
    public var blob: Data { dataRepresentation }
}

/// Where device keys come from.
public struct DeviceKeys: Sendable {
    public var create: @Sendable (_ touchID: Bool) throws -> any DeviceKey
    public var restore: @Sendable (_ blob: Data) throws -> any DeviceKey

    public init(
        create: @escaping @Sendable (_ touchID: Bool) throws -> any DeviceKey,
        restore: @escaping @Sendable (_ blob: Data) throws -> any DeviceKey
    ) {
        self.create = create
        self.restore = restore
    }

    public static let secureEnclave = DeviceKeys(
        create: { touchID in
            guard SecureEnclave.isAvailable else { throw PasspopError.noSecureEnclave }
            var flags: SecAccessControlCreateFlags = [.privateKeyUsage]
            // .userPresence is Touch ID with the login password as fallback; it survives fingerprint changes.
            if touchID { flags.insert(.userPresence) }
            var error: Unmanaged<CFError>?
            guard let access = SecAccessControlCreateWithFlags(
                nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, flags, &error)
            else {
                throw PasspopError.io("cannot create access control: \(String(describing: error?.takeRetainedValue()))")
            }
            return try SecureEnclave.P256.KeyAgreement.PrivateKey(accessControl: access)
        },
        restore: { blob in
            let context = LAContext()
            context.localizedReason = "unlock your passwords"
            return try SecureEnclave.P256.KeyAgreement.PrivateKey(
                dataRepresentation: blob, authenticationContext: context)
        })
}

/// 256 random bits shown once at `init`. The owner keeps it offline; it is never written to disk.
public struct RecoveryKey: Equatable, Sendable {
    let bytes: Data

    public init() {
        bytes = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
    }

    /// Accepts the formatted text in any case, with or without spaces and dashes.
    public init(parsing text: String) throws {
        let hex = Array(text.filter { !$0.isWhitespace && $0 != "-" })
        guard hex.count == 64, hex.allSatisfy({ $0.isASCII && $0.isHexDigit }) else {
            throw PasspopError.badRecoveryKey
        }
        bytes = Data(stride(from: 0, to: hex.count, by: 2).map { UInt8(String(hex[$0...$0 + 1]), radix: 16)! })
    }

    /// Sixteen groups of four on one line, so it pastes back as one line.
    public var formatted: String {
        let hex = Array(bytes.map { String(format: "%02x", $0) }.joined())
        return stride(from: 0, to: hex.count, by: 4).map { String(hex[$0..<$0 + 4]) }.joined(separator: "-")
    }
}

public enum PasswordGenerator {
    static let classes = ["abcdefghijklmnopqrstuvwxyz", "ABCDEFGHIJKLMNOPQRSTUVWXYZ", "0123456789", "!@#$%^&*-_=+"]
        .map { Array($0) }
    public static let lengths = 8...128

    /// A random password with at least one character of each class. `randomElement` draws from the system CSPRNG.
    public static func generate(length: Int = 20) throws -> String {
        guard lengths.contains(length) else {
            throw PasspopError.invalid("password length must be \(lengths.lowerBound) to \(lengths.upperBound).")
        }
        let all = classes.flatMap { $0 }
        while true {
            let candidate = (0..<length).map { _ in all.randomElement()! }
            if classes.allSatisfy({ oneClass in candidate.contains { oneClass.contains($0) } }) {
                return String(candidate)
            }
        }
    }
}
