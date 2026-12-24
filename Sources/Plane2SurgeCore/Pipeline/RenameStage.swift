import Foundation

public struct RenameOutcome: Sendable, Equatable {
    public var name: String
    public var appliedRuleIDs: [UUID]
    public var warnings: [String]

    public init(
        name: String,
        appliedRuleIDs: [UUID] = [],
        warnings: [String] = []
    ) {
        self.name = name
        self.appliedRuleIDs = appliedRuleIDs
        self.warnings = warnings
    }
}

public struct RenamePreviewResult: Sendable, Equatable {
    public var originalName: String
    public var leadingEmoji: String?
    public var afterEmojiRemoval: String
    public var afterRename: String
    public var finalName: String
    public var detectedCountry: CountryRule?
    public var appliedRuleIDs: [UUID]
    public var warnings: [String]

    public init(
        originalName: String,
        leadingEmoji: String?,
        afterEmojiRemoval: String,
        afterRename: String,
        finalName: String,
        detectedCountry: CountryRule? = nil,
        appliedRuleIDs: [UUID] = [],
        warnings: [String] = []
    ) {
        self.originalName = originalName
        self.leadingEmoji = leadingEmoji
        self.afterEmojiRemoval = afterEmojiRemoval
        self.afterRename = afterRename
        self.finalName = finalName
        self.detectedCountry = detectedCountry
        self.appliedRuleIDs = appliedRuleIDs
        self.warnings = warnings
    }
}

public struct RenameStage: Sendable {
    public init() {}

    public func rename(
        name: String,
        rules: [RenameRule],
        groupName: String,
        protocolName: String,
        index: Int
    ) -> RenameOutcome {
        var current = name
        var appliedRuleIDs: [UUID] = []
        var warnings: [String] = []

        for (offset, rule) in rules.enumerated() where rule.isEnabled {
            let ruleNumber = offset + 1
            let pattern = rule.pattern
            guard !pattern.isEmpty else {
                warnings.append("第 \(ruleNumber) 条重命名规则正则为空，已忽略")
                continue
            }

            let regex: NSRegularExpression
            do {
                regex = try NSRegularExpression(pattern: pattern)
            } catch {
                warnings.append("第 \(ruleNumber) 条重命名规则正则无效，已忽略")
                continue
            }

            let range = NSRange(current.startIndex..<current.endIndex, in: current)
            guard regex.firstMatch(in: current, options: [], range: range) != nil else {
                continue
            }

            let template = expandPlaceholders(
                in: rule.replacement,
                groupName: groupName,
                protocolName: protocolName,
                index: index
            )
            let replaced = regex.stringByReplacingMatches(
                in: current,
                options: [],
                range: range,
                withTemplate: template
            )

            if replaced.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                warnings.append("第 \(ruleNumber) 条重命名规则结果为空，已回退原名称")
                continue
            }

            current = replaced
            appliedRuleIDs.append(rule.id)
        }

        if current.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            current = name
        }

        return RenameOutcome(
            name: current,
            appliedRuleIDs: appliedRuleIDs,
            warnings: warnings
        )
    }

    public func previewRename(
        sampleName: String,
        source: SubscriptionSource,
        index: Int,
        countryRules: [CountryRule]
    ) -> RenamePreviewResult {
        previewRename(
            sampleName: sampleName,
            source: source,
            index: index,
            protocolType: nil,
            countryRules: countryRules
        )
    }

    public func previewRename(
        sampleName: String,
        source: SubscriptionSource,
        index: Int,
        protocolType: ProxyProtocol?,
        countryRules: [CountryRule]
    ) -> RenamePreviewResult {
        let emojiProcessor = EmojiProcessor()
        let stripped = emojiProcessor.stripLeadingEmojis(sampleName)
        let outcome = rename(
            name: stripped.strippedText,
            rules: source.renameRules,
            groupName: source.groupName,
            protocolName: protocolType?.rawValue ?? "",
            index: index
        )

        var detectedCountry = emojiProcessor.detectCountry(
            in: outcome.name,
            rules: countryRules
        )
        if detectedCountry == nil, let leadingEmoji = stripped.leadingEmoji {
            detectedCountry = emojiProcessor.detectCountry(
                in: leadingEmoji,
                rules: countryRules
            )
        }

        let finalName = emojiProcessor.composeName(
            cleanName: outcome.name,
            originalLeadingEmoji: stripped.leadingEmoji,
            showCountryEmoji: source.showCountryEmoji,
            countryRules: countryRules
        )

        return RenamePreviewResult(
            originalName: sampleName,
            leadingEmoji: stripped.leadingEmoji,
            afterEmojiRemoval: stripped.strippedText,
            afterRename: outcome.name,
            finalName: finalName,
            detectedCountry: detectedCountry,
            appliedRuleIDs: outcome.appliedRuleIDs,
            warnings: outcome.warnings
        )
    }

    private func expandPlaceholders(
        in template: String,
        groupName: String,
        protocolName: String,
        index: Int
    ) -> String {
        let values: [String: String] = [
            "groupName": escapeTemplateLiteral(groupName),
            "protocol": escapeTemplateLiteral(protocolName),
            "index": String(index),
            "index2": String(format: "%02d", index),
        ]

        guard let placeholderRegex = try? NSRegularExpression(
            pattern: #"\{(groupName|protocol|index2|index)\}"#
        ) else {
            return template
        }

        let nsTemplate = template as NSString
        let fullRange = NSRange(location: 0, length: nsTemplate.length)
        let matches = placeholderRegex.matches(
            in: template,
            options: [],
            range: fullRange
        )
        guard !matches.isEmpty else {
            return template
        }

        var result = ""
        var cursor = 0
        for match in matches {
            let range = match.range
            if range.location > cursor {
                result += nsTemplate.substring(
                    with: NSRange(location: cursor, length: range.location - cursor)
                )
            }
            let key = nsTemplate.substring(with: match.range(at: 1))
            result += values[key] ?? ""
            cursor = range.location + range.length
        }
        if cursor < nsTemplate.length {
            result += nsTemplate.substring(
                with: NSRange(location: cursor, length: nsTemplate.length - cursor)
            )
        }
        return result
    }

    private func escapeTemplateLiteral(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "$", with: "\\$")
    }
}
