import Foundation
import XCTest
@testable import Coastal

final class DocumentTests: XCTestCase {
    func testHeadingsAndListItemsStaySeparateAndRetainEmphasis() {
        let source = "# Terms\n\n## Details\n\n**Read this.**\n\n- **First** item\n- Second item"
        XCTAssertEqual(DocumentBlock.parse(source), [
            .title("Terms"), .heading("Details"), .paragraph("**Read this.**"), .item("**First** item"), .item("Second item")
        ])
        for text in ["**Read this.**", "**First** item"] {
            let first = DocumentBlock.inline(text).runs.first
            XCTAssertEqual(first?.inlinePresentationIntent, .stronglyEmphasized)
        }
    }
}
