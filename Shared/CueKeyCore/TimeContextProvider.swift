import Foundation

public struct TimeContextAnchor: Equatable, Sendable {
    public let dateIso: String
    public let monthDay: String
    public let weekdayZh: String
    public let timeHm: String
    public let periodZh: String
    public let yesterdayMonthDay: String
    public let yesterdayWeekdayZh: String
    public let tomorrowMonthDay: String
    public let tomorrowWeekdayZh: String

    public func formatPromptHeader() -> String {
        "当前真实时间：\(dateIso)（\(weekdayZh)）\(timeHm)，当前时段：\(periodZh)" +
            "（凌晨/早上/上午/中午/下午/傍晚/晚上/深夜）；" +
            "昨天=\(yesterdayMonthDay)（\(yesterdayWeekdayZh)），今天=\(monthDay)（\(weekdayZh)），明天=\(tomorrowMonthDay)（\(tomorrowWeekdayZh)）"
    }

    public func cacheBucketKey() -> String {
        "\(dateIso)|\(periodZh)"
    }
}

public enum TimeContextProvider {
    public static func anchor(
        date: Date = Date(),
        calendar baseCalendar: Calendar = .current,
        timeZone: TimeZone? = nil
    ) -> TimeContextAnchor {
        var calendar = baseCalendar
        if let timeZone {
            calendar.timeZone = timeZone
        }
        let comps = calendar.dateComponents([.year, .month, .day, .weekday, .hour, .minute], from: date)
        let year = comps.year ?? 2026
        let month = comps.month ?? 1
        let day = comps.day ?? 1
        let hour = comps.hour ?? 0
        let minute = comps.minute ?? 0
        let weekday = comps.weekday ?? 2

        let yesterdayDate = calendar.date(byAdding: .day, value: -1, to: date) ?? date
        let tomorrowDate = calendar.date(byAdding: .day, value: 1, to: date) ?? date
        let yComps = calendar.dateComponents([.month, .day, .weekday], from: yesterdayDate)
        let tComps = calendar.dateComponents([.month, .day, .weekday], from: tomorrowDate)

        let dateIso = String(format: "%04d-%02d-%02d", year, month, day)
        let timeHm = String(format: "%02d:%02d", hour, minute)

        return TimeContextAnchor(
            dateIso: dateIso,
            monthDay: "\(month)月\(day)日",
            weekdayZh: weekdayZh(calendarWeekday: weekday),
            timeHm: timeHm,
            periodZh: resolvePeriodZh(hour: hour, minute: minute),
            yesterdayMonthDay: "\(yComps.month ?? month)月\(yComps.day ?? day)日",
            yesterdayWeekdayZh: weekdayZh(calendarWeekday: yComps.weekday ?? weekday),
            tomorrowMonthDay: "\(tComps.month ?? month)月\(tComps.day ?? day)日",
            tomorrowWeekdayZh: weekdayZh(calendarWeekday: tComps.weekday ?? weekday)
        )
    }

    public static func resolvePeriodZh(hour: Int, minute: Int = 0) -> String {
        let totalMinutes = hour * 60 + minute
        switch totalMinutes {
        case ..<(5 * 60): return "凌晨"
        case ..<(8 * 60): return "早上"
        case ..<(11 * 60 + 30): return "上午"
        case ..<(13 * 60 + 30): return "中午"
        case ..<(17 * 60 + 30): return "下午"
        case ..<(19 * 60): return "傍晚"
        case ..<(22 * 60 + 30): return "晚上"
        default: return "深夜"
        }
    }

    /// Calendar weekday: 1 = Sunday, 2 = Monday, ..., 7 = Saturday.
    public static func weekdayZh(calendarWeekday: Int) -> String {
        switch calendarWeekday {
        case 2: return "周一"
        case 3: return "周二"
        case 4: return "周三"
        case 5: return "周四"
        case 6: return "周五"
        case 7: return "周六"
        default: return "周日"
        }
    }

    public static let temporalReasoningRules: String = """
    - 跨天相对日期换算：必须结合对话中的「[时间: ...]」锚点与上方「当前真实时间」判断每条消息何时发出；若对方在昨天说「明天……」，今天回复必须换算成「今天……」；同理准确换算「今天/明天/后天/昨天/这周/下周/下个月」，绝不机械照搬过时的相对词。
    - 当前时段一致：回复语气、称呼与关怀必须符合「当前真实时段」（例如现在是早上，绝不能说「大晚上」「早点睡」「晚安」；若是今早回复昨晚消息，应自然按今早语境承接）。
    - 记忆事实绝对日期化：提炼待写入长期档案的新事实时，必须把相对时间换算成具体日期（如把昨天说的「明天一早带外婆去医院」提炼为具体「X月X日一早带外婆去医院」），禁止保留过几天就失效的相对时间词。
    """
}
