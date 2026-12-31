import Foundation
import JavaScriptCore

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

    public func renameWithScript(
        name: String,
        originalName: String,
        leadingEmoji: String?,
        script: String,
        groupName: String,
        protocolName: String,
        index: Int
    ) -> RenameOutcome {
        guard !script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return RenameOutcome(name: name)
        }

        // 每个节点使用独立的 JSContext，避免脚本全局状态在节点间泄漏或互相污染。
        guard let context = JSContext() else {
            return RenameOutcome(
                name: name,
                warnings: ["无法创建 JavaScript 执行环境，已回退原名称"]
            )
        }

        let wrappedScript = """
        (function(name, originalName, leadingEmoji, groupName, protocol, index, index2) {
        \(script)
        })
        """
        let functionValue = context.evaluateScript(wrappedScript)
        if let exception = context.exception {
            context.exception = nil
            let detail = describeJSException(exception)
            return RenameOutcome(
                name: name,
                warnings: ["JS 脚本语法错误，已回退原名称：\(detail)"]
            )
        }

        guard let function = functionValue, !function.isUndefined, !function.isNull else {
            return RenameOutcome(
                name: name,
                warnings: ["JS 脚本无法解析为可执行函数，已回退原名称"]
            )
        }

        let arguments: [Any] = [
            name,
            originalName,
            leadingEmoji ?? "",
            groupName,
            protocolName,
            index,
            String(format: "%02d", index),
        ]
        let result = function.call(withArguments: arguments)
        if let exception = context.exception {
            context.exception = nil
            let detail = describeJSException(exception)
            return RenameOutcome(
                name: name,
                warnings: ["JS 脚本运行异常，已回退原名称：\(detail)"]
            )
        }

        guard let result, !result.isUndefined else {
            return RenameOutcome(
                name: name,
                warnings: ["JS 脚本未返回结果（undefined），已回退原名称"]
            )
        }
        if result.isNull {
            return RenameOutcome(
                name: name,
                warnings: ["JS 脚本返回了 null，已回退原名称"]
            )
        }
        guard result.isString else {
            return RenameOutcome(
                name: name,
                warnings: [
                    "JS 脚本返回值不是字符串（\(describeJSValueType(result))），已回退原名称"
                ]
            )
        }

        let output = result.toString() ?? ""
        guard !output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return RenameOutcome(
                name: name,
                warnings: ["JS 脚本返回结果为空，已回退原名称"]
            )
        }

        return RenameOutcome(name: output)
    }

    /// 统一入口：按订阅配置的命名模式生成节点名，再执行顶层国家识别与 Emoji 拼接。
    /// TransformPipeline 与 previewRename 共用该流程，确保正则与 JS 模式行为一致。
    public func process(
        originalName: String,
        source: SubscriptionSource,
        protocolName: String,
        index: Int,
        countryRules: [CountryRule]
    ) -> RenamePreviewResult {
        let emojiProcessor = EmojiProcessor()
        let stripped = emojiProcessor.stripLeadingEmojis(originalName)

        let outcome: RenameOutcome
        switch source.renameMode {
        case .regex:
            outcome = rename(
                name: stripped.strippedText,
                rules: source.renameRules,
                groupName: source.groupName,
                protocolName: protocolName,
                index: index
            )
        case .javascript:
            outcome = renameWithScript(
                name: stripped.strippedText,
                originalName: originalName,
                leadingEmoji: stripped.leadingEmoji,
                script: source.renameScript,
                groupName: source.groupName,
                protocolName: protocolName,
                index: index
            )
        }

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
            originalName: originalName,
            leadingEmoji: stripped.leadingEmoji,
            afterEmojiRemoval: stripped.strippedText,
            afterRename: outcome.name,
            finalName: finalName,
            detectedCountry: detectedCountry,
            appliedRuleIDs: outcome.appliedRuleIDs,
            warnings: outcome.warnings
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
        process(
            originalName: sampleName,
            source: source,
            protocolName: protocolType?.rawValue ?? "",
            index: index,
            countryRules: countryRules
        )
    }

    private func describeJSException(_ exception: JSValue) -> String {
        let description = exception.toString() ?? ""
        let trimmed = description.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "未知异常" : trimmed
    }

    private func describeJSValueType(_ value: JSValue) -> String {
        if value.isBoolean {
            return "布尔值"
        }
        if value.isNumber {
            return "数字"
        }
        if value.isArray {
            return "数组"
        }
        if value.isObject {
            return "对象"
        }
        return "未知类型"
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
