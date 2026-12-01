import XCTest
import Vision
@testable import Tennis_Trainer

final class PoseDetectionManagerTests: XCTestCase {
  private func pixels() throws -> CVPixelBuffer {
    var result: CVPixelBuffer?
    XCTAssertEqual(CVPixelBufferCreate(nil, 16, 16, kCVPixelFormatType_32BGRA, nil, &result), 0)
    return try XCTUnwrap(result)
  }

  private func identity(_ sequence: UInt64 = 1) -> BallDetectionManager.FrameIdentity {
    .init(sourceID: UUID(), generation: UUID(), sequence: sequence,
          sourceTime: CMTime(value: Int64(sequence), timescale: 30))
  }

  func testSameImageAndIdentity_WhenPoseExtracted() throws {
    let buffer = try pixels()
    let id = identity()
    var calls = 0
    let manager = PoseDetectionManager(transaction: { received, orientation in
      XCTAssertTrue(received === buffer)
      XCTAssertEqual(orientation, .left)
      calls += 1
      return [.nose: .init(location: CGPoint(x: 0.3, y: 0.8), confidence: 0.9)]
    })
    let pose = manager.extractPose(in: buffer, orientation: .left, identity: id)
    XCTAssertEqual(pose.identity, id)
    XCTAssertEqual(pose.baselineY, 0.8)
    XCTAssertEqual(calls, 1)
    XCTAssertTrue(manager.detectedPose.isEmpty)
    manager.publish(pose)
    XCTAssertEqual(manager.getJointPosition(for: .nose)?.y, 0.8)
  }

  func testMissingPose_WhenAbsentErrorOrLowConfidenceFollowsValidPose() throws {
    enum Failure: Error { case request }
    let buffer = try pixels()
    for mode in 0..<3 {
      var calls = 0
      let manager = PoseDetectionManager(transaction: { _, _ in
        calls += 1
        if calls == 1 { return [.nose: .init(location: CGPoint(x: 0.5, y: 0.8), confidence: 0.9)] }
        if mode == 1 { throw Failure.request }
        if mode == 2 { return [.nose: .init(location: CGPoint(x: 0.5, y: 0.8), confidence: 0.3)] }
        return [:]
      })
      manager.publish(manager.extractPose(in: buffer, orientation: .up, identity: identity()))
      XCTAssertNotNil(manager.serveTossApexGateBaselineY)
      let missing = manager.extractPose(in: buffer, orientation: .up, identity: identity(2))
      XCTAssertNil(missing.baselineY)
      XCTAssertTrue(missing.joints.isEmpty)
      manager.publish(missing)
      XCTAssertTrue(manager.detectedPose.isEmpty)
      XCTAssertEqual(manager.forearmAngle, 0)
      XCTAssertEqual(manager.upperArmAngle, 0)
    }
  }

  func testNoseThenNeck_WhenConfidenceStrictlyExceedsThreshold() throws {
    let buffer = try pixels()
    let manager = PoseDetectionManager(transaction: { _, _ in
      [.nose: .init(location: CGPoint(x: 0.5, y: 0.9), confidence: 0.3),
       .neck: .init(location: CGPoint(x: 0.5, y: 0.6), confidence: 0.31)]
    })
    XCTAssertEqual(manager.extractPose(in: buffer, orientation: .up, identity: identity()).baselineY, 0.6)
  }

  func testForegroundPosePrefersReliableProjectedShoulderSpan_WhenObservationsDiffer() {
    let horizontal = shoulders(left: CGPoint(x: 0.4, y: 0.5), right: CGPoint(x: 0.55, y: 0.5))
    let vertical = shoulders(left: CGPoint(x: 0.5, y: 0.61), right: CGPoint(x: 0.5, y: 0.35))
    let unreliable = shoulders(left: CGPoint(x: 0.1, y: 0.5), right: CGPoint(x: 0.9, y: 0.5),
                               confidence: 0.3)
    let candidates = [vertical, unreliable, horizontal]

    let landscape = PoseDetectionManager.foregroundJoints(in: candidates,
      imageSize: CGSize(width: 1_200, height: 500))
    XCTAssertEqual(landscape[.rightShoulder]?.location, horizontal[.rightShoulder]?.location)

    let portrait = PoseDetectionManager.foregroundJoints(in: candidates,
      imageSize: CGSize(width: 500, height: 1_200))
    XCTAssertEqual(portrait[.rightShoulder]?.location, vertical[.rightShoulder]?.location)
  }

  func testForegroundPoseAbstains_WhenPeopleHaveSimilarShoulderSpans() {
    let first = shoulders(left: CGPoint(x: 0.1, y: 0.5), right: CGPoint(x: 0.3, y: 0.5))
    let second = shoulders(left: CGPoint(x: 0.6, y: 0.5), right: CGPoint(x: 0.78, y: 0.5))
    XCTAssertTrue(PoseDetectionManager.foregroundJoints(in: [first, second],
      imageSize: CGSize(width: 1_200, height: 800)).isEmpty)
  }

  func testForegroundPoseSelectsReachingHitter_WhenBroaderPlayerIsWaiting() {
    let waiting = player(centerX: 0.3, shoulderSpan: 0.2, reaching: false)
    var hitter = player(centerX: 0.65, shoulderSpan: 0.12, reaching: true)
    hitter[.leftWrist] = nil
    let selected = PoseDetectionManager.foregroundJoints(in: [waiting, hitter],
      imageSize: CGSize(width: 800, height: 600))
    XCTAssertEqual(selected[.rightWrist]?.location, hitter[.rightWrist]?.location)
  }

  func testForegroundPosePreservesSelection_WhenRivalsArmIsHidden() {
    var waiting = player(centerX: 0.3, shoulderSpan: 0.2, reaching: false)
    waiting[.leftElbow] = nil
    let hitter = player(centerX: 0.65, shoulderSpan: 0.12, reaching: true)
    let selected = PoseDetectionManager.foregroundJoints(in: [hitter, waiting],
      imageSize: CGSize(width: 800, height: 600))
    XCTAssertEqual(selected[.rightWrist]?.location, waiting[.rightWrist]?.location)
  }

  func testForegroundPoseAbstains_WhenBothPlayersReach() {
    let players = [player(centerX: 0.25, shoulderSpan: 0.16, reaching: true),
                   player(centerX: 0.65, shoulderSpan: 0.16, reaching: true)]
    XCTAssertTrue(PoseDetectionManager.foregroundJoints(in: players,
      imageSize: CGSize(width: 800, height: 600)).isEmpty)
  }

  private func player(centerX: CGFloat, shoulderSpan: CGFloat, reaching: Bool)
    -> [VNHumanBodyPoseObservation.JointName: PoseDetectionManager.Joint] {
    let left = centerX - shoulderSpan / 2, right = centerX + shoulderSpan / 2
    let points: [VNHumanBodyPoseObservation.JointName: CGPoint] = [
      .leftShoulder: CGPoint(x: left, y: 0.7), .rightShoulder: CGPoint(x: right, y: 0.7),
      .leftHip: CGPoint(x: left, y: 0.45), .rightHip: CGPoint(x: right, y: 0.45),
      .leftElbow: CGPoint(x: left, y: 0.57), .leftWrist: CGPoint(x: centerX, y: 0.6),
      .rightElbow: reaching ? CGPoint(x: right + 0.08, y: 0.7) : CGPoint(x: right, y: 0.57),
      .rightWrist: reaching ? CGPoint(x: right + 0.17, y: 0.7) : CGPoint(x: centerX, y: 0.6)
    ]
    return points.mapValues { .init(location: $0, confidence: 0.9) }
  }

  private func shoulders(left: CGPoint, right: CGPoint, confidence: Float = 0.9)
    -> [VNHumanBodyPoseObservation.JointName: PoseDetectionManager.Joint] {
    [.leftShoulder: .init(location: left, confidence: confidence),
     .rightShoulder: .init(location: right, confidence: confidence)]
  }

  func testSharedRequestSerialized_WhenConcurrentCallersExtractPose() throws {
    let buffer = try pixels()
    let observations = NSLock()
    var active = 0
    var maximum = 0
    var calls = 0
    let pose = PoseDetectionManager(transaction: { _, _ in
      observations.lock()
      active += 1
      maximum = max(maximum, active)
      calls += 1
      observations.unlock()
      defer { observations.lock(); active -= 1; observations.unlock() }
      return [.nose: .init(location: CGPoint(x: 0.5, y: 0.8), confidence: 0.9)]
    })
    DispatchQueue.concurrentPerform(iterations: 100) { i in
      _ = pose.extractPose(in: buffer, orientation: .up, identity: self.identity(UInt64(i)))
    }
    XCTAssertEqual(maximum, 1)
    XCTAssertEqual(calls, 100)
  }
}
