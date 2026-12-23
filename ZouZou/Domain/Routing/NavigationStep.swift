import Foundation

struct NavigationStep: Codable, Equatable, Sendable {
    enum Kind: Codable, Sendable {
        case syntheticStart
    }

    let shapeIndex: Int
    let instruction: String
    let kind: Kind?

    init(shapeIndex: Int, instruction: String, kind: Kind? = nil) {
        self.shapeIndex = shapeIndex
        self.instruction = instruction
        self.kind = kind
    }

    var maneuverInstruction: String? { kind == .syntheticStart ? nil : instruction }
}
