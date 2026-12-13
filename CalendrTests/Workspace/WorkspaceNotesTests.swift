import AppKit
import Testing
@testable import Calendr

@MainActor
struct WorkspaceNotesTests {
    @Test func pasteImageAndLinkWithoutReplacingNoteText() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let editor = WorkspaceNotesEditor(notes: "Read ", files: [])
        let image = try #require(NSImage(systemSymbolName: "book", accessibilityDescription: nil)?.tiffRepresentation)
        board.clearContents()
        board.setData(image, forType: .tiff)
        editor.editor.pasteContents(from: board)
        #expect(editor.changedFiles == [NoteFile(name: "Image.tiff", data: image)])
        #expect(editor.editor.string == "Read ")

        board.clearContents()
        board.setString("https://example.org", forType: .string)
        editor.editor.setSelectedRange(NSRange(location: 5, length: 0))
        editor.editor.pasteContents(from: board)
        #expect(editor.editor.string == "Read https://example.org")
        let link = editor.editor.textStorage?.attribute(.link, at: 5, effectiveRange: nil) as? URL
        #expect(link?.host == "example.org")
    }

    @Test func copiedFilesAreIndependentAndRespectCombinedLimit() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let urls = ["a.txt", "b.txt"].map { directory.appendingPathComponent($0) }
        for url in urls { try Data([0, 1]).write(to: url) }
        board.clearContents()
        #expect(board.writeObjects(urls as [NSURL]))
        #expect(throws: CocoaError.self) { try NoteFile.pasted(from: board, remaining: 3) }
        let files = try NoteFile.pasted(from: board, remaining: 4)
        try Data([2]).write(to: urls[0])
        #expect(files.map(\.name) == ["a.txt", "b.txt"])
        #expect(files.first?.data == Data([0, 1]))
    }

    @Test func sharedTaskFilesSurviveUnschedulingAndReopening() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("notes.sqlite")
        let date = Date(timeIntervalSinceReferenceDate: 123456)
        let store = try LocalWorkspaceStore(database: LocalDatabase(url: url), now: { date })
        let adapter = LocalWorkspaceDataAdapter(store: store)
        let task = try store.createTask(title: "Read")
        let first = try store.createTimeBlock(taskId: task.id, startDate: date, endDate: date + 600)
        let second = try store.createTimeBlock(taskId: task.id, startDate: date + 900, endDate: date + 1200)
        let block = try #require(adapter.timeBlock(id: first.id))
        let files = [NoteFile(name: "a.pdf", data: Data([0, 255]))]
        let edit = CalendarItemEdit(title: task.title, listId: task.collectionId, start: date,
                                    end: date + 600, notes: "Read this", alert: nil, files: files)
        try adapter.saveDetails(edit, for: .timeBlock(block))
        try store.deleteTimeBlock(id: first.id)
        let reopened = try LocalWorkspaceStore(database: LocalDatabase(url: url), now: { date })
        let next = LocalWorkspaceDataAdapter(store: reopened)
        let sibling = try #require(next.timeBlock(id: second.id))
        #expect(sibling.notes == "Read this")
        #expect(try next.noteFiles(for: .timeBlock(sibling)) == files)
        try reopened.deleteTask(id: task.id)
        #expect(try reopened.database.rows("SELECT count(*) FROM note_files") == ["0"])
    }

    @Test func deletingAndUndoingEventRestoresFilesThenAllowsClearing() throws {
        let date = Date(timeIntervalSinceReferenceDate: 123456)
        let store = try LocalWorkspaceStore(database: LocalDatabase(path: ":memory:"), now: { date })
        let adapter = LocalWorkspaceDataAdapter(store: store)
        let vm = WorkspaceViewModel(dataProvider: adapter,
                                    dateProvider: MockDateProvider(calendar: Calendar(identifier: .gregorian), now: date))
        let event = adapter.createEvent(title: "Meet", listId: nil, startDate: date, endDate: date + 600,
                                        isAllDay: false, notes: "Notes")
        let files = [NoteFile(name: "image.png", data: Data([3, 0, 1]))]
        try vm.updateCalendarItemDetails(.event(event), title: event.title, listId: event.listId,
                                         startDate: date, endDate: date + 600, notes: event.notes, files: files)
        vm.deleteCalendarItem(.event(event))
        #expect(try adapter.noteFiles(for: .event(event)).isEmpty)
        vm.undoManager.undo()
        #expect(try adapter.noteFiles(for: .event(event)) == files)
        try vm.updateCalendarItemDetails(.event(event), title: event.title, listId: event.listId,
                                         startDate: date, endDate: date + 600, notes: nil, files: [])
        #expect(try store.record(LocalEvent.self, event.id).notes == nil)
        #expect(try adapter.noteFiles(for: .event(event)).isEmpty)
    }
}
