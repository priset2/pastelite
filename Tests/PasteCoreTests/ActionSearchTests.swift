import Testing
@testable import PasteCore

/// 动作卡片的词很短，搜索要收得比内容卡片紧：打拼音的头一两个字母不能让动作卡片挤满列表
struct ActionSearchTests {
    private let chat = "AI 对话\nAI\nai\nchat\n对话\n提问\n助手\ngpt\n模型\nchatbox"
    private let process = "用 AI 处理剪贴板\nAI\nai\n解释\n翻译\n总结\n润色\n要点\n剪贴板"

    @Test("单个英文字母不算搜索词：卡片照常显示") func singleLetterIsNotATerm() {
        #expect(ClipSearchQuery.matchingTerms(in: "a") == [])
        #expect(ClipSearchQuery.matchingTerms(in: "a h x") == [])
        #expect(ClipSearchQuery.matchingTerms(in: "ai h 会") == ["ai", "会"])
        #expect(ClipSearchQuery.matchingTerms(in: "a 2026") == ["2026"])
        let query = ClipSearchQuery.parse("c")
        #expect(query.matchAction(searchableText: "蓝牙\nbluetooth") != nil)
        #expect(query.matchAction(searchableText: "音量\nvolume") != nil)
    }

    @Test("动作卡片：不到三个字母的英文词要落在一个单词的开头") func shortLatinNeedsWordStart() {
        func matches(_ q: String, _ text: String) -> Bool {
            ClipSearchQuery.parse(q).matchAction(searchableText: text) != nil
        }
        #expect(matches("ai", chat))
        #expect(matches("ch", chat))
        #expect(matches("ai", process))
        #expect(!matches("at", "maintain"))
        #expect(!matches("ha", chat))
        #expect(!matches("ha", "chat"))

        // 拼音照样能用
        #expect(matches("yl", "音量\nvolume"))
        #expect(matches("fanyi", process))
    }

    @Test("动作卡片：按整行匹配，不能跨行拼出一个词") func noCrossLineMatch() {
        func matches(_ q: String, _ text: String) -> Bool {
            ClipSearchQuery.parse(q).matchAction(searchableText: text) != nil
        }
        #expect(!matches("mh", chat))
        #expect(!matches("mh", chat.replacingOccurrences(of: "\n", with: " ")))
        // 三个字母起，一行里面落在哪都算
        #expect(matches("obox", chat))
        #expect(matches("chatbox", chat))
        #expect(matches("box", chat))
        // 所有的词都要命中，各在哪一行命中无所谓
        #expect(ClipSearchQuery.parse("音量 65").matchesAction(searchableText: "音量\n65%"))
        #expect(!ClipSearchQuery.parse("音量 30").matchesAction(searchableText: "音量\n65%"))
    }

    @Test("打拼音的头几个字母，内容卡片排在动作卡片前面") func clipsFirstWhileTyping() {
        let clip = ClipItem(kind: .text, text: "保持唤醒的设置步骤")
        let query = ClipSearchQuery.parse("baochi")
        let clipMatch = query.match(for: clip)
        let actionMatch = query.matchAction(searchableText: "保持唤醒\n不休眠\n常亮\ncaffeinate\nkeep awake\n防休眠")
        let clipScore = clipMatch?.score
        let actionScore = actionMatch?.score
        #expect(clipMatch != nil)
        #expect(actionMatch != nil)
        #expect(clipScore == actionScore)
    }
}
