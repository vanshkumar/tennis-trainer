import XCTest
@testable import Tennis_Trainer

final class RacketOverlayViewTests: XCTestCase {
  @MainActor
  func testPortraitVideoMapsInsidePillarbox() {
    let viewport = CGRect(x: 0, y: 0, width: 320, height: 180)
    let rect = RacketOverlayView.imageRect(for: CGSize(width: 90, height: 160),
                                          in: viewport, placement: .fit())

    XCTAssertEqual(rect, CGRect(x: 109.375, y: 0, width: 101.25, height: 180))
    XCTAssertEqual(RacketOverlayView.position(CGPoint(x: 0, y: 1), in: rect),
                   CGPoint(x: 109.375, y: 0))
    XCTAssertEqual(RacketOverlayView.position(CGPoint(x: 1, y: 0), in: rect),
                   CGPoint(x: 210.625, y: 180))
  }

  @MainActor
  func testCameraOverlayMapsToCroppedImage() {
    let viewport = CGRect(x: 0, y: 0, width: 180, height: 360)
    let rect = RacketOverlayView.imageRect(for: CGSize(width: 1080, height: 1920),
                                          in: viewport, placement: .fill)

    XCTAssertEqual(rect, CGRect(x: -11.25, y: 0, width: 202.5, height: 360))
    XCTAssertEqual(RacketOverlayView.position(CGPoint(x: 0.5, y: 0.75), in: rect),
                   CGPoint(x: 90, y: 90))
  }
}
