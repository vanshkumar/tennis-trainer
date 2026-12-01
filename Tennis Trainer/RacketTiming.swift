import Foundation

/// Samples are recorded at publication using the same monotonic clock as camera capture.
struct RacketTiming {
  struct Snapshot: Equatable {
    let p95Milliseconds: Double?
    let overlaysPerSecond: Int
  }

  private struct Sample {
    let published: TimeInterval
    let ageMilliseconds: Double?
    let overlay: Bool
  }

  private var samples: [Sample] = []

  mutating func record(at published: TimeInterval, captureTime: TimeInterval?, overlay: Bool) {
    // Trim in batches so the camera path usually only appends one small value.
    if let first = samples.first, first.published <= published - 2 {
      samples.removeAll { $0.published <= published - 1 }
    }
    let age = captureTime.flatMap { capture -> Double? in
      let milliseconds = (published - capture) * 1_000
      return milliseconds.isFinite && milliseconds >= 0 ? milliseconds : nil
    }
    samples.append(Sample(published: published, ageMilliseconds: age, overlay: overlay))
  }

  func snapshot(at now: TimeInterval) -> Snapshot {
    let recent = samples.filter { $0.published > now - 1 && $0.published <= now }
    let ages = recent.compactMap(\.ageMilliseconds).sorted()
    let rank = Int(ceil(0.95 * Double(ages.count)))
    return Snapshot(p95Milliseconds: rank > 0 ? ages[rank - 1] : nil,
                    overlaysPerSecond: recent.filter(\.overlay).count)
  }
}
