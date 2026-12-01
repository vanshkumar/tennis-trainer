import Foundation
import Vision
import AVFoundation
import QuartzCore

final class PoseDetectionManager: ObservableObject {
  struct Joint {
    let location: CGPoint
    let confidence: Float
  }

  struct FramePose {
    let identity: BallDetectionManager.FrameIdentity
    let joints: [VNHumanBodyPoseObservation.JointName: Joint]
    var baselineY: CGFloat? {
      if let nose = joints[.nose], nose.confidence > 0.3 { return nose.location.y }
      if let neck = joints[.neck], neck.confidence > 0.3 { return neck.location.y }
      return nil
    }
  }

  struct FrameObservation {
    let pose: FramePose
    let orientedSize: CGSize
    let ingressTime: CFTimeInterval
  }

  typealias Transaction = (CVPixelBuffer, CGImagePropertyOrientation) throws
    -> [VNHumanBodyPoseObservation.JointName: Joint]
  private typealias PoseTransaction = (CVPixelBuffer, CGImagePropertyOrientation, CGSize?) throws
    -> [VNHumanBodyPoseObservation.JointName: Joint]

  @Published var detectedPose: [VNHumanBodyPoseObservation.JointName: Joint] = [:]
  @Published var forearmAngle: Double = 0
  @Published var upperArmAngle: Double = 0
  private let requestLock = NSLock()
  private let transaction: PoseTransaction

  init(transaction: @escaping Transaction) {
    self.transaction = { pixels, orientation, _ in try transaction(pixels, orientation) }
  }

  private init(selecting transaction: @escaping PoseTransaction) {
    self.transaction = transaction
  }

  convenience init() {
    let request = VNDetectHumanBodyPoseRequest()
    request.revision = VNDetectHumanBodyPoseRequestRevision1
    self.init(selecting: { pixels, orientation, foregroundSize in
      let handler = VNImageRequestHandler(cvPixelBuffer: pixels, orientation: orientation, options: [:])
      try handler.perform([request])
      let observations = request.results ?? []
      if let foregroundSize {
        return Self.foregroundJoints(in: observations.map { Self.joints(from: $0, includeHips: observations.count > 1) },
                                     imageSize: foregroundSize)
      }
      return observations.first.map { Self.joints(from: $0) } ?? [:]
    })
  }

  static func foregroundJoints(in candidates: [[VNHumanBodyPoseObservation.JointName: Joint]],
                               imageSize: CGSize) -> [VNHumanBodyPoseObservation.JointName: Joint] {
    let ranked = candidates.enumerated().compactMap { index, joints -> (index: Int, span: CGFloat)? in
      guard let left = joints[.leftShoulder], let right = joints[.rightShoulder],
            [left, right].allSatisfy({
              isReliable($0) && (0...1).contains($0.location.x) && (0...1).contains($0.location.y)
            }) else { return nil }
      let span = hypot((left.location.x - right.location.x) * imageSize.width,
                       (left.location.y - right.location.y) * imageSize.height)
      return span.isFinite && span > 0 ? (index, span) : nil
    }.sorted { $0.span > $1.span }
    guard let first = ranked.first else { return [:] }
    if ranked.count > 1 {
      let players = ranked.compactMap { reach(in: candidates[$0.index], size: imageSize, index: $0.index) }
      if players.count == ranked.count, let hitter = extendedHitter(in: players) {
        return candidates[hitter]
      }
    }
    // Comparable shoulder spans leave the foreground player's identity uncertain.
    if ranked.count > 1, ranked[1].span >= first.span * 0.8 { return [:] }
    return candidates[first.index]
  }

  private struct PlayerReach {
    let index: Int
    let torso: CGFloat
    let arms: [CGFloat]

    func hasClearReach(comparedTo other: PlayerReach) -> Bool {
      // A hidden arm on the rival could be swinging. The hitter needs only one visible arm.
      guard other.arms.count == 2, let thisReach = arms.max(), let otherReach = other.arms.max() else {
        return false
      }
      return thisReach >= 0.45 && thisReach - otherReach >= 0.22
    }
  }

  private static func extendedHitter(in players: [PlayerReach]) -> Int? {
    guard let largest = players.map(\.torso).max() else { return nil }
    let near = players.filter { $0.torso >= 0.8 * largest }
    guard near.count == 2 else { return nil }
    if near[0].hasClearReach(comparedTo: near[1]) { return near[0].index }
    if near[1].hasClearReach(comparedTo: near[0]) { return near[1].index }
    return nil
  }

  // Measure wrist extension in source pixels so a turn or a non-square frame
  // does not favor a broad-shouldered waiting player over the hitter.
  private static func reach(in joints: [VNHumanBodyPoseObservation.JointName: Joint],
                            size: CGSize, index: Int) -> PlayerReach? {
    func pixel(_ name: VNHumanBodyPoseObservation.JointName) -> CGPoint? {
      guard let joint = joints[name], isReliable(joint),
            (0...1).contains(joint.location.x), (0...1).contains(joint.location.y) else { return nil }
      return CGPoint(x: joint.location.x * size.width, y: joint.location.y * size.height)
    }
    guard let left = pixel(.leftShoulder), let right = pixel(.rightShoulder),
          let leftHip = pixel(.leftHip), let rightHip = pixel(.rightHip) else { return nil }
    let top = CGPoint(x: (left.x + right.x) / 2, y: (left.y + right.y) / 2)
    let dx = (leftHip.x + rightHip.x) / 2 - top.x, dy = (leftHip.y + rightHip.y) / 2 - top.y
    let torso = hypot(dx, dy)
    guard torso > 0 else { return nil }

    func extensionScore(shoulder: CGPoint, elbow: CGPoint?, wrist: CGPoint?) -> CGFloat? {
      guard let elbow, let wrist else { return nil }
      let arm = hypot(elbow.x - shoulder.x, elbow.y - shoulder.y)
        + hypot(wrist.x - elbow.x, wrist.y - elbow.y)
      guard arm > 0 else { return nil }
      guard hypot(wrist.x - shoulder.x, wrist.y - shoulder.y) >= 0.8 * arm else { return 0 }
      let x = wrist.x - top.x, y = wrist.y - top.y
      let t = min(1, max(0, (x * dx + y * dy) / (torso * torso)))
      // Estimate torso half-width from its length, which remains visible during a turn.
      let outside = hypot(x - t * dx, y - t * dy) - 0.29 * torso
      return max(0, outside / arm)
    }
    let arms = [extensionScore(shoulder: left, elbow: pixel(.leftElbow), wrist: pixel(.leftWrist)),
                extensionScore(shoulder: right, elbow: pixel(.rightElbow), wrist: pixel(.rightWrist))]
    return PlayerReach(index: index, torso: torso, arms: arms.compactMap { $0 })
  }

  private static func joints(from observation: VNHumanBodyPoseObservation, includeHips: Bool = false)
    -> [VNHumanBodyPoseObservation.JointName: Joint] {
    let names: [VNHumanBodyPoseObservation.JointName] = [
      .nose, .neck, .leftShoulder, .rightShoulder,
      .leftElbow, .rightElbow, .leftWrist, .rightWrist
    ]
    var joints: [VNHumanBodyPoseObservation.JointName: Joint] = [:]
    let selectionNames = includeHips ? names + [.leftHip, .rightHip] : names
    for name in selectionNames {
      if let point = try? observation.recognizedPoint(name) {
        joints[name] = Joint(location: point.location, confidence: point.confidence)
      }
    }
    return joints
  }

  // Paused-video calibration uses an independently owned, already oriented image.
  // It never publishes a pose or enters the live cue timeline.
  static func calibrationObservation(in image: CGImage,
                                     identity: BallDetectionManager.FrameIdentity) throws -> FrameObservation {
    let request = VNDetectHumanBodyPoseRequest()
    request.revision = VNDetectHumanBodyPoseRequestRevision1
    try VNImageRequestHandler(cgImage: image, orientation: .up).perform([request])
    let points = request.results?.count == 1 ? joints(from: request.results![0]) : [:]
    return FrameObservation(pose: .init(identity: identity, joints: points),
      orientedSize: CGSize(width: image.width, height: image.height), ingressTime: CACurrentMediaTime())
  }

  func extractPose(in pixels: CVPixelBuffer, orientation: CGImagePropertyOrientation,
                   identity: BallDetectionManager.FrameIdentity,
                   foregroundIn orientedSize: CGSize? = nil) -> FramePose {
    // One shared request requires serialization across perform AND extraction.
    requestLock.lock()
    defer { requestLock.unlock() }
    do {
      let joints = try transaction(pixels, orientation, orientedSize).filter { Self.isReliable($0.value) }
      return FramePose(identity: identity, joints: joints)
    } catch {
      print("Pose detection error: \(error)")
      return FramePose(identity: identity, joints: [:])
    }
  }

  private static func isReliable(_ joint: Joint) -> Bool {
    joint.confidence > 0.3 && joint.confidence.isFinite
      && joint.location.x.isFinite && joint.location.y.isFinite
  }

  func publish(_ pose: FramePose) {
    detectedPose = pose.joints
    guard let shoulder = detectedPose[.rightShoulder],
          let elbow = detectedPose[.rightElbow], let wrist = detectedPose[.rightWrist] else {
      forearmAngle = 0
      upperArmAngle = 0
      return
    }
    upperArmAngle = angle(from: shoulder.location, to: elbow.location)
    forearmAngle = angle(from: elbow.location, to: wrist.location)
  }

  private func angle(from start: CGPoint, to end: CGPoint) -> Double {
    let degrees = atan2(end.y - start.y, end.x - start.x) * 180 / .pi
    return degrees < 0 ? degrees + 360 : degrees
  }

  func getJointPosition(for name: VNHumanBodyPoseObservation.JointName) -> CGPoint? {
    detectedPose[name]?.location
  }

  func getJointConfidence(for name: VNHumanBodyPoseObservation.JointName) -> Float? {
    detectedPose[name]?.confidence
  }
}

extension PoseDetectionManager: ServeTossApexHeightGateProviding {
  var serveTossApexGateBaselineY: CGFloat? {
    if let nose = detectedPose[.nose], nose.confidence > 0.3 { return nose.location.y }
    if let neck = detectedPose[.neck], neck.confidence > 0.3 { return neck.location.y }
    return nil
  }
}
