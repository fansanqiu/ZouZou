import Testing
@testable import ZouZou

/// #68：按档收窄只动两翼，箭杆与箭尖原样。
struct HiddenMapProximityTests {
    @Test func narrowingTheWingsLeavesTheTipAndShaftAlone() {
        let base = HiddenMapConvergence.outline
        for stage in HiddenMapProximity.Stage.allCases {
            let outline = HiddenMapProximity.outline(for: stage)
            #expect(outline.count == base.count)
            // 箭尖与箭杆四点（左颈、左杆底、右杆底、右颈）完全不变。
            #expect(outline[0] == base[0])
            #expect(Array(outline[2...5]) == Array(base[2...5]))
            // 两翼只朝中线收，纵向不动。
            #expect(outline[1].x >= base[1].x)
            #expect(outline[6].x <= base[6].x)
            #expect(outline[1].y == base[1].y)
            #expect(outline[6].y == base[6].y)
        }
    }

    @Test func theNarrowestWingStaysWiderThanTheShaft() {
        // 0.5 档两翼半宽 0.17，仍比箭杆半宽 0.13 宽：收翼不会把箭头画成一根针。
        let close = HiddenMapProximity.outline(for: .close)
        #expect(close[1].x < 0.37)
        #expect(close[6].x > 0.63)
    }
}
