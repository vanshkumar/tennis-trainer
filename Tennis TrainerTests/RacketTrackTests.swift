import Combine
import CoreMedia
import CoreVideo
import QuartzCore
import Vision
import XCTest
@testable import Tennis_Trainer

final class RacketTrackTests: XCTestCase {
  func testRacketModePublishesMatchingFrameAndBoundsTrail_WhenSamplesArriveOrDropOut() throws {
    let source = UUID()
    let buffer = try AnalysisFixture.pixels(width: 48, height: 32)
    var identities: [BallDetectionManager.FrameIdentity] = []
    let hits = landmarks()
    let manager = BallDetectionManager(dependencies: .init(analyze: { _, _, _ in
      XCTFail("Racket analysis must skip ball inference")
      return .init(samples: nil, position: nil)
    }, extractPose: { _, identity in
      XCTFail("Racket analysis must use the foreground pose path when supplied")
      return .init(identity: identity, joints: [:])
    }, extractRacketPose: { _, identity in
      .init(identity: identity, joints: [.rightWrist: .init(location: hits.grip.point, confidence: 0.9)])
    },
      analyzeRacket: { input, pose in
        XCTAssertEqual(pose.identity.sourceTime, input.sourceTime)
        XCTAssertEqual(pose.identity.sourceID, source)
        XCTAssertEqual(pose.joints[.rightWrist]?.location, hits.grip.point)
        identities.append(pose.identity)
        return input.sourceTime.value == 301 ? nil : hits
      }, worker: { $0() }, publication: { $0() }))
    manager.setAnalysisMode(.racket)
    manager.onPoseFrame = { _ in XCTFail("Racket mode must skip the coaching pose callback") }

    func process(_ milliseconds: Int64) {
      XCTAssertTrue(manager.process(input: frame(buffer, milliseconds, source: source)))
    }
    for time in stride(from: Int64(0), through: 300, by: 60) { process(time) }
    XCTAssertEqual(manager.racketTrack?.orientedSize, CGSize(width: 32, height: 48))
    XCTAssertEqual(manager.racketTrack?.identity, identities.last)
    XCTAssertEqual(manager.racketTrack?.trail.count, 6)

    process(301)
    XCTAssertNil(manager.racketTrack)
    process(330)
    XCTAssertEqual(manager.racketTrack?.trail.count, 1)
    process(390)
    process(490)
    XCTAssertEqual(manager.racketTrack?.trail.count, 1)

    for time in stride(from: Int64(491), through: 550, by: 1) { process(time) }
    XCTAssertEqual(manager.racketTrack?.trail.count, 37)
    for time in stride(from: Int64(610), through: 910, by: 60) { process(time) }
    XCTAssertEqual(manager.racketTrack?.trail.count, 6)
    manager.resetTrackingState()
    XCTAssertNil(manager.racketTrack)
  }

  func testRacketTrailStartsNewPath_WhenForegroundPlayerChanges() throws {
    let source = UUID()
    let buffer = try AnalysisFixture.pixels(width: 854, height: 480)
    let shots: [CGPoint] = [
      .init(x: 0.72, y: 0.50), .init(x: 0.64, y: 0.72),
      .init(x: 0.12, y: 0.58), .init(x: 0.17, y: 0.62)
    ]
    let manager = BallDetectionManager(dependencies: .init(analyze: { _, _, _ in
      .init(samples: nil, position: nil)
    }, extractRacketPose: { _, identity in
      let index = Int(identity.sequence - 1)
      let center = [0.62, 0.63, 0.15, 0.14][index]
      return self.shoulderPose(identity, center: .init(x: center, y: 0.62),
                               span: index < 2 ? 0.025 : 0.060)
    }, analyzeRacket: { _, pose in
      self.landmarks(tip: shots[Int(pose.identity.sequence - 1)])
    }, worker: { $0() }, publication: { $0() }))
    manager.setAnalysisMode(.racket)

    func process(_ index: Int) {
      let time = CMTime(value: Int64(33 * index), timescale: 1_000)
      XCTAssertTrue(manager.process(input: .init(pixelBuffer: buffer, sourceTime: time,
                                                orientation: .up, sourceID: source)))
    }
    process(0)
    process(1)
    XCTAssertEqual(manager.racketTrack?.trail, Array(shots.prefix(2)))
    process(2)
    XCTAssertEqual(manager.racketTrack?.trail, [shots[2]])
    XCTAssertEqual(manager.racketTrack?.landmarks.tip.point, shots[2])
    process(3)
    XCTAssertEqual(manager.racketTrack?.trail, Array(shots.suffix(2)))
  }

  func testRacketTrailContinues_WhenSubjectMotionFitsEitherShoulderSpanOrProfileFloor() {
    let size = CGSize(width: 854, height: 480)
    let source = UUID(), generation = UUID()
    let samples: [(CGPoint, CGFloat)] = [
      (.init(x: 0.50, y: 0.50), 0.01),
      (.init(x: 0.50, y: 0.59), 0.03),
      (.init(x: 0.50, y: 0.50), 0.01),
      (.init(x: 0.50, y: 0.538), 0.01)
    ]
    var track: RacketTrack?
    for (index, sample) in samples.enumerated() {
      let id = trackIdentity(index, source: source, generation: generation)
      let pose = shoulderPose(id, center: sample.0, span: sample.1)
      track = RacketTrack(landmarks: landmarks(), orientedSize: size,
                          identity: id, ingressTime: 0, pose: pose, previous: track)
      XCTAssertEqual(track?.trail.count, index + 1)
    }
  }

  func testRacketTrailContinuesWithoutReusingShoulders_WhenPoseIsUnreliableOrObsolete() {
    let size = CGSize(width: 854, height: 480)
    let source = UUID(), generation = UUID()
    for useObsoletePose in [false, true] {
      let first = trackIdentity(0, source: source, generation: generation)
      let second = trackIdentity(1, source: source, generation: generation)
      let third = trackIdentity(2, source: source, generation: generation)
      let left = CGPoint(x: 0.15, y: 0.60), right = CGPoint(x: 0.80, y: 0.60)
      let before = RacketTrack(landmarks: landmarks(), orientedSize: size, identity: first,
        ingressTime: 0, pose: shoulderPose(first, center: left, span: 0.08), previous: nil)
      let invalidPose = shoulderPose(useObsoletePose ? first : second, center: right, span: 0.08,
                                     confidence: useObsoletePose ? 0.9 : 0.2)
      let invalid = RacketTrack(landmarks: landmarks(), orientedSize: size, identity: second,
                                ingressTime: 0, pose: invalidPose, previous: before)
      let after = RacketTrack(landmarks: landmarks(), orientedSize: size, identity: third,
        ingressTime: 0, pose: shoulderPose(third, center: right, span: 0.08), previous: invalid)
      XCTAssertEqual(invalid.trail.count, 2)
      XCTAssertEqual(after.trail.count, 3)
    }
  }

  func testInspectionSharesLeaseAndDoesNotAdvanceStream_WhenObsoleteOrCurrent() throws {
    let source = UUID()
    let buffer = try AnalysisFixture.pixels(width: 48, height: 32)
    let hits = landmarks()
    var jobs: [() -> Void] = []
    var inspections: [RacketLandmarks?] = []
    var frames = 0
    let manager = BallDetectionManager(dependencies: .init(analyze: { _, _, _ in
      .init(samples: nil, position: nil)
    }, analyzeRacket: { _, _ in hits }, worker: { $0() }, publication: { jobs.append($0) }))
    manager.onFrameProcessed = { frames += 1 }
    manager.setAnalysisMode(.racket)
    jobs.removeFirst()()

    let later = frame(buffer, 500, source: source)
    let earlier = frame(buffer, 100, source: source)
    XCTAssertTrue(manager.inspectRacket(input: later, expectedGeneration: manager.admissionGeneration) {
      inspections.append($0)
    })
    XCTAssertFalse(manager.process(input: earlier))
    jobs.removeFirst()()
    XCTAssertEqual(inspections.count, 1)
    XCTAssertEqual(inspections[0]?.tip.point, hits.tip.point)
    XCTAssertNil(manager.racketTrack)
    XCTAssertEqual(frames, 0)

    XCTAssertTrue(manager.process(input: earlier))
    jobs.removeFirst()()
    XCTAssertEqual(manager.racketTrack?.identity.sequence, 1)
    XCTAssertEqual(frames, 1)

    let oldGeneration = manager.admissionGeneration
    XCTAssertTrue(manager.inspectRacket(input: later, expectedGeneration: oldGeneration) {
      inspections.append($0)
    })
    manager.resetTrackingState()
    XCTAssertFalse(manager.inspectRacket(input: later, expectedGeneration: oldGeneration) { _ in
      XCTFail("Rejected inspections must not call the completion")
    })
    jobs.removeFirst()()
    XCTAssertEqual(inspections.count, 2)
    XCTAssertNil(inspections[1])
    XCTAssertNil(manager.racketTrack)
    XCTAssertEqual(frames, 1)
    XCTAssertEqual(manager.diagnostics.currentLeases, 0)
  }

  func testRacketPublicationDiscardsOldWork_WhenLateOrReentrantlyReset() throws {
    let source = UUID()
    let buffer = try AnalysisFixture.pixels(width: 48, height: 32)
    let hits = landmarks()
    var frames = 0
    let manager = BallDetectionManager(dependencies: .init(analyze: { _, _, _ in
      .init(samples: nil, position: nil)
    }, analyzeRacket: { _, _ in hits }, worker: { $0() }, publication: { $0() }))
    manager.setAnalysisMode(.racket)
    manager.onFrameProcessed = { frames += 1 }

    XCTAssertTrue(manager.process(input: .init(pixelBuffer: buffer, sourceTime: .zero,
      orientation: .up, sourceID: source, ingressTime: CACurrentMediaTime() - 1)))
    XCTAssertNil(manager.racketTrack)
    XCTAssertEqual(frames, 1)

    let subscription = manager.$racketTrack.sink { [weak manager] track in
      if track != nil { manager?.resetTrackingState() }
    }
    XCTAssertTrue(manager.process(input: frame(buffer, 40, source: source)))
    withExtendedLifetime(subscription) {}
    XCTAssertNil(manager.racketTrack)
    XCTAssertEqual(frames, 1)
    XCTAssertEqual(manager.diagnostics.currentLeases, 0)
  }

  func testRacketInferenceSkipsRetiredFrame_WhenResetDuringPose() throws {
    var retire: (() -> Void)?
    let manager = BallDetectionManager(dependencies: .init(analyze: { _, _, _ in
      .init(samples: nil, position: nil)
    }, extractPose: { _, identity in
      retire?()
      return .init(identity: identity, joints: [:])
    }, analyzeRacket: { _, _ in
      XCTFail("Retired work must skip racket inference")
      return nil
    }, worker: { $0() }, publication: { $0() }))
    retire = { [weak manager] in manager?.resetTrackingState() }
    manager.setAnalysisMode(.racket)

    XCTAssertTrue(manager.process(input: frame(try AnalysisFixture.pixels(), 0, source: UUID())))
    XCTAssertNil(manager.racketTrack)
    XCTAssertEqual(manager.diagnostics.currentLeases, 0)
  }

  private func landmarks(tip: CGPoint = CGPoint(x: 0.3, y: 0.7)) -> RacketLandmarks {
    RacketLandmarks(tip: .init(point: tip, confidence: 0.9),
                    grip: .init(point: CGPoint(x: 0.5, y: 0.4), confidence: 0.8))
  }

  private func shoulderPose(_ identity: BallDetectionManager.FrameIdentity, center: CGPoint,
                            span: CGFloat, confidence: Float = 0.9) -> PoseDetectionManager.FramePose {
    .init(identity: identity, joints: [
      .leftShoulder: .init(location: CGPoint(x: center.x - span / 2, y: center.y), confidence: confidence),
      .rightShoulder: .init(location: CGPoint(x: center.x + span / 2, y: center.y), confidence: confidence)
    ])
  }

  private func trackIdentity(_ index: Int, source: UUID, generation: UUID) -> BallDetectionManager.FrameIdentity {
    .init(sourceID: source, generation: generation, sequence: UInt64(index + 1),
          sourceTime: CMTime(value: Int64(33 * index), timescale: 1_000))
  }

  private func frame(_ pixels: CVPixelBuffer, _ milliseconds: Int64,
                     source: UUID) -> BallDetectionManager.Input {
    .init(pixelBuffer: pixels, sourceTime: CMTime(value: milliseconds, timescale: 1_000),
          orientation: .right, sourceID: source)
  }
}
