import Foundation

enum EmojiCatalog {
    static let text: String = {
        var rows = ""
        rows.reserveCapacity(64 * 1024)
        let ranges = [0xA9...0xAE, 0x2000...0x32FF, 0x1F000...0x1FAFF]
        for range in ranges {
            for code in range {
                guard let scalar = Unicode.Scalar(code), scalar.properties.isEmoji,
                    !scalar.properties.isEmojiModifier, !(0x1F1E6...0x1F1FF).contains(code),
                    let name = scalar.properties.name
                else { continue }
                let presentation = scalar.properties.isEmojiPresentation ? "" : "\u{FE0F}"
                let tone = scalar.properties.isEmojiModifierBase ? "1" : "0"
                rows += "\(scalar)\(presentation)\t\(tone)\t\(name.capitalized)\n"
            }
        }
        let english = Locale(identifier: "en")
        for region in Locale.Region.isoRegions {
            let letters = Array(region.identifier.utf8)
            guard letters.count == 2, letters.allSatisfy({ (65...90).contains($0) }),
                let label = english.localizedString(forRegionCode: region.identifier)
            else { continue }
            let glyph = letters.map { String(Unicode.Scalar(0x1F1E6 + Int($0) - 65)!) }.joined()
            rows += "\(glyph)\t0\t\(label) Flag\t\(region.identifier)\n"
        }
        for key in "0123456789#*" { rows += "\(key)\u{FE0F}\u{20E3}\t0\tKeycap \(key)\n" }
        return rows
    }()
}
