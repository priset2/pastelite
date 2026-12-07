import Foundation

/// 片段变量展开（纯函数，便于测试）。
///
/// | 变量 | 含义 | 例子 |
/// |---|---|---|
/// | `{date}` `{date+7}` `{date-3}` | 日期，可带天数偏移 | 2026-12-07 |
/// | `{time}` | 时间 | 14:30 |
/// | `{datetime}` `{datetime+1}` | 日期时间 | 2026-12-07 14:30 |
/// | `{year}` `{month}` `{day}` `{hour}` `{minute}` `{second}` | 单个分量 | |
/// | `{weekday}` | 星期 | 星期一 |
/// | `{clipboard}` | 展开那一刻系统剪贴板里的文字 | |
/// | `{uuid}` `{uuid:lower}` `{uuid:hex}` | 随机 UUID：大写 / 小写 / 小写无连字符 | |
///
/// 日期类变量都可以跟 `:格式` 指定输出，例如 `{date:MM/dd}`、`{time:H:mm}`、`{date+7:yyyy年M月d日}`。
/// 自定义格式按字面输出（星期、月份为英文）；不带格式时用中文习惯的默认写法。
/// 认不出的 `{...}` 原样保留。
public enum SnippetExpander {
    public static let defaultLocale = Locale(identifier: "zh_CN")

    public static func expand(_ template: String, clipboard: String?,
                              now: Date = Date(), calendar: Calendar = .current) -> String {
        var output = ""
        var cursor = template.startIndex
        while let open = template[cursor...].firstIndex(of: "{") {
            guard let close = template[open...].firstIndex(of: "}") else { break }
            output += template[cursor..<open]
            let name = template[template.index(after: open)..<close].trimmingCharacters(in: .whitespaces)
            if let value = value(for: name, now: now, calendar: calendar, clipboard: clipboard) {
                output += value
            } else {
                output += template[open...close]
            }
            cursor = template.index(after: close)
        }
        output += template[cursor...]
        return output
    }

    // MARK: - 单个变量

    private static func value(for name: String, now: Date, calendar: Calendar, clipboard: String?) -> String? {
        let parts = name.split(separator: ":", maxSplits: 1).map(String.init)
        // `{}` 里没有变量名
        guard let first = parts.first else { return nil }
        let head = first.trimmingCharacters(in: .whitespaces)
        let format = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : nil

        var base = head
        var dayOffset = 0
        if let sign = head.firstIndex(where: { $0 == "+" || $0 == "-" }) {
            guard let offset = Int(head[head.index(after: sign)...]) else { return nil }
            base = String(head[..<sign]).trimmingCharacters(in: .whitespaces)
            dayOffset = head[sign] == "-" ? -offset : offset
        }
        let day = calendar.date(byAdding: .day, value: dayOffset, to: now) ?? now

        func show(_ date: Date, _ fallback: String, custom: Bool = format != nil) -> String? {
            formatted(date, format ?? fallback, custom: custom, timeZone: calendar.timeZone)
        }
        switch base {
        case "date":
            return show(day, "yyyy-MM-dd")
        case "time":
            return show(now, "HH:mm")
        case "datetime":
            return show(day, "yyyy-MM-dd HH:mm")
        case "year":
            return show(day, "yyyy", custom: false)
        case "month":
            return show(day, "MM", custom: false)
        case "day":
            return show(day, "dd", custom: false)
        case "hour":
            return show(now, "HH", custom: false)
        case "minute":
            return show(now, "mm", custom: false)
        case "second":
            return show(now, "ss", custom: false)
        case "weekday":
            return show(day, "EEEE", custom: false)
        case "uuid":
            let raw = UUID().uuidString
            switch format {
            case "lower": return raw.lowercased()
            case "hex": return raw.replacingOccurrences(of: "-", with: "").lowercased()
            default: return raw
            }
        case "clipboard":
            return clipboard ?? ""
        default:
            return nil
        }
    }

    private static func formatted(_ date: Date, _ format: String, custom: Bool, timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        // 自定义格式按字面输出，不受系统区域设置改写（例如把 HH 换成 12 小时制）；
        // 时区跟日历走，天数偏移和格式化才是同一个「今天」
        formatter.locale = custom ? Locale(identifier: "en_US_POSIX") : defaultLocale
        formatter.timeZone = timeZone
        formatter.dateFormat = format
        return formatter.string(from: date)
    }
}
