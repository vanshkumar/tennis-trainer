import CoreGraphics
import CoreVideo
import ImageIO

/// Stretches the entire upright BGRA frame into the model's input plane.
enum RacketBoxResize {
  static let side = 312

  private struct Sample {
    let lower: Int
    let upper: Int
    let upperWeight: Float

    var lowerWeight: Float { 1 - upperWeight }
  }

  private static func samples(count: Int, step: Int) -> [Sample] {
    let scale = Float(count) / Float(side)
    return (0..<side).map { output in
      let position = max(0, scale * (Float(output) + 0.5) - 0.5)
      let lower = min(Int(position), count - 1)
      let upper = min(lower + 1, count - 1)
      return Sample(lower: lower * step,
                    upper: upper * step,
                    upperWeight: position - Float(lower))
    }
  }

  static func makeBuffer(width: Int, height: Int) -> CVPixelBuffer? {
    var output: CVPixelBuffer?
    let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary
    guard CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, attributes, &output)
            == kCVReturnSuccess else { return nil }
    return output
  }

  static func resize(
    _ source: CVPixelBuffer,
    orientation: CGImagePropertyOrientation = .up,
    into output: CVPixelBuffer
  ) -> Bool {
    guard CVPixelBufferGetPixelFormatType(source) == kCVPixelFormatType_32BGRA,
          CVPixelBufferGetPixelFormatType(output) == kCVPixelFormatType_32BGRA,
          CVPixelBufferGetWidth(output) == side,
          CVPixelBufferGetHeight(output) == side else { return false }
    guard CVPixelBufferLockBaseAddress(source, .readOnly) == kCVReturnSuccess else { return false }
    defer { CVPixelBufferUnlockBaseAddress(source, .readOnly) }
    guard CVPixelBufferLockBaseAddress(output, []) == kCVReturnSuccess else { return false }
    defer { CVPixelBufferUnlockBaseAddress(output, []) }
    guard let sourceBase = CVPixelBufferGetBaseAddress(source)?.assumingMemoryBound(to: UInt8.self),
          let outputBase = CVPixelBufferGetBaseAddress(output)?.assumingMemoryBound(to: UInt8.self)
          else { return false }

    let width = CVPixelBufferGetWidth(source)
    let height = CVPixelBufferGetHeight(source)
    let row = CVPixelBufferGetBytesPerRow(source)
    let outputRow = CVPixelBufferGetBytesPerRow(output)
    let xMaximum = 4 * (width - 1)
    let yMaximum = row * (height - 1)
    let axes: (offset: Int, x: Int, y: Int, width: Int, height: Int)
    switch orientation {
    case .up: axes = (0, 4, row, width, height)
    case .upMirrored: axes = (xMaximum, -4, row, width, height)
    case .down: axes = (xMaximum + yMaximum, -4, -row, width, height)
    case .downMirrored: axes = (yMaximum, 4, -row, width, height)
    case .leftMirrored: axes = (0, row, 4, height, width)
    case .right: axes = (yMaximum, -row, 4, height, width)
    case .rightMirrored: axes = (xMaximum + yMaximum, -row, -4, height, width)
    case .left: axes = (xMaximum, row, -4, height, width)
    @unknown default: return false
    }

    let horizontal = samples(count: axes.width, step: axes.x)
    let vertical = samples(count: axes.height, step: axes.y)
    for (y, v) in vertical.enumerated() {
      let sourceUpper = sourceBase + axes.offset + v.lower
      let sourceLower = sourceBase + axes.offset + v.upper
      let outputLine = outputBase + y * outputRow
      for (x, h) in horizontal.enumerated() {
        let pixel = outputLine + x * 4
        for component in 0..<3 {
          let top = h.lowerWeight * Float(sourceUpper[h.lower + component])
            + h.upperWeight * Float(sourceUpper[h.upper + component])
          let bottom = h.lowerWeight * Float(sourceLower[h.lower + component])
            + h.upperWeight * Float(sourceLower[h.upper + component])
          let color = (v.lowerWeight * top + v.upperWeight * bottom).rounded(.toNearestOrEven)
          pixel[component] = UInt8(clamping: Int(color))
        }
        pixel[3] = 255
      }
    }
    return true
  }
}
