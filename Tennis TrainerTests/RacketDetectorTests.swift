import XCTest
@testable import Tennis_Trainer

final class RacketDetectorTests: XCTestCase {
  private let imageBounds = CGRect(x: 0, y: 0, width: 1_200, height: 500)
  private let tip = CGPoint(x: 100, y: 200)
  private let measuredGrip = CGPoint(x: 300, y: 200)
  private let hoopBottom = RacketLandmarks.Landmark(
    point: CGPoint(x: 228, y: 200), confidence: 0.9)

  func testRefinedGripMovesTowardWrist_WhenObliqueHoopAgreesInNonSquareImage() throws {
    let wrist = CGPoint(x: 374, y: 214)
    let originalGrip = CGPoint(x: 350, y: 220)
    let refined = try XCTUnwrap(RacketDetector.refinedGrip(
      tip: CGPoint(x: 200, y: 300),
      hoopBottom: .init(point: CGPoint(x: 290, y: 255), confidence: 0.9),
      measuredGrip: originalGrip,
      wrists: [.init(point: wrist, confidence: 0.9)], imageBounds: imageBounds))

    XCTAssertEqual(refined.x, 363.5282, accuracy: 0.0001)
    XCTAssertEqual(refined.y, 216.7359, accuracy: 0.0001)
    XCTAssertLessThan(hypot(refined.x - wrist.x, refined.y - wrist.y),
                      hypot(originalGrip.x - wrist.x, originalGrip.y - wrist.y))
  }

  func testRefinedGripReturnsNoChange_WhenHoopAxisDisagrees() {
    let angledHoop = RacketLandmarks.Landmark(point: CGPoint(x: 191, y: 242), confidence: 0.9)
    XCTAssertNil(RacketDetector.refinedGrip(
      tip: tip, hoopBottom: angledHoop, measuredGrip: measuredGrip,
      wrists: [.init(point: CGPoint(x: 275, y: 260), confidence: 0.9)],
      imageBounds: imageBounds))
  }

  func testRefinedGripReturnsNoChange_WhenProjectionSwitchesWrists() {
    let measuredWrist = RacketLandmarks.Landmark(point: CGPoint(x: 305, y: 200), confidence: 0.9)
    let projectedWrist = RacketLandmarks.Landmark(point: CGPoint(x: 338, y: 200), confidence: 0.9)
    XCTAssertNil(RacketDetector.refinedGrip(
      tip: tip, hoopBottom: hoopBottom, measuredGrip: measuredGrip,
      wrists: [measuredWrist, projectedWrist], imageBounds: imageBounds))
  }

  func testRefinedGripReturnsNoChange_WhenProjectionMovesTooFarFromWrist() {
    XCTAssertNil(RacketDetector.refinedGrip(
      tip: tip, hoopBottom: hoopBottom, measuredGrip: measuredGrip,
      wrists: [.init(point: measuredGrip, confidence: 0.9)], imageBounds: imageBounds))
  }

  func testRefinedGripReturnsNoChange_WhenHoopOrWristConfidenceIsLow() {
    let lowHoop = RacketLandmarks.Landmark(point: hoopBottom.point, confidence: 0.3)
    let reliableWrist = RacketLandmarks.Landmark(point: CGPoint(x: 338, y: 200), confidence: 0.9)
    let lowWrist = RacketLandmarks.Landmark(point: reliableWrist.point, confidence: 0.3)

    XCTAssertNil(RacketDetector.refinedGrip(
      tip: tip, hoopBottom: lowHoop, measuredGrip: measuredGrip,
      wrists: [reliableWrist], imageBounds: imageBounds))
    XCTAssertNil(RacketDetector.refinedGrip(
      tip: tip, hoopBottom: hoopBottom, measuredGrip: measuredGrip,
      wrists: [lowWrist], imageBounds: imageBounds))
  }

  func testRefinedGripReturnsNoChange_WhenProjectedGripLeavesImage() {
    XCTAssertNil(RacketDetector.refinedGrip(
      tip: CGPoint(x: 200, y: 150),
      hoopBottom: .init(point: CGPoint(x: 311, y: 150), confidence: 0.9),
      measuredGrip: CGPoint(x: 374, y: 150),
      wrists: [.init(point: CGPoint(x: 390, y: 150), confidence: 0.9)],
      imageBounds: CGRect(x: 0, y: 0, width: 400, height: 500)))
  }
}
