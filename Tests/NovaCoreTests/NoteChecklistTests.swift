import Testing
import NovaCore

@Test func noteChecklistReadsDoneOpenAndPlainLines() {
    let lines = NoteChecklist.parse("Bugün\n- [x] Tasarım\n  - [ ] Yürüyüş\n- Su iç\n\n- [X] Kahve\n-   \nNot")
    #expect(lines == [
        .init(mark: .text, text: "Bugün"),
        .init(mark: .done, text: "Tasarım"),
        .init(mark: .open, text: "Yürüyüş"),
        .init(mark: .open, text: "Su iç"),
        .init(mark: .done, text: "Kahve"),
        .init(mark: .text, text: "Not")
    ])
}

@Test func noteChecklistTreatsOnlyLeadingMarkersAsItems() {
    #expect(NoteChecklist.parse("well-known") == [.init(mark: .text, text: "well-known")])
    #expect(NoteChecklist.parse("") == [])
}

@Test func noteChecklistTogglesOnlyTheTappedItem() {
    let note = "Bugün\n- [x] Tasarım\n  - [ ] Yürüyüş\n\n- Su iç\r\n• Çay"
    #expect(NoteChecklist.toggling(line: 1, in: note) == "Bugün\n- [ ] Tasarım\n  - [ ] Yürüyüş\n\n- Su iç\r\n• Çay")
    #expect(NoteChecklist.toggling(line: 2, in: note) == "Bugün\n- [x] Tasarım\n  - [x] Yürüyüş\n\n- Su iç\r\n• Çay")
    // Bare markers become checkboxes; the blank line does not count as an item.
    #expect(NoteChecklist.toggling(line: 3, in: note) == "Bugün\n- [x] Tasarım\n  - [ ] Yürüyüş\n\n- [x] Su iç\r\n• Çay")
    #expect(NoteChecklist.toggling(line: 4, in: note) == "Bugün\n- [x] Tasarım\n  - [ ] Yürüyüş\n\n- Su iç\r\n- [x] Çay")
    #expect(NoteChecklist.toggling(line: 0, in: "- [X] A") == "- [ ] A")
}

@Test func noteChecklistToggleRoundTripsAndRejectsHeadings() {
    let note = "Liste\n- [ ] A\n-   \n- [ ] B"
    let once = NoteChecklist.toggling(line: 2, in: note)
    #expect(once == "Liste\n- [ ] A\n-   \n- [x] B")
    #expect(once.flatMap { NoteChecklist.toggling(line: 2, in: $0) } == note)
    #expect(once.map(NoteChecklist.parse)?[2] == .init(mark: .done, text: "B"))
    #expect(NoteChecklist.toggling(line: 0, in: note) == nil)
    #expect(NoteChecklist.toggling(line: 3, in: note) == nil)
    #expect(NoteChecklist.toggling(line: -1, in: note) == nil)
    #expect(NoteChecklist.toggling(line: 0, in: "") == nil)
}
