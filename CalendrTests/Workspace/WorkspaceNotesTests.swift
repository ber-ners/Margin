import AppKit
import Testing
@testable import Calendr

@MainActor
struct WorkspaceNotesTests {
    @Test func timelineRetriesMissingFilesAndSharesOnlyVisibleTaskPreviews() throws {
        let calendar = Calendar.gregorian.with(timeZone: .utc)
        let day = Date.make(year: 2026, month: 12, day: 15)
        let next = Date.make(year: 2026, month: 12, day: 16)
        let provider = InMemoryWorkspaceDataProvider()
        let task = try provider.tryCreateTask(title: "Plan", listId: nil, dueDate: nil)
        let items: [WorkspaceCalendarItem] = try [0, 3600].map { offset in
            let start = day.addingTimeInterval(TimeInterval(offset))
            return .timeBlock(try provider.tryCreateTimeBlock(taskId: task.id, startDate: start, endDate: start + 1800))
        }
        let canvas = TimelineCanvasView(frame: .zero)
        var reads = 0
        func prepare(_ date: Date) {
            canvas.prepareNoteImages(for: items, dates: [date], calendar: calendar) { _ in
                reads += 1
                return reads == 1 ? nil : []
            }
        }
        prepare(day)
        #expect(canvas.noteImages.isEmpty)
        prepare(day)
        prepare(day)
        #expect(reads == 2)
        #expect(canvas.noteImages.count == 1)
        canvas.clearNoteImages()
        #expect(canvas.noteImages.isEmpty)
        prepare(day)
        #expect(reads == 3)
        prepare(next)
        #expect(canvas.noteImages.isEmpty)
    }

    @Test(arguments: [22, 28, 58, 120])
    func calendarNotesRenderImagesAtDifferentCardHeights(_ height: Int) throws {
        let date = Date(timeIntervalSinceReferenceDate: 123456)
        let event = WorkspaceCalendarEventItem(id: UUID(), listId: UUID(), title: "Meet",
                                              startDate: date, endDate: date + 1800, isAllDay: false,
                                              notes: height == 28 ? nil : "Notes")
        let item = WorkspaceCalendarItem.event(event)
        let canvas = TimelineCanvasView(frame: CGRect(x: 0, y: 0, width: 280, height: 160))
        let card = CGRect(x: 90, y: 10, width: 154, height: CGFloat(height))
        canvas.renderOrder = [item.id]
        canvas.renderedItems[item.id] = item
        canvas.displayedFrames[item.id] = card
        canvas.noteImages[.event(event.id)] = [NSImage(size: NSSize(width: 60, height: 30), flipped: false) { rect in
            NSColor.magenta.setFill()
            rect.fill()
            return true
        }]
        let bitmap = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 280, pixelsHigh: 160, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = try #require(NSGraphicsContext(bitmapImageRep: bitmap))
        canvas.render(in: canvas.bounds)
        let x = height < 90 ? Int(card.maxX) - 10 : Int(card.minX) + 20
        let y = height < 90 ? Int(card.midY) : Int(card.minY) + 47
        let pixel = try #require(bitmap.colorAt(x: x, y: 159 - y)?.usingColorSpace(.deviceRGB))
        #expect(pixel.redComponent > 0.9 && pixel.greenComponent < 0.1 && pixel.blueComponent > 0.9)
    }

    @Test func emptyCardNotesAcceptClicksAndText() throws {
        let date = Date(timeIntervalSinceReferenceDate: 123456)
        let list = WorkspaceListItem(id: UUID(), title: "List", colorHex: "#000000", sortOrder: 0, isDefault: true)
        let event = WorkspaceCalendarEventItem(id: UUID(), listId: list.id, title: "Meet",
                                              startDate: date, endDate: date + 600, isAllDay: false, alertOffset: -300)
        var saved: String?
        let inspector = CalendarItemInspectorViewController(
            item: .event(event), files: [], lists: [list], calendar: Calendar(identifier: .gregorian),
            onSave: { _, _, _, _, notes, alert, _ in
                saved = notes
                #expect(alert == event.alertOffset)
            }, onDelete: {}
        )
        let window = CalendarInspectorPanel()
        defer { window.close() }
        let visible = NSRect(x: -1200, y: 30, width: 1200, height: 700)
        let anchor = NSRect(x: -1190, y: 40, width: 130, height: 30)
        window.configure(inspector, anchor: anchor, visible: visible)
        #expect(window.canBecomeKey)
        #expect(visible.contains(window.frame))
        #expect(window.frame.minX > anchor.maxX)
        let view = inspector.view
        view.layoutSubtreeIfNeeded()
        let stack = try #require(view.subviews.first as? NSStackView)
        let notes = try #require(stack.arrangedSubviews.compactMap { $0 as? WorkspaceNotesEditor }.first)
        let editor = notes.editor
        let clip = try #require(editor.enclosingScrollView?.contentView)
        #expect(editor.visibleRect.height >= 50)
        let point = NSPoint(x: clip.bounds.midX, y: clip.bounds.midY)
        #expect(view.hitTest(clip.convert(point, to: view.superview)) === editor)
        let title = try #require(stack.arrangedSubviews.compactMap { $0 as? NSTextField }.last)
        #expect(window.makeFirstResponder(title))
        func mouse(_ type: NSEvent.EventType) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(
                with: type, location: clip.convert(point, to: nil),
                modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                eventNumber: 1, clickCount: 1, pressure: 1
            ))
        }
        NSApp.postEvent(try mouse(.leftMouseUp), atStart: true)
        editor.mouseDown(with: try mouse(.leftMouseDown))
        #expect(window.firstResponder === editor)
        let responder = try #require(window.firstResponder as? NSTextView)
        let enter = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "\r",
            charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36
        ))
        responder.setMarkedText("huiyi", selectedRange: NSRange(location: 5, length: 0),
                                replacementRange: responder.selectedRange())
        notes.editor.refreshLinks()
        #expect(responder.hasMarkedText())
        #expect(!view.performKeyEquivalent(with: enter))
        #expect(saved == nil)
        responder.insertText("会议", replacementRange: responder.markedRange())
        #expect(!responder.hasMarkedText())
        #expect(!view.performKeyEquivalent(with: enter))
        responder.keyDown(with: enter)
        #expect(saved == nil)
        responder.insertText("记录", replacementRange: responder.selectedRange())
        let actions = try #require(stack.arrangedSubviews.last as? NSStackView)
        let save = try #require(actions.arrangedSubviews.last as? NSButton)
        #expect(save.keyEquivalentModifierMask == .command)
        let saveShortcut = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "\r",
            charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36
        ))
        #expect(view.performKeyEquivalent(with: saveShortcut))
        #expect(saved == "会议\n记录")

        let initialHeight = window.frame.height
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let image = try #require(NSImage(systemSymbolName: "book", accessibilityDescription: nil)?.tiffRepresentation)
        board.setData(image, forType: .tiff)
        editor.pasteContents(from: board)
        #expect(window.frame.height > initialHeight)
        #expect(visible.contains(window.frame))
        #expect(window.firstResponder === editor)
    }

    @Test func pasteImageAndLinkWithoutReplacingNoteText() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let editor = WorkspaceNotesEditor(notes: "Read ", files: [])
        let image = try #require(NSImage(systemSymbolName: "book", accessibilityDescription: nil)?.tiffRepresentation)
        board.clearContents()
        board.setData(image, forType: .tiff)
        editor.editor.pasteContents(from: board)
        #expect(editor.changedFiles == [NoteFile(name: "Image.tiff", data: image, textOffset: 5)])
        #expect(editor.plainNotes == "Read ")
        #expect(editor.editor.textStorage?.containsAttachments == true)

        board.clearContents()
        board.setString("https://example.org", forType: .string)
        editor.editor.setSelectedRange(NSRange(location: 5, length: 0))
        editor.editor.pasteContents(from: board)
        #expect(editor.plainNotes == "Read https://example.org")
        let link = editor.editor.textStorage?.attribute(.link, at: 5, effectiveRange: nil) as? URL
        #expect(link?.host == "example.org")
    }

    @Test func inlineImagePreservesPositionAcrossReopenAndDeletion() throws {
        let data = try #require(NSImage(systemSymbolName: "book", accessibilityDescription: nil)?.tiffRepresentation)
        let file = NoteFile(name: "Image.tiff", data: data, textOffset: 3)
        let editor = WorkspaceNotesEditor(notes: "中📌文", files: [file])
        #expect(editor.editor.string == "中📌\u{FFFC}文")
        #expect(editor.changedFiles == nil)
        editor.editor.insertText("A", replacementRange: NSRange(location: 0, length: 0))
        let files = try #require(editor.changedFiles)
        #expect(files.first?.textOffset == 4)
        let reopened = WorkspaceNotesEditor(notes: editor.plainNotes, files: files)
        #expect(reopened.editor.string == "A中📌\u{FFFC}文")
        reopened.editor.setSelectedRange(NSRange(location: 4, length: 1))
        reopened.editor.deleteBackward(nil)
        #expect(reopened.plainNotes == "A中📌文")
        #expect(reopened.changedFiles == [])
    }

    @Test func openingNotesPreservesDocumentOrderAndRepairsSplitEmojiOffsets() throws {
        let documents = ["First.pdf", "Second.pdf"].map { NoteFile(name: $0, data: Data([1])) }
        let unchanged = WorkspaceNotesEditor(notes: "Notes", files: documents)
        #expect(unchanged.changedFiles == nil)

        let data = try #require(NSImage(systemSymbolName: "book", accessibilityDescription: nil)?.tiffRepresentation)
        let image = NoteFile(name: "Book.tiff", data: data, textOffset: 2)
        let repaired = WorkspaceNotesEditor(notes: "中📌文", files: [image] + documents)
        #expect(repaired.plainNotes == "中📌文")
        #expect(repaired.editor.string == "中\u{FFFC}📌文")
        #expect(repaired.changedFiles?.first?.textOffset == 1)
        #expect(repaired.changedFiles?.map(\.name) == ["Book.tiff", "First.pdf", "Second.pdf"])
    }

    @Test func legacyImagesAppearAfterTextAndDocumentsStaySeparate() throws {
        let data = try #require(NSImage(systemSymbolName: "book", accessibilityDescription: nil)?.tiffRepresentation)
        let image = NoteFile(name: "Image.tiff", data: data)
        let document = NoteFile(name: "Paper.pdf", data: Data([0]))
        let editor = WorkspaceNotesEditor(notes: "Before", files: [image, document])
        #expect(editor.editor.string == "Before\u{FFFC}")
        #expect(editor.plainNotes == "Before")
        #expect(editor.changedFiles?.last == document)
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
                                    dateProvider: MockDateProvider(calendar: Calendar(identifier: .gregorian).with(timeZone: .utc), now: date))
        let event = try adapter.tryCreateEvent(title: "Meet", listId: nil, startDate: date, endDate: date + 600,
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
