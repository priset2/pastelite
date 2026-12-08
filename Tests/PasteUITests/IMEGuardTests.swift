import AppKit
import Testing
@testable import PasteUI

/// 输入法用空格选词、用回车上屏：这两个键不能被面板当成「预览」「粘贴」
@MainActor
@Suite("面板：输入法组词期间的按键") struct IMEGuardTests {
    private func textView() -> NSTextView {
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 24))
        view.isEditable = true
        return view
    }

    @Test("还下划着线的时候，空格和回车都留给输入法") func composing() {
        let editor = textView()
        editor.setMarkedText("nihao", selectedRange: NSRange(location: 5, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(PanelController.isComposing(in: editor))
    }

    @Test("没有在组词：按键照常是面板的快捷键") func notComposing() {
        let editor = textView()
        #expect(!PanelController.isComposing(in: editor))
        // 上屏之后，文字已经进了搜索框，但不再是在组词
        editor.insertText("你好", replacementRange: NSRange(location: 0, length: 0))
        #expect(!PanelController.isComposing(in: editor))
        #expect(editor.string == "你好")
    }

    @Test("只读的文本、别的控件都不算") func others() {
        let readOnly = textView()
        readOnly.isEditable = false
        readOnly.setMarkedText("ma", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(!PanelController.isComposing(in: readOnly))
        #expect(!PanelController.isComposing(in: NSButton(frame: .zero)))
        #expect(!PanelController.isComposing(in: nil))
    }
}
