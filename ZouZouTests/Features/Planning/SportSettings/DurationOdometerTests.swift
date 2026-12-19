import SwiftUI
import Testing
import UIKit
@testable import ZouZou

@MainActor
struct DurationOdometerTests {
    @Test(arguments: [
        (10, "0小时10分钟"),
        (30, "0小时30分钟"),
        (59, "0小时59分钟"),
        (60, "1小时00分钟"),
        (65, "1小时05分钟"),
        (599, "9小时59分钟"),
        (600, "10小时00分钟"),
        (720, "12小时00分钟")
    ] as [(Int, String)])
    func durationOdometerFormatsFixedHourAndTwoDigitMinutes(minutes: Int, expected: String) {
        #expect(DurationOdometer.formatted(minutes) == expected)
    }

    @Test func durationOdometerHoldsHigherDigitsStillUntilCarryZone() {
        // 非进位区间：十位与小时位完全静止，避免无谓晃动；仅个位随小数推进。
        let midTen = DurationOdometer(minutes: 34.6)
        #expect(midTen.hourTensExpansion == 0)
        #expect(midTen.hourOnes == 0)
        #expect(midTen.minuteTens == 3)
        #expect(abs(midTen.minuteOnes - 34.6) < 1e-9)

        // 59 → 60 跨整点进位：小时个位、分钟十位（5→0）、分钟个位（9→0）同步推进且在 60.0 处连续衔接。
        let carryingHour = DurationOdometer(minutes: 59.5)
        #expect(abs(carryingHour.hourOnes - 0.5) < 1e-9)
        #expect(abs(carryingHour.minuteTens - 5.5) < 1e-9)
        #expect(abs(carryingHour.minuteOnes - 59.5) < 1e-9)

        let exactHour = DurationOdometer(minutes: 60.0)
        #expect(exactHour.hourOnes == 1)
        #expect(DurationOdometer.digit(for: Int(exactHour.minuteTens), radix: 6) == 0)
        #expect(DurationOdometer.digit(for: Int(exactHour.minuteOnes), radix: 10) == 0)

        // 599 → 600 跨 10 小时：小时十位槽位在最后 1 分钟内平滑从 0 展开到 1。
        #expect(DurationOdometer(minutes: 599.0).hourTensExpansion == 0)
        #expect(abs(DurationOdometer(minutes: 599.5).hourTensExpansion - 0.5) < 1e-9)
        #expect(DurationOdometer(minutes: 600.0).hourTensExpansion == 1)
        #expect(DurationOdometer(minutes: 720.0).hourTensExpansion == 1)
    }

    @Test func durationOdometerTrailStaysCrispAtSlowSpeedAndSaturatesAtHighSpeed() {
        #expect(DurationOdometer.trailRadius(for: 0) == 0)
        #expect(DurationOdometer.trailRadius(for: 3.0) == 0)
        let medium = DurationOdometer.trailRadius(for: 20)
        let fast = DurationOdometer.trailRadius(for: 120)
        #expect(medium > 0)
        #expect(fast > medium)
        #expect(fast <= 10.0)
    }

    @Test func durationOdometerViewMaintainsConstantLayoutSizeAcrossZeroToNineHours() {
        let font = Font.system(size: 52, weight: .bold).monospacedDigit()
        let samples: [Double] = [10, 30, 59, 59.5, 60, 65, 95, 599]
        let sizes = samples.map { minutes -> CGSize in
            let host = UIHostingController(rootView: DurationOdometerView(targetMinutes: minutes, numberFont: font))
            return host.sizeThatFits(in: CGSize(width: 400, height: 120))
        }
        let baseline = sizes[0]
        for size in sizes.dropFirst() {
            #expect(abs(size.width - baseline.width) < 0.01)
            #expect(abs(size.height - baseline.height) < 0.01)
        }

        let tenHoursHost = UIHostingController(rootView: DurationOdometerView(targetMinutes: 600, numberFont: font))
        let tenHoursSize = tenHoursHost.sizeThatFits(in: CGSize(width: 400, height: 120))
        #expect(tenHoursSize.width > baseline.width)
        #expect(abs(tenHoursSize.height - baseline.height) < 0.01)

        // 满 10 小时展开十位后：高度应与单列等宽数字一致（无基线错位撑高），且宽度恰好增加一个完整数字列宽，即使外层带缩放修饰符也不压缩个位。
        let singleDigitSize = UIHostingController(rootView: Text("8").font(font))
            .sizeThatFits(in: CGSize(width: 400, height: 120))
        #expect(abs(tenHoursSize.height - singleDigitSize.height) < 0.5)
        #expect(abs((tenHoursSize.width - baseline.width) - singleDigitSize.width) < 0.5)

        let scaledTenHoursHost = UIHostingController(
            rootView: DurationOdometerView(targetMinutes: 629, numberFont: font)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        )
        let scaledTenHoursSize = scaledTenHoursHost.sizeThatFits(in: CGSize(width: 400, height: 120))
        #expect(abs(scaledTenHoursSize.width - tenHoursSize.width) < 0.01)
        #expect(abs(scaledTenHoursSize.height - tenHoursSize.height) < 0.01)
    }
}
