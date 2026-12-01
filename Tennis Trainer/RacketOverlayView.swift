import AVFoundation
import QuartzCore
import SwiftUI

struct RacketOverlayView: View {
  enum Placement {
    case fill
    case fit(AVPlayerLayer? = nil)
  }

  let landmarks: RacketLandmarks
  let orientedSize: CGSize
  let trail: [CGPoint]
  let placement: Placement

  var body: some View {
    GeometryReader { geometry in
      let viewport = CGRect(origin: .zero, size: geometry.size)
      let imageRect = Self.imageRect(for: orientedSize, in: viewport, placement: placement)
      if !imageRect.isEmpty {
        Canvas { context, _ in
          context.clip(to: Path(imageRect.intersection(viewport)))

          if trail.count > 1 {
            var trace = Path()
            trace.addLines(trail.map { Self.position($0, in: imageRect) })
            context.stroke(trace, with: .color(.cyan.opacity(0.65)),
                           style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
          }

          let grip = Self.position(landmarks.grip.point, in: imageRect)
          let tip = Self.position(landmarks.tip.point, in: imageRect)
          var axis = Path()
          axis.addLines([grip, tip])
          context.stroke(axis, with: .color(.black.opacity(0.75)),
                         style: StrokeStyle(lineWidth: 5, lineCap: .round))
          context.stroke(axis, with: .color(.cyan),
                         style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
          context.fill(Path(ellipseIn: CGRect(x: grip.x - 3, y: grip.y - 3, width: 6, height: 6)),
                       with: .color(.cyan))
          context.fill(Path(ellipseIn: CGRect(x: tip.x - 3, y: tip.y - 3, width: 6, height: 6)),
                       with: .color(.white))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Tracked racket")
        .accessibilityIdentifier("racket.overlay")
      }
    }
    .allowsHitTesting(false)
  }

  static func imageRect(for size: CGSize, in bounds: CGRect, placement: Placement) -> CGRect {
    guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0,
          bounds.width > 0, bounds.height > 0 else { return .zero }

    let horizontalScale = bounds.width / size.width
    let verticalScale = bounds.height / size.height
    let scale: CGFloat
    switch placement {
    case .fill:
      scale = max(horizontalScale, verticalScale)
    case .fit(let playerLayer):
      if let playerLayer, playerLayer.bounds.size == bounds.size, !playerLayer.videoRect.isEmpty {
        let layerBounds = playerLayer.bounds
        return playerLayer.videoRect.offsetBy(dx: bounds.minX - layerBounds.minX,
                                              dy: bounds.minY - layerBounds.minY)
      }
      scale = min(horizontalScale, verticalScale)
    }
    let width = size.width * scale
    let height = size.height * scale
    return CGRect(x: bounds.midX - width / 2, y: bounds.midY - height / 2,
                  width: width, height: height)
  }

  static func position(_ point: CGPoint, in imageRect: CGRect) -> CGPoint {
    CGPoint(x: imageRect.minX + point.x * imageRect.width,
            y: imageRect.minY + (1 - point.y) * imageRect.height)
  }
}

struct RacketTrackingOverlay: View {
  @ObservedObject var manager: BallDetectionManager
  let placement: RacketOverlayView.Placement
  @State private var expired: BallDetectionManager.FrameIdentity?

  var body: some View {
    if let track = manager.racketTrack, track.identity != expired,
       CACurrentMediaTime() - track.frameHostTime < RacketTrack.maximumAge {
      RacketOverlayView(landmarks: track.landmarks, orientedSize: track.orientedSize,
                        trail: track.trail, placement: placement)
        .task(id: track.identity) {
          let remaining = RacketTrack.maximumAge - (CACurrentMediaTime() - track.frameHostTime)
          do {
            if remaining > 0 { try await Task.sleep(for: .seconds(remaining)) }
            try Task.checkCancellation()
            expired = track.identity
          } catch {
            // A new observation or a source change owns the overlay now.
          }
        }
    }
  }
}
