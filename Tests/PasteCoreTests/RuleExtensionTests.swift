import Foundation
import Testing
@testable import PasteCore

@Suite("规则扩展：不记录 / Secret / 内容匹配 / 所有应用") struct RuleExtensionTests {
    private let code = AutomationRule(
        name: "验证码不记录", direction: .capture, target: AppTarget(),
        action: .ignore, contentRegex: "^\\d{6}$", appliesToAllApps: true
    )

    @Test("所有应用 + 内容匹配：命中就不记录") func ignoreByContent() {
        #expect(code.isGlobal)
        #expect(code.isUsable)
        #expect(RuleEngine.isIgnored(ClipItem(kind: .text, text: "123456"), bundleID: "com.apple.Safari", appName: "Safari", rules: [code]))
        #expect(RuleEngine.isIgnored(ClipItem(kind: .text, text: "123456"), bundleID: nil, appName: nil, rules: [code]))
        // 多一个字就不匹配（锚点生效）
        #expect(!RuleEngine.isIgnored(ClipItem(kind: .text, text: "验证码 123456"), bundleID: nil, appName: nil, rules: [code]))
        #expect(!RuleEngine.isIgnored(ClipItem(kind: .text, text: "12345"), bundleID: nil, appName: nil, rules: [code]))
    }

    @Test("按应用「不记录」") func ignoreByApp() {
        let rule = AutomationRule(name: "密码管理器", direction: .capture,
                                  target: AppTarget(bundleIDs: ["com.1password"]), action: .ignore)
        #expect(RuleEngine.isIgnored(ClipItem(kind: .text, text: "x"), bundleID: "com.1password", appName: "1Password", rules: [rule]))
        #expect(!RuleEngine.isIgnored(ClipItem(kind: .text, text: "x"), bundleID: "com.apple.Safari", appName: "Safari", rules: [rule]))
    }

    @Test("停用的规则不生效") func disabled() {
        var rule = code
        rule.isEnabled = false
        #expect(!RuleEngine.isIgnored(ClipItem(kind: .text, text: "123456"), bundleID: nil, appName: nil, rules: [rule]))
    }

    @Test("类型范围仍然生效") func kindScope() {
        var rule = code
        rule.kinds = [.link]
        #expect(!RuleEngine.isIgnored(ClipItem(kind: .text, text: "123456"), bundleID: nil, appName: nil, rules: [rule]))
    }

    @Test("图片按识别出的文字命中内容匹配") func matchesOCRText() {
        let rule = AutomationRule(name: "截图里的验证码", direction: .capture, target: AppTarget(),
                                  action: .markSecret, contentRegex: "\\d{6}", appliesToAllApps: true)
        let withCode = ClipItem(kind: .image, imageFileName: "a.png", ocrText: "验证码 654321")
        let withoutCode = ClipItem(kind: .image, imageFileName: "b.png", ocrText: "没有验证码")
        #expect(RuleEngine.applyCapture(withCode, bundleID: nil, appName: nil, rules: [rule]).secret)
        #expect(!RuleEngine.applyCapture(withoutCode, bundleID: nil, appName: nil, rules: [rule]).secret)
    }

    @Test("标记为 Secret") func markSecret() {
        let rule = AutomationRule(name: "终端里的密钥", direction: .capture, target: AppTarget(nameContains: "终端"), action: .markSecret)
        #expect(RuleEngine.applyCapture(ClipItem(kind: .text, text: "x"), bundleID: nil, appName: "终端", rules: [rule]).secret)
        #expect(!RuleEngine.applyCapture(ClipItem(kind: .text, text: "x"), bundleID: nil, appName: "备忘录", rules: [rule]).secret)
    }

    @Test("没勾「所有应用」的空规则不命中任何内容") func emptyTargetNeedsGlobal() {
        let rule = AutomationRule(name: "没填应用", direction: .capture, target: AppTarget(), action: .ignore)
        #expect(!rule.isGlobal)
        #expect(!rule.isUsable)
        #expect(!RuleEngine.isIgnored(ClipItem(kind: .text, text: "x"), bundleID: "com.apple.Safari", appName: "Safari", rules: [rule]))
    }

    @Test("写错的正则不会命中任何内容，界面可据此提示") func invalidRegex() {
        var rule = code
        rule.contentRegex = "("
        #expect(!rule.isContentRegexValid)
        #expect(!rule.isUsable)
        #expect(!RuleEngine.isIgnored(ClipItem(kind: .text, text: "("), bundleID: nil, appName: nil, rules: [rule]))
    }

    @Test("粘贴方向也支持内容匹配") func pasteUsesContent() {
        let rule = AutomationRule(name: "JSON 去首尾空白", direction: .paste, target: AppTarget(),
                                  action: .trimWhitespace, contentRegex: "^\\s*\\{", appliesToAllApps: true)
        let json = RuleEngine.preparePaste(ClipItem(kind: .text, text: "  {\"a\":1}  "), plainText: false,
                                           bundleID: "dev.app", appName: "Editor", rules: [rule])
        #expect(json.item.text == "{\"a\":1}")
        let prose = RuleEngine.preparePaste(ClipItem(kind: .text, text: "  普通文字  "), plainText: false,
                                            bundleID: "dev.app", appName: "Editor", rules: [rule])
        #expect(prose.item.text == "  普通文字  ")
    }

    @Test("「不记录」「标记为 Secret」只在复制方向提供") func actionLists() {
        #expect(RuleAction.actions(for: .capture).contains(.ignore))
        #expect(RuleAction.actions(for: .capture).contains(.markSecret))
        #expect(!RuleAction.actions(for: .paste).contains(.ignore))
        #expect(!RuleAction.actions(for: .paste).contains(.markSecret))
    }

    @Test("摘要写明范围与内容匹配") func summary() {
        #expect(code.summary(categoryName: nil) == "复制时 · 所有应用 · 内容匹配 /^\\d{6}$/ · → 不记录")
        var scoped = code
        scoped.kinds = [.text]
        scoped.action = .markSecret
        #expect(scoped.summary(categoryName: nil) == "复制时 · 所有应用 · 文本 · 内容匹配 /^\\d{6}$/ · → 标记为 Secret")
    }

    @Test("旧数据解码后不是全局规则，也不带内容匹配") func legacyDecoding() throws {
        let json = #"{"id":"r1","name":"旧规则","isEnabled":true,"direction":"capture","target":{"bundleIDs":["com.x"],"nameContains":""},"kinds":[],"action":"assignCategory","categoryID":"c1","createdAt":"2026-01-01T00:00:00Z"}"#
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let rule = try decoder.decode(AutomationRule.self, from: Data(json.utf8))
        #expect(!rule.isGlobal)
        #expect(rule.contentRegex == nil)
        #expect(rule.isUsable)
    }
}
