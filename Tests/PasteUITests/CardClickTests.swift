import Foundation
import Testing
@testable import PasteUI
import PasteCore

@Suite("卡片点击语义") struct CardClickTests {
    private func textCard(_ text: String) -> CardEntry {
        .clip(ClipItem(kind: .text, text: text))
    }

    @Test("单击只选中，不粘贴") func singleClickSelects() {
        #expect(textCard("hello").clickIntent(doubleClick: false) == .select)
    }

    @Test("双击内容卡片是复制，不是粘贴") func doubleClickCopies() {
        #expect(textCard("hello").clickIntent(doubleClick: true) == .copy)
    }

    @Test("动作卡片没有可复制的正文，双击按执行处理") func actionDoubleClickActivates() {
        let definition = ActionDefinition(
            id: "system.volume", title: "音量", symbol: "speaker.wave.2", category: "声音"
        )
        let entry = CardEntry.actionTemplate(definition)
        #expect(entry.clickIntent(doubleClick: false) == .select)
        #expect(entry.clickIntent(doubleClick: true) == .activate)
    }
}
