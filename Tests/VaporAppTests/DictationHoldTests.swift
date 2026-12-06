import AppKit
import XCTest
@testable import VaporApp

final class DictationHoldTests: XCTestCase {
    func testRightOptionReleaseCommitsOnceAndReturnRequestsDispatch() {
        var gesture = DictationKeyHold()
        XCTAssertFalse(gesture.requestSubmit())
        XCTAssertNil(gesture.optionChanged(key: 58, flags: .option))
        XCTAssertEqual(gesture.optionChanged(key: 61, flags: .option), .began)
        XCTAssertEqual(gesture.optionChanged(key: 61, flags: []), .ended(submit: false))
        XCTAssertEqual(gesture.optionChanged(key: 61, flags: .option), .began)
        XCTAssertTrue(gesture.requestSubmit())
        XCTAssertTrue(gesture.requestSubmit())
        // Left Option can remain down when the right key is released.
        XCTAssertEqual(gesture.optionChanged(key: 61, flags: .option), .ended(submit: true))
        XCTAssertNil(gesture.end())
        XCTAssertEqual(gesture.optionChanged(key: 61, flags: .option), .began)
        XCTAssertTrue(gesture.requestSubmit())
        XCTAssertEqual(gesture.end(cancelSubmission: true), .ended(submit: false))
    }
}
