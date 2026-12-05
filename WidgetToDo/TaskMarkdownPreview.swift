import SwiftUI

/// Native, selectable Markdown preview. Notion-specific tags remain visible as text.
struct TaskMarkdownPreview: View {
    let markdown: String

    private struct Line: Identifiable {
        let id: Int
        let text: String
        let code: Bool
    }
    private var lines: [Line] {
        var code = false
        return markdown.components(separatedBy: .newlines).enumerated().compactMap { index, text in
            if text.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                code.toggle()
                return nil
            }
            return Line(id: index, text: text, code: code)
        }
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 5) {
                if markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text("暂无内容，切换到编辑添加正文")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                } else {
                    ForEach(lines) { line in
                        renderedLine(line)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
            .padding(10)
        }
        .accessibilityLabel("任务 Markdown 预览")
    }

    @ViewBuilder private func renderedLine(_ line: Line) -> some View {
        let trimmed = line.text.trimmingCharacters(in: .whitespaces)
        if line.code {
            Text(line.text.isEmpty ? " " : line.text)
                .font(.system(size: 11, design: .monospaced))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 7).padding(.vertical, 2)
                .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 4))
        } else if trimmed.isEmpty {
            Color.clear.frame(height: 5)
        } else if trimmed == "---" || trimmed == "***" || trimmed == "___" {
            Divider().padding(.vertical, 4)
        } else if let heading = heading(trimmed) {
            inline(heading.text)
                .font(.system(size: heading.level == 1 ? 21 : heading.level == 2 ? 18 : 15, weight: .semibold))
                .padding(.top, 5)
        } else if trimmed.hasPrefix("- [ ] ") || trimmed.hasPrefix("- [x] ") || trimmed.hasPrefix("- [X] ") {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Image(systemName: trimmed.hasPrefix("- [ ]") ? "circle" : "checkmark.circle.fill")
                    .foregroundStyle(.secondary)
                inline(String(trimmed.dropFirst(6)))
            }.font(.system(size: 12))
        } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("+ ") {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text("•").foregroundStyle(.secondary)
                inline(String(trimmed.dropFirst(2)))
            }.font(.system(size: 12))
        } else if trimmed.hasPrefix("> ") {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 2).fill(.secondary.opacity(0.35)).frame(width: 3)
                inline(String(trimmed.dropFirst(2))).foregroundStyle(.secondary)
            }.font(.system(size: 12))
        } else {
            inline(line.text).font(.system(size: 12))
        }
    }
    private func inline(_ text: String) -> Text {
        // Notion-flavored Markdown serializes inline emphasis using HTML tags.
        var source = text
        for (tag, marker) in [("b", "**"), ("strong", "**"), ("i", "*"), ("em", "*"), ("s", "~~"), ("del", "~~"), ("code", "`")] {
            source = source.replacingOccurrences(of: "<\(tag)>", with: marker)
                .replacingOccurrences(of: "</\(tag)>", with: marker)
        }
        source = source.replacingOccurrences(of: "<br/>", with: "\n")
            .replacingOccurrences(of: "<br>", with: "\n")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
        let parsed = try? AttributedString(markdown: source, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
        return Text(parsed ?? AttributedString(text))
    }
    private func heading(_ text: String) -> (level: Int, text: String)? {
        let level = text.prefix { $0 == "#" }.count
        guard (1...6).contains(level), text.dropFirst(level).hasPrefix(" ") else { return nil }
        return (level, String(text.dropFirst(level + 1)))
    }
}
