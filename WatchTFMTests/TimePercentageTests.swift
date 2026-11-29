import XCTest
@testable import WatchTFM

/// `calculateTimePercentage` solo mira hora/minuto/segundo, compara con la hora actual
/// y devuelve el progreso en [0, 1].
final class TimePercentageTests: XCTestCase {

    private let now = TestHelpers.nowTimeOfDay

    override func setUpWithError() throws {
        try TestHelpers.skipIfNearMidnight()
    }

    func testHalfway() {
        XCTAssertEqual(calculateTimePercentage(initial: now(-30), end: now(30)), 0.5, accuracy: 0.01)
    }

    func testQuarter() {
        XCTAssertEqual(calculateTimePercentage(initial: now(-15), end: now(45)), 0.25, accuracy: 0.01)
    }

    func testNotStartedYetIsZero() {
        XCTAssertEqual(calculateTimePercentage(initial: now(10), end: now(20)), 0)
    }

    func testAlreadyFinishedIsCappedAtOne() {
        XCTAssertEqual(calculateTimePercentage(initial: now(-20), end: now(-10)), 1.0)
    }

    func testEndBeforeStartIsZero() {
        XCTAssertEqual(calculateTimePercentage(initial: now(-10), end: now(-20)), 0)
    }

    func testZeroDurationIsZero() {
        XCTAssertEqual(calculateTimePercentage(initial: now(-10), end: now(-10)), 0)
    }

    func testIgnoresTheDayPart() {
        // Una tarea guardada con fecha de 2000 o con fecha real da el mismo resultado.
        let realStart = Date().addingTimeInterval(-30 * 60)
        let realEnd = Date().addingTimeInterval(30 * 60)
        let normalized = calculateTimePercentage(initial: now(-30), end: now(30))
        XCTAssertEqual(calculateTimePercentage(initial: realStart, end: realEnd), normalized, accuracy: 0.01)
    }

    func testResultAlwaysInRange() {
        for (s, e) in [(-120, -60), (-60, 60), (60, 120), (-1, 1), (0, 1)] {
            let p = calculateTimePercentage(initial: now(s), end: now(e))
            XCTAssertGreaterThanOrEqual(p, 0)
            XCTAssertLessThanOrEqual(p, 1)
        }
    }
}
