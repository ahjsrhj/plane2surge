import Foundation
import JavaScriptCore

public protocol AIAssistConfigApplying: Sendable {
    func parseAndApply(
        _ text: String,
        to source: SubscriptionSource
    ) throws -> AIAssistApplyOutcome
}

public struct AIAssistConfigApplier: AIAssistConfigApplying, Sendable {
    public init() {}

    public func parseSuggestion(from text: String) throws -> AIAssistSuggestedConfig {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw AIAssistError.emptyAIOutput
        }

        var candidates = [trimmed]
        if let fenceRegex = try? NSRegularExpression(
            pattern: #"(?is)```(?:json)?\s*(.*?)```"#
        ) {
            let range = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
            for match in fenceRegex.matches(in: trimmed, range: range) {
                if let range = Range(match.range(at: 1), in: trimmed) {
                    candidates.append(String(trimmed[range]).trimmingCharacters(in: .whitespacesAndNewlines))
                }
            }
        }
        candidates.append(contentsOf: balancedJSONObjectCandidates(in: trimmed))

        var seen = Set<String>()
        var lastError: Error?
        for candidate in candidates where seen.insert(candidate).inserted {
            do {
                return try JSONDecoder().decode(
                    AIAssistSuggestedConfig.self,
                    from: Data(candidate.utf8)
                )
            } catch {
                lastError = error
            }
        }

        throw AIAssistError.invalidJSON(lastError?.localizedDescription ?? "未找到完整 JSON 对象")
    }

    public func apply(
        _ suggestion: AIAssistSuggestedConfig,
        to source: SubscriptionSource
    ) throws -> AIAssistApplyOutcome {
        try validate(suggestion)

        var updated = source
        var warnings: [String] = []
        if let mode = suggestion.renameMode {
            updated.renameMode = mode
            switch mode {
            case .regex:
                updated.renameRules = (suggestion.renameRules ?? []).map {
                    RenameRule(
                        pattern: $0.pattern,
                        replacement: $0.replacement,
                        isEnabled: $0.isEnabled
                    )
                }
            case .javascript:
                updated.renameScript = suggestion.renameScript ?? ""
            }
        }

        var existing = Set(source.filter.excludeKeywords)
        var added: [String] = []
        for keyword in suggestion.excludeKeywords ?? [] {
            let normalized = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !normalized.isEmpty else { continue }
            if existing.insert(normalized).inserted {
                added.append(normalized)
            }
        }
        updated.filter.excludeKeywords.append(contentsOf: added)
        if suggestion.filterUseRegex == true {
            updated.filter.useRegex = true
        }
        if let excludeKeywords = suggestion.excludeKeywords,
           !excludeKeywords.isEmpty,
           added.isEmpty
        {
            warnings.append("没有新增排除关键词（内容为空或均已存在）")
        }

        return AIAssistApplyOutcome(
            updatedSource: updated,
            appliedRenameMode: suggestion.renameMode,
            addedExcludeKeywords: added,
            warnings: warnings,
            summary: suggestion.summary
        )
    }

    public func parseAndApply(
        _ text: String,
        to source: SubscriptionSource
    ) throws -> AIAssistApplyOutcome {
        try apply(parseSuggestion(from: text), to: source)
    }

    public func validate(_ suggestion: AIAssistSuggestedConfig) throws {
        switch suggestion.renameMode {
        case .regex:
            guard let rules = suggestion.renameRules, !rules.isEmpty else {
                throw AIAssistError.missingRenameRules
            }
            for rule in rules where rule.isEnabled {
                do {
                    _ = try NSRegularExpression(pattern: rule.pattern)
                } catch {
                    throw AIAssistError.invalidRenameRegex(pattern: rule.pattern)
                }
            }
        case .javascript:
            guard let script = suggestion.renameScript,
                  !script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw AIAssistError.missingRenameScript
            }
            guard let context = JSContext() else {
                throw AIAssistError.invalidRenameScript("无法创建 JavaScript 执行环境")
            }
            let wrapped = """
            (function(name, originalName, leadingEmoji, groupName, protocol, index, index2) {
            \(script)
            })
            """
            _ = context.evaluateScript(wrapped)
            if let exception = context.exception {
                let detail = exception.toString()?.trimmingCharacters(in: .whitespacesAndNewlines)
                throw AIAssistError.invalidRenameScript(detail?.isEmpty == false ? detail! : "未知语法错误")
            }
        case nil:
            break
        }

        if suggestion.filterUseRegex == true {
            for keyword in suggestion.excludeKeywords ?? [] {
                do {
                    _ = try NSRegularExpression(pattern: keyword, options: [.caseInsensitive])
                } catch {
                    throw AIAssistError.invalidExcludeRegex(keyword)
                }
            }
        }
    }

    private func balancedJSONObjectCandidates(in text: String) -> [String] {
        let characters = Array(text)
        var start: Int?
        var depth = 0
        var isInString = false
        var isEscaped = false
        var candidates: [String] = []

        for (offset, character) in characters.enumerated() {
            if isInString {
                if isEscaped {
                    isEscaped = false
                } else if character == "\\" {
                    isEscaped = true
                } else if character == "\"" {
                    isInString = false
                }
                continue
            }

            if character == "\"" {
                isInString = true
            } else if character == "{" {
                if depth == 0 {
                    start = offset
                }
                depth += 1
            } else if character == "}", depth > 0 {
                depth -= 1
                if depth == 0, let objectStart = start {
                    candidates.append(String(characters[objectStart...offset]))
                    start = nil
                }
            }
        }
        return candidates
    }

}
