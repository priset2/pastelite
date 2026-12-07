import Foundation

/// 保持键顺序的 JSON 解析与输出（纯函数）。
///
/// 系统的 JSONSerialization 解析成字典后，键按哈希值排列——格式化一遍字段顺序就乱了；
/// 数字也会被改写（`1.0` 变成 `1`）。这里自己解析成保序的树，
/// 输出时原样保留键的先后和数字写法，只调整空白。
enum OrderedJSON {
    indirect enum Node {
        case object([(key: String, value: Node)])
        case array([Node])
        case string(String)
        /// 原文的数字写法：1.0、1e5、超出 64 位的大整数都保持不变
        case number(String)
        case bool(Bool)
        case null
    }

    /// 最深嵌套层数。超过的文档不处理（调用方原样返回），避免超深嵌套把调用栈打爆
    static let maxDepth = 512

    /// 不是合法 JSON 时返回 nil
    static func parse(_ text: String) -> Node? {
        var parser = Parser(bytes: Array(text.utf8))
        return parser.parseDocument()
    }

    /// `pretty` 为 true 时每个成员一行、两格缩进；否则输出紧凑形式（不含多余空白）
    static func render(_ node: Node, pretty: Bool) -> String {
        var writer = Writer(indentUnit: pretty ? "  " : nil)
        writer.write(node, indent: "")
        return String(decoding: writer.output, as: UTF8.self)
    }
}

private struct Parser {
    private let bytes: [UInt8]
    private var index = 0
    private var depth = 0

    init(bytes: [UInt8]) {
        self.bytes = bytes
    }

    mutating func parseDocument() -> OrderedJSON.Node? {
        skipWhitespace()
        guard let node = parseValue() else { return nil }
        skipWhitespace()
        // 值后面还有内容（比如两个并排的对象）不算合法 JSON
        return index == bytes.count ? node : nil
    }

    // MARK: - 值

    private mutating func parseValue() -> OrderedJSON.Node? {
        depth += 1
        defer { depth -= 1 }
        guard depth <= OrderedJSON.maxDepth, index < bytes.count else { return nil }
        switch bytes[index] {
        case 0x7B: return parseObject()
        case 0x5B: return parseArray()
        case 0x22: return parseString().map(OrderedJSON.Node.string)
        case 0x74: return consume("true") ? .bool(true) : nil
        case 0x66: return consume("false") ? .bool(false) : nil
        case 0x6E: return consume("null") ? .null : nil
        case 0x2D, 0x30...0x39: return parseNumber()
        default: return nil
        }
    }

    private mutating func parseObject() -> OrderedJSON.Node? {
        index += 1 // {
        var members: [(key: String, value: OrderedJSON.Node)] = []
        skipWhitespace()
        if peek(0x7D) {
            index += 1
            return .object(members)
        }
        while true {
            skipWhitespace()
            guard peek(0x22), let key = parseString() else { return nil }
            skipWhitespace()
            guard peek(0x3A) else { return nil } // :
            index += 1
            skipWhitespace()
            guard let value = parseValue() else { return nil }
            members.append((key, value))
            skipWhitespace()
            if peek(0x2C) { // ,
                index += 1
                continue
            }
            guard peek(0x7D) else { return nil } // }
            index += 1
            return .object(members)
        }
    }

    private mutating func parseArray() -> OrderedJSON.Node? {
        index += 1 // [
        var elements: [OrderedJSON.Node] = []
        skipWhitespace()
        if peek(0x5D) {
            index += 1
            return .array(elements)
        }
        while true {
            skipWhitespace()
            guard let value = parseValue() else { return nil }
            elements.append(value)
            skipWhitespace()
            if peek(0x2C) {
                index += 1
                continue
            }
            guard peek(0x5D) else { return nil } // ]
            index += 1
            return .array(elements)
        }
    }

    private mutating func parseNumber() -> OrderedJSON.Node? {
        let start = index
        if peek(0x2D) { index += 1 } // -
        guard index < bytes.count else { return nil }
        if peek(0x30) {
            index += 1 // 0：后面不能再跟整数位（007 不合法）
        } else if (0x31...0x39).contains(bytes[index]) {
            skipDigits()
        } else {
            return nil
        }
        if peek(0x2E) { // .
            index += 1
            guard index < bytes.count, (0x30...0x39).contains(bytes[index]) else { return nil }
            skipDigits()
        }
        if peek(0x65) || peek(0x45) { // e / E
            index += 1
            if peek(0x2B) || peek(0x2D) { index += 1 }
            guard index < bytes.count, (0x30...0x39).contains(bytes[index]) else { return nil }
            skipDigits()
        }
        guard let text = String(bytes: bytes[start..<index], encoding: .utf8) else { return nil }
        return .number(text)
    }

    private mutating func parseString() -> String? {
        index += 1 // 开头的引号
        var buffer: [UInt8] = []
        // 上一个 \uXXXX 是高位代理项，等着和后面的低位代理项拼成一个字符
        var pendingHighSurrogate: UInt32?
        func flushLoneSurrogate() {
            guard pendingHighSurrogate != nil else { return }
            buffer.append(contentsOf: [0xEF, 0xBF, 0xBD]) // U+FFFD
            pendingHighSurrogate = nil
        }
        while index < bytes.count {
            let byte = bytes[index]
            guard byte >= 0x20 else { return nil } // 未转义的控制字符不合法
            index += 1
            if byte == 0x22 { // 结束的引号
                flushLoneSurrogate()
                return String(decoding: buffer, as: UTF8.self)
            }
            if byte != 0x5C { // 普通字符（含多字节的 UTF-8 序列）
                flushLoneSurrogate()
                buffer.append(byte)
                continue
            }
            // 转义序列
            guard index < bytes.count else { return nil }
            let escape = bytes[index]
            index += 1
            switch escape {
            case 0x22, 0x5C, 0x2F: buffer.append(escape) // " \ /
            case 0x62: buffer.append(0x08) // \b
            case 0x66: buffer.append(0x0C) // \f
            case 0x6E: buffer.append(0x0A) // \n
            case 0x72: buffer.append(0x0D) // \r
            case 0x74: buffer.append(0x09) // \t
            case 0x75: // \uXXXX
                guard let value = parseHex4() else { return nil }
                if (0xD800...0xDBFF).contains(value) {
                    flushLoneSurrogate()
                    pendingHighSurrogate = value
                } else if (0xDC00...0xDFFF).contains(value), let high = pendingHighSurrogate {
                    let scalar = 0x10000 + ((high - 0xD800) << 10) + (value - 0xDC00)
                    buffer.append(contentsOf: Unicode.Scalar(scalar).map { Array($0.utf8) } ?? [0xEF, 0xBF, 0xBD])
                    pendingHighSurrogate = nil
                } else {
                    flushLoneSurrogate()
                    buffer.append(contentsOf: Unicode.Scalar(value).map { Array($0.utf8) } ?? [0xEF, 0xBF, 0xBD])
                }
            default:
                return nil
            }
        }
        return nil // 没有收尾的引号
    }

    /// 读取 4 位十六进制
    private mutating func parseHex4() -> UInt32? {
        guard index + 4 <= bytes.count else { return nil }
        var value: UInt32 = 0
        for byte in bytes[index..<index + 4] {
            let digit: UInt32
            switch byte {
            case 0x30...0x39: digit = UInt32(byte - 0x30)
            case 0x41...0x46: digit = UInt32(byte - 0x41 + 10)
            case 0x61...0x66: digit = UInt32(byte - 0x61 + 10)
            default: return nil
            }
            value = value << 4 | digit
        }
        index += 4
        return value
    }

    private mutating func skipDigits() {
        while index < bytes.count, (0x30...0x39).contains(bytes[index]) { index += 1 }
    }

    private func peek(_ byte: UInt8) -> Bool {
        index < bytes.count && bytes[index] == byte
    }

    private mutating func skipWhitespace() {
        while index < bytes.count, [0x20, 0x09, 0x0A, 0x0D].contains(bytes[index]) { index += 1 }
    }

    /// 当前位置正好是这个词（true / false / null）时吃掉它
    private mutating func consume(_ literal: String) -> Bool {
        let wanted = Array(literal.utf8)
        guard index + wanted.count <= bytes.count,
              Array(bytes[index..<index + wanted.count]) == wanted else { return false }
        index += wanted.count
        return true
    }
}

private struct Writer {
    /// 每层的缩进；nil 表示压缩输出（不换行、不缩进）
    private let indentUnit: String?
    private(set) var output: [UInt8] = []

    init(indentUnit: String?) {
        self.indentUnit = indentUnit
    }

    private var isPretty: Bool { indentUnit != nil }

    mutating func write(_ node: OrderedJSON.Node, indent: String) {
        switch node {
        case .object(let members):
            guard !members.isEmpty else {
                output.append(contentsOf: "{}".utf8)
                return
            }
            let inner = indent + (indentUnit ?? "")
            output.append(0x7B) // {
            for (offset, member) in members.enumerated() {
                if offset > 0 { output.append(0x2C) } // ,
                newlineAndIndent(inner)
                writeString(member.key)
                output.append(0x3A) // :
                if isPretty { output.append(0x20) }
                write(member.value, indent: inner)
            }
            newlineAndIndent(indent)
            output.append(0x7D) // }
        case .array(let elements):
            guard !elements.isEmpty else {
                output.append(contentsOf: "[]".utf8)
                return
            }
            let inner = indent + (indentUnit ?? "")
            output.append(0x5B) // [
            for (offset, element) in elements.enumerated() {
                if offset > 0 { output.append(0x2C) }
                newlineAndIndent(inner)
                write(element, indent: inner)
            }
            newlineAndIndent(indent)
            output.append(0x5D) // ]
        case .string(let text):
            writeString(text)
        case .number(let text):
            output.append(contentsOf: text.utf8)
        case .bool(let value):
            output.append(contentsOf: (value ? "true" : "false").utf8)
        case .null:
            output.append(contentsOf: "null".utf8)
        }
    }

    private mutating func newlineAndIndent(_ indent: String) {
        guard isPretty else { return }
        output.append(0x0A)
        output.append(contentsOf: indent.utf8)
    }

    /// 只转义必须转义的：引号、反斜杠、控制字符。斜杠、中文和其它 Unicode 字符原样输出
    private mutating func writeString(_ text: String) {
        output.append(0x22)
        for byte in text.utf8 {
            switch byte {
            case 0x22: output.append(contentsOf: [0x5C, 0x22]) // \"
            case 0x5C: output.append(contentsOf: [0x5C, 0x5C]) // \\
            case 0x08: output.append(contentsOf: "\\b".utf8)
            case 0x0C: output.append(contentsOf: "\\f".utf8)
            case 0x0A: output.append(contentsOf: "\\n".utf8)
            case 0x0D: output.append(contentsOf: "\\r".utf8)
            case 0x09: output.append(contentsOf: "\\t".utf8)
            case 0x00...0x1F:
                // 其它控制字符写成 \u00XX
                output.append(contentsOf: [0x5C, 0x75, 0x30, 0x30])
                output.append(hexDigit(byte >> 4))
                output.append(hexDigit(byte & 0x0F))
            default:
                output.append(byte)
            }
        }
        output.append(0x22)
    }

    private func hexDigit(_ value: UInt8) -> UInt8 {
        value < 10 ? 0x30 + value : 0x61 + value - 10
    }
}
