import Foundation
import CoreVideo
import CoreGraphics
import CoreMedia
import QuartzCore
import ImageIO

final class BallDetectionManager: ObservableObject {
  enum AnalysisMode {
    case serve, backhand, racket
  }

  struct Input {
    let pixelBuffer: CVPixelBuffer
    let sourceTime: CMTime
    let orientation: CGImagePropertyOrientation
    let sourceID: UUID
    let ingressTime: CFTimeInterval
    let captureHostTime: CFTimeInterval?

    init(pixelBuffer: CVPixelBuffer, sourceTime: CMTime, orientation: CGImagePropertyOrientation,
         sourceID: UUID, ingressTime: CFTimeInterval = CACurrentMediaTime(),
         captureHostTime: CFTimeInterval? = nil) {
      self.pixelBuffer = pixelBuffer
      self.sourceTime = sourceTime
      self.orientation = orientation
      self.sourceID = sourceID
      self.ingressTime = ingressTime
      self.captureHostTime = captureHostTime
    }

    var orientedSize: CGSize {
      let width = CVPixelBufferGetWidth(pixelBuffer), height = CVPixelBufferGetHeight(pixelBuffer)
      switch orientation {
      case .left, .leftMirrored, .right, .rightMirrored:
        return CGSize(width: height, height: width)
      default:
        return CGSize(width: width, height: height)
      }
    }
  }

  struct FrameIdentity: Equatable {
    let sourceID: UUID
    let generation: UUID
    let sequence: UInt64
    let sourceTime: CMTime
  }

  struct Analysis {
    let samples: [GridTrackNetDetector.Sample]?
    let position: CGPoint?
  }

  struct Dependencies {
    var analyze: (Input, FrameIdentity, PoseDetectionManager.FramePose) throws -> Analysis
    var extractPose: (Input, FrameIdentity) -> PoseDetectionManager.FramePose = { _, identity in
      .init(identity: identity, joints: [:])
    }
    var extractRacketPose: ((Input, FrameIdentity) -> PoseDetectionManager.FramePose)? = nil
    var analyzeRacket: (Input, PoseDetectionManager.FramePose) -> RacketLandmarks? = { _, _ in nil }
    var preloadRacket: (() -> Void)?
    var publishPose: (PoseDetectionManager.FramePose) -> Void = { _ in }
    var reset: () -> Void = {}
    var bufferDiagnostics: () -> GridTrackNetDetector.Diagnostics = { .init(ringCount: 0, uniquePreparedBufferCount: 0) }
    var now: () -> CFTimeInterval = CACurrentMediaTime
    var worker: (@escaping () -> Void) -> Void
    var publication: (@escaping () -> Void) -> Void
  }

  struct Lease {
    let id = UUID()
    let identity: FrameIdentity
  }

  struct Diagnostics {
    fileprivate(set) var admitted: UInt64 = 0
    fileprivate(set) var dropped: UInt64 = 0
    fileprivate(set) var completed: UInt64 = 0
    fileprivate(set) var released: UInt64 = 0
    fileprivate(set) var currentLeases = 0
    fileprivate(set) var publications = 0
    fileprivate(set) var leaseHighWater = 0
    fileprivate(set) var publicationHighWater = 0
    let pendingInputs = 0
    fileprivate(set) var preparedRingCount = 0
    fileprivate(set) var uniquePreparedBufferCount = 0
  }

  // The small scheduler state outlives an owner if a held scheduler retains a job.
  // Jobs capture it, never the manager, so teardown still releases the owned lease.
  private final class State {
    let lock = NSRecursiveLock()
    var sourceID: UUID?
    var generation = UUID()
    var sequence: UInt64 = 0
    var lastTime: CMTime?
    var lease: Lease?
    var needsReset = false
    var analysisMode: AnalysisMode = .serve
    var racketPreloadActive = false
    var racketPreloadRequested = false
    var diagnostics = Diagnostics()

    func isCurrent(_ identity: FrameIdentity) -> Bool {
      sourceID == identity.sourceID && generation == identity.generation
    }

    func reserve(_ value: Lease) {
      lease = value
      diagnostics.currentLeases = 1
      diagnostics.leaseHighWater = 1
    }

    func markPublication() {
      lock.lock()
      diagnostics.publications = 1
      diagnostics.publicationHighWater = 1
      lock.unlock()
    }

    func release(_ owned: Lease) {
      lock.lock()
      defer { lock.unlock() }
      guard lease?.id == owned.id else { return }
      lease = nil
      diagnostics.currentLeases = 0
      diagnostics.publications = 0
      Self.increment(&diagnostics.released)
    }

    func takeReset() -> Bool {
      lock.lock()
      defer { lock.unlock() }
      let reset = needsReset
      needsReset = false
      return reset
    }

    static func increment(_ value: inout UInt64) {
      if value < UInt64.max { value += 1 }
    }
  }

  @Published var ballPosition: CGPoint?
  @Published private(set) var racketTrack: RacketTrack?
  var onBallTrack: (([GridTrackNetDetector.Sample]) -> Void)?
  var onApex: (() -> Void)?
  var onFrameProcessed: (() -> Void)?
  var onPoseFrame: ((PoseDetectionManager.FrameObservation) -> Void)?
  private let dependencies: Dependencies
  private let overlayTIndex: Int
  private let apexDetector = ServeTossApexDetector()
  private let state = State()
  private var racketTiming = RacketTiming()
  private let compatibilitySourceID = UUID()

  var diagnostics: Diagnostics {
    state.lock.lock()
    defer { state.lock.unlock() }
    var value = state.diagnostics
    let buffers = dependencies.bufferDiagnostics()
    value.preparedRingCount = buffers.ringCount
    value.uniquePreparedBufferCount = buffers.uniquePreparedBufferCount
    return value
  }

  init(dependencies: Dependencies, overlayTIndex: Int = 4, initialSequence: UInt64 = 0) {
    self.dependencies = dependencies
    self.overlayTIndex = overlayTIndex
    state.sequence = initialSequence
  }

  var cueDiagnostics: ServeTossApexDetector.CueDiagnostics {
    state.lock.lock()
    defer { state.lock.unlock() }
    return apexDetector.diagnostics
  }

  func racketTimingSnapshot(at now: CFTimeInterval) -> RacketTiming.Snapshot {
    state.lock.lock()
    defer { state.lock.unlock() }
    return racketTiming.snapshot(at: now)
  }

  // Change while ingress is stopped; camera/video then reopen a fresh generation.
  func setAnalysisMode(_ mode: AnalysisMode) {
    state.lock.lock()
    defer { state.lock.unlock() }
    guard state.analysisMode != mode else { return }
    state.analysisMode = mode
    resetTrackingState()
  }

  func setPoseOnly(_ enabled: Bool) {
    setAnalysisMode(enabled ? .backhand : .serve)
  }

  func setRacketPreloadActive(_ active: Bool) {
    guard let preload = dependencies.preloadRacket else { return }
    state.lock.lock()
    state.racketPreloadActive = active
    let shouldSchedule = active && state.analysisMode == .racket && !state.racketPreloadRequested
    if shouldSchedule { state.racketPreloadRequested = true }
    state.lock.unlock()
    guard shouldSchedule else { return }

    dependencies.worker { [weak self] in
      guard let self else { return }
      state.lock.lock()
      let stillActive = state.racketPreloadActive && state.analysisMode == .racket
      if !stillActive { state.racketPreloadRequested = false }
      state.lock.unlock()
      if stillActive { autoreleasepool { preload() } }
    }
  }

  convenience init(poseDetectionManager: PoseDetectionManager?, overlayTIndex: Int = 2,
                   dependencies: Dependencies? = nil,
                   productionFactory: ((PoseDetectionManager?) -> Dependencies)? = nil) {
    self.init(dependencies: dependencies ?? (productionFactory ?? Self.productionDependencies)(poseDetectionManager),
              overlayTIndex: overlayTIndex)
  }

  private static func productionDependencies(pose: PoseDetectionManager?) -> Dependencies {
    // Only the production initializer evaluates these real backend constructors.
    let grid = GridTrackNetDetector()
    let color = ColorKalmanBallDetector()
    let racket = RacketDetector()
    let queue = DispatchQueue(label: "ml.ball.analysis", qos: .userInitiated)
    return Dependencies(analyze: { input, identity, framePose in
      switch AppConfig.ballDetectionMethod {
      case .gridTrackNet:
        color.reset()
        guard grid.pushFrame(input: input, identity: identity, pose: framePose) else {
          return Analysis(samples: nil, position: nil)
        }
        return Analysis(samples: grid.detectAllSamplesIfReady(), position: nil)
      case .colorKalman:
        guard let pixels = PixelBufferScaler.shared.copyApplyingOrientation(
          input.pixelBuffer, orientation: input.orientation
        ) else { return Analysis(samples: nil, position: nil) }
        return Analysis(samples: nil, position: color.process(pixelBuffer: pixels,
          shoulderX: framePose.joints[.rightShoulder]?.location.x))
      }
    }, extractPose: { input, identity in
      pose?.extractPose(in: input.pixelBuffer, orientation: input.orientation, identity: identity)
        ?? .init(identity: identity, joints: [:])
    }, extractRacketPose: { input, identity in
      guard RacketDetector.isAvailable else { return .init(identity: identity, joints: [:]) }
      return pose?.extractPose(in: input.pixelBuffer, orientation: input.orientation,
                              identity: identity, foregroundIn: input.orientedSize)
        ?? .init(identity: identity, joints: [:])
    }, analyzeRacket: { input, framePose in
      racket.detect(in: input.pixelBuffer, orientation: input.orientation, pose: framePose)
    }, preloadRacket: { racket.preload() }, publishPose: { pose?.publish($0) },
    reset: { grid.clear(); color.reset() },
    bufferDiagnostics: { grid.diagnostics },
    worker: { queue.async(execute: $0) }, publication: { DispatchQueue.main.async(execute: $0) })
  }

  @discardableResult
  func process(input: Input, expectedGeneration: UUID? = nil) -> Bool {
    admit(input, expectedGeneration: expectedGeneration, inspection: nil)
  }

  @discardableResult
  func inspectRacket(input: Input, expectedGeneration: UUID,
                     completion: @escaping (RacketLandmarks?) -> Void) -> Bool {
    admit(input, expectedGeneration: expectedGeneration, inspection: completion)
  }

  private func admit(_ input: Input, expectedGeneration: UUID?,
                     inspection: ((RacketLandmarks?) -> Void)?) -> Bool {
    state.lock.lock()
    let mode = state.analysisMode
    let streamsFrame = inspection == nil
    guard expectedGeneration == nil || expectedGeneration == state.generation,
          streamsFrame || mode == .racket,
          state.lease == nil, input.sourceTime.isValid, input.sourceTime.isNumeric,
          CMTimeGetSeconds(input.sourceTime).isFinite,
          state.sourceID == nil || state.sourceID == input.sourceID,
          !streamsFrame || (state.lastTime.map { CMTimeCompare(input.sourceTime, $0) > 0 } ?? true),
          !streamsFrame || state.sequence < UInt64.max else {
      State.increment(&state.diagnostics.dropped)
      state.lock.unlock()
      return false
    }
    state.sourceID = input.sourceID
    if streamsFrame {
      state.sequence += 1
      state.lastTime = input.sourceTime
    }
    let owned = Lease(identity: FrameIdentity(sourceID: input.sourceID,
      generation: state.generation, sequence: streamsFrame ? state.sequence : 0, sourceTime: input.sourceTime))
    state.reserve(owned)
    State.increment(&state.diagnostics.admitted)
    state.lock.unlock()

    let state = self.state
    let dependencies = self.dependencies
    let captureTime = input.captureHostTime
    let frameTime = captureTime ?? input.ingressTime
    let deadline = mode == .racket && streamsFrame ? frameTime + RacketTrack.maximumAge : nil
    dependencies.worker { [weak self, state, dependencies] in
      guard self != nil else {
        state.release(owned)
        if let inspection { dependencies.publication { inspection(nil) } }
        return
      }
      if state.takeReset() { dependencies.reset() }
      state.lock.lock()
      let current = state.isCurrent(owned.identity)
      state.lock.unlock()
      var pose = PoseDetectionManager.FramePose(identity: owned.identity, joints: [:])
      var result: Analysis?
      var landmarks: RacketLandmarks?
      if current && (deadline.map { dependencies.now() < $0 } ?? true) {
        let extractPose = mode == .racket
          ? dependencies.extractRacketPose ?? dependencies.extractPose : dependencies.extractPose
        let extracted = extractPose(input, owned.identity)
        // A mismatched pose is missing, never a substitute for this frame.
        pose = AnalysisFrame.Metadata.associatedPose(extracted, identity: owned.identity)
        switch mode {
        case .serve:
          result = try? dependencies.analyze(input, owned.identity, pose)
        case .backhand:
          break
        case .racket:
          state.lock.lock()
          let stillCurrent = state.isCurrent(owned.identity)
          state.lock.unlock()
          if stillCurrent && (deadline.map { dependencies.now() < $0 } ?? true) {
            landmarks = autoreleasepool { dependencies.analyzeRacket(input, pose) }
          }
        }
      }
      if state.takeReset() { dependencies.reset() }
      state.markPublication()
      // Capture value results only: this closure does not retain Input/pixels/tensors.
      let completedResult = result
      let completedLandmarks = landmarks.flatMap { RacketTrack.isValid($0) ? $0 : nil }
      let observation = PoseDetectionManager.FrameObservation(pose: pose,
        orientedSize: input.orientedSize, ingressTime: input.ingressTime)
      dependencies.publication { [weak self, state] in
        defer { state.release(owned) }
        guard let self else { inspection?(nil); return }
        self.publish(completedResult, landmarks: completedLandmarks, mode: mode,
                     observation: observation, captureTime: captureTime, lease: owned, inspection: inspection)
      }
    }
    return true
  }

  var admissionGeneration: UUID {
    state.lock.lock()
    defer { state.lock.unlock() }
    return state.generation
  }

  private func publish(_ result: Analysis?, landmarks: RacketLandmarks?, mode: AnalysisMode,
                       observation: PoseDetectionManager.FrameObservation, captureTime: CFTimeInterval?, lease: Lease,
                       inspection: ((RacketLandmarks?) -> Void)?) {
    // Serializes reset against the short effect batch, never against Vision/model work.
    // Recursive locking permits a UI/callback subscriber to invalidate synchronously.
    state.lock.lock()
    defer { state.lock.unlock() }
    guard state.lease?.id == lease.id else { inspection?(nil); return }
    State.increment(&state.diagnostics.completed)
    guard state.isCurrent(lease.identity) else {
      clearPublishedValues()
      inspection?(nil)
      return
    }
    if let inspection {
      inspection(landmarks)
      // Inspection publication can cancel or otherwise retire its own analysis.
      if !state.isCurrent(lease.identity) { clearPublishedValues() }
      return
    }
    if mode == .racket {
      let publishedAt = dependencies.now()
      let frameTime = captureTime ?? observation.ingressTime
      if let landmarks, publishedAt - frameTime < RacketTrack.maximumAge {
        racketTrack = RacketTrack(landmarks: landmarks, orientedSize: observation.orientedSize,
          identity: lease.identity, frameHostTime: frameTime, pose: observation.pose, previous: racketTrack)
      } else if racketTrack != nil {
        racketTrack = nil
      }
      guard state.isCurrent(lease.identity) else { clearPublishedValues(); return }
      racketTiming.record(at: publishedAt, captureTime: captureTime, overlay: racketTrack != nil)
      onFrameProcessed?()
      if !state.isCurrent(lease.identity) { clearPublishedValues() }
      return
    }
    apexDetector.reset(sourceID: lease.identity.sourceID, generation: lease.identity.generation)
    dependencies.publishPose(observation.pose)
    guard state.isCurrent(lease.identity) else { clearPublishedValues(); return }
    onPoseFrame?(observation)
    guard state.isCurrent(lease.identity) else { clearPublishedValues(); return }
    ballPosition = result?.samples?.first { $0.tIndex == overlayTIndex }?.position ?? result?.position
    guard state.isCurrent(lease.identity) else { clearPublishedValues(); return }
    if let samples = result?.samples {
      onBallTrack?(samples)
      guard state.isCurrent(lease.identity) else { clearPublishedValues(); return }
      if apexDetector.consume(samples: samples) {
        onApex?()
      }
    }
    guard state.isCurrent(lease.identity) else { clearPublishedValues(); return }
    onFrameProcessed?()
  }

  private func clearPublishedValues() {
    apexDetector.reset(sourceID: state.sourceID ?? compatibilitySourceID, generation: state.generation)
    ballPosition = nil
    if racketTrack != nil { racketTrack = nil }
    dependencies.publishPose(.init(identity: FrameIdentity(sourceID: state.sourceID ?? compatibilitySourceID,
      generation: state.generation, sequence: 0, sourceTime: .invalid), joints: [:]))
  }

  func resetTrackingState(sourceID: UUID? = nil) {
    state.lock.lock()
    state.generation = UUID()
    racketTiming = RacketTiming()
    if let sourceID { state.sourceID = sourceID }
    state.sequence = 0
    state.lastTime = nil
    state.needsReset = true
    // Busy resets occupy no additional slot; their job discards its final effects.
    guard state.lease == nil else { state.lock.unlock(); return }
    let owned = Lease(identity: FrameIdentity(sourceID: state.sourceID ?? compatibilitySourceID,
      generation: state.generation, sequence: 0, sourceTime: .invalid))
    state.reserve(owned)
    state.markPublication()
    state.lock.unlock()
    let state = self.state
    dependencies.publication { [weak self, state] in
      defer { state.release(owned) }
      guard let self else { return }
      state.lock.lock()
      self.clearPublishedValues()
      state.lock.unlock()
    }
    // Model storage is cleared only by the next worker, coalescing idle resets.
  }

  func process(pixelBuffer: CVPixelBuffer) {
    process(pixelBuffer: pixelBuffer, timestamp: CACurrentMediaTime())
  }

  func process(pixelBuffer: CVPixelBuffer, orientation: CGImagePropertyOrientation) {
    process(pixelBuffer: pixelBuffer, timestamp: CACurrentMediaTime(), orientation: orientation)
  }

  func process(pixelBuffer: CVPixelBuffer, timestamp: CFTimeInterval,
               orientation: CGImagePropertyOrientation = .up) {
    process(input: Input(pixelBuffer: pixelBuffer,
      sourceTime: CMTime(seconds: timestamp, preferredTimescale: 1_000_000_000),
      orientation: orientation, sourceID: compatibilitySourceID))
  }
}
