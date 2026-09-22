import SwiftUI

/// 앱에 포함된 개인정보 처리방침(PRIVACY.md)을 보여 준다. 저장소가 비공개라 외부 링크는 404 였고,
/// 판매 사이트가 생기기 전까지는 앱 안의 사본이 유일하게 항상 열리는 원문이다.
struct PrivacyPolicyView: View {
    @Environment(\.dismiss) private var dismiss
    private let blocks = PrivacyPolicyView.loadBlocks()

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if blocks.isEmpty {
                        Text("The privacy policy couldn’t be loaded. Contact hgpark@goldenrabbit.co.kr for a copy.")
                    }
                    ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                        view(for: block)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(24)
                .textSelection(.enabled)
            }
            Divider()
            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(12)
        }
        .frame(width: 560, height: 520)
    }

    @ViewBuilder
    private func view(for block: Block) -> some View {
        switch block {
        case .title(let text): Text(Self.inline(text)).font(.title2.bold())
        case .heading(let text): Text(Self.inline(text)).font(.title3.bold()).padding(.top, 10)
        case .subheading(let text): Text(Self.inline(text)).font(.headline).padding(.top, 6)
        case .bullet(let text):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: "•")
                Text(Self.inline(text)).fixedSize(horizontal: false, vertical: true)
            }
        case .paragraph(let text): Text(Self.inline(text)).fixedSize(horizontal: false, vertical: true)
        case .rule: Divider().padding(.vertical, 8)
        }
    }

    enum Block: Equatable {
        case title(String), heading(String), subheading(String), bullet(String), paragraph(String), rule
    }

    /// 한 줄 단위 마크다운(제목·목록·구분선·문단)만 쓰는 문서라 줄별로 해석한다.
    /// SwiftUI `Text`는 블록 마크다운을 무시하고 문단을 이어 붙이기 때문이다.
    static func blocks(fromMarkdown markdown: String) -> [Block] {
        markdown.components(separatedBy: .newlines).compactMap { raw in
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { return nil }
            if line == "---" { return .rule }
            if line.hasPrefix("### ") { return .subheading(String(line.dropFirst(4))) }
            if line.hasPrefix("## ") { return .heading(String(line.dropFirst(3))) }
            if line.hasPrefix("# ") { return .title(String(line.dropFirst(2))) }
            if line.hasPrefix("- ") { return .bullet(String(line.dropFirst(2))) }
            return .paragraph(line)
        }
    }

    private static func loadBlocks() -> [Block] {
        guard let url = Bundle.main.url(forResource: "PRIVACY", withExtension: "md"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return blocks(fromMarkdown: text)
    }

    private static func inline(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }
}
