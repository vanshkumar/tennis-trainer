import CoreGraphics
import CoreMedia
import Foundation

struct RacketTrack {
  static let maximumAge: CFTimeInterval = 0.125
  private static let trailDuration = CMTime(value: 300, timescale: 1_000)
  private static let maximumGap = CMTime(value: 100, timescale: 1_000)
  private static let maximumTrailPoints = 37

  let landmarks: RacketLandmarks
  let orientedSize: CGSize
  let identity: BallDetectionManager.FrameIdentity
  let frameHostTime: CFTimeInterval

  var trail: [CGPoint] { history.map(\.tip) }

  private struct Sample {
    let time: CMTime
    let tip: CGPoint
  }

  private struct ShoulderAnchor {
    let center: CGPoint
    let span: CGFloat

    init?(pose: PoseDetectionManager.FramePose, size: CGSize) {
      guard let left = pose.joints[.leftShoulder], let right = pose.joints[.rightShoulder],
            [left, right].allSatisfy({ shoulder in
              shoulder.confidence.isFinite && shoulder.confidence > 0.3
                && (0...1).contains(shoulder.location.x) && (0...1).contains(shoulder.location.y)
            }) else { return nil }
      center = CGPoint(x: (left.location.x + right.location.x) * size.width / 2,
                       y: (left.location.y + right.location.y) * size.height / 2)
      span = hypot((left.location.x - right.location.x) * size.width,
                   (left.location.y - right.location.y) * size.height)
    }
  }

  private let history: [Sample]
  private let shoulders: ShoulderAnchor?

  init(landmarks: RacketLandmarks, orientedSize: CGSize, identity: BallDetectionManager.FrameIdentity,
       frameHostTime: CFTimeInterval, pose: PoseDetectionManager.FramePose, previous: RacketTrack?) {
    self.landmarks = landmarks
    self.orientedSize = orientedSize
    self.identity = identity
    self.frameHostTime = frameHostTime
    let shoulders = pose.identity == identity ? ShoulderAnchor(pose: pose, size: orientedSize) : nil
    self.shoulders = shoulders
    let time = identity.sourceTime
    let sample = Sample(time: time, tip: landmarks.tip.point)

    if let previous, previous.identity.sourceID == identity.sourceID,
       previous.identity.generation == identity.generation, previous.orientedSize == orientedSize {
      let gap = CMTimeSubtract(time, previous.identity.sourceTime)
      if CMTimeCompare(gap, .zero) > 0, CMTimeCompare(gap, Self.maximumGap) < 0,
         Self.canContinue(from: previous.shoulders, to: shoulders, size: orientedSize) {
        let oldest = CMTimeSubtract(time, Self.trailDuration)
        history = Array(previous.history
          .filter { CMTimeCompare($0.time, oldest) >= 0 }
          .suffix(Self.maximumTrailPoints - 1)) + [sample]
        return
      }
    }
    history = [sample]
  }

  private static func canContinue(from previous: ShoulderAnchor?, to current: ShoulderAnchor?,
                                  size: CGSize) -> Bool {
    guard let previous, let current else { return true }
    // Use the wider pose and allow for foreshortened shoulders in side-on frames.
    let minimumSpan = max(1, min(size.width, size.height) * 0.02)
    let span = max(previous.span, current.span, minimumSpan)
    return hypot(current.center.x - previous.center.x, current.center.y - previous.center.y) <= 2 * span
  }

  static func isValid(_ landmarks: RacketLandmarks) -> Bool {
    [landmarks.tip, landmarks.grip].allSatisfy {
      (0...1).contains($0.point.x) && (0...1).contains($0.point.y)
        && $0.confidence.isFinite && $0.confidence > 0
    } && landmarks.tip.point != landmarks.grip.point
  }
}
