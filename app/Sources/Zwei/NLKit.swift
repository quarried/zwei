import AppKit
import NaturalLanguage

enum NLKit {
    static let queue = DispatchQueue(label: "zwei.nl", qos: .utility)
    private static let lock = NSLock()
    private static var serial = 0
    static func request() -> Int {
        lock.withLock {
            serial &+= 1
            return serial
        }
    }
    private static func stale(_ request: Int?) -> Bool {
        guard let request else { return false }
        return lock.withLock { request != serial }
    }

    static func reset() {
        _ = request()
        queue.async {
            corpora.removeAll()
            vectors.removeAll()
            cachePath = nil
            dirty = false
        }
    }

    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue)
    private static let timeCue = try? NSRegularExpression(
        pattern:
            #"\d\s*(a\.?m|p\.?m)\b|\d:\d\d|\b(noon|midnight|morning|afternoon|evening|tonight|night|now)\b|\bat \d|\bin \d+\s*(s|m|h|sec|min|hour)"#,
        options: [.caseInsensitive])
    private static let mainTagger = NLTagger(tagSchemes: [.lemma])

    static func dates(_ text: String) -> [[String: Any]] {
        guard let d = detector else { return [] }
        let ns = text as NSString
        return d.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            guard let date = m.date else { return nil }
            let s = ns.substring(with: m.range)
            let timed = timeCue?.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length)) != nil
            var r: [String: Any] = ["t": date.timeIntervalSince1970, "text": s, "allday": !timed]
            if m.duration > 0 { r["duration"] = m.duration }
            if let tz = m.timeZone { r["tz"] = tz.identifier }
            return r
        }
    }

    static func lemmas(_ text: String, tagger: NLTagger = mainTagger) -> [String] {
        tagger.string = text
        defer { tagger.string = nil }
        var out: [String] = []
        tagger.enumerateTags(
            in: text.startIndex..<text.endIndex, unit: .word, scheme: .lemma,
            options: [.omitPunctuation, .omitWhitespace]
        ) { tag, r in
            out.append((tag?.rawValue ?? String(text[r])).lowercased())
            return true
        }
        return out
    }

    static func language(_ text: String) -> String? { NLLanguageRecognizer.dominantLanguage(for: text)?.rawValue }

    static func spell(_ text: String, ignore: [String] = []) -> String? {
        guard !text.isEmpty, text.utf8.count <= 512 else { return nil }
        let sc = NSSpellChecker.shared
        let tag = NSSpellChecker.uniqueSpellDocumentTag()
        defer { sc.closeSpellDocument(withTag: tag) }
        if !ignore.isEmpty { sc.setIgnoredWords(ignore, inSpellDocumentWithTag: tag) }
        var out = text as NSString
        var start = 0, changed = false
        for _ in 0..<24 {
            guard start < out.length else { break }
            let r = sc.checkSpelling(
                of: out as String, startingAt: start, language: "en", wrap: false,
                inSpellDocumentWithTag: tag, wordCount: nil)
            if r.location == NSNotFound || r.length == 0 { break }
            guard
                let fix = sc.correction(forWordRange: r, in: out as String, language: "en", inSpellDocumentWithTag: tag)
                    ?? sc.guesses(forWordRange: r, in: out as String, language: "en", inSpellDocumentWithTag: tag)?
                    .first
            else {
                start = r.location + r.length
                continue
            }
            out = out.replacingCharacters(in: r, with: fix) as NSString
            start = r.location + (fix as NSString).length
            changed = true
        }
        return changed ? out as String : nil
    }

    struct Doc {
        let id: String
        let text: String
        let words: [String]
    }

    private static var sentence: NLEmbedding?
    private static var word: NLEmbedding?
    private static var loaded = false
    private static var vectors: [String: [Float]] = [:]
    private static var corpora: [String: [Doc]] = [:]
    private static var cachePath: String?
    private static let cacheLimit = 4096
    private static let maxBytes = 24 * 1024 * 1024
    private static var dirty = false
    private static let bgTagger = NLTagger(tagSchemes: [.lemma])
    static let stop: Set<String> = [
        "the", "a", "an", "my", "me", "to", "of", "be", "is", "what", "how", "much", "make",
        "please", "i", "it", "this", "that", "on", "off", "turn", "set", "can", "you", "want",
        "would", "like", "do", "get", "go", "for", "with", "in", "at", "all", "and", "or",
        "toggle", "show", "open", "start", "stop", "some", "up", "down", "now", "just",
    ]

    private static func load() {
        if loaded { return }
        loaded = true
        sentence = NLEmbedding.sentenceEmbedding(for: .english)
        word = NLEmbedding.wordEmbedding(for: .english)
    }

    private static func vec(_ text: String, keep: Bool = true) -> [Float]? {
        let key = text.lowercased()
        if let v = vectors[key] { return v }
        guard let sentence, let v = sentence.vector(for: key), v.count == sentence.dimension else { return nil }
        let length = v.reduce(0) { $0 + $1 * $1 }.squareRoot()
        guard length.isFinite, length > 0 else { return nil }
        let f = v.map { Float($0 / length) }
        if keep && vectors.count < cacheLimit && key.utf8.count <= 2048 {
            vectors[key] = f
            dirty = true
        }
        return f
    }

    private static func content(_ text: String) -> [String] {
        lemmas(text, tagger: bgTagger).filter { !stop.contains($0) && $0.count > 1 }
    }

    static func index(_ name: String, _ items: [[String: Any]], cache: String?) -> Int {
        load()
        if cachePath == nil, let cache {
            cachePath = cache
            read(cache)
        }
        corpora[name] = items.map { it in
            let text = it["text"] as? String ?? ""
            let keys = it["keys"] as? String ?? ""
            return Doc(id: it["id"] as? String ?? text, text: text, words: Array(Set(content(text + " " + keys))))
        }
        let indexed = Set(corpora.values.flatMap { docs in docs.map { $0.text.lowercased() } })
        if vectors.keys.contains(where: { !indexed.contains($0) }) {
            vectors = vectors.filter { indexed.contains($0.key) }
            dirty = true
        }
        for d in corpora[name] ?? [] { _ = vec(d.text) }
        save()
        return corpora[name]?.count ?? 0
    }

    private static func cos(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count else { return 0 }
        var dot: Float = 0
        for i in a.indices { dot += a[i] * b[i] }
        return dot
    }

    private static func clamp(_ v: Float) -> Float { max(0, min(1, v)) }

    private struct Term {
        let text: String
        let model: NLEmbedding?
        var pairs: [String: Float] = [:]

        init(_ text: String) {
            self.text = text
            model = word?.contains(text) == true ? word : nil
        }

        mutating func match(_ doc: [String]) -> Float? {
            if doc.contains(text) { return 1 }
            guard let model else { return nil }
            var best: Float = 0
            for b in doc {
                if let score = pairs[b] {
                    best = max(best, score)
                } else {
                    let score = model.contains(b) ? clamp(Float(1.2 - model.distance(between: text, and: b)) / 0.4) : 0
                    pairs[b] = score
                    best = max(best, score)
                }
                if best == 1 { break }
            }
            return best
        }
    }

    static func similar(_ text: String, name: String?, candidates: [[String: Any]]?, k: Int, request: Int?) -> [[String:
        Any]]
    {
        guard k > 0, !stale(request) else { return [] }
        load()
        let docs: [Doc]
        if let name, let c = corpora[name] {
            docs = c
        } else {
            docs = (candidates ?? []).compactMap { item in
                guard let id = item["id"] as? String, let text = item["text"] as? String else { return nil }
                return Doc(id: id, text: text, words: Array(Set(content(text))))
            }
        }
        var q = content(text).map(Term.init)
        let qv = vec(text, keep: false)
        let keep = name != nil && corpora[name ?? ""] != nil
        var out: [(String, Float, Float, Float)] = []
        for (i, d) in docs.enumerated() {
            if i % 16 == 0 && stale(request) { return [] }
            let s = qv.flatMap { a in vec(d.text, keep: keep).map { clamp((cos(a, $0) - 0.45) / 0.4) } } ?? 0
            var total: Float = 0, n: Float = 0
            for i in q.indices {
                if let score = q[i].match(d.words) {
                    total += score
                    n += 1
                }
            }
            let w = n > 0 ? total / n : 0
            out.append((d.id, 0.45 * s + 0.55 * w + 0.25 * min(s, w), s, w))
        }
        out.sort { $0.1 == $1.1 ? $0.0 < $1.0 : $0.1 > $1.1 }
        return out.prefix(k).map { ["id": $0.0, "score": Double(min(1, $0.1)), "s": Double($0.2), "w": Double($0.3)] }
    }

    private static func save() {
        guard dirty, let p = cachePath, let sentence else { return }
        var data = Data()
        func u32(_ v: Int) {
            var x = UInt32(v).littleEndian
            data.append(Data(bytes: &x, count: 4))
        }
        u32(0x5A4E4C32)
        u32(sentence.revision)
        u32(sentence.dimension)
        for (k, v) in vectors {
            let b = Data(k.utf8)
            guard data.count + 4 + b.count + v.count * 4 <= maxBytes else { break }
            u32(b.count)
            data.append(b)
            v.withUnsafeBufferPointer { data.append(Data(buffer: $0)) }
        }
        do {
            try data.write(to: URL(fileURLWithPath: p), options: .atomic)
            dirty = false
        } catch { return }
    }

    private static func read(_ p: String) {
        let url = URL(fileURLWithPath: p)
        guard let sentence, let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= maxBytes,
            let data = try? Data(contentsOf: url, options: .mappedIfSafe), data.count <= maxBytes
        else { return }
        var i = 0
        func u32() -> Int? {
            guard i + 4 <= data.count else { return nil }
            let v = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: i, as: UInt32.self) }
            i += 4
            return Int(UInt32(littleEndian: v))
        }
        guard u32() == 0x5A4E4C32, u32() == sentence.revision, u32() == sentence.dimension else { return }
        let dim = sentence.dimension
        while let n = u32(), n <= 2048, i + n + dim * 4 <= data.count, vectors.count < cacheLimit {
            guard let key = String(data: data[i..<i + n], encoding: .utf8) else { return }
            i += n
            var v = [Float](repeating: 0, count: dim)
            _ = v.withUnsafeMutableBytes { data.copyBytes(to: $0, from: i..<i + dim * 4) }
            i += dim * 4
            guard abs(cos(v, v) - 1) < 0.001 else { continue }
            vectors[key] = v
        }
    }
}
