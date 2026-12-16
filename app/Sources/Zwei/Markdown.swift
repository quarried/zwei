import AppKit
import ImageIO

extension Markdown {
    static func round(_ img: NSImage, _ size: CGFloat) -> NSImage {
        NSImage(size: NSSize(width: size, height: size), flipped: false) { r in
            NSBezierPath(ovalIn: r).addClip()
            let s = img.size
            let scale = max(r.width / max(s.width, 1), r.height / max(s.height, 1))
            let w = s.width * scale, h = s.height * scale
            img.draw(in: NSRect(x: (r.width - w) / 2, y: (r.height - h) / 2, width: w, height: h))
            return true
        }
    }

    static func monogram(_ name: String, _ size: CGFloat) -> NSImage {
        let letters = name.split(separator: " ").prefix(2).compactMap { $0.first.map(String.init) }.joined()
            .uppercased()
        return NSImage(size: NSSize(width: size, height: size), flipped: false) { r in
            let g = NSGradient(starting: NSColor(white: 0.66, alpha: 1), ending: NSColor(white: 0.5, alpha: 1))
            g?.draw(in: NSBezierPath(ovalIn: r), angle: -90)
            let a = NSAttributedString(
                string: letters.isEmpty ? "?" : letters,
                attributes: [
                    .font: NSFont.systemFont(ofSize: size * 0.4, weight: .medium),
                    .foregroundColor: NSColor.white,
                ])
            let sz = a.size()
            a.draw(at: NSPoint(x: ((r.width - sz.width) / 2).rounded(), y: ((r.height - sz.height) / 2).rounded()))
            return true
        }
    }

    static func render(_ text: String, size: CGFloat, base: URL? = nil, theme th: Theme) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let body = th.makeFont(size)
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var i = 0
        var para: [String] = []

        func style(_ spacing: CGFloat = 8, indent: CGFloat = 0, head: CGFloat? = nil, before: CGFloat = 0)
            -> NSMutableParagraphStyle
        {
            let p = NSMutableParagraphStyle()
            p.paragraphSpacing = spacing
            p.paragraphSpacingBefore = before
            p.firstLineHeadIndent = indent
            p.headIndent = head ?? indent
            p.lineSpacing = 2
            return p
        }

        func inline(_ s: String, font: NSFont, color: NSColor? = nil) -> NSMutableAttributedString {
            let color = color ?? th.text
            let opts = AttributedString.MarkdownParsingOptions(
                interpretedSyntax: .inlineOnlyPreservingWhitespace, failurePolicy: .returnPartiallyParsedIfPossible)
            let parsed =
                (try? NSAttributedString(markdown: s, options: opts, baseURL: base)) ?? NSAttributedString(string: s)
            let m = NSMutableAttributedString(attributedString: parsed)
            let full = NSRange(location: 0, length: m.length)
            m.addAttributes([.font: font, .foregroundColor: color], range: full)
            m.enumerateAttribute(.inlinePresentationIntent, in: full) { v, r, _ in
                guard let raw = (v as? NSNumber)?.uintValue else { return }
                let intent = InlinePresentationIntent(rawValue: raw)
                var f = font
                if intent.contains(.code) {
                    f = Syntax.font(font.pointSize * 0.92)
                    m.addAttribute(.foregroundColor, value: Syntax.colors[.code]!, range: r)
                    m.addAttribute(.backgroundColor, value: th.text.withAlphaComponent(0.06), range: r)
                }
                if intent.contains(.stronglyEmphasized) {
                    f = NSFontManager.shared.convert(f, toHaveTrait: .boldFontMask)
                }
                if intent.contains(.emphasized) { f = NSFontManager.shared.convert(f, toHaveTrait: .italicFontMask) }
                if intent.contains(.strikethrough) {
                    m.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: r)
                }
                m.addAttribute(.font, value: f, range: r)
            }
            m.enumerateAttribute(.link, in: full) { v, r, _ in
                if v != nil { m.addAttribute(.foregroundColor, value: th.accent, range: r) }
            }
            return m
        }

        func flush() {
            guard !para.isEmpty else { return }
            let joined = para.map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " ")
            let m = inline(joined, font: body)
            m.append(NSAttributedString(string: "\n"))
            m.addAttribute(.paragraphStyle, value: style(10), range: NSRange(location: 0, length: m.length))
            out.append(m)
            para = []
        }

        var images: [URL: NSImage] = [:], pixels = 0
        func thumbnail(_ url: URL) -> NSImage? {
            if let image = images[url] { return image }
            guard images.count < 64, pixels < 8_000_000, !Preview.cancelled,
                let attrs = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                attrs.isRegularFile == true, let length = attrs.fileSize, length < 32 << 20,
                let source = CGImageSourceCreateWithURL(url as CFURL, nil)
            else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 960,
            ]
            guard let bitmap = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
                return nil
            }
            pixels += bitmap.width * bitmap.height
            let image = NSImage(cgImage: bitmap, size: .zero)
            images[url] = image
            return image
        }

        func image(_ line: String) -> NSAttributedString? {
            guard line.hasPrefix("!["), let a = line.range(of: "]("), line.hasSuffix(")") else { return nil }
            let src =
                String(line[a.upperBound..<line.index(before: line.endIndex)]).split(separator: " ").first.map(
                    String.init) ?? ""
            guard !src.isEmpty, !src.hasPrefix("http"), let base, base.isFileURL else { return nil }
            let dir = base.standardizedFileURL.resolvingSymlinksInPath()
            let url = dir.appendingPathComponent(src).standardizedFileURL.resolvingSymlinksInPath()
            let prefix = dir.path.hasSuffix("/") ? dir.path : dir.path + "/"
            guard url.path.hasPrefix(prefix), let img = thumbnail(url) else { return nil }
            let scale = min(1, 320 / max(img.size.width, 1), 480 / max(img.size.height, 1))
            let w = img.size.width * scale, h = img.size.height * scale
            let att = NSTextAttachment()
            att.image = img
            att.bounds = NSRect(x: 0, y: 0, width: w, height: h)
            let m = NSMutableAttributedString(attachment: att)
            m.append(NSAttributedString(string: "\n", attributes: [.paragraphStyle: style(10)]))
            return m
        }

        while i < lines.count {
            if Preview.cancelled { return out }
            let line = lines[i]
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.isEmpty {
                flush()
                i += 1
                continue
            }
            if t.hasPrefix("```") || t.hasPrefix("~~~") {
                flush()
                let fence = String(t.prefix { $0 == t.first })
                let lang =
                    String(t.dropFirst(fence.count)).trimmingCharacters(in: CharacterSet(charactersIn: " {}.")).split(
                        separator: " "
                    ).first.map(String.init) ?? ""
                var code: [String] = []
                i += 1
                while i < lines.count && !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(fence) {
                    code.append(lines[i])
                    i += 1
                }
                i += 1
                let m = NSMutableAttributedString(
                    attributedString: Syntax.highlight(
                        code.joined(separator: "\n"), lang: Syntax.canonical(lang), size: size - 1.5, ink: th.text))
                m.append(NSAttributedString(string: "\n"))
                let p = style(12, indent: 12)
                p.tailIndent = -8
                m.addAttribute(.paragraphStyle, value: p, range: NSRange(location: 0, length: m.length))
                m.addAttribute(
                    .backgroundColor, value: th.text.withAlphaComponent(0.045),
                    range: NSRange(location: 0, length: m.length))
                out.append(m)
                continue
            }
            if t.hasPrefix("#"), let sp = t.firstIndex(where: { $0 != "#" }), t[sp] == " " {
                flush()
                let level = t.distance(from: t.startIndex, to: sp)
                let sizes: [CGFloat] = [1.75, 1.45, 1.22, 1.1, 1.0, 0.95]
                let f = th.makeFont(size * sizes[min(level, 6) - 1], level <= 2 ? .bold : .semibold)
                let m = inline(String(t[sp...]).trimmingCharacters(in: CharacterSet(charactersIn: " #")), font: f)
                m.append(NSAttributedString(string: "\n"))
                m.addAttribute(
                    .paragraphStyle,
                    value: style(level <= 2 ? 8 : 6, before: out.length == 0 ? 0 : (level <= 2 ? 10 : 6)),
                    range: NSRange(location: 0, length: m.length))
                out.append(m)
                if level <= 2 {
                    out.append(
                        NSAttributedString(
                            string: "\u{00A0}\n",
                            attributes: [
                                .font: NSFont.systemFont(ofSize: 2),
                                .strikethroughStyle: NSUnderlineStyle.single.rawValue,
                                .strikethroughColor: th.line, .paragraphStyle: style(10),
                            ]))
                }
                i += 1
                continue
            }
            if t.count >= 3, Set(t.replacingOccurrences(of: " ", with: "")).count == 1, let c = t.first,
                "-*_".contains(c), para.isEmpty
            {
                out.append(
                    NSAttributedString(
                        string: "\u{00A0}\t\n",
                        attributes: [
                            .font: body, .strikethroughStyle: NSUnderlineStyle.single.rawValue,
                            .strikethroughColor: th.line,
                            .paragraphStyle: {
                                let p = style(10)
                                p.tabStops = [NSTextTab(textAlignment: .left, location: 2000)]
                                return p
                            }(),
                        ]))
                i += 1
                continue
            }
            if let attachment = image(t) {
                flush()
                out.append(attachment)
                i += 1
                continue
            }
            if t.hasPrefix(">") {
                flush()
                var q: [String] = []
                while i < lines.count, lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(">") {
                    q.append(
                        String(lines[i].trimmingCharacters(in: .whitespaces).dropFirst()).trimmingCharacters(
                            in: .whitespaces))
                    i += 1
                }
                let m = inline(q.joined(separator: " "), font: body, color: th.dim)
                m.insert(
                    NSAttributedString(string: "┃ ", attributes: [.font: body, .foregroundColor: th.faint]), at: 0)
                m.append(NSAttributedString(string: "\n"))
                m.addAttribute(
                    .paragraphStyle, value: style(10, indent: 4, head: 18),
                    range: NSRange(location: 0, length: m.length))
                out.append(m)
                continue
            }
            if t.hasPrefix("|"), i + 1 < lines.count, lines[i + 1].contains("-"),
                lines[i + 1].trimmingCharacters(in: .whitespaces).hasPrefix("|")
            {
                flush()
                let start = i
                guard let rows = table(lines, from: &i), !rows.isEmpty else {
                    let source = lines[start..<i].joined(separator: "\n") + "\n"
                    out.append(
                        NSAttributedString(
                            string: source, attributes: [.font: Syntax.font(size - 1), .foregroundColor: th.text]))
                    continue
                }
                let cols = rows.map(\.count).max() ?? 1
                let table = NSTextTable()
                table.numberOfColumns = cols
                table.collapsesBorders = true
                for (r, row) in rows.enumerated() {
                    if Preview.cancelled { return out }
                    for c in 0..<cols {
                        let block = NSTextTableBlock(
                            table: table, startingRow: r, rowSpan: 1, startingColumn: c, columnSpan: 1)
                        block.setWidth(5, type: .absoluteValueType, for: .padding)
                        block.setWidth(0.5, type: .absoluteValueType, for: .border)
                        block.setBorderColor(th.line)
                        if r == 0 { block.backgroundColor = th.text.withAlphaComponent(0.05) }
                        let p = NSMutableParagraphStyle()
                        p.textBlocks = [block]
                        let cell = inline(
                            c < row.count ? row[c] : "",
                            font: r == 0 ? th.makeFont(size - 1, .semibold) : th.makeFont(size - 1))
                        cell.append(NSAttributedString(string: "\n"))
                        cell.addAttribute(.paragraphStyle, value: p, range: NSRange(location: 0, length: cell.length))
                        out.append(cell)
                    }
                }
                out.append(NSAttributedString(string: "\n", attributes: [.font: NSFont.systemFont(ofSize: 4)]))
                continue
            }
            let indent = line.prefix { $0 == " " || $0 == "\t" }.count
            var marker: String?
            var rest = t
            if let f = t.first, "-*+".contains(f), t.dropFirst().first == " " {
                marker = indent >= 2 ? "◦" : "•"
                rest = String(t.dropFirst(2))
                if rest.hasPrefix("[ ] ") {
                    marker = "☐"
                    rest = String(rest.dropFirst(4))
                } else if rest.lowercased().hasPrefix("[x] ") {
                    marker = "☑︎"
                    rest = String(rest.dropFirst(4))
                }
            } else if let dot = t.firstIndex(where: { !$0.isNumber }), dot != t.startIndex, ".)".contains(t[dot]),
                t[t.index(after: dot)...].hasPrefix(" ")
            {
                marker = String(t[...dot])
                rest = String(t[t.index(dot, offsetBy: 2)...])
            }
            if let marker {
                flush()
                let level = CGFloat(min(indent / 2, 4))
                let m = inline(rest, font: body)
                m.insert(
                    NSAttributedString(string: marker + "\t", attributes: [.font: body, .foregroundColor: th.dim]),
                    at: 0)
                m.append(NSAttributedString(string: "\n"))
                let p = style(4, indent: 4 + level * 16, head: 22 + level * 16)
                p.tabStops = [NSTextTab(textAlignment: .left, location: 22 + level * 16)]
                m.addAttribute(.paragraphStyle, value: p, range: NSRange(location: 0, length: m.length))
                out.append(m)
                i += 1
                continue
            }
            if t.hasPrefix("<") && t.hasSuffix(">") && para.isEmpty && !t.hasPrefix("<http") {
                i += 1
                continue
            }
            para.append(line)
            i += 1
        }
        flush()
        var end = out.length
        while end > 0, out.mutableString.character(at: end - 1) == 10 { end -= 1 }
        if end < out.length { out.deleteCharacters(in: NSRange(location: end, length: out.length - end)) }
        return out
    }
}
