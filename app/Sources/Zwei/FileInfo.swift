import AVFoundation
import AppKit
import CoreServices
import Darwin
import ImageIO
import PDFKit
import Security
import UniformTypeIdentifiers

struct ListRow {
    var icon: NSImage?
    var title: String
    var detail = ""
    var path: String?
    var hint: String?
}

enum Body {
    case none
    case code(NSAttributedString, lines: Int, end: Bool)
    case prose(NSAttributedString)
    case image(NSImage, frame: Bool)
    case table([String], [[String]])
    case list([ListRow])
    case quick(URL)
    case media(URL, poster: NSImage?, video: Bool)
}

final class Spec {
    var title = "", subtitle = "", icon: NSImage?
    var meta: [(String, String)] = []
    var body = Body.none
    var file: String?
    var later: ((_ live: @escaping () -> Bool) -> [(String, String)])?
    var header = true

    var cost: Int {
        func px(_ i: NSImage?) -> Int { i.map { FileInfo.whole(Double($0.size.width * $0.size.height * 16)) } ?? 0 }
        switch body {
        case .code(let a, _, _), .prose(let a): return a.length * 16
        case .image(let i, _):
            let frames = (i.representations.first as? NSBitmapImageRep)?.value(forProperty: .frameCount) as? Int ?? 1
            return px(i) * min(120, max(1, frames))
        case .media(_, let p, _): return px(p)
        case .table(let cols, let rows):
            return (rows + [cols]).reduce(4096) { $0 + $1.reduce(0) { $0 + 32 + $1.utf8.count } }
        case .list(let rows):
            return rows.reduce(4096) { $0 + 4096 + $1.title.utf8.count + $1.detail.utf8.count }
        default: return 4096
        }
    }

    func copy() -> Spec {
        let c = Spec()
        (c.title, c.subtitle, c.icon, c.meta, c.body, c.file, c.later, c.header) = (
            title, subtitle, icon, meta, body, file, later, header
        )
        return c
    }

    func add(_ k: String, _ v: String?) {
        guard let v, !v.isEmpty else { return }
        meta.append((k, v))
    }
}

enum FileInfo {
    static let codeLimit = 256 * 1024
    private static let structuredLimit = 2 * 1024 * 1024
    private static let cache: NSCache<NSString, Spec> = {
        let c = NSCache<NSString, Spec>()
        c.countLimit = 64
        c.totalCostLimit = 96 * 1024 * 1024
        return c
    }()
    static var size: CGFloat { Preview.context?.size ?? 12 }
    static var theme: Theme { Preview.context?.theme ?? Theme() }

    static func bytes(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.doesRelativeDateFormatting = true
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()

    static func date(_ d: Date?) -> String? { d.map { formatter.string(from: $0) } }

    static func duration(_ s: Double) -> String {
        guard s.isFinite, s > 0 else { return "0:00" }
        let t = whole(s)
        return t >= 3600
            ? String(format: "%ld:%02ld:%02ld", t / 3600, t / 60 % 60, t % 60)
            : String(format: "%ld:%02ld", t / 60, t % 60)
    }

    static func run(_ exe: String, _ args: [String], limit: Int = 4_000_000, timeout: Double = 4, stderr: Bool = false)
        -> String?
    {
        guard !Preview.cancelled else { return nil }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        let out = Pipe()
        p.standardOutput = out
        p.standardError = stderr ? out : FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let reader = out.fileHandleForReading
        defer {
            try? reader.close()
            if p.isRunning { p.terminate() }
        }
        let deadline = DispatchTime.now() + timeout
        var event = pollfd(fd: reader.fileDescriptor, events: Int16(POLLIN), revents: 0)
        var buf = [UInt8](repeating: 0, count: 16384)
        var data = Data()
        while data.count < limit {
            guard !Preview.cancelled, DispatchTime.now() < deadline else { return nil }
            let ready = poll(&event, 1, 40)
            if ready == 0 || ready < 0 && errno == EINTR { continue }
            guard ready > 0 else { return nil }
            let count = Darwin.read(event.fd, &buf, min(buf.count, limit - data.count))
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { break }
            data.append(contentsOf: buf.prefix(count))
        }
        return String(decoding: data, as: UTF8.self)
    }

    static func icon(_ path: String, _ size: CGFloat = 64) -> NSImage {
        let i = NSWorkspace.shared.icon(forFile: path)
        i.size = NSSize(width: size, height: size)
        return i
    }

    static func text(_ url: URL, _ max: Int = 4 * 1024 * 1024) -> String? {
        read(url.path, max).flatMap { text($0.0) }
    }

    static func read(_ path: String, _ max: Int = codeLimit, tail: Bool = false) -> (Data, Bool)? {
        let fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_flags & UInt32(SF_DATALESS) == 0 else {
            close(fd)
            return nil
        }
        let h = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        let total = (try? h.seekToEnd()) ?? 0
        if tail && total > UInt64(max) { try? h.seek(toOffset: total - UInt64(max)) } else { try? h.seek(toOffset: 0) }
        guard let d = try? h.read(upToCount: max) else { return (Data(), false) }
        return (d, total > UInt64(d.count))
    }

    private static func structuredData(_ url: URL) -> Data? {
        let fd = open(url.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_flags & UInt32(SF_DATALESS) == 0,
            info.st_size <= structuredLimit
        else { return nil }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        var data = Data()
        do {
            while data.count <= structuredLimit {
                guard let chunk = try file.read(upToCount: structuredLimit + 1 - data.count), !chunk.isEmpty else {
                    return data
                }
                data.append(chunk)
            }
        } catch { return nil }
        return nil
    }

    static func text(_ d: Data) -> String? {
        if d.isEmpty { return "" }
        if d.starts(with: [0xFF, 0xFE]) || d.starts(with: [0xFE, 0xFF]) { return String(data: d, encoding: .utf16) }
        let probe = d.prefix(8192)
        if probe.contains(0) { return nil }
        if let s = String(data: d, encoding: .utf8) { return s }
        var cut = d
        for _ in 0..<4 where !cut.isEmpty {
            cut = cut.dropLast()
            if let s = String(data: cut, encoding: .utf8) { return s }
        }
        var bad = 0
        for b in probe where b < 9 || (b > 13 && b < 32) { bad += 1 }
        return bad * 20 < probe.count ? String(data: d, encoding: .isoLatin1) : nil
    }

    static func code(_ s: String, lang: String?, end: Bool = false) -> Body {
        let lines = s.reduce(into: 1) { if $1.isNewline { $0 += 1 } }
        return .code(Syntax.highlight(s, lang: lang, size: size, ink: theme.text), lines: lines, end: end)
    }

    static func revision(_ path: String) -> String? {
        var info = stat()
        return stat(path, &info) == 0 ? revision(info) : nil
    }

    private static func revision(_ info: stat) -> String {
        let modified = info.st_mtimespec, changed = info.st_ctimespec
        return
            "\(info.st_dev)|\(info.st_ino)|\(modified.tv_sec)|\(modified.tv_nsec)|\(changed.tv_sec)|\(changed.tv_nsec)|\(info.st_size)|\(info.st_flags)"
    }

    static func load(_ path: String, archiveContents: Bool, depth: Int = 0) -> Spec {
        let url = URL(fileURLWithPath: path)
        var info = stat()
        let keys: Set<URLResourceKey> = [
            .isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .isAliasFileKey, .fileSizeKey,
            .contentModificationDateKey, .creationDateKey, .contentTypeKey, .localizedTypeDescriptionKey,
            .ubiquitousItemDownloadingStatusKey,
        ]
        guard lstat(path, &info) == 0, let rv = try? url.resourceValues(forKeys: keys) else {
            let s = Spec()
            s.title = url.lastPathComponent
            s.subtitle = "File not found"
            s.icon = NSImage(systemSymbolName: "questionmark.folder", accessibilityDescription: nil)
            return s
        }
        guard !Preview.cancelled else { return Spec() }
        let regular = info.st_mode & S_IFMT == S_IFREG
        let type = rv.contentType ?? .data
        let local = Icons.downloaded(rv, info)
        guard local, regular || rv.isDirectory == true || rv.isSymbolicLink == true else {
            let s = Spec()
            s.file = path
            s.title = url.lastPathComponent
            s.subtitle = local ? "Special file" : "Download in Finder to preview"
            s.icon =
                local
                ? NSWorkspace.shared.icon(for: type)
                : NSImage(systemSymbolName: "icloud.and.arrow.down", accessibilityDescription: nil)
            return s
        }
        let stamp =
            "\(path)|\(revision(info))|\(size)|\(Syntax.fontName)|\(theme.previewKey)|\(archiveContents)|\(Preview.context?.highlight ?? true)"
            as NSString
        if regular, let hit = cache.object(forKey: stamp) { return hit }
        if rv.isSymbolicLink == true || rv.isAliasFile == true && rv.isDirectory != true {
            let target =
                rv.isSymbolicLink == true
                ? (try? FileManager.default.destinationOfSymbolicLink(atPath: path)).map {
                    $0.hasPrefix("/") ? $0 : (path as NSString).deletingLastPathComponent + "/" + $0
                } : (try? URL(resolvingAliasFileAt: url, options: [.withoutUI, .withoutMounting]))?.path
            let s: Spec
            if depth < 16, let target, FileManager.default.fileExists(atPath: target) {
                s = load((target as NSString).standardizingPath, archiveContents: archiveContents, depth: depth + 1)
                    .copy()
                s.meta.insert(
                    (
                        rv.isSymbolicLink == true ? "Link to" : "Original",
                        (target as NSString).abbreviatingWithTildeInPath
                    ), at: 0)
            } else {
                s = Spec()
                s.icon = icon(path)
                s.add("Original", target.map { ($0 as NSString).abbreviatingWithTildeInPath } ?? "Unknown")
                s.subtitle = "Broken " + (rv.isSymbolicLink == true ? "symbolic link" : "alias")
            }
            s.title = url.lastPathComponent
            s.file = path
            return s
        }
        let s = Spec()
        s.title = url.lastPathComponent
        s.file = path
        let kind = rv.localizedTypeDescription ?? type.localizedDescription ?? "Document"
        let ext = url.pathExtension.lowercased()
        var sub = [kind]
        if rv.isDirectory != true || rv.isPackage == true, let n = rv.fileSize { sub.append(bytes(Int64(n))) }
        if let m = date(rv.contentModificationDate) { sub.append(m) }
        s.subtitle = sub.joined(separator: " · ")
        s.icon =
            type.conforms(to: .image)
            ? NSWorkspace.shared.icon(for: type) : Icons.image("file:" + path, size: 36) ?? icon(path)
        guard !Preview.cancelled, regular || rv.isDirectory == true else { return s }
        do {
            try fill(s, path: path, url: url, ext: ext, type: type, rv: rv, archiveContents: archiveContents)
            if type.conforms(to: .image), case let .image(img, _) = s.body { s.icon = img }
        } catch {
            s.add("Error", error.localizedDescription)
        }
        guard !Preview.cancelled else { return s }
        if let from = whereFrom(path) { s.add("Downloaded from", from) }
        if regular && !Preview.cancelled && s.later == nil {
            let cost = s.cost
            if cost < cache.totalCostLimit { cache.setObject(s, forKey: stamp, cost: cost) }
        }
        return s
    }

    static func whereFrom(_ path: String) -> String? {
        guard let item = MDItemCreate(nil, path as CFString),
            let v = MDItemCopyAttribute(item, kMDItemWhereFroms) as? [String]
        else { return nil }
        return v.first { $0.hasPrefix("http") }.flatMap { URL(string: $0)?.host } ?? v.first
    }

    static let archives: Set<String> = [
        "zip", "jar", "war", "ear", "apk", "aar", "ipa", "xpi", "whl", "nupkg", "tar", "tgz", "tbz", "tbz2", "txz",
        "tzst", "gz", "bz2", "xz", "zst", "lz", "lzma", "lz4", "7z", "rar", "cpio", "cab", "iso", "xar", "a", "deb",
        "rpm",
    ]
    static let fonts: Set<String> = ["ttf", "otf", "ttc", "otc", "woff", "woff2", "dfont"]

    private static func fill(
        _ s: Spec, path: String, url: URL, ext: String, type: UTType, rv: URLResourceValues,
        archiveContents: Bool
    ) throws {
        if rv.isDirectory == true && rv.isPackage != true { return folder(s, url) }
        switch ext {
        case "webloc", "inetloc", "url": return link(s, url, ext)
        case "ics", "ical", "ifb": return calendar(s, url)
        case "vcf", "vcard": return contact(s, url)
        case "eml", "emlx": return mail(s, url)
        case "mobileconfig": return profile(s, url)
        case "entitlements": return plist(s, url, table: true)
        case "strings", "stringsdict": return strings(s, url)
        case "xcstrings": return catalog(s, url)
        case "plist": return plist(s, url, table: false)
        case "xcodeproj": return xcodeproj(s, url)
        case "xcworkspace": return workspace(s, url)
        case "dmg", "sparseimage", "sparsebundle": return dmg(s, url)
        case "pkg", "mpkg": return pkg(s, url)
        case "class": return javaClass(s, url)
        case "md", "markdown", "mdown", "mkd", "mdx": return markdown(s, url)
        case "csv", "tsv", "psv": return csv(s, url, ext)
        case "json", "geojson", "har", "webmanifest": return json(s, url)
        case "svg": return svg(s, url)
        default: break
        }
        if archives.contains(ext) || path.hasSuffix(".tar.gz") || path.hasSuffix(".tar.zst") {
            if archiveContents { archive(s, url, ext) } else { s.body = .quick(url) }
            return
        }
        if fonts.contains(ext) || type.conforms(to: .font) { return font(s, url) }
        if rv.isPackage == true && (type.conforms(to: .application) || ext == "app") { return app(s, url) }
        if rv.isPackage == true {
            if [
                "appex", "framework", "bundle", "plugin", "kext", "qlgenerator", "prefPane", "saver", "xpc",
                "systemextension",
            ].contains(ext) {
                return app(s, url)
            }
            s.body = .quick(url)
            return
        }
        if type.conforms(to: .pdf) { return pdf(s, url) }
        if type.conforms(to: .image) { return image(s, url) }
        if type.conforms(to: .audiovisualContent) {
            return media(s, url, video: type.conforms(to: .movie) || type.conforms(to: .video))
        }
        if let lang = Syntax.language(for: path) { return source(s, url, lang: lang) }
        if type.conforms(to: .text) || type.conforms(to: .sourceCode) || type.conforms(to: .script) {
            return source(s, url, lang: nil)
        }
        let qlTypes: [UTType] = [
            .rtf, .rtfd, .presentation, .spreadsheet, .html, .webArchive, .epub, .usdz, .threeDContent,
        ]
        if qlTypes.contains(where: { type.conforms(to: $0) }) || type.identifier.hasPrefix("com.apple.iwork")
            || type.identifier.hasPrefix("com.microsoft")
            || type.identifier.hasPrefix("org.openxmlformats") || type.identifier.hasPrefix("org.oasis-open")
        {
            meta(s, path)
            s.body = .quick(url)
            return
        }
        if let (d, _) = read(path, 64 * 1024), let t = text(d), !d.isEmpty {
            return source(s, url, lang: Syntax.sniff(t))
        }
        if type.isDynamic || type == .data || type.conforms(to: .unixExecutable) || type.conforms(to: .executable)
            || ["o", "a", "dylib", "so", "bin", "dat", "raw", "pak", "nbt", "db", "sqlite"].contains(ext)
        {
            return binary(s, url)
        }
        meta(s, path)
        s.body = .quick(url)
    }

    private static func meta(_ s: Spec, _ path: String) {
        guard let item = MDItemCreate(nil, path as CFString) else { return }
        func get(_ k: CFString) -> Any? { MDItemCopyAttribute(item, k) }
        s.add("Title", get(kMDItemTitle) as? String)
        s.add("Authors", (get(kMDItemAuthors) as? [String])?.joined(separator: ", "))
        if let n = get(kMDItemNumberOfPages) as? Int { s.add("Pages", "\(n)") }
        if let w = get(kMDItemPixelWidth) as? Int, let h = get(kMDItemPixelHeight) as? Int {
            s.add("Dimensions", "\(w) × \(h)")
        }
        if let d = get(kMDItemDurationSeconds) as? Double { s.add("Duration", duration(d)) }
        s.add("Created by", get(kMDItemCreator) as? String)
    }

    private static func source(_ s: Spec, _ url: URL, lang: String?) {
        let tail = lang == "log" || url.pathExtension == "log"
        guard let (d, more) = read(url.path, codeLimit, tail: tail) else { return }
        guard var t = text(d) else { return binary(s, url) }
        if tail && more, let nl = t.firstIndex(where: \.isNewline) { t = String(t[t.index(after: nl)...]) }
        let lang = lang ?? Syntax.sniff(t)
        let lines = t.reduce(into: 1) { if $1.isNewline { $0 += 1 } }
        s.add("Language", Syntax.title(lang ?? "text"))
        s.add("Lines", more ? "\(lines)+" : "\(lines)")
        if t.contains("\r\n") { s.add("Line Endings", "CRLF (Windows)") }
        if more { s.add("Showing", (tail ? "Last " : "First ") + bytes(Int64(codeLimit))) }
        s.body = code(t, lang: lang, end: tail && more)
    }

    private static func binary(_ s: Spec, _ url: URL) {
        if let desc = run("/usr/bin/file", ["-b", url.path], timeout: 2)?.trimmingCharacters(
            in: .whitespacesAndNewlines), !desc.isEmpty
        {
            s.add("Format", desc.count > 90 ? String(desc.prefix(90)) + "…" : desc)
        }
        guard let (d, _) = read(url.path, 2048) else { return }
        var out = ""
        let b = [UInt8](d)
        for row in stride(from: 0, to: b.count, by: 16) {
            let chunk = b[row..<min(b.count, row + 16)]
            out += String(format: "%08x  ", row)
            for (k, x) in chunk.enumerated() { out += String(format: "%02x ", x) + (k == 7 ? " " : "") }
            out += String(repeating: "   ", count: 16 - chunk.count) + (chunk.count <= 8 ? " " : "")
            out += " " + String(chunk.map { $0 >= 32 && $0 < 127 ? Character(UnicodeScalar($0)) : "." }) + "\n"
        }
        s.body = code(out, lang: nil)
    }

    private static func json(_ s: Spec, _ url: URL) {
        guard let (d, more) = read(url.path, 2 * 1024 * 1024), let t = text(d) else { return binary(s, url) }
        if !more, let obj = try? JSONSerialization.jsonObject(with: d, options: [.fragmentsAllowed]) {
            if let o = obj as? [String: Any] { s.add("Root", "Object · \(o.count) keys") }
            if let a = obj as? [Any] { s.add("Root", "Array · \(a.count) items") }
            let (pretty, clipped) = Syntax.prettyJSON(t, limit: codeLimit)
            s.add("Lines", "\(pretty.utf8.reduce(1) { $0 + ($1 == 10 ? 1 : 0) })" + (clipped ? "+" : ""))
            if clipped { s.add("Showing", "First " + bytes(Int64(codeLimit))) }
            s.body = code(pretty, lang: "json")
        } else {
            if !more { s.add("Note", "Not valid JSON") }
            if more || t.utf8.count > codeLimit { s.add("Showing", "First " + bytes(Int64(codeLimit))) }
            s.body = code(String(decoding: t.utf8.prefix(codeLimit), as: UTF8.self), lang: "json")
        }
    }

    private static func csv(_ s: Spec, _ url: URL, _ ext: String) {
        guard let (d, more) = read(url.path, 1024 * 1024), let t = text(d) else { return }
        let sep: Character =
            ext == "tsv"
            ? "\t"
            : ext == "psv"
                ? "|"
                : {
                    let first = t.prefix { !$0.isNewline }
                    let c = [",", ";", "\t", "|"].max { a, b in
                        first.filter { String($0) == a }.count < first.filter { String($0) == b }.count
                    }!
                    return Character(c)
                }()
        let limit = 500, columns = 64
        var rows: [[String]] = []
        var row: [String] = [], field = "", quoted = false, pending = false
        var fields = 0, width = 0, total = 0
        func finishField() {
            if total <= limit && fields < columns { row.append(field) }
            fields += 1
            field = ""
        }
        func finishRow() {
            finishField()
            if total <= limit { rows.append(row) }
            if total == 0 { width = fields }
            total += 1
            row = []
            fields = 0
            pending = false
        }
        var it = t.makeIterator()
        while var c = it.next() {
            pending = true
            if quoted {
                guard c == "\"" else {
                    field.append(c)
                    continue
                }
                guard let n = it.next() else { break }
                if n == "\"" {
                    field.append(n)
                    continue
                }
                quoted = false
                c = n
            } else if c == "\"" && field.isEmpty {
                quoted = true
                continue
            }
            if c == sep { finishField() } else if c.isNewline { finishRow() } else { field.append(c) }
        }
        if pending && !more { finishRow() }
        guard let head = rows.first else { return source(s, url, lang: "csv") }
        s.add("Rows", "\(total - 1)" + (more ? "+" : ""))
        s.add("Columns", "\(width)")
        s.add("Delimiter", sep == "\t" ? "Tab" : String(sep))
        let shown = [
            total > limit + 1 || more ? "\(rows.count - 1) rows" : nil, width > columns ? "\(columns) columns" : nil,
        ].compactMap { $0 }
        if !shown.isEmpty { s.add("Showing", "First " + shown.joined(separator: " · ")) }
        s.body = .table(head, Array(rows.dropFirst()))
    }

    private static func markdown(_ s: Spec, _ url: URL) {
        guard let (d, _) = read(url.path, codeLimit), let t = text(d) else { return }
        let (front, rest) = Markdown.frontMatter(t)
        for (k, v) in front.prefix(4) { s.add(k.capitalized, v) }
        let words = rest.split { $0 == " " || $0 == "\n" }.count
        s.add(
            "Words",
            NumberFormatter.localizedString(from: words as NSNumber, number: .decimal)
                + " · \(max(1, words / 230)) min read")
        s.body = .prose(Markdown.render(rest, size: size + 1, base: url.deletingLastPathComponent(), theme: theme))
    }

    private static func svg(_ s: Spec, _ url: URL) {
        if let img = NSImage(contentsOf: url) {
            s.add("Size", "\(whole(img.size.width)) × \(whole(img.size.height))")
            s.body = .image(img, frame: true)
        } else {
            source(s, url, lang: "markup")
        }
    }

    private static func thumbnail(_ src: CGImageSource, _ url: URL, frames: Int, pixels: Double) -> NSImage? {
        if (2...120).contains(frames), pixels > 0, pixels * Double(frames) <= 8_000_000,
            url.pathExtension.lowercased() == "gif", let animated = NSImage(contentsOf: url)
        {
            return animated
        }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1400,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }

    static func previewImage(_ url: URL) -> NSImage? {
        guard Icons.localFile(url) else { return nil }
        if let src = CGImageSourceCreateWithURL(url as CFURL, nil) {
            let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
            let pixels =
                (p?[kCGImagePropertyPixelWidth] as? Double ?? 0) * (p?[kCGImagePropertyPixelHeight] as? Double ?? 0)
            return thumbnail(src, url, frames: CGImageSourceGetCount(src), pixels: pixels)
        }
        return Icons.image("image:" + url.path, size: 700)
    }

    private static func image(_ s: Spec, _ url: URL) {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return }
        let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] ?? [:]
        let w = p[kCGImagePropertyPixelWidth] as? Int ?? 0, h = p[kCGImagePropertyPixelHeight] as? Int ?? 0
        let o = p[kCGImagePropertyOrientation] as? Int ?? 1
        let (dw, dh) = o >= 5 ? (h, w) : (w, h)
        let pixels = Double(max(0, dw)) * Double(max(0, dh))
        if pixels > 0 {
            s.add(
                "Dimensions", "\(dw) × \(dh)" + (pixels >= 1_000_000 ? String(format: " (%.1f MP)", pixels / 1e6) : ""))
        }
        let frames = CGImageSourceGetCount(src)
        if frames > 1 { s.add("Frames", "\(frames)") }
        if frames > 1, url.pathExtension.lowercased() == "gif",
            frames > 120 || pixels * Double(frames) > 8_000_000 || pixels == 0
        {
            s.add("Showing", "First frame · Play in Quick Look")
        }
        var space = [p[kCGImagePropertyColorModel] as? String, p[kCGImagePropertyProfileName] as? String].compactMap {
            $0
        }
        if let depth = p[kCGImagePropertyDepth] as? Int { space.append("\(depth)-bit") }
        if p[kCGImagePropertyHasAlpha] as? Bool == true { space.append("Alpha") }
        s.add("Color", space.joined(separator: " · "))
        if let dpi = p[kCGImagePropertyDPIWidth] as? Double, dpi != 72 { s.add("Resolution", "\(whole(dpi)) dpi") }
        let tiff = p[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        let exif = p[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let make = tiff[kCGImagePropertyTIFFMake] as? String ?? "",
            model = tiff[kCGImagePropertyTIFFModel] as? String ?? ""
        s.add("Camera", model.hasPrefix(make) ? model : [make, model].filter { !$0.isEmpty }.joined(separator: " "))
        s.add("Lens", exif[kCGImagePropertyExifLensModel] as? String)
        var shot: [String] = []
        if let f = exif[kCGImagePropertyExifFocalLength] as? Double { shot.append("\(whole(f)) mm") }
        if let n = exif[kCGImagePropertyExifFNumber] as? Double { shot.append(String(format: "ƒ/%.1f", n)) }
        if let t = exif[kCGImagePropertyExifExposureTime] as? Double, t > 0 {
            shot.append(t >= 1 ? String(format: "%.1f s", t) : "1/\(whole(1 / t)) s")
        }
        if let iso = (exif[kCGImagePropertyExifISOSpeedRatings] as? [Int])?.first { shot.append("ISO \(iso)") }
        s.add("Exposure", shot.joined(separator: " · "))
        if let d = exif[kCGImagePropertyExifDateTimeOriginal] as? String {
            s.add("Taken", exifDate.date(from: d).flatMap(date) ?? d)
        }
        if let gps = p[kCGImagePropertyGPSDictionary] as? [CFString: Any],
            let lat = gps[kCGImagePropertyGPSLatitude] as? Double,
            let lon = gps[kCGImagePropertyGPSLongitude] as? Double
        {
            let ns = gps[kCGImagePropertyGPSLatitudeRef] as? String ?? "N",
                ew = gps[kCGImagePropertyGPSLongitudeRef] as? String ?? "E"
            var loc = String(format: "%.4f° %@, %.4f° %@", lat, ns, lon, ew)
            if let alt = gps[kCGImagePropertyGPSAltitude] as? Double { loc += String(format: " · %d m", whole(alt)) }
            s.add("Location", loc)
        }
        if let img = thumbnail(src, url, frames: frames, pixels: pixels) {
            s.body = .image(img, frame: false)
        }
    }

    static func sync<T>(_ f: @escaping @Sendable () async -> T) -> T? {
        let sem = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var out: T?
        let task = Task.detached {
            out = await f()
            sem.signal()
        }
        let deadline = DispatchTime.now() + 5
        while !Preview.cancelled && DispatchTime.now() < deadline {
            if sem.wait(timeout: .now() + .milliseconds(40)) == .success { return out }
        }
        task.cancel()
        return nil
    }

    static func fourcc(_ c: FourCharCode) -> String {
        let names: [String: String] = [
            "avc1": "H.264", "hvc1": "HEVC", "hev1": "HEVC", "av01": "AV1", "vp09": "VP9", "ap4h": "ProRes 4444",
            "ap4x": "ProRes 4444 XQ", "apch": "ProRes 422 HQ", "apcn": "ProRes 422", "apcs": "ProRes 422 LT",
            "apco": "ProRes 422 Proxy", "mp4v": "MPEG-4", "jpeg": "Motion JPEG", "aac ": "AAC",
            "alac": "Apple Lossless",
            ".mp3": "MP3", "opus": "Opus", "flac": "FLAC", "lpcm": "PCM", "ac-3": "Dolby Digital",
            "ec-3": "Dolby Digital Plus",
            "samr": "AMR", "ima4": "IMA 4:1", "ulaw": "µ-law", "alaw": "A-law",
        ]
        let s = String([24, 16, 8, 0].map { Character(UnicodeScalar(UInt8((c >> $0) & 0xff))) })
        return names[s] ?? s.trimmingCharacters(in: .whitespaces).uppercased()
    }

    private static func media(_ s: Spec, _ url: URL, video: Bool) {
        guard !Preview.cancelled else { return }
        let asset = AVURLAsset(url: url)
        struct Info: @unchecked Sendable {
            var dur = 0.0, size = CGSize.zero, fps: Float = 0, vcodec = "", acodec = "", rate = 0.0, ch = 0,
                bitrate: Float = 0
            var title: String?, artist: String?, album: String?, art: NSImage?, poster: NSImage?, made: Date?
        }
        let info: Info =
            sync { () async -> Info in
                var i = Info()
                i.dur = (try? await asset.load(.duration))?.seconds ?? 0
                if let v = try? await asset.loadTracks(withMediaType: .video).first {
                    let sz: CGSize = (try? await v.load(.naturalSize)) ?? .zero
                    let t: CGAffineTransform = (try? await v.load(.preferredTransform)) ?? .identity
                    let fps: Float = (try? await v.load(.nominalFrameRate)) ?? 0
                    let fmts: [CMFormatDescription] = (try? await v.load(.formatDescriptions)) ?? []
                    let br: Float = (try? await v.load(.estimatedDataRate)) ?? 0
                    let r = CGRect(origin: .zero, size: sz).applying(t)
                    i.size = CGSize(width: abs(r.width), height: abs(r.height))
                    i.fps = fps
                    i.bitrate += br
                    if let f = fmts.first { i.vcodec = fourcc(CMFormatDescriptionGetMediaSubType(f)) }
                }
                if let a = try? await asset.loadTracks(withMediaType: .audio).first {
                    if let fmts = try? await a.load(.formatDescriptions), let f = fmts.first {
                        i.acodec = fourcc(CMFormatDescriptionGetMediaSubType(f))
                        if let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(f)?.pointee {
                            i.rate = asbd.mSampleRate
                            i.ch = Int(asbd.mChannelsPerFrame)
                        }
                    }
                    i.bitrate += (try? await a.load(.estimatedDataRate)) ?? 0
                }
                if Task.isCancelled { return i }
                if let md = try? await asset.load(.commonMetadata) {
                    for item in md {
                        if Task.isCancelled { return i }
                        switch item.commonKey {
                        case .commonKeyTitle?: i.title = try? await item.load(.stringValue)
                        case .commonKeyArtist?: i.artist = try? await item.load(.stringValue)
                        case .commonKeyAlbumName?: i.album = try? await item.load(.stringValue)
                        case .commonKeyArtwork?:
                            if let d = try? await item.load(.dataValue) { i.art = NSImage(data: d) }
                        default: break
                        }
                    }
                }
                i.made = try? await asset.load(.creationDate)?.load(.dateValue)
                if !Task.isCancelled && i.size.width > 0 {
                    let g = AVAssetImageGenerator(asset: asset)
                    g.appliesPreferredTrackTransform = true
                    g.maximumSize = CGSize(width: 1200, height: 1200)
                    let at = CMTime(seconds: i.dur.isFinite ? min(1, max(0, i.dur / 3)) : 0, preferredTimescale: 600)
                    if let (cg, _) = try? await g.image(at: at) {
                        i.poster = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
                    }
                }
                return i
            } ?? Info()
        s.add("Duration", duration(info.dur))
        if info.size.width > 0 {
            s.add(
                "Resolution",
                "\(whole(info.size.width)) × \(whole(info.size.height))"
                    + (info.fps > 0 ? String(format: " · %.3g fps", info.fps) : ""))
        }
        s.add("Video", info.vcodec)
        var audio = [info.acodec]
        if info.rate > 0 {
            audio.append(String(format: "%.1f kHz", info.rate / 1000).replacingOccurrences(of: ".0 kHz", with: " kHz"))
        }
        if info.ch > 0 { audio.append(info.ch == 1 ? "Mono" : info.ch == 2 ? "Stereo" : "\(info.ch) channels") }
        s.add("Audio", audio.filter { !$0.isEmpty }.joined(separator: " · "))
        if info.bitrate > 0 { s.add("Bit Rate", "\(whole(Double(info.bitrate) / 1000)) kbps") }
        s.add("Title", info.title)
        s.add("Artist", info.artist)
        s.add("Album", info.album)
        s.add("Recorded", date(info.made))
        let isVideo = video && info.size.width > 0
        s.body = .media(url, poster: isVideo ? info.poster : info.art, video: isVideo)
    }

    private static func pdf(_ s: Spec, _ url: URL) {
        guard let doc = PDFDocument(url: url) else { return }
        let a = doc.documentAttributes ?? [:]
        s.add("Pages", "\(doc.pageCount)")
        s.add("Title", a[PDFDocumentAttribute.titleAttribute] as? String)
        s.add("Author", a[PDFDocumentAttribute.authorAttribute] as? String)
        s.add("Subject", a[PDFDocumentAttribute.subjectAttribute] as? String)
        let made = [
            a[PDFDocumentAttribute.creatorAttribute] as? String, a[PDFDocumentAttribute.producerAttribute] as? String,
        ].compactMap { $0 }
        s.add("Created with", made.first)
        s.add("Created", date(a[PDFDocumentAttribute.creationDateAttribute] as? Date))
        if doc.isEncrypted { s.add("Security", doc.isLocked ? "Encrypted, locked" : "Encrypted") }
        s.add("Version", "PDF \(doc.majorVersion).\(doc.minorVersion)")
        guard !doc.isLocked, let page = doc.page(at: 0) else { return }
        let box = page.bounds(for: .mediaBox)
        let sizes: [(String, CGSize)] = [
            ("US Letter", CGSize(width: 612, height: 792)), ("A4", CGSize(width: 595, height: 842)),
            ("US Legal", CGSize(width: 612, height: 1008)), ("A5", CGSize(width: 420, height: 595)),
        ]
        let named = sizes.first {
            abs($0.1.width - min(box.width, box.height)) < 3 && abs($0.1.height - max(box.width, box.height)) < 3
        }?.0
        s.add("Page Size", named ?? String(format: "%.0f × %.0f pt", box.width, box.height))
        guard box.width.isFinite, box.height.isFinite, box.width > 0, box.height > 0 else { return }
        let scale = 900 / max(box.width, box.height)
        let thumb = page.thumbnail(of: NSSize(width: box.width * scale, height: box.height * scale), for: .mediaBox)
        s.body = .image(thumb, frame: true)
    }

    private static func font(_ s: Spec, _ url: URL) {
        guard let descs = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor],
            let d = descs.first
        else {
            s.add("Note", "This font can't be read")
            return
        }
        let f = CTFontCreateWithFontDescriptor(d, 15, nil)
        func name(_ k: CFString) -> String? { CTFontCopyName(f, k) as String? }
        s.add("Family", name(kCTFontFamilyNameKey))
        s.add("Style", name(kCTFontStyleNameKey))
        if descs.count > 1 { s.add("Faces", "\(descs.count)") }
        s.add("PostScript", name(kCTFontPostScriptNameKey))
        s.add("Version", name(kCTFontVersionNameKey)?.replacingOccurrences(of: "Version ", with: ""))
        s.add("Designer", name(kCTFontDesignerNameKey) ?? name(kCTFontManufacturerNameKey))
        s.add("Glyphs", "\(CTFontGetGlyphCount(f))")
        let ps = name(kCTFontPostScriptNameKey) ?? ""
        s.add("Installed", NSFontManager.shared.availableFonts.contains(ps) ? "Yes" : "No")
        let out = NSMutableAttributedString()
        let th = theme
        func line(_ t: String, _ size: CGFloat, _ color: NSColor? = nil, after: CGFloat = 10) {
            let color = color ?? th.text
            let p = NSMutableParagraphStyle()
            p.paragraphSpacing = after
            let font = CTFontCreateWithFontDescriptor(d, size, nil) as NSFont
            out.append(
                NSAttributedString(
                    string: t + "\n", attributes: [.font: font, .foregroundColor: color, .paragraphStyle: p]))
        }
        line("Aa Bb Gg", 54, after: 6)
        line("ABCDEFGHIJKLMNOPQRSTUVWXYZ", 17, after: 2)
        line("abcdefghijklmnopqrstuvwxyz", 17, after: 2)
        line("0123456789 &@?!%(){}[]", 17)
        for size: CGFloat in [12, 18, 24, 32] { line("The quick brown fox jumps over the lazy dog.", size, after: 6) }
        s.body = .prose(out)
    }

    static func codesign(_ url: URL) -> (signer: String?, team: String?, hash: Data?) {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else {
            return (nil, nil, nil)
        }
        var info: CFDictionary?
        guard
            SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
            let d = info as? [String: Any]
        else { return ("Not signed", nil, nil) }
        let team = d[kSecCodeInfoTeamIdentifier as String] as? String
        let certs = d[kSecCodeInfoCertificates as String] as? [SecCertificate]
        let who = certs?.first.flatMap { SecCertificateCopySubjectSummary($0) as String? }
        return (who ?? "Ad-hoc signed", team, d[kSecCodeInfoUnique as String] as? Data)
    }

    private static func dirSize(_ url: URL, limit: Double, live: @escaping () -> Bool) -> String {
        let deadline = DispatchTime.now() + limit
        var total: Int64 = 0, partial = false
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey]
        guard
            let e = FileManager.default.enumerator(
                at: url, includingPropertiesForKeys: Array(keys),
                errorHandler: { _, _ in
                    partial = true
                    return live()
                })
        else { return "Unavailable" }
        for case let f as URL in e {
            guard live(), DispatchTime.now() < deadline else {
                partial = true
                break
            }
            let v = try? f.resourceValues(forKeys: keys)
            guard let size = v?.totalFileAllocatedSize ?? v?.fileAllocatedSize,
                size >= 0, Int64(size) <= Int64.max - total
            else {
                partial = true
                continue
            }
            total += Int64(size)
        }
        if partial { return total > 0 ? "At least " + bytes(total) : "Unavailable" }
        return bytes(total)
    }

    private static func app(_ s: Spec, _ url: URL) {
        let b = Bundle(url: url)
        let info = b?.infoDictionary ?? [:]
        let ver = info["CFBundleShortVersionString"] as? String, build = info["CFBundleVersion"] as? String
        s.add("Version", [ver, build.flatMap { $0 == ver ? nil : "(\($0))" }].compactMap { $0 }.joined(separator: " "))
        s.add("Identifier", b?.bundleIdentifier)
        let arch = (b?.executableArchitectures ?? []).map(\.intValue)
        let names = arch.compactMap {
            $0 == NSBundleExecutableArchitectureARM64
                ? "Apple silicon" : $0 == NSBundleExecutableArchitectureX86_64 ? "Intel" : nil
        }
        s.add("Architecture", names.count == 2 ? "Universal" : names.first)
        let (signer, team, _) = codesign(url)
        let store = FileManager.default.fileExists(
            atPath: url.appendingPathComponent("Contents/_MASReceipt/receipt").path)
        s.add("Signature", signer?.replacingOccurrences(of: "Developer ID Application: ", with: ""))
        if store { s.add("Store receipt", "Present") }
        if let team, !(signer ?? "").contains(team) { s.add("Team", team) }
        if let cat = info["LSApplicationCategoryType"] as? String {
            s.add(
                "Category",
                cat.replacingOccurrences(of: "public.app-category.", with: "").split(separator: "-").map {
                    $0.capitalized
                }.joined(separator: " "))
        }
        s.add("Requires", (info["LSMinimumSystemVersion"] as? String).map { "macOS \($0)" })
        if let item = MDItemCreate(nil, url.path as CFString),
            let used = MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
        {
            s.add("Last Opened", date(used))
        }
        s.add("Copyright", info["NSHumanReadableCopyright"] as? String)
        s.add("Size", "Calculating…")
        s.later = { live in [("Size", dirSize(url, limit: 8, live: live))] }
        s.icon = icon(url.path, 64)
        s.body = .image(icon(url.path, 256), frame: false)
    }

    private static func folder(_ s: Spec, _ url: URL) {
        let keys: Set<URLResourceKey> = [
            .isDirectoryKey, .isPackageKey, .fileSizeKey, .contentModificationDateKey, .localizedTypeDescriptionKey,
        ]
        var partial = false
        guard
            let items = FileManager.default.enumerator(
                at: url, includingPropertiesForKeys: Array(keys),
                options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants],
                errorHandler: { _, _ in
                    partial = true
                    return false
                })
        else {
            s.add("Contents", "Unavailable")
            return
        }
        var dirs = 0
        var rows: [(name: String, folder: Bool, url: URL)] = []
        for case let f as URL in items {
            if Preview.cancelled { return }
            if rows.count >= 4096 {
                partial = true
                break
            }
            let v = try? f.resourceValues(forKeys: keys)
            let isDir = v?.isDirectory == true && v?.isPackage != true
            if isDir { dirs += 1 }
            rows.append((f.lastPathComponent, isDir, f))
        }
        rows.sort {
            $0.folder == $1.folder ? $0.name.localizedStandardCompare($1.name) == .orderedAscending : $0.folder
        }
        var shown: [ListRow] = []
        for row in rows.prefix(300) {
            if Preview.cancelled { return }
            let v = try? row.url.resourceValues(forKeys: keys)
            let kind = v?.localizedTypeDescription ?? (row.folder ? "Folder" : "File")
            let detail = v?.isDirectory == true ? kind : v?.fileSize.map { bytes(Int64($0)) } ?? kind
            let hint = [row.name, kind, date(v?.contentModificationDate)].compactMap { $0 }.joined(separator: "\n")
            shown.append(ListRow(icon: nil, title: row.name, detail: detail, path: row.url.path, hint: hint))
        }
        let files = rows.count - dirs
        let counts = [
            dirs > 0 ? "\(dirs) folder\(dirs == 1 ? "" : "s")" : nil,
            files > 0 ? "\(files) file\(files == 1 ? "" : "s")" : nil,
        ]
        s.add(
            "Contents",
            rows.isEmpty
                ? (partial ? "Unavailable" : "Empty")
                : (partial ? "At least " : "") + counts.compactMap { $0 }.joined(separator: ", "))
        if rows.count > shown.count { s.add("Showing", "\(shown.count) items") }
        s.add("On Disk", "Calculating…")
        if FileManager.default.fileExists(atPath: url.appendingPathComponent(".git").path) {
            s.add("Repository", "Git")
        }
        s.later = { live in [("On Disk", dirSize(url, limit: 3, live: live))] }
        s.body = shown.isEmpty ? .none : .list(shown)
    }

    static func archiveRows(_ url: URL, _ ext: String) -> (rows: [(String, Int64)], tool: String)? {
        let path = url.path
        if ["gz", "bz2", "xz", "zst", "lz", "lzma", "lz4"].contains(ext) && !path.contains(".tar.") {
            if ext == "gz", let out = run("/usr/bin/gzip", ["-l", path]) {
                let parts = out.split(separator: "\n").dropFirst().first?.split(separator: " ") ?? []
                if parts.count >= 4 {
                    return (
                        [
                            (
                                String(parts[3...].joined(separator: " ")).components(separatedBy: "/").last ?? "",
                                Int64(parts[1]) ?? 0
                            )
                        ], "gzip"
                    )
                }
            }
            if ext == "zst", let z = Host.which("zstd"), let out = run(z, ["-l", "-v", path]) {
                let size = out.split(separator: "\n").first { $0.contains("Decompressed Size") }
                let n =
                    size.flatMap { $0.split(separator: "(").last?.split(separator: " ").first }.flatMap { Int64($0) }
                    ?? 0
                return ([(url.deletingPathExtension().lastPathComponent, n)], "zstd")
            }
            return ([(url.deletingPathExtension().lastPathComponent, -1)], ext)
        }
        if ext == "7z" || ext == "rar", let z = Host.which("7zz") ?? Host.which("7z") {
            if let out = run(z, ["l", "-ba", "-slt", path]) {
                var rows: [(String, Int64)] = []
                var name = "", size: Int64 = 0
                for l in out.split(separator: "\n", omittingEmptySubsequences: false) {
                    if l.hasPrefix("Path = ") { name = String(l.dropFirst(7)) }
                    if l.hasPrefix("Size = ") { size = Int64(l.dropFirst(7)) ?? 0 }
                    if l.hasPrefix("Attributes = ") && l.contains("D") && !l.contains("-") { name += "/" }
                    if l.isEmpty && !name.isEmpty {
                        rows.append((name, size))
                        name = ""
                        size = 0
                    }
                }
                if !name.isEmpty { rows.append((name, size)) }
                if !rows.isEmpty { return (rows, "7-Zip") }
            }
        }
        if ext == "rar", let l = Host.which("lsar"), let out = run(l, ["-l", path]) {
            let rows = out.split(separator: "\n").dropFirst().map {
                (String($0).trimmingCharacters(in: .whitespaces), Int64(-1))
            }
            if !rows.isEmpty { return (rows, "The Unarchiver") }
        }
        guard let out = run("/usr/bin/bsdtar", ["-tvf", path]) else { return nil }
        var rows: [(String, Int64)] = []
        for l in out.split(separator: "\n") {
            let f = l.split(separator: " ", maxSplits: 8, omittingEmptySubsequences: true)
            guard f.count >= 9 else { continue }
            var name = String(f[8])
            if let r = name.range(of: " -> ") { name = String(name[..<r.lowerBound]) }
            if f[0].hasPrefix("d") && !name.hasSuffix("/") { name += "/" }
            rows.append((name, Int64(f[4]) ?? 0))
        }
        return rows.isEmpty ? nil : (rows, "bsdtar")
    }

    private static func archive(_ s: Spec, _ url: URL, _ ext: String) {
        guard let (rows, _) = archiveRows(url, ext) else {
            s.add("Note", "Can't list this archive. Install 7-Zip or The Unarchiver to read it.")
            return
        }
        let files = rows.filter { !$0.0.hasSuffix("/") && !$0.0.contains("__MACOSX") && !$0.0.hasSuffix(".DS_Store") }
        let total = files.reduce(Int64(0)) { $0 + min(Int64.max - $0, max(0, $1.1)) }
        let packed = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        s.add("Contents", "\(files.count) file\(files.count == 1 ? "" : "s")")
        if total > 0 {
            s.add("Expanded", bytes(total))
            if packed > 0 && total > packed {
                s.add("Compression", "\(Int((1 - Double(packed) / Double(total)) * 100))% smaller")
            }
        }
        let tops = Set(
            rows.map { String($0.0.split(separator: "/").first ?? "") }.filter { !$0.isEmpty && $0 != "__MACOSX" })
        let name = Archive.stem(url.lastPathComponent)
        s.add("Extracts to", tops.count == 1 && rows.count > 1 ? "“\(tops.first!)”" : "“\(name)”")
        s.body = .table(
            ["Name", "Size"], rows.prefix(1000).map { [$0.0, $0.1 < 0 ? "" : $0.0.hasSuffix("/") ? "—" : bytes($0.1)] })
    }

    @discardableResult
    static func tree(_ v: Any, _ indent: String = "", _ out: inout String, depth: Int = 0) -> Bool {
        func append(_ line: String) -> Bool {
            let left = codeLimit - out.utf8.count
            guard line.utf8.count <= left else {
                if left > 3 { out += String(decoding: line.utf8.prefix(left - 3), as: UTF8.self) }
                return false
            }
            out += line
            return true
        }
        guard depth < 64, out.utf8.count < codeLimit, !Preview.cancelled else { return false }
        if let d = v as? [String: Any] {
            for k in d.keys.sorted() {
                let x = d[k]!
                if x is [String: Any] || x is [Any] {
                    let empty =
                        (x as? [Any])?.isEmpty == true ? " []" : (x as? [String: Any])?.isEmpty == true ? " {}" : ""
                    guard append("\(indent)\(k):\(empty)\n"), tree(x, indent + "  ", &out, depth: depth + 1) else {
                        return false
                    }
                } else if !append("\(indent)\(k): \(scalar(x))\n") {
                    return false
                }
            }
        } else if let a = v as? [Any] {
            for x in a {
                if x is [String: Any] || x is [Any] {
                    guard append("\(indent)-\n"), tree(x, indent + "  ", &out, depth: depth + 1) else { return false }
                } else if !append("\(indent)- \(scalar(x))\n") {
                    return false
                }
            }
        } else {
            return append(indent + scalar(v) + "\n")
        }
        return true
    }

    static func scalar(_ v: Any) -> String {
        switch v {
        case let s as String:
            return s.contains("\n") || s.contains(": ") || s.isEmpty
                ? "\"\(s.replacingOccurrences(of: "\n", with: "\\n"))\"" : s
        case let n as NSNumber:
            return CFGetTypeID(n) == CFBooleanGetTypeID() ? (n.boolValue ? "true" : "false") : n.stringValue
        case let d as Date: return ISO8601DateFormatter().string(from: d)
        case let d as Data: return "<\(d.count) bytes>"
        default: return "\(v)"
        }
    }

    private static func decode(_ data: Data) -> (Any, String)? {
        var fmt = PropertyListSerialization.PropertyListFormat.xml
        if let v = try? PropertyListSerialization.propertyList(from: data, options: [], format: &fmt) {
            return (v, fmt == .binary ? "Binary" : fmt == .openStep ? "OpenStep" : "XML")
        }
        return nil
    }

    private static func plist(_ s: Spec, _ url: URL, table: Bool) {
        guard let data = structuredData(url) else { return }
        guard let (v, fmt) = decode(data) else { return source(s, url, lang: "markup") }
        s.add("Format", "\(fmt) property list")
        if let d = v as? [String: Any] {
            s.add("Keys", "\(d.count)")
            if let id = d["CFBundleIdentifier"] as? String { s.add("Bundle ID", id) }
        }
        if table, let d = v as? [String: Any] {
            let friendly: [String: String] = [
                "com.apple.security.app-sandbox": "App Sandbox",
                "com.apple.security.network.client": "Outgoing Network",
                "com.apple.security.network.server": "Incoming Network",
                "com.apple.security.files.user-selected.read-write": "User Files (Read/Write)",
                "com.apple.security.files.user-selected.read-only": "User Files (Read)",
                "com.apple.security.device.camera": "Camera",
                "com.apple.security.device.audio-input": "Microphone",
                "com.apple.security.automation.apple-events": "Apple Events",
                "com.apple.security.cs.allow-jit": "Allow JIT", "com.apple.security.get-task-allow": "Debuggable",
                "com.apple.security.cs.disable-library-validation": "No Library Validation",
                "com.apple.developer.icloud-services": "iCloud",
                "com.apple.security.personal-information.location": "Location",
                "com.apple.security.personal-information.addressbook": "Contacts",
                "com.apple.security.personal-information.calendars": "Calendars",
                "keychain-access-groups": "Keychain Groups",
                "com.apple.application-identifier": "App ID", "com.apple.developer.team-identifier": "Team ID",
            ]
            s.body = .table(
                ["Entitlement", "Value"],
                d.keys.sorted().map { k in
                    let x = d[k]!
                    let val = (x as? [Any]).map { $0.map { scalar($0) }.joined(separator: ", ") } ?? scalar(x)
                    return [friendly[k].map { "\($0)  (\(k))" } ?? k, val]
                })
            return
        }
        var out = ""
        if !tree(v, "", &out) { s.add("Showing", "Partial property list") }
        s.body = code(out, lang: "yaml")
    }

    private static func strings(_ s: Spec, _ url: URL) {
        guard let data = structuredData(url) else { return }
        guard let (v, fmt) = decode(data), let d = v as? [String: Any] else { return source(s, url, lang: "text") }
        s.add("Format", url.pathExtension == "stringsdict" ? "Plural rules" : "\(fmt) strings")
        s.add("Keys", "\(d.count)")
        let lang =
            url.deletingLastPathComponent().pathExtension == "lproj"
            ? url.deletingLastPathComponent().deletingPathExtension().lastPathComponent : nil
        s.add("Language", lang.flatMap { Locale.current.localizedString(forIdentifier: $0) })
        if url.pathExtension == "stringsdict" {
            var out = ""
            if !tree(v, "", &out) { s.add("Showing", "Partial property list") }
            s.body = code(out, lang: "yaml")
            return
        }
        s.body = .table(["Key", "Value"], d.keys.sorted().prefix(2000).map { [$0, scalar(d[$0]!)] })
    }

    private static func catalog(_ s: Spec, _ url: URL) {
        guard let d = structuredData(url) else { return }
        guard let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
            let strings = o["strings"] as? [String: Any]
        else { return json(s, url) }
        let source = o["sourceLanguage"] as? String ?? "en"
        var langs = Set<String>()
        var rows: [[String]] = []
        for k in strings.keys.sorted() {
            let locs = (strings[k] as? [String: Any])?["localizations"] as? [String: Any] ?? [:]
            langs.formUnion(locs.keys)
            let src = ((locs[source] as? [String: Any])?["stringUnit"] as? [String: Any])?["value"] as? String ?? k
            rows.append([k, src, "\(locs.count)"])
        }
        s.add("Strings", "\(strings.count)")
        s.add("Source", Locale.current.localizedString(forIdentifier: source) ?? source)
        s.add("Languages", langs.sorted().joined(separator: ", "))
        s.body = .table(["Key", "Source", "Languages"], rows)
    }

    private static func profile(_ s: Spec, _ url: URL) {
        guard let raw = structuredData(url), !raw.isEmpty else { return }
        var data = raw, cms = false
        if !(raw.starts(with: Array("<?xml".utf8)) || raw.starts(with: Array("bplist".utf8))) {
            var dec: CMSDecoder?
            if CMSDecoderCreate(&dec) == errSecSuccess, let dec {
                _ = raw.withUnsafeBytes { CMSDecoderUpdateMessage(dec, $0.baseAddress!, raw.count) }
                CMSDecoderFinalizeMessage(dec)
                var out: CFData?
                if CMSDecoderCopyContent(dec, &out) == errSecSuccess, let out {
                    data = out as Data
                    cms = true
                }
            }
        }
        guard data.count <= structuredLimit,
            let p = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return }
        s.title = p["PayloadDisplayName"] as? String ?? s.title
        s.add("Organization", p["PayloadOrganization"] as? String)
        s.add("Identifier", p["PayloadIdentifier"] as? String)
        s.add("Description", p["PayloadDescription"] as? String)
        s.add("Format", cms ? "CMS container" : "Property list")
        if p["PayloadRemovalDisallowed"] as? Bool == true { s.add("Removal", "Not allowed") }
        let names: [String: String] = [
            "com.apple.wifi.managed": "Wi-Fi", "com.apple.vpn.managed": "VPN",
            "com.apple.security.root": "Root Certificate",
            "com.apple.security.pkcs1": "Certificate", "com.apple.security.pkcs12": "Identity",
            "com.apple.mdm": "Device Management",
            "com.apple.applicationaccess": "Restrictions", "com.apple.mail.managed": "Mail",
            "com.apple.dnsSettings.managed": "DNS",
            "com.apple.TCC.configuration-profile-policy": "Privacy Preferences",
            "com.apple.system-extension-policy": "System Extensions",
            "com.apple.syspolicy.kernel-extension-policy": "Kernel Extensions",
            "com.apple.ManagedClient.preferences": "Custom Settings",
            "com.apple.notificationsettings": "Notifications", "com.apple.loginwindow": "Login Window",
            "com.apple.security.firewall": "Firewall",
        ]
        let content = p["PayloadContent"] as? [[String: Any]] ?? []
        s.add("Payloads", "\(content.count)")
        let sym = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)
        s.body = .list(
            content.map {
                let t = $0["PayloadType"] as? String ?? ""
                return ListRow(
                    icon: sym, title: $0["PayloadDisplayName"] as? String ?? names[t] ?? t, detail: names[t] ?? t)
            })
    }

    private static func xcodeproj(_ s: Spec, _ url: URL) {
        guard let data = structuredData(url.appendingPathComponent("project.pbxproj")),
            let (v, _) = decode(data), let root = v as? [String: Any],
            let objects = root["objects"] as? [String: [String: Any]]
        else { return }
        let kinds: [String: (String, String)] = [
            "application": ("App", "app"), "framework": ("Framework", "shippingbox"),
            "bundle.unit-test": ("Unit Tests", "checkmark.diamond"),
            "bundle.ui-testing": ("UI Tests", "checkmark.diamond"),
            "app-extension": ("Extension", "puzzlepiece.extension"), "tool": ("Command Line Tool", "terminal"),
            "library.static": ("Static Library", "building.columns"),
            "library.dynamic": ("Dynamic Library", "building.columns"),
            "bundle": ("Bundle", "shippingbox"), "extensionkit-extension": ("Extension", "puzzlepiece.extension"),
            "application.watchapp2": ("Watch App", "applewatch"), "widgetkit-extension": ("Widget", "square.grid.2x2"),
        ]
        var rows: [ListRow] = [], packages: [String] = [], configs = Set<String>()
        for (_, o) in objects {
            switch o["isa"] as? String {
            case "PBXNativeTarget":
                let t = (o["productType"] as? String ?? "").replacingOccurrences(
                    of: "com.apple.product-type.", with: "")
                let k = kinds[t] ?? (t, "hammer")
                rows.append(
                    ListRow(
                        icon: NSImage(systemSymbolName: k.1, accessibilityDescription: nil),
                        title: o["name"] as? String ?? "", detail: k.0))
            case "PBXAggregateTarget":
                rows.append(
                    ListRow(
                        icon: NSImage(systemSymbolName: "target", accessibilityDescription: nil),
                        title: o["name"] as? String ?? "", detail: "Aggregate"))
            case "XCRemoteSwiftPackageReference":
                if let u = o["repositoryURL"] as? String { packages.append(u) }
            case "XCBuildConfiguration":
                if let n = o["name"] as? String { configs.insert(n) }
            default: break
            }
        }
        rows.sort { $0.title < $1.title }
        s.add("Targets", "\(rows.count)")
        s.add("Configurations", configs.sorted().joined(separator: ", "))
        if !packages.isEmpty { s.add("Packages", "\(packages.count)") }
        if let p = objects[root["rootObject"] as? String ?? ""], let a = p["attributes"] as? [String: Any] {
            if let up = a["LastUpgradeCheck"] as? String, up.count == 4 {
                s.add("Xcode", "\(Int(up.prefix(2)) ?? 0).\(Int(up.dropFirst(2).prefix(1)) ?? 0)")
            }
            s.add("Organization", a["ORGANIZATIONNAME"] as? String)
        }
        let pkgIcon = NSImage(systemSymbolName: "shippingbox.fill", accessibilityDescription: nil)
        rows += packages.sorted().map {
            ListRow(
                icon: pkgIcon, title: URL(string: $0)?.deletingPathExtension().lastPathComponent ?? $0,
                detail: "Swift Package")
        }
        s.body = .list(rows)
    }

    private static func workspace(_ s: Spec, _ url: URL) {
        guard let data = structuredData(url.appendingPathComponent("contents.xcworkspacedata")),
            let d = String(data: data, encoding: .utf8)
        else { return }
        let refs = d.components(separatedBy: "location = \"").dropFirst().compactMap {
            $0.split(separator: "\"").first.map(String.init)
        }
        s.add("Projects", "\(refs.filter { $0.hasSuffix(".xcodeproj") }.count)")
        s.body = .list(
            refs.map {
                let p = $0.split(separator: ":", maxSplits: 1).last.map(String.init) ?? $0
                let full = url.deletingLastPathComponent().appendingPathComponent(p).path
                return ListRow(
                    icon: icon(full, 16), title: (p as NSString).lastPathComponent,
                    detail: (p as NSString).deletingLastPathComponent)
            })
    }

    private static func dmg(_ s: Spec, _ url: URL) {
        if let e = run("/usr/bin/hdiutil", ["isencrypted", url.path], timeout: 3), e.contains("encrypted: YES") {
            s.add("Security", "Encrypted")
            return
        }
        if let out = run("/usr/bin/hdiutil", ["imageinfo", "-plist", url.path], timeout: 6),
            let p = try? PropertyListSerialization.propertyList(from: Data(out.utf8), format: nil) as? [String: Any]
        {
            let fmts = [
                "UDZO": "Compressed (zlib)", "ULFO": "Compressed (LZFSE)", "ULMO": "Compressed (LZMA)",
                "UDBZ": "Compressed (bzip2)",
                "UDRO": "Read-only", "UDRW": "Read/write", "UDSP": "Sparse", "UDSB": "Sparse bundle",
                "UDTO": "CD/DVD master",
            ]
            let f = p["Format"] as? String ?? ""
            s.add("Format", fmts[f] ?? p["Format Description"] as? String ?? f)
            if let size = (p["Size Information"] as? [String: Any])?["Total Bytes"] as? Int64 {
                s.add("Capacity", bytes(size))
            }
            if p["Software License Agreement"] as? Bool == true { s.add("License", "Shown when opened") }
            let parts = ((p["partitions"] as? [String: Any])?["partitions"] as? [[String: Any]]) ?? []
            let shown = parts.filter {
                ($0["partition-hint"] as? String ?? "").contains("Apple")
                    || ($0["partition-name"] as? String ?? "").contains("disk image")
            }
            s.body = .list(
                (shown.isEmpty ? parts : shown).map {
                    ListRow(
                        icon: NSImage(systemSymbolName: "externaldrive", accessibilityDescription: nil),
                        title: $0["partition-name"] as? String ?? "Partition",
                        detail: ($0["partition-hint"] as? String ?? "").replacingOccurrences(of: "Apple_", with: ""))
                })
        }
        if let out = run("/usr/bin/hdiutil", ["info", "-plist"], timeout: 3),
            let p = try? PropertyListSerialization.propertyList(from: Data(out.utf8), format: nil) as? [String: Any]
        {
            for img in p["images"] as? [[String: Any]] ?? [] where (img["image-path"] as? String) == url.path {
                let mounts = (img["system-entities"] as? [[String: Any]] ?? []).compactMap {
                    $0["mount-point"] as? String
                }
                s.add("Mounted at", mounts.joined(separator: ", "))
            }
        }
        if let sig = run("/usr/bin/codesign", ["-dv", url.path], stderr: true), sig.contains("Identifier=") {
            s.add("Signed", "Yes")
        }
    }

    static func installSize(_ kilobytes: [String]) -> Int64? {
        var total: Int64 = 0
        for value in kilobytes {
            guard let n = Int64(value), n >= 0, n <= (Int64.max - total) / 1024 else { return nil }
            total += n * 1024
        }
        return total > 0 ? total : nil
    }

    private static func pkg(_ s: Spec, _ url: URL) {
        if let sig = run("/usr/sbin/pkgutil", ["--check-signature", url.path], timeout: 5) {
            let lines = sig.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            if let st = lines.first(where: { $0.hasPrefix("Status:") }) {
                let v = st.dropFirst(8)
                s.add(
                    "Signature",
                    v.contains("no signature")
                        ? "Not signed"
                        : v.contains("Apple Software")
                            ? "Apple"
                            : v.contains("Developer ID") || v.contains("developer certificate")
                                ? "Developer ID" : String(v))
            }
            if let who = lines.first(where: { $0.hasPrefix("1. ") }) {
                s.add(
                    "Signed by", String(who.dropFirst(3)).replacingOccurrences(of: "Developer ID Installer: ", with: "")
                )
            }
            if lines.contains(where: { $0.contains("notary") }) { s.add("Notarized", "Yes") }
        }
        let xml = run("/usr/bin/bsdtar", ["-xOf", url.path, "Distribution"], limit: 400_000) ?? ""
        let info = xml.isEmpty ? run("/usr/bin/bsdtar", ["-xOf", url.path, "PackageInfo"], limit: 200_000) ?? "" : ""
        func attr(_ s: String, _ tag: String, _ a: String) -> [String] {
            s.components(separatedBy: "<\(tag)").dropFirst().compactMap { chunk in
                chunk.components(separatedBy: "\(a)=\"").dropFirst().first?.split(separator: "\"", maxSplits: 1).first
                    .map(String.init)
            }
        }
        if !xml.isEmpty {
            if let t = xml.components(separatedBy: "<title>").dropFirst().first?.components(separatedBy: "</title>")
                .first
            {
                s.add("Title", t)
            }
            let ids = attr(xml, "pkg-ref", "id"), vers = attr(xml, "pkg-ref", "version"),
                kb = attr(xml, "pkg-ref", "installKBytes")
            s.add("Installs", installSize(kb).map(bytes))
            var seen = Set<String>()
            var rows: [ListRow] = []
            for (i, id) in ids.enumerated() where seen.insert(id).inserted {
                rows.append(
                    ListRow(
                        icon: NSImage(systemSymbolName: "shippingbox", accessibilityDescription: nil), title: id,
                        detail: i < vers.count ? vers[i] : ""))
            }
            s.add("Components", "\(rows.count)")
            s.body = .list(rows)
        } else if !info.isEmpty {
            s.add("Identifier", attr(info, "pkg-info", "identifier").first)
            s.add("Version", attr(info, "pkg-info", "version").first)
            s.add("Location", attr(info, "pkg-info", "install-location").first)
            s.add("Installs", installSize(attr(info, "payload", "installKBytes")).map(bytes))
            s.add("Files", attr(info, "payload", "numberOfFiles").first)
            let scripts = attr(info, "preinstall", "file") + attr(info, "postinstall", "file")
            if !scripts.isEmpty { s.add("Scripts", scripts.joined(separator: ", ")) }
        }
    }

    private static func javaClass(_ s: Spec, _ url: URL) {
        guard let (d, _) = read(url.path, 16), d.count >= 8, d.starts(with: [0xCA, 0xFE, 0xBA, 0xBE]) else {
            return binary(s, url)
        }
        let major = Int(d[6]) << 8 | Int(d[7])
        s.add("Format", "Java class file")
        s.add("Target", major >= 49 ? "Java \(major - 44)" : "Java 1.\(major - 44)")
        if run("/usr/libexec/java_home", [], timeout: 2)?.isEmpty == false,
            let out = run("/usr/bin/javap", ["-p", url.path], timeout: 6), !out.isEmpty
        {
            s.body = code(out, lang: "java")
        } else {
            binary(s, url)
        }
    }

    private static func link(_ s: Spec, _ url: URL, _ ext: String) {
        var target: String?
        if ext == "url" {
            target = text(url, 64 * 1024)?.split(separator: "\n").first { $0.hasPrefix("URL=") }.map {
                String($0.dropFirst(4)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        } else if let data = structuredData(url), let (v, _) = decode(data), let d = v as? [String: Any] {
            target = d["URL"] as? String
        }
        guard let t = target else { return }
        let u = URL(string: t)
        s.add("URL", t)
        s.add("Site", u?.host)
        s.icon = NSImage(systemSymbolName: "link.circle.fill", accessibilityDescription: nil)
        let para = NSMutableParagraphStyle()
        para.paragraphSpacing = 8
        let out = NSMutableAttributedString(
            string: (u?.host ?? t) + "\n",
            attributes: [.font: theme.makeFont(22, .semibold), .foregroundColor: theme.text, .paragraphStyle: para])
        out.append(
            NSAttributedString(
                string: t,
                attributes: [.font: theme.makeFont(13), .foregroundColor: theme.accent].merging(
                    u.map { [.link: $0] } ?? [:]
                ) { a, _ in a }))
        s.body = .prose(out)
    }

    static func unfold(_ text: String) -> [String] {
        var out: [String] = []
        for raw in text.replacingOccurrences(of: "\r\n", with: "\n").split(
            separator: "\n", omittingEmptySubsequences: false)
        {
            if (raw.hasPrefix(" ") || raw.hasPrefix("\t")), !out.isEmpty {
                out[out.count - 1] += raw.dropFirst()
            } else {
                out.append(String(raw))
            }
        }
        return out
    }

    static func icsDate(_ v: String, zone: TimeZone = .current) -> Date? {
        let z = v.hasSuffix("Z")
        let raw = z ? String(v.dropLast()) : v
        let key = "zwei.ics.\(raw.count == 8)"
        let td = Thread.current.threadDictionary
        let f =
            td[key] as? DateFormatter
            ?? {
                let f = DateFormatter()
                f.locale = Locale(identifier: "en_US_POSIX")
                f.dateFormat = raw.count == 8 ? "yyyyMMdd" : "yyyyMMdd'T'HHmmss"
                td[key] = f
                return f
            }()
        let target = z ? TimeZone.gmt : zone
        if f.timeZone != target { f.timeZone = target }
        return f.date(from: raw)
    }

    static func whole(_ d: Double) -> Int { d.isFinite ? Int(max(-1e15, min(1e15, d.rounded()))) : 0 }

    private static let exifDate: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return f
    }()

    private static func calendar(_ s: Spec, _ url: URL) {
        guard let t = text(url) else { return }
        var events: [[String: String]] = []
        var cur: [String: String]?
        for l in unfold(t) {
            if l == "BEGIN:VEVENT" {
                cur = [:]
                continue
            }
            if l == "END:VEVENT" {
                if let c = cur { events.append(c) }
                cur = nil
                continue
            }
            if l.hasPrefix("X-WR-CALNAME:") { s.add("Calendar", String(l.dropFirst(13))) }
            guard cur != nil, let colon = l.firstIndex(of: ":") else { continue }
            let head = l[..<colon].split(separator: ";")
            let key = String(head.first ?? "").uppercased()
            if key == "DTSTART" || key == "DTEND",
                let tz = head.dropFirst().first(where: { $0.uppercased().hasPrefix("TZID=") })
            {
                cur?[key + ".zone"] = tz.dropFirst(5).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            }
            var val = String(l[l.index(after: colon)...]).replacingOccurrences(of: "\\n", with: "\n")
                .replacingOccurrences(of: "\\,", with: ",").replacingOccurrences(of: "\\;", with: ";")
            if key == "ORGANIZER", let cn = l[..<colon].components(separatedBy: "CN=").dropFirst().first {
                val = String(cn.split(separator: ";").first ?? "").trimmingCharacters(
                    in: CharacterSet(charactersIn: "\""))
            }
            cur?[key] = val
        }
        let df = DateIntervalFormatter()
        df.dateStyle = .medium
        df.timeStyle = .short
        func when(_ e: [String: String]) -> (Date, String) {
            let name = e["DTSTART.zone"]
            let zone = name.map { TimeZone(identifier: $0) ?? .gmt } ?? .current
            guard let start = e["DTSTART"], let a = icsDate(start, zone: zone) else { return (.distantFuture, "") }
            let endZone = e["DTEND.zone"].flatMap(TimeZone.init(identifier:)) ?? zone
            var b = e["DTEND"].flatMap { icsDate($0, zone: endZone) } ?? a
            let allDay = start.count == 8
            if allDay, e["DTEND"]?.count == 8, b > a {
                var calendar = Calendar(identifier: .gregorian)
                calendar.timeZone = zone
                b = calendar.date(byAdding: .day, value: -1, to: b) ?? a
            }
            df.timeZone = zone
            df.timeStyle = allDay ? .none : .short
            let label = allDay ? "" : name.map { " · " + $0 } ?? ""
            return (a, df.string(from: a, to: max(a, b)) + label)
        }
        s.add("Events", "\(events.count)")
        if events.count == 1, let e = events.first {
            s.title = e["SUMMARY"] ?? s.title
            s.add("When", when(e).1)
            s.add("Where", e["LOCATION"])
            s.add(
                "Repeats",
                e["RRULE"].map {
                    $0.components(separatedBy: "FREQ=").dropFirst().first?.split(separator: ";").first.map {
                        String($0).capitalized
                    } ?? $0
                })
            s.add("Organizer", e["ORGANIZER"])
            s.add("Link", e["URL"])
            if let d = e["DESCRIPTION"] {
                s.body = .prose(
                    NSAttributedString(
                        string: d, attributes: [.font: theme.makeFont(13), .foregroundColor: theme.text]))
            }
            return
        }
        let cal = NSImage(systemSymbolName: "calendar", accessibilityDescription: nil)
        let rows = events.map { e -> (Date, ListRow) in
            let (date, label) = when(e)
            let detail = [label, e["LOCATION"]].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
            return (date, ListRow(icon: cal, title: e["SUMMARY"] ?? "Untitled", detail: detail))
        }
        s.body = .list(rows.sorted { $0.0 < $1.0 }.map(\.1))
    }

    private static func contact(_ s: Spec, _ url: URL) {
        guard let t = text(url) else { return }
        let cards = t.components(separatedBy: "BEGIN:VCARD").dropFirst()
        guard let first = cards.first else { return }
        var photo: NSImage?
        var rows: [(String, String)] = []
        var name = "", org = "", title = ""
        for l in unfold(first) {
            guard let colon = l.firstIndex(of: ":") else { continue }
            let head = l[..<colon].split(separator: ";")
            let key = String(head.first ?? "").uppercased().components(separatedBy: ".").last ?? ""
            let types = head.dropFirst().compactMap { p -> String? in
                let v = p.uppercased().replacingOccurrences(of: "TYPE=", with: "")
                return ["HOME", "WORK", "CELL", "IPHONE", "MAIN", "MOBILE", "OTHER"].contains(v) ? v.capitalized : nil
            }
            let label = types.first.map { $0 == "Cell" || $0 == "Iphone" ? "Mobile" : $0 }
            let val = String(l[l.index(after: colon)...]).replacingOccurrences(of: "\\,", with: ",")
                .replacingOccurrences(of: "\\n", with: "\n")
            switch key {
            case "FN": name = val
            case "ORG": org = val.replacingOccurrences(of: ";", with: " ").trimmingCharacters(in: .whitespaces)
            case "TITLE": title = val
            case "TEL": rows.append((label.map { "\($0) Phone" } ?? "Phone", val))
            case "EMAIL": rows.append((label.map { "\($0) Email" } ?? "Email", val))
            case "URL": rows.append(("Website", val))
            case "BDAY": rows.append(("Birthday", val))
            case "ADR":
                rows.append(
                    (
                        label.map { "\($0) Address" } ?? "Address",
                        val.split(separator: ";").map(String.init).filter { !$0.isEmpty }.joined(separator: ", ")
                    ))
            case "NOTE": rows.append(("Note", val))
            case "X-SOCIALPROFILE": rows.append(("Profile", val))
            case "PHOTO":
                if let d = Data(base64Encoded: val, options: .ignoreUnknownCharacters) { photo = NSImage(data: d) }
            default: break
            }
        }
        if !name.isEmpty { s.title = name }
        s.subtitle = [title, org].filter { !$0.isEmpty }.joined(separator: " · ").ifEmpty("Contact")
        if cards.count > 1 { s.subtitle += " · \(cards.count) contacts" }
        s.meta = rows
        if let photo { s.icon = Markdown.round(photo, 64) } else { s.icon = Markdown.monogram(name, 64) }
        if cards.count > 1 {
            let person = NSImage(systemSymbolName: "person.crop.circle", accessibilityDescription: nil)
            s.body = .list(
                cards.compactMap { c in
                    let fn = unfold(c).first { $0.hasPrefix("FN") }.flatMap {
                        $0.split(separator: ":", maxSplits: 1).last.map(String.init)
                    }
                    return fn.map { ListRow(icon: person, title: $0) }
                })
        }
    }

    static func rfc2047(_ s: String) -> String {
        guard s.contains("=?") else { return s }
        var out = ""
        var rest = Substring(s)
        while let r = rest.range(of: "=?") {
            out += rest[..<r.lowerBound]
            let tail = rest[r.upperBound...]
            let parts = tail.split(separator: "?", maxSplits: 3, omittingEmptySubsequences: false)
            guard parts.count >= 4, parts[3].hasPrefix("=") else {
                out += "=?"
                rest = tail
                continue
            }
            let enc = parts[1].uppercased(), text = String(parts[2])
            let data: Data? =
                enc == "B"
                ? Data(base64Encoded: text, options: .ignoreUnknownCharacters)
                : qp(text.replacingOccurrences(of: "_", with: " "))
            out += data.flatMap { String(data: $0, encoding: .utf8) ?? String(data: $0, encoding: .isoLatin1) } ?? text
            rest = parts[3].dropFirst()
            if let sp = rest.firstIndex(where: { !$0.isWhitespace }), rest[sp...].hasPrefix("=?") { rest = rest[sp...] }
        }
        return out + rest
    }

    static func qp(_ s: String) -> Data {
        var out = Data()
        let b = Array(s.utf8)
        var i = 0
        while i < b.count {
            if b[i] == 61 {
                if i + 2 < b.count, let v = UInt8(String(decoding: b[(i + 1)...(i + 2)], as: UTF8.self), radix: 16) {
                    out.append(v)
                    i += 3
                    continue
                }
                if i + 1 < b.count && (b[i + 1] == 10 || b[i + 1] == 13) {
                    i += b[i + 1] == 13 && i + 2 < b.count && b[i + 2] == 10 ? 3 : 2
                    continue
                }
            }
            out.append(b[i])
            i += 1
        }
        return out
    }

    private static func mail(_ s: Spec, _ url: URL) {
        guard var raw = text(url) else { return }
        if url.pathExtension == "emlx", let nl = raw.firstIndex(of: "\n") { raw = String(raw[raw.index(after: nl)...]) }
        raw = raw.replacingOccurrences(of: "\r\n", with: "\n")
        func split(_ part: String) -> ([String: String], String) {
            let r = part.range(of: "\n\n")
            let head = r.map { String(part[..<$0.lowerBound]) } ?? part
            let body = r.map { String(part[$0.upperBound...]) } ?? ""
            var h: [String: String] = [:]
            for l in unfold(head) {
                guard let c = l.firstIndex(of: ":") else { continue }
                h[l[..<c].lowercased()] = String(l[l.index(after: c)...]).trimmingCharacters(in: .whitespaces)
            }
            return (h, body)
        }
        let (h, body) = split(raw)
        var text = "", html = "", files: [String] = []
        func walk(_ h: [String: String], _ body: String, depth: Int) {
            let type = h["content-type"]?.lowercased() ?? "text/plain"
            if type.hasPrefix("multipart/"), depth < 6,
                let b = (h["content-type"] ?? "").components(separatedBy: "boundary=").dropFirst().first,
                let token = b.split(separator: ";").first?.trimmingCharacters(in: CharacterSet(charactersIn: "\" ")),
                !token.isEmpty
            {
                let boundary = "--" + token
                for part in body.components(separatedBy: boundary).dropFirst() where !part.hasPrefix("--") {
                    let (ph, pb) = split(String(part.drop { $0 == "\n" }))
                    walk(ph, pb, depth: depth + 1)
                }
                return
            }
            let disp = h["content-disposition"] ?? ""
            if disp.contains("attachment") || (!type.hasPrefix("text/") && !type.hasPrefix("multipart")) {
                let n = (disp + ";" + (h["content-type"] ?? "")).components(separatedBy: "name=").dropFirst().first?
                    .split(separator: ";").first
                files.append(rfc2047(n.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\" ")) } ?? type))
                return
            }
            let enc = h["content-transfer-encoding"]?.lowercased() ?? ""
            let data =
                enc == "base64"
                ? Data(base64Encoded: body, options: .ignoreUnknownCharacters) ?? Data()
                : enc == "quoted-printable" ? qp(body) : Data(body.utf8)
            let decoded = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
            if type.hasPrefix("text/html") {
                if html.isEmpty { html = decoded }
            } else if text.isEmpty {
                text = decoded
            }
        }
        walk(h, body, depth: 0)
        if text.isEmpty && !html.isEmpty {
            text = html.replacingOccurrences(
                of: "<br[^>]*>|</p>|</div>|</tr>", with: "\n", options: [.regularExpression, .caseInsensitive]
            )
            .replacingOccurrences(
                of: "<style[\\s\\S]*?</style>|<script[\\s\\S]*?</script>", with: "",
                options: [.regularExpression, .caseInsensitive]
            )
            .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "&nbsp;", with: " ").replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
        }
        s.title = h["subject"].map(rfc2047) ?? s.title
        s.icon = NSImage(systemSymbolName: "envelope.fill", accessibilityDescription: nil)
        s.add("From", h["from"].map(rfc2047))
        s.add("To", h["to"].map(rfc2047))
        s.add("Cc", h["cc"].map(rfc2047))
        if let d = h["date"] {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "EEE, d MMM yyyy HH:mm:ss Z"
            s.add("Date", f.date(from: d.components(separatedBy: " (").first ?? d).flatMap(date) ?? d)
        }
        if !files.isEmpty { s.add("Attachments", files.joined(separator: ", ")) }
        s.body = .prose(
            NSAttributedString(
                string: text.trimmingCharacters(in: .whitespacesAndNewlines),
                attributes: [.font: theme.makeFont(13), .foregroundColor: theme.text]))
    }
}

extension Syntax {
    static func prettyJSON(_ s: String, limit: Int) -> (String, Bool) {
        var out = "", indent = 0, inStr = false, esc = false
        out.reserveCapacity(min(limit, s.utf8.count * 2))
        let chars = Array(s.unicodeScalars)
        var i = 0
        func nl() { out += "\n" + String(repeating: "  ", count: min(indent, 64)) }
        while i < chars.count && out.utf8.count < limit {
            let c = chars[i]
            if inStr {
                out.unicodeScalars.append(c)
                if esc { esc = false } else if c == "\\" { esc = true } else if c == "\"" { inStr = false }
                i += 1
                continue
            }
            switch c {
            case "\"":
                inStr = true
                out += "\""
            case "{", "[":
                var j = i + 1
                while j < chars.count && " \n\r\t".unicodeScalars.contains(chars[j]) { j += 1 }
                if j < chars.count && (chars[j] == "}" || chars[j] == "]") {
                    out.unicodeScalars.append(c)
                    out.unicodeScalars.append(chars[j])
                    i = j + 1
                    continue
                }
                out.unicodeScalars.append(c)
                indent += 1
                nl()
            case "}", "]":
                indent = max(0, indent - 1)
                nl()
                out.unicodeScalars.append(c)
            case ",":
                out += ","
                nl()
            case ":": out += ": "
            case " ", "\n", "\r", "\t": break
            default: out.unicodeScalars.append(c)
            }
            i += 1
        }
        if out.utf8.count > limit {
            while out.utf8.count > limit { out.unicodeScalars.removeLast() }
            return (out, true)
        }
        return (out, i < chars.count)
    }
}
