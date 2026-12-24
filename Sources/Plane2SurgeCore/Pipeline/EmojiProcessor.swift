import Foundation

public struct EmojiProcessor: Sendable {
    public init() {}

    /// 剥离开头连续的 Emoji / 国旗 Grapheme Cluster 及其后的空白。
    /// 如果剥离后为空字符串，则回退保留原文。
    public func stripLeadingEmojis(_ text: String) -> (leadingEmoji: String?, strippedText: String) {
        var scanIndex = text.startIndex
        while scanIndex < text.endIndex, text[scanIndex].isWhitespace {
            scanIndex = text.index(after: scanIndex)
        }

        var emojiEnd = scanIndex
        var leadingCharacters: [Character] = []
        while emojiEnd < text.endIndex {
            let character = text[emojiEnd]
            guard isEmojiCharacter(character) else { break }
            leadingCharacters.append(character)
            emojiEnd = text.index(after: emojiEnd)
        }

        guard !leadingCharacters.isEmpty else {
            return (nil, text)
        }

        var rest = text[emojiEnd...]
        while let first = rest.first, first.isWhitespace {
            rest = rest.dropFirst()
        }

        let stripped = String(rest)
        guard !stripped.isEmpty else {
            return (String(leadingCharacters), text)
        }

        return (String(leadingCharacters), stripped)
    }

    /// 按 AppConfig 中的 CountryRule 顺序匹配国家/地区，先匹配关键词，再匹配旗帜 Emoji。
    public func detectCountry(in text: String, rules: [CountryRule]) -> CountryRule? {
        guard !text.isEmpty else { return nil }

        for rule in rules {
            for keyword in rule.keywords where containsKeyword(keyword, in: text) {
                return rule
            }
        }

        for rule in rules where !rule.emoji.isEmpty {
            if text.contains(rule.emoji) {
                return rule
            }
        }

        return nil
    }

    /// 根据 showCountryEmoji 决定是否在干净名称前拼装国家 Emoji。
    public func composeName(
        cleanName: String,
        originalLeadingEmoji: String?,
        showCountryEmoji: Bool,
        countryRules: [CountryRule]
    ) -> String {
        guard showCountryEmoji, !cleanName.isEmpty else {
            return cleanName
        }

        var emoji: String?
        if let detected = detectCountry(in: cleanName, rules: countryRules),
           !detected.emoji.isEmpty {
            emoji = detected.emoji
        } else if let originalLeadingEmoji,
                  isValidEmojiString(originalLeadingEmoji) {
            emoji = originalLeadingEmoji
        }

        guard let emoji, !emoji.isEmpty else {
            return cleanName
        }

        if cleanName == emoji || cleanName.hasPrefix(emoji) {
            return cleanName
        }

        return "\(emoji) \(cleanName)"
    }

    func isEmojiCharacter(_ character: Character) -> Bool {
        let scalars = Array(character.unicodeScalars)
        guard !scalars.isEmpty else { return false }

        let hasRegionalIndicator = scalars.contains {
            (0x1F1E6...0x1F1FF).contains($0.value)
        }
        if hasRegionalIndicator {
            return true
        }

        let hasEmojiScalar = scalars.contains { $0.properties.isEmoji }
        if scalars.contains(where: { $0.value == 0x20E3 }) {
            return true
        }
        if scalars.contains(where: { $0.properties.isEmojiModifier }) {
            return true
        }
        if scalars.contains(where: { $0.properties.isEmojiPresentation }) {
            return true
        }
        if hasEmojiScalar, scalars.contains(where: { $0.value == 0xFE0F }) {
            return true
        }
        if hasEmojiScalar, scalars.contains(where: { $0.value == 0x200D }) {
            return true
        }

        return false
    }

    func isValidEmojiString(_ text: String) -> Bool {
        guard !text.isEmpty else { return false }
        return text.allSatisfy { isEmojiCharacter($0) }
    }

    private func containsKeyword(_ rawKeyword: String, in text: String) -> Bool {
        let keyword = rawKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { return false }

        let isASCII = keyword.unicodeScalars.allSatisfy { $0.isASCII }
        if !isASCII {
            return text.range(of: keyword, options: [.caseInsensitive]) != nil
        }

        let isLettersOnly = keyword.unicodeScalars.allSatisfy { scalar in
            (65...90).contains(scalar.value) || (97...122).contains(scalar.value)
        }
        let isShortCode = isLettersOnly && keyword.count <= 2

        var searchStart = text.startIndex
        while searchStart < text.endIndex,
              let range = text.range(
                  of: keyword,
                  options: [.caseInsensitive],
                  range: searchStart..<text.endIndex
              ) {
            let before = range.lowerBound > text.startIndex
                ? text[text.index(before: range.lowerBound)]
                : nil
            let after = range.upperBound < text.endIndex
                ? text[range.upperBound]
                : nil

            let isWordBounded = !isASCIILetter(before) && !isASCIILetter(after)
            if isShortCode {
                let matched = String(text[range])
                let isUppercaseCode = matched == matched.uppercased()
                let isAdjacentToDigit = isASCIIDigit(before) || isASCIIDigit(after)
                if isWordBounded, isUppercaseCode || isAdjacentToDigit {
                    return true
                }
            } else if isWordBounded {
                return true
            }

            searchStart = text.index(after: range.lowerBound)
        }

        return false
    }

    private func isASCIILetter(_ character: Character?) -> Bool {
        guard let character,
              character.isASCII,
              let scalar = character.unicodeScalars.first else {
            return false
        }
        return (65...90).contains(scalar.value) || (97...122).contains(scalar.value)
    }

    private func isASCIIDigit(_ character: Character?) -> Bool {
        guard let character,
              character.isASCII,
              let scalar = character.unicodeScalars.first else {
            return false
        }
        return (48...57).contains(scalar.value)
    }
}
