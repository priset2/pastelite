import Foundation
import Testing
@testable import PasteCore

private func rule(
    direction: RuleDirection,
    bundleIDs: [String] = [],
    nameContains: String = "",
    kinds: [ClipKind] = [],
    action: RuleAction,
    categoryID: String? = nil
) -> AutomationRule {
    AutomationRule(
        name: "测试规则", direction: direction,
        target: AppTarget(bundleIDs: bundleIDs, nameContains: nameContains),
        kinds: kinds, action: action, categoryID: categoryID
    )
}

@Suite("自动化规则") struct RuleEngineTests {
    @Test("复制时按名称匹配并归入分类") func captureAssignsCategory() {
        let item = ClipItem(kind: .text, text: "来自豆包的一段话")
        let result = RuleEngine.applyCapture(
            item, bundleID: "com.larus.nova", appName: "豆包",
            rules: [rule(direction: .capture, nameContains: "豆包", action: .assignCategory, categoryID: "cat-1")]
        )
        #expect(result.categoryList == ["cat-1"])
    }

    @Test("应用不匹配时不改动") func captureIgnoresOtherApps() {
        let item = ClipItem(kind: .text, text: "别的应用")
        let result = RuleEngine.applyCapture(
            item, bundleID: "com.apple.Safari", appName: "Safari",
            rules: [rule(direction: .capture, nameContains: "豆包", action: .assignCategory, categoryID: "cat-1")]
        )
        #expect(result.categoryList.isEmpty)
    }

    @Test("已有分类不会重复追加，其它分类保留") func captureKeepsExistingCategories() {
        let item = ClipItem(kind: .text, text: "x", categoryIDs: ["old", "cat-1"])
        let result = RuleEngine.applyCapture(
            item, bundleID: nil, appName: "豆包",
            rules: [rule(direction: .capture, nameContains: "豆包", action: .assignCategory, categoryID: "cat-1")]
        )
        #expect(result.categoryList == ["old", "cat-1"])
    }

    @Test("类型范围限制命中") func kindFilter() {
        let item = ClipItem(kind: .image, imageFileName: "a.png")
        let result = RuleEngine.applyCapture(
            item, bundleID: nil, appName: "豆包",
            rules: [rule(direction: .capture, nameContains: "豆包", kinds: [.text], action: .assignCategory, categoryID: "c")]
        )
        #expect(result.categoryList.isEmpty)
    }

    @Test("空目标规则不匹配任何应用") func emptyTargetNeverMatches() {
        let item = ClipItem(kind: .text, text: "x")
        let result = RuleEngine.applyCapture(
            item, bundleID: nil, appName: "豆包",
            rules: [rule(direction: .capture, action: .assignCategory, categoryID: "c")]
        )
        #expect(result.categoryList.isEmpty)
    }

    @Test("Bundle ID 匹配不区分大小写") func bundleIDCaseInsensitive() {
        let target = AppTarget(bundleIDs: ["com.GoogleCode.iTerm2"])
        #expect(target.matches(bundleID: "com.googlecode.iterm2", appName: nil))
    }

    @Test("复制时转纯文本会丢掉富文本数据") func capturePlainText() {
        let item = ClipItem(kind: .richText, text: "加粗文字",
                            richTextData: Data("rtf".utf8), htmlData: Data("<b>x</b>".utf8))
        let result = RuleEngine.applyCapture(
            item, bundleID: nil, appName: "豆包",
            rules: [rule(direction: .capture, nameContains: "豆包", action: .plainText)]
        )
        #expect(result.kind == .text)
        #expect(result.richTextData == nil)
        #expect(result.htmlData == nil)
        #expect(result.text == "加粗文字")
    }

    @Test("去空白同时处理文本与链接") func trimWhitespace() {
        let item = ClipItem(kind: .link, text: "  https://a.com  ", urlString: "  https://a.com  ")
        let result = RuleEngine.applyCapture(
            item, bundleID: nil, appName: "豆包",
            rules: [rule(direction: .capture, nameContains: "豆包", action: .trimWhitespace)]
        )
        #expect(result.text == "https://a.com")
        #expect(result.urlString == "https://a.com")
    }

    @Test("粘贴到 iTerm 时强制纯文本") func pastePlainText() {
        let item = ClipItem(kind: .richText, text: "代码",
                            richTextData: Data("rtf".utf8), htmlData: nil)
        let prepared = RuleEngine.preparePaste(
            item, plainText: false, bundleID: "com.googlecode.iterm2", appName: "iTerm2",
            rules: [rule(direction: .paste, bundleIDs: ["com.googlecode.iterm2"], action: .plainText)]
        )
        #expect(prepared.plainText)
        #expect(prepared.item.kind == .text)
    }

    @Test("粘贴到其它应用保持原样") func pasteOtherApp() {
        let item = ClipItem(kind: .richText, text: "代码",
                            richTextData: Data("rtf".utf8), htmlData: nil)
        let prepared = RuleEngine.preparePaste(
            item, plainText: false, bundleID: "com.apple.TextEdit", appName: "TextEdit",
            rules: [rule(direction: .paste, bundleIDs: ["com.googlecode.iterm2"], action: .plainText)]
        )
        #expect(!prepared.plainText)
        #expect(prepared.item.kind == .richText)
    }

    @Test("粘贴时去空白不改写原条目") func pasteTrimDoesNotMutateOriginal() {
        let item = ClipItem(kind: .text, text: "  行  ")
        let prepared = RuleEngine.preparePaste(
            item, plainText: false, bundleID: "com.googlecode.iterm2", appName: "iTerm2",
            rules: [rule(direction: .paste, bundleIDs: ["com.googlecode.iterm2"], action: .trimWhitespace)]
        )
        #expect(prepared.item.text == "行")
        #expect(item.text == "  行  ")
    }

    @Test("两个方向的规则互不串用") func directionsDoNotLeak() {
        let item = ClipItem(kind: .text, text: "x")
        let pasteRule = rule(direction: .paste, bundleIDs: ["com.googlecode.iterm2"], action: .plainText)
        // 复制时不该执行粘贴规则
        #expect(RuleEngine.applyCapture(item, bundleID: "com.googlecode.iterm2", appName: "iTerm2",
                                        rules: [pasteRule]).categoryList.isEmpty)
        // 粘贴时也不该执行复制规则
        let captureRule = rule(direction: .capture, bundleIDs: ["com.googlecode.iterm2"],
                               action: .assignCategory, categoryID: "c")
        #expect(!RuleEngine.preparePaste(item, plainText: false, bundleID: "com.googlecode.iterm2",
                                         appName: "iTerm2", rules: [captureRule]).plainText)
    }

    @Test("停用的规则不执行") func disabledRuleSkipped() {
        var r = rule(direction: .capture, nameContains: "豆包", action: .assignCategory, categoryID: "c")
        r.isEnabled = false
        let item = ClipItem(kind: .text, text: "x")
        #expect(RuleEngine.applyCapture(item, bundleID: nil, appName: "豆包", rules: [r]).categoryList.isEmpty)
    }

    @Test("多条规则可叠加") func rulesCompose() {
        let item = ClipItem(kind: .text, text: "  hello  ")
        let result = RuleEngine.applyCapture(
            item, bundleID: nil, appName: "豆包",
            rules: [
                rule(direction: .capture, nameContains: "豆包", action: .assignCategory, categoryID: "c1"),
                rule(direction: .capture, nameContains: "豆包", action: .trimWhitespace),
            ]
        )
        #expect(result.categoryList == ["c1"])
        #expect(result.text == "hello")
    }
}
