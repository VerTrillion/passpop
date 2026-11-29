import Foundation

public enum PasspopError: Error, LocalizedError, Equatable {
    case noVault(path: String)
    case alreadyInitialized(path: String)
    case unsupportedFormat
    case noSecureEnclave
    case deviceUnlockFailed(reason: String)
    case wrongRecoveryKey
    case badRecoveryKey
    case damaged
    case noSuchService(String)
    case noSuchAccount(service: String, account: String)
    case ambiguous(service: String, accounts: [String])
    case exists(service: String, account: String)
    case invalid(String)
    case io(String)

    public var errorDescription: String? {
        switch self {
        case .noVault(let path):
            "no vault at \(path). Run `passpop init` first."
        case .alreadyInitialized(let path):
            "a vault already exists at \(path). Move it away to start over."
        case .unsupportedFormat:
            "this vault was written by a newer or different version of passpop."
        case .noSecureEnclave:
            "this Mac has no usable Secure Enclave."
        case .deviceUnlockFailed(let reason):
            "could not unlock with this Mac (\(reason)). On a new or wiped Mac run `passpop recover`."
        case .wrongRecoveryKey:
            "that recovery key does not open this vault."
        case .badRecoveryKey:
            "a recovery key is 64 characters, 0-9 and a-f. Spaces and dashes are ignored."
        case .damaged:
            "the vault file is damaged or was modified. The previous version is in `vault.bak`."
        case .noSuchService(let service):
            "no service named '\(service)'."
        case .noSuchAccount(let service, let account):
            "'\(service)' has no account '\(account)'."
        case .ambiguous(let service, let accounts):
            "'\(service)' has \(accounts.count) accounts. Name one: \(accounts.joined(separator: ", "))"
        case .exists(let service, let account):
            "'\(service)' already has the account '\(account)'. Use `passpop edit` to change its password."
        case .invalid(let message), .io(let message):
            message
        }
    }
}
