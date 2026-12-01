import CoreImage
import CoreML
import CoreVideo
import Foundation
import ImageIO

/// Full-frame racket proposals followed by tip, handle and silhouette inference.
final class TrainedRacketDetector {
  private struct Proposal {
    let rect: CGRect
    let score: Double
    let relativeWristGap: CGFloat
  }

  private let boxes: MLModel
  private let endpoints: MLModel
  private let boxInput: String
  private let boxBuffer: CVPixelBuffer
  private let cropBuffer: CVPixelBuffer
  private let context = CIContext(options: [.workingColorSpace: NSNull()])
  private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)
  private static let cropSize = 256
  private static let boxURL = Bundle.main.url(forResource: "TennisRacketProposals", withExtension: "mlmodelc")
  private static let endpointURL = Bundle.main.url(forResource: "RacketEndpoints", withExtension: "mlmodelc")
  static var isAvailable: Bool { boxURL != nil && endpointURL != nil }

  convenience init?() {
    guard let boxURL = Self.boxURL, let endpointURL = Self.endpointURL else { return nil }
    self.init(boxURL: boxURL, endpointURL: endpointURL)
  }

  init?(boxURL: URL, endpointURL: URL) {
    do {
      let boxConfiguration = MLModelConfiguration()
      // FP32 activations preserve small-racket localization with the compressed weights.
      boxConfiguration.computeUnits = .cpuAndGPU
      boxes = try MLModel(contentsOf: boxURL, configuration: boxConfiguration)
      endpoints = try MLModel(contentsOf: endpointURL, configuration: MLModelConfiguration())
    } catch {
      NSLog("Could not load trained racket detector: %@", String(describing: error))
      return nil
    }
    guard let input = boxes.modelDescription.inputDescriptionsByName.first(where: { $0.value.type == .image })?.key,
          let boxBuffer = RacketBoxResize.makeBuffer(width: RacketBoxResize.side, height: RacketBoxResize.side),
          let cropBuffer = RacketBoxResize.makeBuffer(width: Self.cropSize, height: Self.cropSize) else { return nil }
    self.boxInput = input
    self.boxBuffer = boxBuffer
    self.cropBuffer = cropBuffer
  }

  /// Called serially by the analysis worker. Each model consumes its buffer before the next render.
  func detect(in pixels: CVPixelBuffer, orientation: CGImagePropertyOrientation,
              pose: PoseDetectionManager.FramePose) -> RacketLandmarks? {
    let oriented = CIImage(cvPixelBuffer: pixels).oriented(orientation)
    let size = oriented.extent.size
    let wrists = [pose.joints[.leftWrist], pose.joints[.rightWrist]].compactMap { joint -> CGPoint? in
      guard let joint, joint.confidence.isFinite, joint.confidence > 0.30,
            (0...1).contains(joint.location.x), (0...1).contains(joint.location.y) else { return nil }
      return CGPoint(x: joint.location.x * size.width, y: (1 - joint.location.y) * size.height)
    }
    guard !wrists.isEmpty, RacketBoxResize.resize(pixels, orientation: orientation, into: boxBuffer),
          let input = try? MLDictionaryFeatureProvider(dictionary: [boxInput: MLFeatureValue(pixelBuffer: boxBuffer)]),
          let output = try? boxes.prediction(from: input),
          let rects = output.featureValue(for: "boxes_cxcywh")?.multiArrayValue,
          let logits = output.featureValue(for: "racket_logits")?.multiArrayValue else { return nil }
    let proposals = Self.proposals(rects: rects, logits: logits, size: size, wrists: wrists)
    guard !proposals.isEmpty else { return nil }
    let image = oriented.transformed(by: .init(translationX: -oriented.extent.minX, y: -oriented.extent.minY))
    for scale in [1.25, 1.55] {
      for rect in proposals {
        let side = max(rect.width, rect.height) * scale
        let crop = CGRect(x: rect.midX - side / 2, y: rect.midY - side / 2, width: side, height: side)
        if let landmarks = landmarks(in: image, crop: crop, wrists: wrists) { return landmarks }
      }
    }
    return nil
  }

  private static func proposals(rects: MLMultiArray, logits: MLMultiArray,
                                size: CGSize, wrists: [CGPoint]) -> [CGRect] {
    guard rects.shape.map(\.intValue) == [1, 100, 4], logits.shape.map(\.intValue) == [1, 100] else { return [] }
    var queries: [(index: Int, logit: Double)] = []
    for index in 0..<100 {
      let key: [NSNumber] = [0, NSNumber(value: index)]
      let value = logits[key].doubleValue
      if value.isFinite { queries.append((index, value)) }
    }
    queries.sort { first, second in
      first.logit == second.logit ? first.index < second.index : first.logit > second.logit
    }
    var proposals: [Proposal] = []
    for item in queries.prefix(32) {
      let index = NSNumber(value: item.index)
      let score = 1 / (1 + exp(-item.logit))
      guard score >= 0.30 else { break }
      let coordinates: [CGFloat] = (0..<4).map { column in
        let key: [NSNumber] = [0, index, NSNumber(value: column)]
        return CGFloat(rects[key].doubleValue)
      }
      guard coordinates.allSatisfy(\.isFinite) else { continue }
      let width = coordinates[2] * size.width, height = coordinates[3] * size.height
      guard min(width, height) > 0 else { continue }
      let rect = CGRect(x: coordinates[0] * size.width - width / 2,
                        y: coordinates[1] * size.height - height / 2, width: width, height: height)
        .intersection(CGRect(origin: .zero, size: size))
      let side = max(rect.width, rect.height)
      guard !rect.isEmpty, side >= 8 else { continue }
      let gaps: [CGFloat] = wrists.map { wrist in
        let dx = max(0, max(rect.minX - wrist.x, wrist.x - rect.maxX))
        let dy = max(0, max(rect.minY - wrist.y, wrist.y - rect.maxY))
        return hypot(dx, dy)
      }
      let distance = gaps.min() ?? .infinity
      guard distance <= max(8, 0.42 * side) else { continue }
      proposals.append(.init(rect: rect, score: score, relativeWristGap: distance / side))
    }
    let ranked = proposals.sorted { a, b in
      a.score == b.score ? a.relativeWristGap < b.relativeWristGap : a.score > b.score
    }
    var selected: [CGRect] = []
    for item in ranked where selected.allSatisfy({ RacketDetector.overlap(item.rect, $0) <= 0.63 }) {
      selected.append(item.rect)
      if selected.count == 2 { break }
    }
    return selected
  }

  private func landmarks(in image: CIImage, crop: CGRect, wrists: [CGPoint]) -> RacketLandmarks? {
    let scale = CGFloat(Self.cropSize) / crop.width
    let bounds = CGRect(x: 0, y: 0, width: Self.cropSize, height: Self.cropSize)
    let patch = image.transformed(by: .init(a: scale, b: 0, c: 0, d: scale,
                                            tx: -crop.minX * scale, ty: -(image.extent.height - crop.maxY) * scale))
    context.render(patch.composited(over: CIImage(color: .black)).cropped(to: bounds),
                   to: cropBuffer, bounds: bounds, colorSpace: colorSpace)
    guard let inputs = try? MLDictionaryFeatureProvider(dictionary: ["image": MLFeatureValue(pixelBuffer: cropBuffer)]),
          let output = try? endpoints.prediction(from: inputs),
          let heatmaps = output.featureValue(for: "heatmaps")?.multiArrayValue,
          let result = RacketHeatmapDecoder.decode(heatmaps),
          min(result.tip.confidence, result.grip.confidence) >= 0.04,
          result.silhouetteSupport >= 0.30 else { return nil }

    func source(_ point: CGPoint) -> CGPoint {
      CGPoint(x: crop.minX + point.x * crop.width, y: crop.minY + point.y * crop.height)
    }
    let tip = source(result.tip.point), grip = source(result.grip.point)
    guard image.extent.contains(tip), image.extent.contains(grip),
          hypot(tip.x - grip.x, tip.y - grip.y) >= max(5, 0.18 * crop.width),
          wrists.contains(where: { hypot($0.x - grip.x, $0.y - grip.y) <= max(10, 0.35 * crop.width) })
    else { return nil }
    func normalized(_ point: CGPoint, _ confidence: Float) -> RacketLandmarks.Landmark {
      .init(point: CGPoint(x: point.x / image.extent.width, y: 1 - point.y / image.extent.height),
            confidence: confidence)
    }
    return .init(tip: normalized(tip, result.tip.confidence), grip: normalized(grip, result.grip.confidence))
  }
}
