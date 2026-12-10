import Foundation
import Testing
import NovaCore

@Test func noteDraftCommitsOnlyAfterTypingPauses() {
    let start = Date(timeIntervalSinceReferenceDate: 1000)
    var draft = NoteDraft("A")
    #expect(!draft.isDirty && !draft.commitDue(at: start))
    draft.edit("AB", at: start)
    draft.edit("ABC", at: start.addingTimeInterval(0.2))
    #expect(draft.isDirty)
    #expect(!draft.commitDue(at: start.addingTimeInterval(0.5)))
    #expect(draft.commitDue(at: start.addingTimeInterval(0.7)))
    #expect(draft.takeCommit() == "ABC")
    #expect(!draft.isDirty && draft.committed == "ABC")
    #expect(draft.takeCommit() == nil)
    // An edit back to the committed text needs no write.
    draft.edit("AB", at: start.addingTimeInterval(1))
    draft.edit("ABC", at: start.addingTimeInterval(1.1))
    #expect(!draft.commitDue(at: start.addingTimeInterval(5)))
}

@Test func noteDraftAdoptsOutsideChangesUnlessMidEdit() {
    let now = Date(timeIntervalSinceReferenceDate: 0)
    var draft = NoteDraft("A")
    // Our own commit echoing back is not an outside change.
    draft.edit("AB", at: now)
    _ = draft.takeCommit()
    let adopted1 = draft.receiveExternal("AB", focused: true)
    #expect(!adopted1)
    // Undo while not typing replaces the draft.
    let adopted2 = draft.receiveExternal("A", focused: true)
    #expect(adopted2)
    #expect(draft.text == "A" && !draft.isDirty)
    // Uncommitted typing in a focused editor wins; once unfocused the document wins.
    draft.edit("AX", at: now)
    let adopted3 = draft.receiveExternal("Z", focused: true)
    #expect(!adopted3)
    #expect(draft.text == "AX")
    let adopted4 = draft.receiveExternal("Z", focused: false)
    #expect(adopted4)
    #expect(draft.text == "Z" && draft.committed == "Z" && !draft.commitDue(at: now.addingTimeInterval(9)))
}
