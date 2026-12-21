import Foundation
import LocalAuthentication
import Observation
import FactoryKit

public enum AppLockTimeout: Int, CaseIterable, Identifiable, Sendable {
    case immediately = 0
    case oneMinute = 60
    case fiveMinutes = 300
    case fifteenMinutes = 900
    case oneHour = 3600

    public var id: Int { rawValue }

    public var interval: TimeInterval {
        TimeInterval(rawValue)
    }
}

public enum AppLockBiometry: Equatable, Sendable {
    case faceID
    case touchID
    case opticID
    case passcode
    case unavailable

    public var isAvailable: Bool {
        self != .unavailable
    }

    public var systemImage: String {
        switch self {
        case .faceID:
            return "faceid"
        case .touchID:
            return "touchid"
        case .opticID:
            return "opticid"
        case .passcode, .unavailable:
            return "lock"
        }
    }
}

public enum AppLockAuthResult: Equatable, Sendable {
    case success
    case cancelled
    case unavailable
    case failed(String)
}

public protocol AppLockAuthenticating: Sendable {
    func availableBiometry() -> AppLockBiometry
    func authenticate(reason: String) async -> AppLockAuthResult
}

public struct LocalAuthenticationAuthenticator: AppLockAuthenticating {
    public init() {}

    public func availableBiometry() -> AppLockBiometry {
        let context = LAContext()
        var deviceAuthError: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &deviceAuthError) else {
            return .unavailable
        }

        var biometryError: NSError?
        let canEvaluateBiometrics = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &biometryError)
        let isBiometryLockout = (biometryError as? LAError)?.code == .biometryLockout

        if canEvaluateBiometrics || isBiometryLockout {
            switch context.biometryType {
            case .faceID:
                return .faceID
            case .touchID:
                return .touchID
            case .opticID:
                return .opticID
            case .none:
                return .passcode
            @unknown default:
                return .passcode
            }
        }

        return .passcode
    }

    public func authenticate(reason: String) async -> AppLockAuthResult {
        let context = LAContext()
        var authError: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &authError) else {
            return .unavailable
        }

        do {
            let authenticated = try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
            return authenticated ? .success : .cancelled
        } catch let error as LAError {
            switch error.code {
            case .userCancel, .appCancel, .systemCancel, .userFallback:
                return .cancelled
            case .passcodeNotSet, .biometryNotAvailable, .biometryNotEnrolled:
                return .unavailable
            default:
                return .failed(error.localizedDescription)
            }
        } catch {
            return .failed(error.localizedDescription)
        }
    }
}

@MainActor
@Observable
public final class AppLockManager {
    private static let enabledStorageKey = "moememos.app-lock.enabled"
    private static let timeoutStorageKey = "moememos.app-lock.timeout"

    public private(set) var isEnabled: Bool {
        didSet {
            defaults.set(isEnabled, forKey: Self.enabledStorageKey)
            notifyCoverStateObservers()
        }
    }

    public var timeout: AppLockTimeout {
        didSet {
            defaults.set(timeout.rawValue, forKey: Self.timeoutStorageKey)
        }
    }

    public private(set) var isLocked: Bool {
        didSet {
            notifyCoverStateObservers()
        }
    }

    public private(set) var isPrivacyShieldVisible: Bool = false {
        didSet {
            notifyCoverStateObservers()
        }
    }

    public private(set) var isAuthenticating: Bool = false
    public private(set) var biometry: AppLockBiometry
    public var errorMessage: String?

    public var isLockScreenVisible: Bool {
        isEnabled && isLocked
    }

    public var shouldCoverContent: Bool {
        isEnabled && (isLocked || isPrivacyShieldVisible)
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let authenticator: any AppLockAuthenticating
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private var backgroundedAt: Date?
    @ObservationIgnored private var shouldAutoAuthenticateOnActive: Bool
    @ObservationIgnored private var coverStateObservers: [UUID: @MainActor () -> Void] = [:]

    public init(
        defaults: UserDefaults = .standard,
        authenticator: any AppLockAuthenticating = LocalAuthenticationAuthenticator(),
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.defaults = defaults
        self.authenticator = authenticator
        self.now = now

        let savedEnabled = defaults.bool(forKey: Self.enabledStorageKey)
        let savedTimeoutRaw = defaults.object(forKey: Self.timeoutStorageKey) as? Int
        self.isEnabled = savedEnabled
        self.timeout = savedTimeoutRaw.flatMap(AppLockTimeout.init(rawValue:)) ?? .immediately
        self.isLocked = savedEnabled
        self.shouldAutoAuthenticateOnActive = savedEnabled
        self.biometry = authenticator.availableBiometry()
    }

    @discardableResult
    public func addCoverStateObserver(_ observer: @escaping @MainActor () -> Void) -> UUID {
        let id = UUID()
        coverStateObservers[id] = observer
        return id
    }

    public func removeCoverStateObserver(_ id: UUID) {
        coverStateObservers.removeValue(forKey: id)
    }

    public func refreshBiometry() {
        biometry = authenticator.availableBiometry()
    }

    public func setEnabled(_ enable: Bool, reason: String) async -> AppLockAuthResult {
        guard enable != isEnabled else {
            return .success
        }
        guard !isAuthenticating else {
            return .cancelled
        }

        refreshBiometry()

        if enable && !biometry.isAvailable {
            return .unavailable
        }

        isAuthenticating = true
        let result = await authenticator.authenticate(reason: reason)
        isAuthenticating = false
        refreshBiometry()

        switch result {
        case .success:
            applyEnabled(enable)
            return .success
        case .unavailable where !enable:
            applyEnabled(false)
            return .success
        case .cancelled, .unavailable, .failed:
            return result
        }
    }

    public func handleSceneWillResignActive() {
        guard isEnabled else { return }
        if !isAuthenticating {
            isPrivacyShieldVisible = true
        }
    }

    public func handleSceneDidEnterBackground() {
        guard isEnabled else { return }
        isPrivacyShieldVisible = true

        if isLocked {
            shouldAutoAuthenticateOnActive = true
            return
        }

        if timeout == .immediately {
            isLocked = true
            shouldAutoAuthenticateOnActive = true
            backgroundedAt = nil
        } else if backgroundedAt == nil {
            backgroundedAt = now()
        }
    }

    @discardableResult
    public func handleSceneDidBecomeActive(unlockReason: String) -> Task<Void, Never>? {
        refreshBiometry()

        guard isEnabled else {
            isPrivacyShieldVisible = false
            backgroundedAt = nil
            return nil
        }

        if !isLocked, let backgroundedAt {
            if now().timeIntervalSince(backgroundedAt) >= timeout.interval {
                isLocked = true
                shouldAutoAuthenticateOnActive = true
            }
        }
        backgroundedAt = nil
        isPrivacyShieldVisible = false

        if isLocked && shouldAutoAuthenticateOnActive && !isAuthenticating {
            shouldAutoAuthenticateOnActive = false
            return Task { [weak self] in
                await self?.unlock(reason: unlockReason)
            }
        }
        return nil
    }

    @discardableResult
    public func unlock(reason: String) async -> AppLockAuthResult {
        guard isEnabled && isLocked else {
            return .success
        }
        guard !isAuthenticating else {
            return .cancelled
        }

        errorMessage = nil
        isAuthenticating = true
        let result = await authenticator.authenticate(reason: reason)
        isAuthenticating = false
        refreshBiometry()

        switch result {
        case .success:
            isLocked = false
            isPrivacyShieldVisible = false
            shouldAutoAuthenticateOnActive = false
            errorMessage = nil
        case .unavailable:
            applyEnabled(false)
        case .cancelled:
            errorMessage = nil
        case .failed(let message):
            errorMessage = message
        }

        return result
    }

    private func applyEnabled(_ enable: Bool) {
        isEnabled = enable
        isLocked = false
        isPrivacyShieldVisible = false
        backgroundedAt = nil
        shouldAutoAuthenticateOnActive = false
        errorMessage = nil
    }

    private func notifyCoverStateObservers() {
        for observer in coverStateObservers.values {
            observer()
        }
    }
}

public extension Container {
    @MainActor
    var appLockManager: Factory<AppLockManager> {
        self { @MainActor in
            AppLockManager()
        }.shared
    }
}
