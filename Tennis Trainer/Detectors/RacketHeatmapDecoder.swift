import CoreGraphics
import CoreML
import Foundation

enum RacketHeatmapDecoder {
  /// All points are normalized within the square model input, measured from the top left.
  struct Result {
    let tip: RacketLandmarks.Landmark
    let grip: RacketLandmarks.Landmark
    let silhouetteSupport: Double
  }

  static func decode(_ heatmaps: MLMultiArray) -> Result? {
    let side = 32
    guard heatmaps.dataType == .float32,
          heatmaps.shape.map(\.intValue) == [1, 3, side, side] else { return nil }

    return heatmaps.withUnsafeBytes { bytes in
      let values = bytes.bindMemory(to: Float.self)
      let strides = heatmaps.strides.map(\.intValue)
      func logit(_ channel: Int, x: Int, y: Int) -> Double {
        Double(values[channel * strides[1] + y * strides[2] + x * strides[3]])
      }

      func landmark(_ channel: Int) -> RacketLandmarks.Landmark? {
        var peak = -Double.infinity
        var peakX = 0, peakY = 0
        for y in 0..<side {
          for x in 0..<side {
            let value = logit(channel, x: x, y: y)
            guard value.isFinite else { return nil }
            if value > peak {
              peak = value
              peakX = x
              peakY = y
            }
          }
        }

        var total = 0.0, local = 0.0, xSum = 0.0, ySum = 0.0
        for y in 0..<side {
          for x in 0..<side {
            let mass = exp(logit(channel, x: x, y: y) - peak)
            total += mass
            if abs(x - peakX) <= 1 && abs(y - peakY) <= 1 {
              local += mass
              xSum += Double(x) * mass
              ySum += Double(y) * mass
            }
          }
        }
        let location = CGPoint(x: xSum / (local * Double(side)), y: ySum / (local * Double(side)))
        return .init(point: location, confidence: Float(1 / total))
      }

      guard let tip = landmark(0), let grip = landmark(1) else { return nil }
      // The segmentation channel measures the visible racket along the predicted center line.
      var support = 0.0
      for sample in 0..<7 {
        let t = 0.12 + 0.76 * Double(sample) / 6
        func center(_ a: CGFloat, _ b: CGFloat) -> Int {
          let nearest = ((a * t + b * (1 - t)) * Double(side) - 0.5).rounded(.toNearestOrEven)
          return min(side - 1, max(0, Int(nearest)))
        }
        let x = center(tip.point.x, grip.point.x)
        let y = center(tip.point.y, grip.point.y)
        var peak = -Double.infinity
        for row in max(0, y - 1)...min(side - 1, y + 1) {
          for col in max(0, x - 1)...min(side - 1, x + 1) {
            let value = logit(2, x: col, y: row)
            guard value.isFinite else { return nil }
            peak = max(peak, value)
          }
        }
        support += 1 / (1 + exp(-peak))
      }
      return Result(tip: tip, grip: grip, silhouetteSupport: support / 7)
    }
  }
}
