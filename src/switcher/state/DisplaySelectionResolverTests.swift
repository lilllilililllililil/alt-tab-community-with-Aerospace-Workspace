import XCTest

final class DisplaySelectionResolverTests: XCTestCase {
    func testConnectedSelectionWins() {
        XCTAssertEqual(DisplaySelectionResolver.preferredUuid("studio", ["built-in", "studio"], "built-in"), "studio")
    }

    func testDisconnectedSelectionUsesConnectedFallback() {
        XCTAssertEqual(DisplaySelectionResolver.preferredUuid("studio", ["built-in", "projector"], "projector"), "projector")
    }

    func testUnavailableFallbackUsesFirstConnectedDisplay() {
        XCTAssertEqual(DisplaySelectionResolver.preferredUuid("studio", ["built-in", "projector"], "missing"), "built-in")
    }

    func testNoConnectedDisplayReturnsNil() {
        XCTAssertNil(DisplaySelectionResolver.preferredUuid("studio", [], "built-in"))
    }

    func testNothingRecordedUsesActiveDisplay() {
        XCTAssertEqual(DisplaySelectionResolver.preferredUuid(nil, ["built-in", "studio"], "studio"), "studio")
    }

    func testFocusRightAfterClickIsNotActivity() {
        XCTAssertFalse(DisplaySelectionResolver.focusIsActivity(secondsSinceClick: 0.2))
    }

    func testFocusLongAfterClickIsActivity() {
        XCTAssertTrue(DisplaySelectionResolver.focusIsActivity(secondsSinceClick: 5))
    }
}
