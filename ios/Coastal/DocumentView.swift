import SwiftUI

/// The bundled documents use two heading levels, paragraphs and lists with inline emphasis.
enum DocumentBlock: Equatable {
    case title(String), heading(String), paragraph(String), item(String)

    static func parse(_ text: String) -> [Self] {
        var result: [Self] = []
        var paragraph: [String] = []
        func flush() {
            if !paragraph.isEmpty { result.append(.paragraph(paragraph.joined(separator: " "))) }
            paragraph.removeAll(keepingCapacity: true)
        }
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { flush() }
            else if line.hasPrefix("# ") { flush(); result.append(.title(String(line.dropFirst(2)))) }
            else if line.hasPrefix("## ") { flush(); result.append(.heading(String(line.dropFirst(3)))) }
            else if line.hasPrefix("- ") { flush(); result.append(.item(String(line.dropFirst(2)))) }
            else { paragraph.append(line) }
        }
        flush()
        return result
    }

    static func inline(_ source: String) -> AttributedString {
        (try? AttributedString(markdown: source, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(source)
    }
}

struct DocumentView: View {
    let document: LegalDocument
    private let blocks: [DocumentBlock]

    init(document: LegalDocument, text: String) {
        self.document = document
        blocks = DocumentBlock.parse(text)
    }

    var body: some View {
        ScrollView {
            // Not lazy: at the largest text on a small phone, guessing the height of rows this tall froze scrolling.
            VStack(alignment: .leading, spacing: 16) {
                Text("Version \(document.version) · Effective \(document.effectiveDate)").font(.footnote).foregroundStyle(Color.quiet)
                ForEach(blocks.indices, id: \.self) { index in
                    block(blocks[index]).fixedSize(horizontal: false, vertical: true)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(20).textSelection(.enabled)
        }.accessibilityIdentifier("legalDocument")
            .background(Color.road).navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private func block(_ block: DocumentBlock) -> some View {
        switch block {
        case .title(let title):
            Text(DocumentBlock.inline(title)).font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
        case .heading(let title):
            Text(DocumentBlock.inline(title)).font(.title2.bold()).accessibilityAddTraits(.isHeader)
        case .paragraph(let text):
            Text(DocumentBlock.inline(text)).font(.body)
        case .item(let text):
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("•").accessibilityHidden(true)
                Text(DocumentBlock.inline(text))
            }.font(.body)
        }
    }
}
