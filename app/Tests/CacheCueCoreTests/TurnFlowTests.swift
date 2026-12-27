import XCTest
@testable import CacheCueCore

final class TurnFlowTests: XCTestCase {
    func testCacheReadsAreMostOfTheTokensAndLittleOfTheCost() throws {
        // Opus 4.8 reads at a tenth of the base price; an hour's cache writes at twice it.
        let flow = try XCTUnwrap(TurnFlow(
            turn: .init(read: 90_000, write: 5_000, input: 1_000, output: 4_000),
            modelID: "claude-opus-4-8", lifetime: 3600))
        XCTAssertEqual(flow.tokens, [90_000, 6_000, 4_000])
        XCTAssertEqual(flow.tokenShares[0], 0.9, accuracy: 0.0001)
        // 9k, 11k and 20k of base-priced tokens.
        XCTAssertEqual(flow.costShares[0], 9.0 / 40, accuracy: 0.0001)
        XCTAssertEqual(flow.costShares[1], 11.0 / 40, accuracy: 0.0001)
        XCTAssertEqual(flow.costShares[2], 20.0 / 40, accuracy: 0.0001)
    }

    func testAFiveMinuteCacheWritesForLess() throws {
        let flow = try XCTUnwrap(TurnFlow(
            turn: .init(read: 0, write: 8_000, input: 0, output: 2_000), modelID: nil, lifetime: 300))
        // 8k × 1.25 against 2k × 5.
        XCTAssertEqual(flow.costShares[1], 0.5, accuracy: 0.0001)
    }

    func testATurnWithNoTokensHasNothingToDraw() {
        XCTAssertNil(TurnFlow(turn: .init(read: 0, write: 0, input: 0, output: 0), modelID: nil, lifetime: 3600))
    }

    func testACountBelowNoughtIsTakenAsNone() throws {
        let flow = try XCTUnwrap(TurnFlow(
            turn: .init(read: 1_000, write: 0, input: 0, output: -5), modelID: nil, lifetime: 3600))
        XCTAssertEqual(flow.tokens, [1_000, 0, 0])
        XCTAssertTrue(flow.tokenShares.allSatisfy { $0 >= 0 } && flow.costShares.allSatisfy { $0 >= 0 })
    }

    func testASmallPartIsStillDrawn() {
        let drawn = TurnFlow.drawn([0.985, 0.005, 0.01], floor: 0.03)
        XCTAssertEqual(drawn[0], 0.94, accuracy: 0.0001)
        XCTAssertEqual(drawn[1], 0.03, accuracy: 0.0001)
        XCTAssertEqual(drawn.reduce(0, +), 1, accuracy: 0.0001)
        // A part that is not there stays away.
        XCTAssertEqual(TurnFlow.drawn([0.99, 0, 0.01], floor: 0.03)[1], 0)
    }

    func testTheStatusLineKeepsTheLastRequestsCounts() throws {
        let input: [String: Any] = [
            "session_id": "s1",
            "context_window": [
                "context_window_size": 200_000, "total_input_tokens": 50_000,
                "current_usage": [
                    "input_tokens": 12, "output_tokens": 340,
                    "cache_read_input_tokens": 48_000, "cache_creation_input_tokens": 1_500,
                ],
            ],
        ]
        let made = try XCTUnwrap(StatusLine.snapshot(from: input, now: Date(timeIntervalSince1970: 1_800_000_000), previous: nil))
        XCTAssertEqual(made.cache.turn, .init(read: 48_000, write: 1_500, input: 12, output: 340))
        // The counts survive the trip through the file.
        let read = try JSONDecoder().decode(Snapshot.self, from: JSONEncoder().encode(made))
        XCTAssertEqual(read.cache.turn, made.cache.turn)
    }
}
