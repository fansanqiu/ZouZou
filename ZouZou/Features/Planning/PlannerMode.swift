import Foundation

/// 选点页二选一：去某地、绕圈。记住上次选择。
enum PlannerMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case destination
    case loop

    var id: Self { self }
    var title: String {
        switch self {
        case .destination: "去某地"
        case .loop: "绕圈"
        }
    }
    var symbol: String {
        switch self {
        case .destination: "mappin.and.ellipse"
        case .loop: "arrow.triangle.capsulepath"
        }
    }
}
