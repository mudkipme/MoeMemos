import Foundation
import XCTest
@testable import Env

private final class MockAuthenticator: AppLockAuthenticating, @unchecked Sendable {
    var biometry: AppLockBiometry
    var nextResult: AppLockAuthResult
    private(set) var authenticateCalls: [String] = []
    var onAuthenticate: (() -> Void)?

    init(biometry: AppLockBiometry = .faceID, nextResult: AppLockAuthResult = .success) {
        self.biometry = biometry
        self.nextResult = nextResult
    }

    func availableBiometry() -> AppLockBiometry {
        biometry
    }

    func authenticate(reason: String) async -> AppLockAuthResult {
        authenticateCalls.append(reason)
        onAuthenticate?()
        return nextResult
    }
}

private final class MutableClock: @unchecked Sendable {
    var current: Date
    init(_ date: Date = Date(timeIntervalSince1970: 1_000_000)) {
        self.current = date
    }
    func advance(by seconds: TimeInterval) {
        current = current.addingTimeInterval(seconds)
    }
}

@MainActor
final class AppLockManagerTests: XCTestCase {
    private func makeDefaults() throws -> (UserDefaults, String) {
        let suiteName = "AppLockManagerTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        addTeardownBlock {
            UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
        }
        return (defaults, suiteName)
    }

    func testColdLaunchStartsLockedWhenEnabledPersisted() async throws {
        let (defaults, _) = try makeDefaults()
        let auth = MockAuthenticator(biometry: .faceID, nextResult: .success)
        let manager1 = AppLockManager(defaults: defaults, authenticator: auth)
        XCTAssertFalse(manager1.isEnabled)
        XCTAssertFalse(manager1.isLocked)

        let enableResult = await manager1.setEnabled(true, reason: "Enable")
        XCTAssertEqual(enableResult, .success)
        XCTAssertTrue(manager1.isEnabled)
        XCTAssertFalse(manager1.isLocked)

        let manager2 = AppLockManager(defaults: defaults, authenticator: auth)
        XCTAssertTrue(manager2.isEnabled)
        XCTAssertTrue(manager2.isLocked)
        XCTAssertTrue(manager2.shouldCoverContent)
    }

    func testToggleOnRequiresAuthenticationAndPersistsOnlyOnSuccess() async throws {
        let (defaults, _) = try makeDefaults()
        let auth = MockAuthenticator(biometry: .touchID, nextResult: .cancelled)
        let manager = AppLockManager(defaults: defaults, authenticator: auth)

        let cancelResult = await manager.setEnabled(true, reason: "Enable")
        XCTAssertEqual(cancelResult, .cancelled)
        XCTAssertFalse(manager.isEnabled)

        auth.nextResult = .unavailable
        auth.biometry = .unavailable
        let unavailableResult = await manager.setEnabled(true, reason: "Enable")
        XCTAssertEqual(unavailableResult, .unavailable)
        XCTAssertFalse(manager.isEnabled)

        auth.biometry = .touchID
        auth.nextResult = .success
        let successResult = await manager.setEnabled(true, reason: "Enable")
        XCTAssertEqual(successResult, .success)
        XCTAssertTrue(manager.isEnabled)
    }

    func testToggleOffRequiresAuthenticationUnlessUnavailable() async throws {
        let (defaults, _) = try makeDefaults()
        let auth = MockAuthenticator(biometry: .faceID, nextResult: .success)
        let manager = AppLockManager(defaults: defaults, authenticator: auth)
        _ = await manager.setEnabled(true, reason: "Enable")

        auth.nextResult = .cancelled
        let cancelResult = await manager.setEnabled(false, reason: "Disable")
        XCTAssertEqual(cancelResult, .cancelled)
        XCTAssertTrue(manager.isEnabled)

        auth.nextResult = .unavailable
        let unavailableResult = await manager.setEnabled(false, reason: "Disable")
        XCTAssertEqual(unavailableResult, .success)
        XCTAssertFalse(manager.isEnabled)
    }

    func testTransientInactiveShowsPrivacyShieldWithoutLocking() async throws {
        let (defaults, _) = try makeDefaults()
        let auth = MockAuthenticator(biometry: .faceID, nextResult: .success)
        let manager = AppLockManager(defaults: defaults, authenticator: auth)
        _ = await manager.setEnabled(true, reason: "Enable")

        manager.handleSceneWillResignActive()
        XCTAssertTrue(manager.isPrivacyShieldVisible)
        XCTAssertTrue(manager.shouldCoverContent)
        XCTAssertFalse(manager.isLocked)

        manager.handleSceneDidBecomeActive(unlockReason: "Unlock")
        XCTAssertFalse(manager.isPrivacyShieldVisible)
        XCTAssertFalse(manager.shouldCoverContent)
        XCTAssertFalse(manager.isLocked)
        XCTAssertEqual(auth.authenticateCalls.count, 1)
    }

    func testImmediateTimeoutLocksOnBackground() async throws {
        let (defaults, _) = try makeDefaults()
        let auth = MockAuthenticator(biometry: .faceID, nextResult: .success)
        let manager = AppLockManager(defaults: defaults, authenticator: auth)
        _ = await manager.setEnabled(true, reason: "Enable")
        manager.timeout = .immediately

        manager.handleSceneWillResignActive()
        manager.handleSceneDidEnterBackground()

        XCTAssertTrue(manager.isLocked)
        XCTAssertTrue(manager.shouldCoverContent)
    }

    func testDelayedTimeoutOnlyLocksAfterElapsedInterval() async throws {
        let (defaults, _) = try makeDefaults()
        let clock = MutableClock()
        let auth = MockAuthenticator(biometry: .faceID, nextResult: .cancelled)
        let manager = AppLockManager(defaults: defaults, authenticator: auth, now: { clock.current })
        auth.nextResult = .success
        _ = await manager.setEnabled(true, reason: "Enable")
        manager.timeout = .oneMinute

        manager.handleSceneWillResignActive()
        manager.handleSceneDidEnterBackground()
        XCTAssertFalse(manager.isLocked)
        XCTAssertTrue(manager.isPrivacyShieldVisible)

        clock.advance(by: 30)
        manager.handleSceneDidBecomeActive(unlockReason: "Unlock")
        XCTAssertFalse(manager.isLocked)
        XCTAssertFalse(manager.isPrivacyShieldVisible)

        manager.handleSceneWillResignActive()
        manager.handleSceneDidEnterBackground()
        clock.advance(by: 60)
        auth.nextResult = .cancelled
        manager.handleSceneDidBecomeActive(unlockReason: "Unlock")
        XCTAssertTrue(manager.isLocked)
        XCTAssertFalse(manager.isPrivacyShieldVisible)
        XCTAssertTrue(manager.shouldCoverContent)
    }

    func testFailedOrCancelledUnlockDoesNotAutoLoopOnReactivation() async throws {
        let (defaults, _) = try makeDefaults()
        let auth = MockAuthenticator(biometry: .faceID, nextResult: .success)
        let manager = AppLockManager(defaults: defaults, authenticator: auth)
        _ = await manager.setEnabled(true, reason: "Enable")

        manager.handleSceneDidEnterBackground()
        XCTAssertTrue(manager.isLocked)

        auth.nextResult = .cancelled
        let firstTask = manager.handleSceneDidBecomeActive(unlockReason: "Unlock")
        await firstTask?.value
        XCTAssertEqual(auth.authenticateCalls.count, 2)
        XCTAssertTrue(manager.isLocked)

        let secondTask = manager.handleSceneDidBecomeActive(unlockReason: "Unlock")
        XCTAssertNil(secondTask)
        XCTAssertEqual(auth.authenticateCalls.count, 2)

        manager.handleSceneDidEnterBackground()
        auth.nextResult = .success
        let thirdTask = manager.handleSceneDidBecomeActive(unlockReason: "Unlock")
        await thirdTask?.value
        XCTAssertEqual(auth.authenticateCalls.count, 3)
        XCTAssertFalse(manager.isLocked)
    }

    func testUnlockDisablesLockWhenDeviceAuthBecomesUnavailable() async throws {
        let (defaults, _) = try makeDefaults()
        let auth = MockAuthenticator(biometry: .faceID, nextResult: .success)
        let manager = AppLockManager(defaults: defaults, authenticator: auth)
        _ = await manager.setEnabled(true, reason: "Enable")

        manager.handleSceneDidEnterBackground()
        XCTAssertTrue(manager.isLocked)

        auth.biometry = .unavailable
        auth.nextResult = .unavailable
        let result = await manager.unlock(reason: "Unlock")
        XCTAssertEqual(result, .unavailable)
        XCTAssertFalse(manager.isEnabled)
        XCTAssertFalse(manager.isLocked)
    }
}
