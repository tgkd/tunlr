import Foundation
import Network
import NIOCore

enum ConnectionState: Sendable, Equatable {
    case disconnected
    case connecting
    case connected
    case reconnecting
}

enum SSHSessionEndReason: Sendable, Equatable {
    case userDisconnect
    case remoteExit(RemoteExit)
    case backgroundExpiration
    case transportLoss(String?)
    case unknown

    enum RemoteExit: Sendable, Equatable {
        case status(Int)
        case signal(String)
    }
}

enum SSHConnectionFailureKind: Sendable, Equatable {
    case dns
    case refused
    case timeout
    case offline
    case authentication
    case unsupportedKey
    case hostKeyChanged
    case unknown

    var isRetryable: Bool {
        switch self {
        case .dns, .refused, .timeout, .offline:
            return true
        case .authentication, .unsupportedKey, .hostKeyChanged, .unknown:
            return false
        }
    }
}

struct SSHConnectionErrorPresentation: Sendable, Equatable {
    let kind: SSHConnectionFailureKind
    let title: String
    let message: String
    let nextStep: String
    let isRetryable: Bool

    var detail: String { message + " " + nextStep }

    init(kind: SSHConnectionFailureKind) {
        self.kind = kind
        self.isRetryable = kind.isRetryable
        switch kind {
        case .dns:
            title = "Host Not Found"
            message = "The server name could not be resolved."
            nextStep = "Check the hostname and your network connection, then try again."
        case .refused:
            title = "Connection Refused"
            message = "The server refused the connection."
            nextStep = "Check that SSH is running on the selected port, then try again."
        case .timeout:
            title = "Connection Timed Out"
            message = "The server did not respond in time."
            nextStep = "Check your network connection and the server address, then try again."
        case .offline:
            title = "You're Offline"
            message = "No network connection is available."
            nextStep = "Reconnect to Wi-Fi or cellular data, then try again."
        case .authentication:
            title = "Authentication Failed"
            message = "The server rejected the login."
            nextStep = "Check your username, password, or key, then try again."
        case .unsupportedKey:
            title = "Unsupported Key"
            message = "The selected key type is not supported."
            nextStep = "Use an Ed25519 or ECDSA P-256 key, or choose another authentication method."
        case .hostKeyChanged:
            title = "Host Key Changed"
            message = "The server presented a different host key than the one previously trusted."
            nextStep = "Verify the server's fingerprint before trusting the new key, then try again."
        case .unknown:
            title = "Connection Failed"
            message = "The connection could not be completed."
            nextStep = "Check your settings and network connection, then try again."
        }
    }

    init(error: Error) {
        self.init(kind: Self.classify(error))
    }

    static func presentation(for error: Error) -> SSHConnectionErrorPresentation {
        SSHConnectionErrorPresentation(error: error)
    }

    static func classify(_ error: Error) -> SSHConnectionFailureKind {
        classify(error, depth: 0)
    }

    private static func classify(_ error: Error, depth: Int) -> SSHConnectionFailureKind {
        if let sessionError = error as? SSHSessionError {
            switch sessionError {
            case .authenticationFailed:
                return .authentication
            case .unsupportedKeyType:
                return .unsupportedKey
            case .notConnected, .alreadyConnected, .noActiveShell:
                break
            }
        }

        if let hostKeyError = error as? HostKeyVerificationError {
            switch hostKeyError {
            case .mismatch:
                return .hostKeyChanged
            }
        }

        if let keychainError = error as? KeychainKeyManager.KeychainKeyError {
            switch keychainError {
            case .unsupportedKeyType, .invalidPEMFormat, .invalidKeyData:
                return .unsupportedKey
            case .passphraseRequired, .decryptionFailed, .keyNotFound, .keychainError:
                return .authentication
            }
        }

        if let secureEnclaveError = error as? SecureEnclaveKeyManager.SecureEnclaveError {
            switch secureEnclaveError {
            case .secureEnclaveNotAvailable, .keyNotFound, .keychainError, .invalidKeyData:
                return .authentication
            }
        }

        if let importedKeyError = error as? ImportedKeyAuthenticator.ImportedKeyError {
            switch importedKeyError {
            case .unsupportedKeyType:
                return .unsupportedKey
            case .signingFailed:
                return .authentication
            }
        }

        if let biometricError = error as? BiometricPolicy.BiometricError {
            switch biometricError {
            case .biometryNotAvailable, .biometryLockout, .userCancelled, .authenticationFailed, .systemError:
                return .authentication
            }
        }

        if let nwError = error as? NWError {
            switch nwError {
            case .dns:
                return .dns
            case .posix(let code):
                return classifyPOSIX(Int(code.rawValue))
            case .tls:
                return .unknown
            default:
                return .unknown
            }
        }

        if let channelError = error as? ChannelError, case .connectTimeout = channelError {
            return .timeout
        }

        let nsError = error as NSError
        switch nsError.domain {
        case NSPOSIXErrorDomain:
            return classifyPOSIX(nsError.code)
        case NSURLErrorDomain:
            return classifyURLError(nsError.code)
        default:
            break
        }

        if depth < 3,
           let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? Error {
            let underlyingKind = classify(underlying, depth: depth + 1)
            if underlyingKind != .unknown {
                return underlyingKind
            }
        }

        return .unknown
    }

    private static func classifyPOSIX(_ code: Int) -> SSHConnectionFailureKind {
        switch code {
        case Int(ECONNREFUSED):
            return .refused
        case Int(ETIMEDOUT):
            return .timeout
        case Int(ENETDOWN), Int(ENETUNREACH), Int(EHOSTUNREACH), Int(EHOSTDOWN),
             Int(ENOTCONN), Int(EADDRNOTAVAIL), Int(ECONNRESET), Int(ECONNABORTED), Int(EPIPE):
            return .offline
        default:
            return .unknown
        }
    }

    private static func classifyURLError(_ code: Int) -> SSHConnectionFailureKind {
        switch code {
        case NSURLErrorCannotFindHost:
            return .dns
        case NSURLErrorCannotConnectToHost:
            return .refused
        case NSURLErrorTimedOut:
            return .timeout
        case NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost,
             NSURLErrorDataNotAllowed, NSURLErrorInternationalRoamingOff:
            return .offline
        default:
            return .unknown
        }
    }
}
