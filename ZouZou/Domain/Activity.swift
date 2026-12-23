import Foundation

enum Activity: String, Codable, CaseIterable, Identifiable, Sendable {
    case walking
    case running
    case cycling

    var id: Self { self }
    var title: String { title(language: .simplifiedChinese) }

    func title(language: AppLanguage) -> String {
        switch self {
        case .walking: language.string("activity.walking", defaultValue: "散步", table: "Planning")
        case .running: language.string("activity.running", defaultValue: "跑步", table: "Planning")
        case .cycling: language.string("activity.cycling", defaultValue: "骑行", table: "Planning")
        }
    }
    var symbol: String {
        switch self {
        case .walking: "figure.walk"
        case .running: "figure.run"
        case .cycling: "bicycle"
        }
    }
    /// 界面动词：跑一圈 / 骑一圈 / 走一走。
    var verb: String {
        switch self {
        case .walking: "走"
        case .running: "跑"
        case .cycling: "骑"
        }
    }
}
