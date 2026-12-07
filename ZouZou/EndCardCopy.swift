import Foundation

/// 结束卡片上的一条文案：标题与副句一起抽，不拆开组合。
struct EndCardLine: Hashable, Sendable {
    let title: String
    let subtitle: String
}

/// 九个节日：五个农历、四个公历（文案池 §节日标题）。
enum EndCardHoliday: String, CaseIterable, Sendable {
    case yuanDan = "元旦"
    case chunJie = "春节"
    case yuanXiao = "元宵"
    case qingMing = "清明"
    case laoDong = "劳动节"
    case duanWu = "端午"
    case zhongQiu = "中秋"
    case guoQing = "国庆"
    case chuXi = "除夕"
}

/// 所有新加的界面文字集中在这里，方便整份替换（R5 结束卡片）。
enum EndCardCopy {
    // MARK: - 文案池

    /// 成功 · 常驻 30 条。
    static let successLines: [EndCardLine] = [
        EndCardLine(title: "到了", subtitle: "今天这一段，算数。"),
        EndCardLine(title: "走够了", subtitle: "时间用完了，路也走完了。"),
        EndCardLine(title: "刚刚好", subtitle: "不多不少，正好一趟。"),
        EndCardLine(title: "这一趟，完成", subtitle: "就这样，回家。"),
        EndCardLine(title: "按点收工", subtitle: "该干嘛干嘛去。"),
        EndCardLine(title: "路走完了", subtitle: "明天同一时间，还走这条？"),
        EndCardLine(title: "收工", subtitle: "脚底下这一段，是你自己的。"),
        EndCardLine(title: "走满", subtitle: "过了那条线，就算一次。"),
        EndCardLine(title: "正好收尾", subtitle: "不用更远，够了。"),
        EndCardLine(title: "一圈回来了", subtitle: "起点还是那个起点。"),
        EndCardLine(title: "到家了", subtitle: "门口了，今天到这儿。"),
        EndCardLine(title: "走成一段", subtitle: "出门时想走的那段，走完了。"),
        EndCardLine(title: "说到做到", subtitle: "定的时间，你走完了。"),
        EndCardLine(title: "走的都算", subtitle: "一步没白走。"),
        EndCardLine(title: "这一圈，圆了", subtitle: "出发的地方，又见到了。"),
        EndCardLine(title: "一分不多", subtitle: "该停就停，正好。"),
        EndCardLine(title: "任务完成", subtitle: "现在可以安心回家了。"),
        EndCardLine(title: "收线", subtitle: "脚一停，今天这段就算完。"),
        EndCardLine(title: "正好用完", subtitle: "没多花，也没少走。"),
        EndCardLine(title: "到这里为止", subtitle: "前面是家，后面是路。"),
        EndCardLine(title: "交差了", subtitle: "跟自己定的时间，对上账了。"),
        EndCardLine(title: "这一段归你", subtitle: "谁也拿不走。"),
        EndCardLine(title: "落地收工", subtitle: "腿是自己的，路也是。"),
        EndCardLine(title: "刚好一整段", subtitle: "不长不短，正合适。"),
        EndCardLine(title: "走透了", subtitle: "身上热了，脑子也空了。"),
        EndCardLine(title: "该停就停", subtitle: "多一步都不走。"),
        EndCardLine(title: "达标", subtitle: "你自己定的时间，你自己走完。"),
        EndCardLine(title: "走完就回家", subtitle: "剩下的时间留给别的。"),
        EndCardLine(title: "里程收好", subtitle: "今天到这儿，够了。"),
        EndCardLine(title: "停在这儿", subtitle: "剩下的路，明天再说。")
    ]

    /// 未成功 · 常驻 30 条。
    static let unsuccessfulLines: [EndCardLine] = [
        EndCardLine(title: "这次短了点", subtitle: "满 5 分钟才算一次，下次多走两步。"),
        EndCardLine(title: "不到 5 分钟", subtitle: "不着急，从 5 分钟开始也行。"),
        EndCardLine(title: "差一点点", subtitle: "再走一会儿就到线了。"),
        EndCardLine(title: "刚出门就回来了？", subtitle: "时间还早，路还长。"),
        EndCardLine(title: "没走满", subtitle: "下次把时间调长一点再出发。"),
        EndCardLine(title: "这一趟有点短", subtitle: "下次出门前，多留一点时间。"),
        EndCardLine(title: "提前收的工", subtitle: "这次先到这儿，下次再走长一点。"),
        EndCardLine(title: "5 分钟是个门槛", subtitle: "到了就算，没到就不算。"),
        EndCardLine(title: "还没开始就结束了", subtitle: "换个长一点的时间试试。"),
        EndCardLine(title: "手滑了？", subtitle: "没关系，点下面的按钮接着走。"),
        EndCardLine(title: "半路回头了", subtitle: "这次不算，下次走完。"),
        EndCardLine(title: "表停了", subtitle: "时间没走够，这趟不作数。"),
        EndCardLine(title: "起得太急", subtitle: "定个长一点的时间，心里有底。"),
        EndCardLine(title: "这次不算数", subtitle: "走到 5 分钟再结束就算。"),
        EndCardLine(title: "没到线", subtitle: "只差几分钟，下次别急着点结束。"),
        EndCardLine(title: "早了", subtitle: "该走的时间还没到，路上再待会儿。"),
        EndCardLine(title: "匆匆一趟", subtitle: "下次让自己多待一会儿。"),
        EndCardLine(title: "一分钟也是走", subtitle: "但今天这次不算。"),
        EndCardLine(title: "这趟先这样", subtitle: "下次凑够时间再来。"),
        EndCardLine(title: "停早了", subtitle: "时间还够，路还没走完。"),
        EndCardLine(title: "没走开", subtitle: "出门几步就回来了，下次走远点。"),
        EndCardLine(title: "时间没花完", subtitle: "定的时间还在，路也可以继续。"),
        EndCardLine(title: "差一口气", subtitle: "下次别在门口停下。"),
        EndCardLine(title: "没到 5 分钟", subtitle: "这条线不难，慢慢来。"),
        EndCardLine(title: "今天这趟，不算", subtitle: "满 5 分钟才算一次。"),
        EndCardLine(title: "短了一点", subtitle: "下次把转盘多转一格。"),
        EndCardLine(title: "收得太快", subtitle: "脚还能走，时间还在。"),
        EndCardLine(title: "提前关门", subtitle: "下次让它自己走到点。"),
        EndCardLine(title: "这一趟，不算", subtitle: "没关系，下一趟算数。"),
        EndCardLine(title: "出门就结束", subtitle: "下次先走两步再说。")
    ]

    /// 节日标题：成功卡当天命中节日时只换标题，副句仍从常驻池取。
    static let holidayTitles: [EndCardHoliday: [String]] = [
        .yuanDan: ["新的一年，先走一段", "元旦第一程", "开年第一步"],
        .chunJie: ["过年也要走一走", "年里的一段路", "走完再去拜年"],
        .yuanXiao: ["月亮圆，路也圆", "元宵走一圈", "灯笼底下走一段"],
        .qingMing: ["春光正好，走一段", "清明踏青一程", "出门看看春天"],
        .laoDong: ["假期第一段路", "劳动节，先歇再走", "放假了，走远点"],
        .duanWu: ["吃了粽子，出来走走", "端午一程", "河边走一段"],
        .zhongQiu: ["月圆，路也圆", "中秋走一段", "月亮底下走"],
        .guoQing: ["长假里的一小段", "国庆第一程", "假期路上见"],
        .chuXi: ["年前最后一段", "除夕走完就吃", "年三十，走一程"]
    ]

    // MARK: - 按钮

    static let saveImageButton = "保存成图片"
    static let doneButton = "完成"
    static let retryButton = "再来一次"
    static let settingsButton = "去设置"

    // MARK: - 存图提示

    static let savedToast = "已存到相册"
    static let failedToast = "没存上，再试一次"
    static let saveDeniedLine = "没存成，要在设置里允许保存到相册。"

    // MARK: - 读屏

    static let saveImageAccessibilityLabel = "保存成图片，存到相册"
    static let doneAccessibilityLabel = "完成，回到首页"
    static let retryAccessibilityLabel = "再来一次，按同样的运动方式和时长重新规划"
    static let settingsAccessibilityLabel = "去设置"
    static let deniedRowAccessibilityLabel = "没存成，要在设置里允许保存到相册。去设置，按钮"

    // MARK: - 相册权限说明（Info.plist 与系统弹窗）

    static let photoLibraryAddUsageDescription = "用来把结束卡片保存成图片存进相册，只写入，不读取你的照片。"

    // MARK: - 存下来的图

    /// 图片底部只放这两个字，不放网址。
    static let imageFooter = "走走"
    static let distanceLabel = "距离"
    static let durationLabel = "时长"
    static let speedLabel = "平均速度"
    static let kilometersUnit = "公里"
    static let minutesUnit = "分钟"
    /// 平均速度的单位：屏幕上写「公里/时」，旁白读「公里每小时」。
    static let speedUnit = "公里/时"
    static let speedSpokenUnit = "公里每小时"
    /// 距离不到 50 米时那格屏幕上是「—」，旁白不念破折号，念「平均速度，暂无数据」（label 是「平均速度」）。
    static let speedUnavailableSpoken = "暂无数据"
}
