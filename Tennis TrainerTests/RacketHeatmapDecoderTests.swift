import CoreML
import XCTest
@testable import Tennis_Trainer

final class RacketHeatmapDecoderTests: XCTestCase {
  func testDecodesDirectedEndpointsAndSilhouette_WhenChannelsAreStrided() throws {
    let shape: [NSNumber] = [1, 3, 32, 32]
    let strides: [NSNumber] = [6144, 2048, 64, 2]
    let storage = UnsafeMutablePointer<Float>.allocate(capacity: 6144)
    storage.initialize(repeating: -20, count: 6144)
    let maps = try MLMultiArray(dataPointer: UnsafeMutableRawPointer(storage), shape: shape, dataType: .float32,
                                strides: strides, deallocator: { $0.deallocate() })
    maps[[0, 0, 4, 27]] = 20
    maps[[0, 1, 26, 7]] = 20
    for y in 0..<32 {
      for x in 0..<32 {
        maps[[0, 2, NSNumber(value: y), NSNumber(value: x)]] = 0
      }
    }

    let result = try XCTUnwrap(RacketHeatmapDecoder.decode(maps))
    XCTAssertEqual(result.tip.point.x, 27.0 / 32, accuracy: 1e-5)
    XCTAssertEqual(result.tip.point.y, 4.0 / 32, accuracy: 1e-5)
    XCTAssertEqual(result.grip.point.x, 7.0 / 32, accuracy: 1e-5)
    XCTAssertEqual(result.grip.point.y, 26.0 / 32, accuracy: 1e-5)
    XCTAssertGreaterThan(result.tip.confidence, 0.99)
    XCTAssertEqual(result.silhouetteSupport, 0.5, accuracy: 1e-6)
  }

  func testRejectsNonfiniteEndpointAndUnexpectedLayout() throws {
    let valid = try MLMultiArray(shape: [1, 3, 32, 32], dataType: .float32)
    valid[[0, 1, 7, 8]] = NSNumber(value: Float.nan)
    XCTAssertNil(RacketHeatmapDecoder.decode(valid))
    let wrongShape = try MLMultiArray(shape: [1, 2, 32, 32], dataType: .float32)
    XCTAssertNil(RacketHeatmapDecoder.decode(wrongShape))
  }
}
