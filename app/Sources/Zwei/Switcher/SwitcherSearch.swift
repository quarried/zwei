struct SwitcherSearch {
    private let query: [Character]

    init(_ text: String) {
        query = Array(text.lowercased())
    }

    func score(title: String, name: String, windowOnly: Bool) -> Int? {
        if title == name { return windowOnly ? nil : score(title) }
        let titleScore = score(title)
        guard !windowOnly, let nameScore = score(name) else { return titleScore }
        guard let titleScore else { return nameScore }
        return max(titleScore, nameScore - 3)
    }

    func score(_ text: String) -> Int? {
        guard !query.isEmpty else { return 0 }
        var matched = 0
        var score = 0
        var previousMatch = -2
        var previous: Character = " "
        var length = 0
        for character in text.lowercased() {
            if matched < query.count {
                if character == query[matched] {
                    score += " -_./:·".contains(previous) ? 12 : 2
                    if previousMatch == length - 1 { score += 6 }
                    if length == 0 { score += 8 }
                    score -= min(length - previousMatch - 1, 6)
                    previousMatch = length
                    matched += 1
                }
                previous = character
            }
            length += 1
        }
        return matched == query.count ? score - length / 8 : nil
    }
}
