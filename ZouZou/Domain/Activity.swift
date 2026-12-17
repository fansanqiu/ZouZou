import Foundation

enum Activity: String, Codable, CaseIterable, Identifiable, Sendable {
    case walking
    case running
    case cycling

    var id: Self { self }
    var title: String {
        switch self {
        case .walking: "散步"
        case .running: "跑步"
        case .cycling: "骑行"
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
