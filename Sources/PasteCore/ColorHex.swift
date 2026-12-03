import Foundation

/// sRGB 十六进制颜色（#RRGGBB）解析与格式化，纯函数
public enum ColorHex {
    public static func parse(_ hex: String) -> (red: Double, green: Double, blue: Double)? {
        var text = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6, let value = UInt32(text, radix: 16) else { return nil }
        return (Double((value >> 16) & 0xFF) / 255, Double((value >> 8) & 0xFF) / 255, Double(value & 0xFF) / 255)
    }

    public static func format(red: Double, green: Double, blue: Double) -> String {
        func component(_ value: Double) -> String {
            let clamped = min(max(value, 0), 1)
            return String(format: "%02X", Int((clamped * 255).rounded()))
        }
        return "#" + component(red) + component(green) + component(blue)
    }
}
