import Foundation

/// 从文本里认出来的「可以拿来做事的东西」：电话、邮箱、验证码、快递单号。
/// 预览里把它们做成胶囊：只复制验证码本身、FaceTime 拨号、写邮件、查快递。
public struct SmartEntity: Equatable, Sendable, Identifiable {
    public enum Kind: String, Sendable, CaseIterable {
        case phone
        case email
        case verificationCode
        case trackingNumber

        public var title: String {
            switch self {
            case .phone: return "电话"
            case .email: return "邮箱"
            case .verificationCode: return "验证码"
            case .trackingNumber: return "快递单号"
            }
        }

        public var symbol: String {
            switch self {
            case .phone: return "phone"
            case .email: return "envelope"
            case .verificationCode: return "lock.shield"
            case .trackingNumber: return "shippingbox"
            }
        }
    }

    public let kind: Kind
    /// 要拿去用的值：号码本身、邮箱地址、验证码数字、快递单号
    public let value: String
    /// 在原文里的位置（UTF-16 偏移，左闭右开）
    public let range: Range<Int>

    public var id: String { "\(kind.rawValue)@\(range.lowerBound)" }

    public init(kind: Kind, value: String, range: Range<Int>) {
        self.kind = kind
        self.value = value
        self.range = range
    }
}

public enum SmartEntityDetector {
    private struct Hit {
        let whole: NSRange
        /// 第一个捕获组；正则没有分组时就是整段
        let group: NSRange
    }

    /// 按原文顺序返回；同一段文字只归一类（验证码 > 快递单号 > 电话 > 邮箱），同一个值只报一次
    public static func detect(in text: String) -> [SmartEntity] {
        guard !text.isEmpty else { return [] }
        let source = text as NSString
        var taken: [NSRange] = []
        var seenValues: Set<String> = []
        var result: [SmartEntity] = []

        func add(_ kind: SmartEntity.Kind, _ value: String, _ range: NSRange) {
            guard !value.isEmpty, range.location != NSNotFound,
                  !taken.contains(where: { NSIntersectionRange($0, range).length > 0 }),
                  seenValues.insert(value).inserted else { return }
            taken.append(range)
            result.append(SmartEntity(kind: kind, value: value,
                                      range: range.location..<(range.location + range.length)))
        }

        // 验证码：关键字后面不远处的 4–8 位数字或字母数字。「您的验证码为123456，请勿泄露」
        for hit in match("(?:验证码|校验码|动态码|动态密码|确认码|识别码|提取码)[^\\dA-Za-z\\n]{0,10}?([A-Za-z0-9]{4,8})(?![A-Za-z0-9])", in: source) {
            add(.verificationCode, source.substring(with: hit.group), hit.group)
        }
        // 英文写法：「Your code is 123456」「code: 123456」
        for hit in match("\\b(?:code|OTP|passcode)\\b[^\\d\\n]{0,16}?(\\d{4,8})(?!\\d)", in: source, options: [.caseInsensitive]) {
            add(.verificationCode, source.substring(with: hit.group), hit.group)
        }
        for hit in match("(\\d{4,8})\\s+is your[^\\d\\n]{0,24}?code", in: source, options: [.caseInsensitive]) {
            add(.verificationCode, source.substring(with: hit.group), hit.group)
        }

        // 快递单号：只认前缀明确的几家。纯数字的单号和订单号分不清，不猜
        for hit in match("(?<![A-Za-z0-9])(?:(?:\\d{2})?SF\\d{12,15}|JT\\d{12,15}|JD[VA]\\d{10,13}|YT\\d{13,15}|E[A-Z]\\d{9}CN)(?![A-Za-z0-9])", in: source) {
            add(.trackingNumber, source.substring(with: hit.whole), hit.whole)
        }

        // 电话：国内手机号和座机写法，再加上系统的识别器（带格式的、国际号码）
        for hit in match("(?<![\\dA-Za-z])1[3-9]\\d{9}(?![\\dA-Za-z])", in: source) {
            add(.phone, source.substring(with: hit.whole), hit.whole)
        }
        for hit in match("(?<!\\d)0\\d{2,3}-\\d{7,8}(?!\\d)", in: source) {
            add(.phone, source.substring(with: hit.whole), hit.whole)
        }
        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.phoneNumber.rawValue) {
            for found in detector.matches(in: text, range: NSRange(location: 0, length: source.length)) {
                // 只认长得像号码的，免得订单号、时间戳被当成电话
                let raw = source.substring(with: found.range)
                if looksLikePhoneNumber(raw) { add(.phone, raw, found.range) }
            }
        }

        // 邮箱
        for hit in match("[A-Z0-9._%+-]+@[A-Z0-9.-]+\\.[A-Z]{2,}", in: source, options: [.caseInsensitive]) {
            add(.email, source.substring(with: hit.whole), hit.whole)
        }

        return result.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    /// 只用于系统识别器给出的结果：7–15 位数字，并且是带国际区号、国内手机号（1[3-9] 开头 11 位）、
    /// 座机（0 开头）或 400 / 800 服务电话之一
    static func looksLikePhoneNumber(_ value: String) -> Bool {
        let digits = value.filter(\.isNumber)
        guard (7...15).contains(digits.count) else { return false }
        if value.contains("+") { return true }
        guard let first = digits.first else { return false }
        if first == "1" {
            return digits.count == 11 && digits.dropFirst().first.map { ("3"..."9").contains($0) } == true
        }
        if first == "0" { return true }
        if digits.hasPrefix("400") || digits.hasPrefix("800") { return digits.count == 10 }
        return false
    }

    private static func match(_ pattern: String, in source: NSString,
                              options: NSRegularExpression.Options = []) -> [Hit] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return [] }
        let whole = NSRange(location: 0, length: source.length)
        return regex.matches(in: source as String, range: whole).map { result in
            let group = result.numberOfRanges > 1 ? result.range(at: 1) : result.range
            return Hit(whole: result.range, group: group.location == NSNotFound ? result.range : group)
        }
    }
}
