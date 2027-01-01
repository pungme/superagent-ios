import Testing
@testable import SuperAgent

/// The line under a title in the Chats list says plain words, not Markdown.
struct ChatsListPreviewTests {
    @Test func marksAreGone() {
        #expect(ChatsListView.previewText("**A 1,563 price most likely means an OpenAI valuation of about $1.56 trillion**, if you saw it")
            == "A 1,563 price most likely means an OpenAI valuation of about $1.56 trillion, if you saw it")
        #expect(ChatsListView.previewText("I opened the `voucher` folder. The newest file is `vouchers-4-on-A4.pdf`.")
            == "I opened the voucher folder. The newest file is vouchers-4-on-A4.pdf.")
        #expect(ChatsListView.previewText("# Ten more ideas\n\n- **Sun crawl**: [light](https://a.b)") == "Ten more ideas Sun crawl: light")
    }

    @Test func plainWordsStayAsTheyAre() {
        #expect(ChatsListView.previewText("Hello! What would you like to work on?") == "Hello! What would you like to work on?")
    }

    @Test func aMessageThatIsAllCodeStillSaysSomething() {
        #expect(ChatsListView.previewText("```text\nInvestigate the freeze\n```") == "Investigate the freeze")
    }

    @Test func nothingToSayIsNoLine() {
        #expect(ChatsListView.previewText(nil) == nil)
        #expect(ChatsListView.previewText("") == nil)
        #expect(ChatsListView.previewText(" \n") == nil)
        #expect(ChatsListView.previewText("![](shot.png)") == nil)
    }
}
