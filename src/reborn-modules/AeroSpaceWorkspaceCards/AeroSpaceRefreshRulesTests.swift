import XCTest

final class AeroSpaceRefreshRulesTests: XCTestCase {
    private let listed: [CGWindowID: String] = [10: "1", 20: "2"]

    func testClosingAListedWindowNeedsRefresh() {
        XCTAssertTrue(AeroSpaceRefreshRules.needsRefresh(closed: 10, listed: listed))
        XCTAssertTrue(AeroSpaceRefreshRules.needsRefresh(closed: 20, listed: listed))
    }

    func testClosingAMenuOrTooltipDoesNotNeedRefresh() {
        XCTAssertFalse(AeroSpaceRefreshRules.needsRefresh(closed: 30, listed: listed))
    }

    func testNothingNeedsRefreshWhileAeroSpaceSleeps() {
        XCTAssertFalse(AeroSpaceRefreshRules.needsRefresh(closed: 10, listed: [:]))
    }

    func testRestartsStopAfterFiveFailuresInARow() {
        var breaker = SubscriptionCircuitBreaker()
        XCTAssertEqual((1...6).map { _ in breaker.recordFailure() }, [2, 5, 15, 30, nil, nil])
        XCTAssertEqual(breaker.failureCount, 6)
    }

    func testAnEventStartsTheCountAgain() {
        var breaker = SubscriptionCircuitBreaker()
        for _ in 1...4 { XCTAssertNotNil(breaker.recordFailure()) }
        breaker.reset()
        XCTAssertEqual(breaker.failureCount, 0)
        XCTAssertEqual((1...5).map { _ in breaker.recordFailure() }, [2, 5, 15, 30, nil])
    }
}
