import Foundation

/// 转向卡的两段文字：上段是转向动作，下段是路名。都从既有导航步骤的中文指令里取。
struct NavigationTurnText: Equatable, Sendable {
    let action: String
    let road: String?

    init(action: String, road: String?) {
        self.action = action
        self.road = road
    }

    /// 「右转进入福州路」→ 右转 / 福州路；取最后一个「进入」或「转入」。拆不出路名时整句留在上段。
    init(instruction: String) {
        let text = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        let marks = ["进入", "转入"].compactMap { text.range(of: $0, options: .backwards) }
        guard let mark = marks.max(by: { $0.lowerBound < $1.lowerBound }) else {
            self.init(action: text, road: nil)
            return
        }
        let trim = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)
        let action = text[..<mark.lowerBound].trimmingCharacters(in: trim)
        let road = text[mark.upperBound...].trimmingCharacters(in: trim)
        guard !action.isEmpty, !road.isEmpty else {
            self.init(action: text, road: nil)
            return
        }
        self.init(action: action, road: road)
    }

    /// 左右转用 arrow.turn.up.right / left，其余直行 arrow.up。
    /// 系统给的指令语言跟着设备走，中英文都要认；`arrow.turn.up` 不是 SF Symbol，画不出来。
    static func symbol(for instruction: String) -> String {
        if instruction.contains("右") || instruction.localizedCaseInsensitiveContains("right") {
            return "arrow.turn.up.right"
        }
        if instruction.contains("左") || instruction.localizedCaseInsensitiveContains("left") {
            return "arrow.turn.up.left"
        }
        return "arrow.up"
    }
}
