import Foundation

public struct AIAssistPromptBuilder: Sendable {
    public init() {}

    public func buildPrompt(
        nodes: [AssistNodeItem],
        source: SubscriptionSource,
        outputMode: AIAssistPromptOutputMode
    ) -> String {
        let disabledNodes = nodes.filter { !$0.isEnabled }
        let renamedNodes = nodes.filter(\.isRenamed)
        var seenUnmodified = Set<String>()
        let unmodifiedNodeNames = nodes
            .filter { $0.isEnabled && !$0.isRenamed }
            .map(\.originalName)
            .filter { seenUnmodified.insert($0).inserted }
        var subscriptionLines = [
            "- 分组名：\(source.groupName)",
            "- showCountryEmoji：\(source.showCountryEmoji ? "true" : "false")",
            "- 当前 filterUseRegex：\(source.filter.useRegex ? "true" : "false")",
        ]
        if !source.filter.excludeKeywords.isEmpty {
            subscriptionLines.append(
                "- 当前已有排除关键词：\(source.filter.excludeKeywords.joined(separator: "、"))"
            )
        }
        var sections = [
            "你是代理订阅配置助手。根据用户的节点操作生成 Plane2Surge 的过滤与重命名配置。只修改配置，不执行网络请求，不创建或修改除指定输出文件以外的任何文件。",
            "## 订阅信息\n\(formatLines(subscriptionLines))",
            nodeSection(title: "已关闭节点", nodes: disabledNodes),
            renamedSection(nodes: renamedNodes),
            """
            ## 未修改的保留节点名称（用于识别整体命名格式与规律，以及避免禁用关键词误杀）
            \(formatLines(unmodifiedNodeNames.isEmpty ? ["（无）"] : unmodifiedNodeNames.map { "- \($0)" }))
            """,
        ]

        sections.append(Self.rules)
        sections.append(Self.decisions)
        sections.append(Self.schema)
        sections.append(outputInstructions(for: outputMode))
        return sections.joined(separator: "\n\n")
    }

    private func nodeSection(title: String, nodes: [AssistNodeItem]) -> String {
        let lines = nodes.map {
            "- 序号 \($0.index)｜协议 \($0.protocolName)｜原始名：\($0.originalName)"
        }
        return "## \(title)\n\(formatLines(lines.isEmpty ? ["（无）"] : lines))"
    }

    private func renamedSection(nodes: [AssistNodeItem]) -> String {
        let lines = nodes.map {
            "- 序号 \($0.index)｜协议 \($0.protocolName)｜\($0.originalName) -> \($0.expectedName)"
        }
        return "## 已修改期望名节点\n\(formatLines(lines.isEmpty ? ["（无）"] : lines))"
    }

    private func formatLines(_ lines: [String]) -> String {
        lines.joined(separator: "\n")
    }

    private func outputInstructions(for mode: AIAssistPromptOutputMode) -> String {
        switch mode {
        case .codexCLI(let outputFilePath):
            return """
            ## 输出要求
            1. 将完全符合上述 schema 的纯 JSON（不要使用 Markdown 代码块）写入：\(outputFilePath)
            2. 最终回复也必须只输出同一份 JSON，不要附加说明文字。
            3. 写文件不是最终回复的替代；两个位置都要提供完整 JSON。
            """
        case .manualJSON:
            return """
            ## 输出要求
            只输出一个可直接复制的 ```json 代码块，代码块内是符合上述 schema 的完整 JSON，代码块外不要输出任何说明文字。
            """
        }
    }

    private static let rules = """
    ## 与软件完全一致的处理规则
    1. 每个节点先剥离开头连续的 Emoji/国旗及其后的空白；若剥离后为空则保留原名。原始名称 originalName 和剥离出的 leadingEmoji 仍会传给 JS。
    2. 过滤在重命名之前执行，匹配原始节点名（含原 Emoji）。excludeKeywords 命中即排除；默认采用不区分大小写的子串匹配。filterUseRegex=true 时，所有包含/排除关键词都按不区分大小写的正则匹配。
    3. 重命名只处理过滤后保留的节点。index 是该订阅中过滤后节点的 1-based 顺序号，不是下面展示的原始序号；index2 是 index 补零到至少两位。
    4. regex 模式按 renameRules 数组顺序依次执行，isEnabled=false 的规则跳过；每条规则在当前名称上用 ICU 正则全局替换，捕获组写法为 $1、$2 等。替换结果为空时跳过该条规则。
    5. 替换模板支持 {groupName}、{protocol}、{index}、{index2}，先展开占位符再执行正则替换。{groupName} 是分组名，{protocol} 是节点协议原始值。
    6. javascript 模式的 renameScript 是函数体，不是完整函数，也不是脚本文件。可使用的变量仅为：name（剥离开头 Emoji 后的当前名称）、originalName（完整原始名称）、leadingEmoji（剥离出的开头 Emoji，无则为空字符串）、groupName（分组名）、protocol（协议原始值）、index（数字，1-based）、index2（字符串，至少两位）。必须用 return 返回非空字符串。
    7. 重命名之后统一识别国家并处理 Emoji。showCountryEmoji=true 时优先使用重命名后名称识别出的国家 Emoji，否则使用原 leadingEmoji；若名称已含该 Emoji 则不重复。showCountryEmoji=false 时不补国家 Emoji，但重命名前仍会剥离原开头 Emoji。
    """

    private static let decisions = """
    ## 生成策略
    - 若存在已修改期望名节点，自主判断使用 regex 还是 javascript；renameMode 必须为对应模式，且给出对应 renameRules 或 renameScript。
    - 【核心泛化要求】用户修改的节点只是格式样例，严禁为每个节点单独写精准匹配整段节点名的规则，也严禁在 JS 中通过精确节点名 if/switch 或全名映射表逐个枚举。必须结合「未修改的保留节点名称」观察整个订阅的共同命名结构（如前缀、分隔符、地区、编号、版本号、后缀等），用通配/模糊模式（如捕获组、\\d+、通用正则或通用字符串解析）把同一类格式的所有节点一次性统一转换；只有存在多种明显不同格式模板时，才按格式类别编写少量规则。
    - 若没有任何改名，renameMode 必须为 null，renameRules 和 renameScript 均为 null，不要为了关闭节点而生成重命名配置。
    - 从已关闭节点提取区别于「未修改的保留节点名称」与「已修改期望名节点」的通用特征关键词到 excludeKeywords，尽量覆盖全部关闭节点且不得误杀任何保留节点。不要机械使用整段节点名，也不要使用所有节点共有的词。无关闭节点时 excludeKeywords 为 []。
    - 优先 filterUseRegex=false，使用多个简单子串关键词；仅当简单子串无法准确表达时才设为 true，并为 excludeKeywords 提供合法正则。
    - summary 用简短中文说明改名方案和禁用关键词依据；没有任何变更时也要输出合法 JSON。
    """

    private static let schema = ##"""
    ## 严格 JSON schema
    输出一个 JSON 对象，字段如下（null 必须显式写 null，数组不得省略）：
    {
      "renameMode": "regex" | "javascript" | null,
      "renameRules": [{"pattern": "正则", "replacement": "替换模板", "isEnabled": true}] | null,
      "renameScript": "JS 函数体" | null,
      "excludeKeywords": ["关键词或正则"],
      "filterUseRegex": false,
      "summary": "中文摘要"
    }
    regex 模式下 renameScript=null；javascript 模式下 renameRules=null。不要增加 schema 之外的字段，不要输出 NaN 或注释。
    """##
}
