import XCTest
@testable import Tennis_Trainer

final class RacketTimingTests: XCTestCase {
  func testAgeIncludesMissesAndLateResults_WhenCountingFreshOverlays() throws {
    var timing = RacketTiming()
    for index in 1...20 {
      let published = 10 + Double(index) / 100
      let age = Double(index) / 100
      timing.record(at: published, captureTime: published - age, overlay: index <= 3)
    }

    let snapshot = timing.snapshot(at: 10.5)
    XCTAssertEqual(try XCTUnwrap(snapshot.p95Milliseconds), 190, accuracy: 0.0001)
    XCTAssertEqual(snapshot.overlaysPerSecond, 3)
  }

  func testAgeIsUnavailable_WhenAnOverlayHasNoUsableCaptureTimestamp() {
    var timing = RacketTiming()
    timing.record(at: 5, captureTime: nil, overlay: true)
    timing.record(at: 5.1, captureTime: .nan, overlay: false)
    timing.record(at: 5.2, captureTime: 6, overlay: false)

    XCTAssertEqual(timing.snapshot(at: 5.5),
                   .init(p95Milliseconds: nil, overlaysPerSecond: 1))
  }

  func testReadoutExpires_WhenNoMoreResultsArrive() throws {
    var timing = RacketTiming()
    timing.record(at: 10, captureTime: 9.75, overlay: false)
    timing.record(at: 10.5, captureTime: 10.48, overlay: true)

    let latest = timing.snapshot(at: 11)
    XCTAssertEqual(try XCTUnwrap(latest.p95Milliseconds), 20, accuracy: 0.0001)
    XCTAssertEqual(latest.overlaysPerSecond, 1)
    XCTAssertEqual(timing.snapshot(at: 11.5),
                   .init(p95Milliseconds: nil, overlaysPerSecond: 0))
  }
}
