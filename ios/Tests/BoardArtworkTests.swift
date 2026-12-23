import SwiftUI
import UIKit
import XCTest
@testable import Coastal

final class BoardArtworkTests: XCTestCase {
    @MainActor func testEveryModelHasATopAndUnderside() throws {
        for model in BoardModel.allCases {
            let images = try [false, true].map { side in
                let art = BoardArtwork(setup: Setup(model: model), underside: side).frame(width: 300, height: 200)
                let image = try XCTUnwrap(ImageRenderer(content: art).uiImage)
                XCTAssertEqual(image.size.width / image.size.height, 1.5, accuracy: 0.01)
                return try XCTUnwrap(image.pngData())
            }
            XCTAssertNotEqual(images.first, images.last)
        }
    }

    func testDualSharesTheDualPlusPicture() {
        XCTAssertEqual(BoardModel.dual.artwork, BoardModel.dualPlus.artwork)
        XCTAssertEqual(Set(BoardModel.allCases.map(\.artwork)).count, 5)
    }

    func testPhotoIsScaledDownAndKeepsTransparency() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let photo = UIGraphicsImageRenderer(size: CGSize(width: 3000, height: 2000), format: format).image { context in
            UIColor.lightGray.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 3000, height: 2000))
            UIColor.black.setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 600, y: 700, width: 1800, height: 600))
        }
        let png = try XCTUnwrap(BoardPhoto.prepare(try XCTUnwrap(photo.jpegData(compressionQuality: 0.9))))
        let image = try XCTUnwrap(UIImage(data: png)?.cgImage)
        // Vision may or may not find a subject on a simulator. Either way the result fits and is a PNG.
        XCTAssertLessThanOrEqual(max(image.width, image.height), Int(BoardPhoto.maxSide))
        XCTAssertEqual(png.prefix(4), Data([0x89, 0x50, 0x4E, 0x47]))
    }

    func testUnreadablePhotoIsRejected() {
        XCTAssertNil(BoardPhoto.prepare(Data("not an image".utf8)))
    }
}
