import XCTest
@testable import Env

@MainActor
final class EnvTests: XCTestCase {
    func testSearchHandlerStackAndModalBlocking() {
        let appPath = AppPath()
        let firstID = UUID()
        let secondID = UUID()
        let modalID = UUID()
        var triggered: [String] = []

        XCTAssertFalse(appPath.canSearch)
        appPath.registerSearch(id: firstID) { triggered.append("first") }
        XCTAssertTrue(appPath.canSearch)

        appPath.registerSearch(id: secondID) { triggered.append("second") }
        appPath.triggerSearch()
        XCTAssertEqual(triggered, ["second"])

        // Unregistering the older screen does not clear the newer active screen.
        appPath.unregisterSearch(id: firstID)
        XCTAssertTrue(appPath.canSearch)
        appPath.triggerSearch()
        XCTAssertEqual(triggered, ["second", "second"])

        // Presented sheets or modal blockers disable search triggering.
        appPath.presentedSheet = .newMemo
        XCTAssertFalse(appPath.canSearch)
        appPath.triggerSearch()
        XCTAssertEqual(triggered, ["second", "second"])
        appPath.presentedSheet = nil
        XCTAssertTrue(appPath.canSearch)

        appPath.beginModal(id: modalID)
        XCTAssertTrue(appPath.isModalPresented)
        XCTAssertFalse(appPath.canSearch)
        appPath.triggerSearch()
        XCTAssertEqual(triggered, ["second", "second"])

        appPath.endModal(id: modalID)
        XCTAssertFalse(appPath.isModalPresented)
        XCTAssertTrue(appPath.canSearch)

        appPath.unregisterSearch(id: secondID)
        XCTAssertFalse(appPath.canSearch)
    }
}
