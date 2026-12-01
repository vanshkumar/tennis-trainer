import CoreImage
import CoreML
import CoreVideo
import Foundation
import ImageIO
import Vision

struct RacketLandmarks {
  struct Landmark {
    let point: CGPoint
    let confidence: Float
  }

  let tip: Landmark
  let grip: Landmark
}

/// Runs serially on the analysis worker. Local research packages can also be replayed in a development build.
final class RacketDetector {
  private struct Box {
    let rect: CGRect
    let score: Float
    let wristGap: CGFloat

    var length: CGFloat { max(rect.width, rect.height) }
  }

  private struct CropPrediction {
    let measured: RacketLandmarks
    let refined: RacketLandmarks
  }

  private struct Prediction {
    let crop: CropPrediction
    let quality: CGFloat
  }

  private static let boxName = "RacketBoxes"
  private static let landmarkName = "RacketKeypoints"
  private static let boxSize = 640
  private static let landmarkSize = 256
  private lazy var context = CIContext(options: [.workingColorSpace: NSNull()])
  private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)
  private lazy var models = Self.loadModels()

  private lazy var trainedDetector = TrainedRacketDetector()

  static let isAvailable = TrainedRacketDetector.isAvailable || (modelURL(boxName) != nil && modelURL(landmarkName) != nil)

  /// Called on the same serial worker as detection so both paths use the same loaded models.
  func preload() {
    if trainedDetector == nil { _ = models }
  }

  func detect(in pixelBuffer: CVPixelBuffer, orientation: CGImagePropertyOrientation,
              pose: PoseDetectionManager.FramePose) -> RacketLandmarks? {
    autoreleasepool {
      if let trainedDetector {
        return trainedDetector.detect(in: pixelBuffer, orientation: orientation, pose: pose)
      }
      let wrists = [pose.joints[.leftWrist], pose.joints[.rightWrist]].compactMap { $0 }
      guard !wrists.isEmpty, let models else { return nil }

      let oriented = CIImage(cvPixelBuffer: pixelBuffer).oriented(orientation)
      let size = oriented.extent.size
      guard size.width > 0, size.height > 0 else { return nil }
      let image = oriented.transformed(by: .init(translationX: -oriented.extent.minX,
                                                y: -oriented.extent.minY))
      let wristPixels = wrists.map {
        RacketLandmarks.Landmark(point: CGPoint(x: $0.location.x * size.width,
                                               y: $0.location.y * size.height),
                                 confidence: $0.confidence)
      }
      let boxes = detectBoxes(in: image, model: models.boxes, wrists: wristPixels)
      for box in select(boxes, minimumScore: 0.30, maximumGap: 0.25, overlap: 0.60, count: 2) {
        if let prediction = detectLandmarks(in: image, box: box.rect, model: models.landmarks,
                                            wrists: wristPixels) {
          return prediction.refined
        }
      }

      return recover(in: image, model: models.landmarks, boxes: boxes, wrists: wristPixels)
    }
  }

  private func recover(in image: CIImage, model: MLModel, boxes: [Box],
                       wrists: [RacketLandmarks.Landmark]) -> RacketLandmarks? {
    // A detector miss needs agreement from two different crops near the player's grip.
    let widerBoxes = select(boxes, minimumScore: 0.06, maximumGap: 0.65, overlap: 0.85, count: 4)
    guard widerBoxes.count >= 2 else { return nil }
    let size = image.extent.size
    let alternatives = widerBoxes.compactMap { box -> Prediction? in
      guard let crop = detectLandmarks(in: image, box: box.rect, model: model,
                                      wrists: wrists, cropScale: 1.8) else { return nil }
      let landmarks = crop.measured
      let confidence = min(landmarks.tip.confidence, landmarks.grip.confidence)
      let length = distance(landmarks.tip.point, landmarks.grip.point, size: size)
      let grip = CGPoint(x: landmarks.grip.point.x * size.width, y: landmarks.grip.point.y * size.height)
      let gripDistance = (wrists.map { hypot($0.point.x - grip.x, $0.point.y - grip.y) }.min()
                          ?? .infinity) / max(1, length)
      guard confidence >= 0.40, gripDistance <= 0.28, length >= box.length * 0.5 else { return nil }
      let quality = CGFloat(confidence) + 0.25 * CGFloat(box.score) - 0.25 * gripDistance
      return Prediction(crop: crop, quality: quality)
    }

    var pair: (first: Prediction, second: Prediction)?
    for (index, first) in alternatives.enumerated() {
      for second in alternatives.dropFirst(index + 1) {
        let quality = first.quality + second.quality
        if let pair, quality <= pair.first.quality + pair.second.quality { continue }
        if agree(first.crop.measured, second.crop.measured, size: size) {
          pair = (first, second)
        }
      }
    }
    guard let pair else { return nil }
    // Refine only the already accepted pair and preserve its original agreement.
    let useRefinement = agree(pair.first.crop.refined, pair.second.crop.refined, size: size)
    let first = useRefinement ? pair.first.crop.refined : pair.first.crop.measured
    let second = useRefinement ? pair.second.crop.refined : pair.second.crop.measured
    return RacketLandmarks(
      tip: blend(first.tip, second.tip, firstWeight: pair.first.quality, secondWeight: pair.second.quality),
      grip: blend(first.grip, second.grip, firstWeight: pair.first.quality, secondWeight: pair.second.quality))
  }

  private func distance(_ first: CGPoint, _ second: CGPoint, size: CGSize) -> CGFloat {
    hypot((first.x - second.x) * size.width, (first.y - second.y) * size.height)
  }

  private func agree(_ first: RacketLandmarks, _ second: RacketLandmarks, size: CGSize) -> Bool {
    let meanLength = (distance(first.tip.point, first.grip.point, size: size)
                      + distance(second.tip.point, second.grip.point, size: size)) / 2
    guard max(distance(first.tip.point, second.tip.point, size: size),
              distance(first.grip.point, second.grip.point, size: size)) <= 0.12 * meanLength else { return false }
    func angle(_ racket: RacketLandmarks) -> CGFloat {
      atan2((racket.tip.point.y - racket.grip.point.y) * size.height,
            (racket.tip.point.x - racket.grip.point.x) * size.width)
    }
    let difference = angle(first) - angle(second)
    return abs(atan2(sin(difference), cos(difference))) <= 12 * .pi / 180
  }

  private func blend(_ first: RacketLandmarks.Landmark, _ second: RacketLandmarks.Landmark,
                     firstWeight: CGFloat, secondWeight: CGFloat) -> RacketLandmarks.Landmark {
    let fraction = secondWeight / (firstWeight + secondWeight)
    return .init(point: CGPoint(x: first.point.x + (second.point.x - first.point.x) * fraction,
                               y: first.point.y + (second.point.y - first.point.y) * fraction),
                 confidence: min(first.confidence, second.confidence))
  }

  private static func modelURL(_ name: String) -> URL? {
    Bundle.main.url(forResource: name, withExtension: "mlmodelc")
  }

  private static func loadModels() -> (boxes: MLModel, landmarks: MLModel)? {
    guard let boxURL = modelURL(boxName), let landmarkURL = modelURL(landmarkName) else {
      return nil
    }
    do {
      let configuration = MLModelConfiguration()
      return (try MLModel(contentsOf: boxURL, configuration: configuration),
              try MLModel(contentsOf: landmarkURL, configuration: configuration))
    } catch {
      NSLog("Could not load the racket tracking models: %@", String(describing: error))
      return nil
    }
  }

  private func detectBoxes(in image: CIImage, model: MLModel,
                           wrists: [RacketLandmarks.Landmark]) -> [Box] {
    let size = image.extent.size
    let side = CGFloat(Self.boxSize)
    let fit = min(side / size.width, side / size.height)
    let fitted = CGSize(width: (size.width * fit).rounded(), height: (size.height * fit).rounded())
    let scaleX = fitted.width / size.width
    let scaleY = fitted.height / size.height
    guard scaleX > 0, scaleY > 0 else { return [] }

    // MMDetection pads the resized image on the right and bottom with pixel value 114.
    let padded = image.transformed(by: .init(a: scaleX, b: 0, c: 0, d: scaleY,
                                             tx: 0, ty: side - fitted.height))
    let gray = CGFloat(114.0 / 255.0)
    guard let prediction = predict(in: padded, side: Self.boxSize, model: model,
      output: "boxes", background: .init(red: gray, green: gray, blue: gray)),
      prediction.shape.map(\.intValue) == [1, 32, 5] else { return [] }

    var candidates: [Box] = []
    for row in 0..<32 {
      let score = prediction[[0, NSNumber(value: row), 4]].floatValue
      guard score.isFinite, score >= 0.06 else { continue }
      let coordinates = (0..<4).map { CGFloat(prediction[[0, NSNumber(value: row),
                                                          NSNumber(value: $0)]].doubleValue) }
      guard coordinates.allSatisfy(\.isFinite), coordinates[0] < coordinates[2],
            coordinates[1] < coordinates[3] else { continue }

      let left = max(0, coordinates[0]), top = max(0, coordinates[1])
      let right = min(fitted.width, coordinates[2]), bottom = min(fitted.height, coordinates[3])
      guard right > left, bottom > top else { continue }
      let box = CGRect(x: left / scaleX, y: (fitted.height - bottom) / scaleY,
                       width: (right - left) / scaleX, height: (bottom - top) / scaleY)
      let length = max(box.width, box.height)
      guard length >= 8, box.width * box.height < size.width * size.height * 0.5 else { continue }

      let distance = wrists.map { wrist in
        hypot(max(box.minX - wrist.point.x, wrist.point.x - box.maxX, 0),
              max(box.minY - wrist.point.y, wrist.point.y - box.maxY, 0))
      }.min() ?? .infinity
      candidates.append(Box(rect: box, score: score, wristGap: distance))
    }

    return candidates.sorted(by: {
      let first = $0.wristGap / $0.length
      let second = $1.wristGap / $1.length
      return first == second ? $0.score > $1.score : first < second
    })
  }

  private func select(_ candidates: [Box], minimumScore: Float, maximumGap: CGFloat,
                      overlap: CGFloat, count: Int) -> [Box] {
    var boxes: [Box] = []
    for candidate in candidates {
      guard candidate.score >= minimumScore, candidate.wristGap <= max(8, candidate.length * maximumGap),
            !boxes.contains(where: { Self.overlap($0.rect, candidate.rect) > overlap }) else { continue }
      boxes.append(candidate)
      if boxes.count == count { break }
    }
    return boxes
  }

  private func detectLandmarks(in image: CIImage, box: CGRect, model: MLModel,
                               wrists: [RacketLandmarks.Landmark],
                               cropScale: CGFloat = 1.25) -> CropPrediction? {
    // A wider recovery crop gives tightly proposed rackets room for the full grip and tip.
    let length = max(box.width, box.height) * cropScale
    let crop = CGRect(x: box.midX - length / 2, y: box.midY - length / 2,
                      width: length, height: length)
    let scale = CGFloat(Self.landmarkSize) / length
    let cropped = image.transformed(by: .init(a: scale, b: 0, c: 0, d: scale,
                                              tx: -crop.minX * scale, ty: -crop.minY * scale))
    guard let prediction = predict(in: cropped, side: Self.landmarkSize, model: model,
      output: "landmarks", background: .black) else { return nil }
    let shape = prediction.shape.map(\.intValue)
    let hasHoop = shape == [1, 5, 3]
    guard hasHoop || shape == [1, 2, 3] else { return nil }

    func read(_ row: NSNumber) -> RacketLandmarks.Landmark? {
      let x = CGFloat(prediction[[0, row, 0]].doubleValue)
      let y = CGFloat(prediction[[0, row, 1]].doubleValue)
      let score = prediction[[0, row, 2]].floatValue
      guard (0...1).contains(x), (0...1).contains(y), score.isFinite, score >= 0.35 else { return nil }
      let point = CGPoint(x: crop.minX + x * crop.width, y: crop.maxY - y * crop.height)
      guard image.extent.contains(point) else { return nil }
      return .init(point: point, confidence: min(1, score))
    }

    guard let tip = read(0), let grip = read(hasHoop ? 2 : 1),
          hypot(tip.point.x - grip.point.x, tip.point.y - grip.point.y) >= max(5, length * 0.18),
          wrists.contains(where: {
            hypot($0.point.x - grip.point.x, $0.point.y - grip.point.y) <= max(10, length * 0.35)
          })
    else { return nil }

    let size = image.extent.size
    func normalized(_ landmark: RacketLandmarks.Landmark) -> RacketLandmarks.Landmark {
      .init(point: CGPoint(x: landmark.point.x / size.width, y: landmark.point.y / size.height),
            confidence: landmark.confidence)
    }
    let measured = RacketLandmarks(tip: normalized(tip), grip: normalized(grip))
    guard hasHoop, let hoopBottom = read(1),
          let gripPoint = Self.refinedGrip(tip: tip.point, hoopBottom: hoopBottom,
                                           measuredGrip: grip.point, wrists: wrists,
                                           imageBounds: image.extent) else {
      return CropPrediction(measured: measured, refined: measured)
    }
    let refinedGrip = normalized(.init(point: gripPoint, confidence: grip.confidence))
    return CropPrediction(measured: measured, refined: .init(tip: measured.tip, grip: refinedGrip))
  }

  static func refinedGrip(tip: CGPoint, hoopBottom: RacketLandmarks.Landmark, measuredGrip: CGPoint,
                          wrists: [RacketLandmarks.Landmark], imageBounds: CGRect) -> CGPoint? {
    guard hoopBottom.confidence.isFinite, hoopBottom.confidence >= 0.35,
          imageBounds.contains(hoopBottom.point) else { return nil }
    let shaftX = measuredGrip.x - tip.x, shaftY = measuredGrip.y - tip.y
    let hoopX = hoopBottom.point.x - tip.x, hoopY = hoopBottom.point.y - tip.y
    let shaftLength = hypot(shaftX, shaftY)
    guard shaftLength >= 5,
          (0.32...0.74).contains(hypot(hoopX, hoopY) / shaftLength) else { return nil }
    let angle = atan2(hoopY, hoopX) - atan2(shaftY, shaftX)
    guard abs(atan2(sin(angle), cos(angle))) <= 22 * .pi / 180 else { return nil }

    // Median tip-to-grip distance was 1.8814 times tip-to-hoop-bottom distance in labeled rackets.
    let projected = CGPoint(x: tip.x + 1.8814 * hoopX, y: tip.y + 1.8814 * hoopY)
    let shiftX = projected.x - measuredGrip.x, shiftY = projected.y - measuredGrip.y
    guard imageBounds.contains(projected),
          (0.025...0.45).contains(hypot(shiftX, shiftY) / shaftLength) else { return nil }

    let gaps = wrists.map { wrist in
      (measured: hypot(wrist.point.x - measuredGrip.x, wrist.point.y - measuredGrip.y),
       projected: hypot(wrist.point.x - projected.x, wrist.point.y - projected.y))
    }
    guard let measuredWrist = gaps.indices.min(by: { gaps[$0].measured < gaps[$1].measured }),
          let projectedWrist = gaps.indices.min(by: { gaps[$0].projected < gaps[$1].projected }),
          measuredWrist == projectedWrist,
          wrists[measuredWrist].confidence.isFinite, wrists[measuredWrist].confidence >= 0.35 else { return nil }
    let gap = gaps[measuredWrist]
    guard gap.projected <= max(8, 0.36 * shaftLength),
          gap.projected <= gap.measured + 0.10 * shaftLength else { return nil }
    return CGPoint(x: measuredGrip.x + 0.7 * shiftX, y: measuredGrip.y + 0.7 * shiftY)
  }

  private func predict(in image: CIImage, side: Int, model: MLModel,
                       output: String, background: CIColor) -> MLMultiArray? {
    let bounds = CGRect(x: 0, y: 0, width: side, height: side)
    var buffer: CVPixelBuffer?
    let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary
    guard CVPixelBufferCreate(nil, side, side, kCVPixelFormatType_32BGRA, attributes, &buffer)
      == kCVReturnSuccess, let buffer else { return nil }

    let fill = CIImage(color: background).cropped(to: bounds)
    context.render(image.composited(over: fill).cropped(to: bounds),
                   to: buffer, bounds: bounds, colorSpace: colorSpace)

    do {
      let inputs = try MLDictionaryFeatureProvider(dictionary: ["image": MLFeatureValue(pixelBuffer: buffer)])
      return try model.prediction(from: inputs).featureValue(for: output)?.multiArrayValue
    } catch {
      return nil
    }
  }

  static func overlap(_ first: CGRect, _ second: CGRect) -> CGFloat {
    let intersection = first.intersection(second)
    guard !intersection.isNull else { return 0 }
    let area = intersection.width * intersection.height
    return area / (first.width * first.height + second.width * second.height - area)
  }
}
