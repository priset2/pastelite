import Carbon
import Foundation
import SwiftUI
import Testing
@testable import PasteCore
@testable import PasteInfra
@testable import PasteUI

@Suite("卡片条目：遮罩、文件形态、二维码、单击粘贴") struct CardEntryExtrasTests {
    @Test("Secret 卡片的展示正文是遮罩，不是明文") func displayBodyMasksSecret() {
        let secret = CardEntry.clip(ClipItem(kind: .text, text: "hunter2", isSecret: true))
        #expect(secret.displayBody == "••••••••")
        #expect(!secret.displayBody.contains("hunter2"))
        // body 仍然是明文：真正要写出内容的地方用它
        #expect(secret.body == "hunter2")

        let plain = CardEntry.clip(ClipItem(kind: .text, text: "hello"))
        #expect(plain.displayBody == "hello")
    }

    @Test("动作卡片的展示正文带默认取值") func actionDisplayBody() {
        let definition = ActionDefinition(id: "d", title: "音量", symbol: "speaker", category: "声音",
                                          parameter: .number("音量"))
        #expect(CardEntry.actionTemplate(definition).displayBody == "50%")
    }

    @Test("哪些卡片能以文件形式粘贴") func pasteAsFileSupport() {
        let text = CardEntry.clip(ClipItem(kind: .text, text: "一段文字"))
        let rich = CardEntry.clip(ClipItem(kind: .richText, text: "富文本", richTextData: Data([1])))
        let blank = CardEntry.clip(ClipItem(kind: .text, text: "   \n"))
        let link = CardEntry.clip(ClipItem(kind: .link, text: "https://a.com", urlString: "https://a.com"))
        let color = CardEntry.clip(ClipItem(kind: .color, colorHex: "#FFFFFF"))
        let image = CardEntry.clip(ClipItem(kind: .image, imageFileName: "a.png"))
        let lostImage = CardEntry.clip(ClipItem(kind: .image))
        #expect(text.canPasteAsFile)
        #expect(rich.canPasteAsFile)
        #expect(!blank.canPasteAsFile)
        // 链接存成双击能打开的网页快捷方式，PDF 存成原文件
        #expect(link.canPasteAsFile)
        #expect(CardEntry.clip(ClipItem(kind: .pdf, text: "doc", pdfFileName: "a.pdf")).canPasteAsFile)
        #expect(!color.canPasteAsFile)
        #expect(image.canPasteAsFile)
        #expect(!lostImage.canPasteAsFile)
    }

    @Test("二维码内容：链接放地址，文本放纯文本，其余没有") func qrCodeText() {
        let link = CardEntry.clip(ClipItem(kind: .link, text: "看这个 https://a.com", urlString: "https://a.com"))
        let text = CardEntry.clip(ClipItem(kind: .text, text: "hello"))
        let rich = CardEntry.clip(ClipItem(kind: .richText, text: "富文本", richTextData: Data([1])))
        let blank = CardEntry.clip(ClipItem(kind: .text, text: "  \n"))
        let image = CardEntry.clip(ClipItem(kind: .image, imageFileName: "a.png"))
        let definition = ActionDefinition(id: "d", title: "音量", symbol: "speaker", category: "声音")
        #expect(link.qrCodeText == "https://a.com")
        #expect(text.qrCodeText == "hello")
        #expect(rich.qrCodeText == "富文本")
        #expect(blank.qrCodeText == nil)
        #expect(image.qrCodeText == nil)
        #expect(CardEntry.actionTemplate(definition).qrCodeText == nil)
    }

    @Test("开了「单击直接粘贴」：单击内容卡片即粘贴，⌘ 点选仍是多选") func singleClickPaste() {
        let text = CardEntry.clip(ClipItem(kind: .text, text: "hello"))
        let definition = ActionDefinition(id: "system.volume", title: "音量", symbol: "speaker.wave.2", category: "声音")
        let action = CardEntry.actionTemplate(definition)
        #expect(text.clickIntent(doubleClick: false, singleClickPastes: true) == .activate)
        #expect(text.clickIntent(doubleClick: false, singleClickPastes: true, extending: true) == .select)
        // 双击的语义不变
        #expect(text.clickIntent(doubleClick: true, singleClickPastes: true) == .copy)
        // 动作卡片单击仍然只是选中，双击执行——手滑点到「清倒废纸篓」不能直接跑
        #expect(action.clickIntent(doubleClick: false, singleClickPastes: true) == .select)
        #expect(action.clickIntent(doubleClick: true, singleClickPastes: true) == .activate)
    }
}

@Suite("粘贴队列行与规则草稿") struct StackRowAndRuleDraftTests {
    @Test("队列里的 Secret 卡片：标题是遮罩，次要信息里没有链接域名和文件路径") func secretRowsAreMasked() {
        let secretLink = StackRow(
            item: ClipItem(kind: .link, text: "https://bank.example.com/login?token=abc",
                           urlString: "https://bank.example.com/login?token=abc", isSecret: true),
            position: 1
        )
        #expect(secretLink.title == "••••••••")
        #expect(secretLink.detail == "链接")
        #expect(!secretLink.detail.contains("bank.example.com"))

        let secretFile = StackRow(item: ClipItem(kind: .file, filePaths: ["/Users/me/private/contract.pdf"], isSecret: true),
                                  position: 2)
        #expect(!secretFile.title.contains("contract"))
        #expect(!secretFile.detail.contains("/Users/me"))

        let plain = StackRow(item: ClipItem(kind: .text, text: "first line\nsecond line"), position: 3)
        #expect(plain.title == "first line")
        // 次要信息 = 类型 · 字数（和标题不重复的部分）
        #expect(plain.detail == "文本 · 22 个字符")
    }

    @Test("规则草稿：没指定应用也没勾「所有应用」时不能保存") func ruleDraftNeedsScope() {
        var draft = RuleDraft()
        draft.name = "验证码不记录"
        draft.direction = .capture
        draft.action = .ignore
        #expect(!draft.isValid)

        draft.appliesToAllApps = true
        #expect(draft.isValid)
        #expect(draft.toRule().isGlobal)

        draft.appliesToAllApps = false
        draft.bundleIDsText = "com.apple.Safari"
        #expect(draft.isValid)
        #expect(!draft.toRule().isGlobal)
    }

    @Test("规则草稿：正则写错、归入分类没选分类时不能保存；空正则不落盘") func ruleDraftValidation() {
        var draft = RuleDraft()
        draft.name = "规则"
        draft.appliesToAllApps = true
        #expect(draft.isValid)

        draft.contentRegex = "("
        #expect(!draft.isContentRegexValid)
        #expect(!draft.isValid)

        draft.contentRegex = "^\\d{6}$"
        #expect(draft.isValid)
        // 两头的空白会被去掉后保存
        draft.contentRegex = "  ^\\d{6}$  "
        #expect(draft.toRule().contentRegex == "^\\d{6}$")

        draft.contentRegex = "   "
        #expect(draft.toRule().contentRegex == nil)

        draft.action = .assignCategory
        #expect(!draft.isValid)
        draft.categoryID = "work"
        #expect(draft.isValid)
    }

    @Test("编辑已有规则时，草稿带上「所有应用」与内容匹配") func ruleDraftRoundTrip() {
        let rule = AutomationRule(name: "密钥", direction: .capture, target: AppTarget(),
                                  action: .markSecret, contentRegex: "^(sk|ghp)_",
                                  appliesToAllApps: true)
        let draft = RuleDraft(rule: rule)
        #expect(draft.appliesToAllApps)
        #expect(draft.contentRegex == "^(sk|ghp)_")
        let restored = draft.toRule()
        #expect(restored.isGlobal)
        #expect(restored.contentRegex == rule.contentRegex)
        #expect(restored.action == .markSecret)
        #expect(restored.isUsable)
    }

    @Test("呼出热键能换成 SwiftUI 的快捷键") func hotkeyShortcut() throws {
        let shortcut = try #require(Hotkey.default.swiftUIShortcut)
        #expect(shortcut.modifiers == [.command, .shift])
        #expect(shortcut.key == KeyEquivalent("v"))

        let custom = Hotkey(keyCode: UInt32(kVK_ANSI_B), modifiers: UInt32(cmdKey | optionKey))
        let customShortcut = try #require(custom.swiftUIShortcut)
        #expect(customShortcut.modifiers == [.command, .option])
        #expect(customShortcut.key == KeyEquivalent("b"))
    }
}
