import Foundation

/// 中文转向仍沿用动作和路名两段；其他指令整句显示。
struct NavigationTurnText: Equatable, Sendable {
    let action: String
    let road: String?

    init(action: String, road: String?) {
        self.action = action
        self.road = road
    }

    init(instruction: String) {
        let text = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        let marks = ["进入", "進入", "转入", "轉入"].compactMap { text.range(of: $0, options: .backwards) }
        if let mark = marks.max(by: { $0.lowerBound < $1.lowerBound }) {
            let trim = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)
            let action = text[..<mark.lowerBound].trimmingCharacters(in: trim)
            let road = text[mark.upperBound...].trimmingCharacters(in: trim)
            if Self.chineseSymbol(for: action) != nil, !road.isEmpty {
                self.init(action: action, road: road)
                return
            }
        }
        self.init(action: text, road: nil)
    }

    static func symbol(for instruction: String) -> String {
        if instruction == "沿路线继续" || instruction == "Continue along the route" { return "arrow.up" }
        return maneuver(for: instruction)?.symbol ?? "info.circle"
    }

    static func maneuver(for instruction: String) -> (symbol: String, language: String)? {
        let action = Self(instruction: instruction).action
        if let symbol = chineseSymbol(for: action) { return (symbol, "zh") }
        let text = action.lowercased()
        // 句首的明确动作比夹在指令中的地名更能说明动作和语言。
        for (direction, han) in [("right", "右"), ("left", "左")] {
            if matches("^向?\(han)[转轉][后後]沿", in: text) {
                return ("arrow.turn.up.\(direction)", "zh")
            }
            if matches("^(?:turn |take a )\(direction)(?:[.!]?$| (?:onto|on|into) )", in: text) {
                return ("arrow.turn.up.\(direction)", "en")
            }
            if matches("^\(han)(?:(?:方向)?に曲が(?:って|ります|る)|折(?:して|します|する|[。、]?$))", in: text) {
                return ("arrow.turn.up.\(direction)", "ja")
            }
        }
        if matches(#"^(?:continue|go) straight(?: ahead)?(?:[.!]?$| (?:onto|on) )"#, in: text) {
            return ("arrow.up", "en")
        }
        if matches(#"^直進(?:して|します|する|[。、]?$)"#, in: text) {
            return ("arrow.up", "ja")
        }
        return nil
    }

    private static func chineseSymbol(for action: String) -> String? {
        let turn = #"(?:向?[左右][转轉]|(?:继续|繼續)?直行)"#
        guard matches("^\(turn)(?:[，、, ]+\(turn))*[。！]?$", in: action) else { return nil }
        if matches(#"^向?右"#, in: action) { return "arrow.turn.up.right" }
        if matches(#"^向?左"#, in: action) { return "arrow.turn.up.left" }
        return "arrow.up"
    }

    private static func matches(_ pattern: String, in text: String) -> Bool {
        text.range(of: pattern, options: .regularExpression) != nil
    }
}

extension AppLanguage {
    func navigationString(_ key: StaticString, _ defaultValue: String.LocalizationValue) -> String {
        string(key, defaultValue: defaultValue, table: "Navigation")
    }

    func navigationStart(for activity: Activity) -> String {
        switch activity {
        case .walking: navigationString("nav.start.walking", "开始散步导航，沿路线前进")
        case .running: navigationString("nav.start.running", "开始跑步导航，沿路线前进")
        case .cycling: navigationString("nav.start.cycling", "开始骑行导航，沿路线前进")
        }
    }
}
