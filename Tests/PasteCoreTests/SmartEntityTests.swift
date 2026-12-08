import Foundation
import Testing
@testable import PasteCore

@Suite("识别电话、邮箱、验证码、快递单号") struct SmartEntityTests {
    @Test("验证码：只取数字本身") func code() {
        let text = "【某平台】您的验证码为123456，请在5分钟内使用，请勿泄露。"
        let found = SmartEntityDetector.detect(in: text)
        #expect(found.map(\.kind) == [.verificationCode])
        #expect(found.first?.value == "123456")
    }

    @Test("英文写法的验证码") func englishCode() {
        let text = "Your verification code is 482913. Do not share it."
        let found = SmartEntityDetector.detect(in: text)
        #expect(found.map(\.kind) == [.verificationCode])
        #expect(found.first?.value == "482913")
    }

    @Test("手机号和邮箱") func phoneEmail() {
        let text = "联系 张三 13800138000 或 me@example.com"
        let found = SmartEntityDetector.detect(in: text)
        let kinds: [SmartEntity.Kind] = [.phone, .email]
        #expect(found.map(\.kind) == kinds)
        #expect(found.map(\.value) == ["13800138000", "me@example.com"])
    }

    @Test("快递单号只认前缀明确的那几家，纯数字的订单号不猜") func tracking() {
        let text = "顺丰 SF138001380001 已发出；其它的 20261207123456 不算"
        let found = SmartEntityDetector.detect(in: text)
        let expected: [String] = ["SF138001380001"]
        #expect(found.map(\.value) == expected)
        #expect(found.first?.kind == .trackingNumber)
    }

    @Test("订单号、时间戳不会被当成电话或验证码") func noFalsePositives() {
        let found = SmartEntityDetector.detect(in: "订单号 20261207123456 时间 1733551200")
        #expect(found.isEmpty)
        #expect(SmartEntityDetector.detect(in: "").isEmpty)
    }

    @Test("同一段文字只归一类：验证码优先") func priority() {
        let found = SmartEntityDetector.detect(in: "验证码 48291347")
        #expect(found.map(\.kind) == [.verificationCode])
    }
}
