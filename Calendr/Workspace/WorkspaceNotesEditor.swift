import AppKit
import ImageIO
import UniformTypeIdentifiers

extension NoteFile {
    static func pasted(from board: NSPasteboard, remaining: Int) throws -> [NoteFile] {
        let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        if !urls.isEmpty {
            var budget = remaining
            return try urls.map { url in
                let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey])
                guard info.isRegularFile == true, info.isSymbolicLink != true else {
                    throw CocoaError(.fileReadUnsupportedScheme)
                }
                guard let size = info.fileSize, size <= budget else { throw CocoaError(.fileReadTooLarge) }
                let data = try Data(contentsOf: url)
                guard data.count <= budget else { throw CocoaError(.fileReadTooLarge) }
                budget -= data.count
                return NoteFile(name: url.lastPathComponent, data: data)
            }
        }
        for (type, name) in [(NSPasteboard.PasteboardType.png, "Image.png"),
                             (.init("public.jpeg"), "Image.jpg"), (.tiff, "Image.tiff"), (.pdf, "Document.pdf")] {
            if let data = board.data(forType: type) {
                guard data.count <= remaining else { throw CocoaError(.fileReadTooLarge) }
                return [NoteFile(name: name, data: data)]
            }
        }
        return []
    }

    func preview(maxPixels: Int) -> NSImage? {
        guard let type = UTType(filenameExtension: (name as NSString).pathExtension),
              type.conforms(to: .image) else { return nil }
        if let source = CGImageSourceCreateWithData(data as CFData, nil),
           let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixels
           ] as CFDictionary) {
            return NSImage(cgImage: image, size: .zero)
        }
        return nil
    }

    var fileIcon: NSImage {
        NSWorkspace.shared.icon(for: UTType(filenameExtension: (name as NSString).pathExtension) ?? .data)
    }

    // Opening Preview or Finder resigns the inspector's key window immediately.
    // Keep temporary copies available until the application exits.
    private static let previewRoot = FileManager.default.temporaryDirectory
        .appendingPathComponent("MarginPreviews-\(UUID().uuidString)", isDirectory: true)

    static func removeTemporaryPreviews() {
        try? FileManager.default.removeItem(at: previewRoot)
    }

    func show() throws {
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\0") else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        let folder = Self.previewRoot.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                               attributes: [.posixPermissions: 0o700])
        let url = folder.appendingPathComponent(name)
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
        // Open only documents supported by Preview. Never launch arbitrary pasted files.
        if let type = UTType(filenameExtension: url.pathExtension), type.conforms(to: .image) || type == .pdf,
           let preview = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Preview") {
            NSWorkspace.shared.open([url], withApplicationAt: preview, configuration: .init()) { _, error in
                if error != nil { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }
}

private final class NoteImageAttachment: NSTextAttachment {
    var file: NoteFile?

    static func make(_ file: NoteFile) -> NSAttributedString? {
        guard let image = file.preview(maxPixels: 512), image.size.width > 0, image.size.height > 0 else { return nil }
        let scale = min(1, 228 / image.size.width, 142 / image.size.height)
        image.size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
        let attachment = NoteImageAttachment()
        attachment.file = file
        attachment.image = image
        attachment.bounds = NSRect(origin: .zero, size: image.size)
        attachment.attachmentCell = NSTextAttachmentCell(imageCell: image)
        return NSAttributedString(attachment: attachment)
    }
}

final class WorkspaceNotesTextView: NSTextView {
    private let notesUndoManager = UndoManager()
    var onEdit: (() -> Void)?
    var onFiles: ((NSPasteboard) throws -> Bool)?
    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    override var undoManager: UndoManager? { notesUndoManager }

    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] {
        super.readablePasteboardTypes + [.fileURL, .png, .tiff, .init("public.jpeg"), .pdf, .URL]
    }

    override func paste(_ sender: Any?) {
        pasteContents(from: .general)
    }

    func pasteContents(from board: NSPasteboard) {
        do {
            if try onFiles?(board) == true { return }
            if let text = board.string(forType: .URL) ?? board.string(forType: .string) {
                insertText(text, replacementRange: selectedRange())
                refreshLinks()
            } else {
                NSSound.beep()
            }
        } catch {
            let alert = NSAlert(error: error)
            if (error as? CocoaError)?.code == .fileReadTooLarge {
                alert.messageText = Strings.Workspace.notesLimit
                alert.informativeText = ""
            }
            alert.runModal()
        }
    }

    private var linkDetectionTimer: Timer?

    deinit {
        linkDetectionTimer?.invalidate()
    }

    override func didChangeText() {
        super.didChangeText()
        // Full-note NSDataDetector scans are expensive; coalesce keystrokes.
        linkDetectionTimer?.invalidate()
        linkDetectionTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: false) { [weak self] _ in
            self?.refreshLinks()
        }
        onEdit?()
    }

    func refreshLinks() {
        guard !hasMarkedText(), let storage = textStorage else { return }
        let range = NSRange(location: 0, length: storage.length)
        storage.beginEditing()
        storage.removeAttribute(.link, range: range)
        for match in Self.detector?.matches(in: string, range: range) ?? [] {
            if let url = match.url, ["https", "http"].contains(url.scheme?.lowercased()) {
                storage.addAttribute(.link, value: url, range: match.range)
            }
        }
        storage.endEditing()
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        // Transfer focus from the title field even when an inline attachment
        // handles the click before NSTextView gets to process it.
        if let window, window.firstResponder !== self {
            window.makeFirstResponder(self)
        }
        let point = convert(event.locationInWindow, from: nil)
        if let manager = layoutManager, let container = textContainer, let storage = textStorage {
            let position = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
            let glyph = manager.glyphIndex(for: position, in: container)
            if glyph < manager.numberOfGlyphs,
               manager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container).contains(position) {
                let index = manager.characterIndexForGlyph(at: glyph)
                if let attachment = storage.attribute(.attachment, at: index, effectiveRange: nil) as? NoteImageAttachment {
                    setSelectedRange(NSRange(location: index, length: 1))
                    if event.clickCount == 2 {
                        do { try attachment.file?.show() }
                        catch { NSAlert(error: error).runModal() }
                    }
                    return
                }
                if let url = storage.attribute(.link, at: index, effectiveRange: nil) as? URL {
                    NSWorkspace.shared.open(url)
                    return
                }
            }
        }
        super.mouseDown(with: event)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if string.isEmpty {
            (Strings.Workspace.notesPlaceholder as NSString).draw(at: NSPoint(x: 9, y: 6), withAttributes: [
                .font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.placeholderTextColor
            ])
        }
    }
}

final class WorkspaceNotesEditor: NSStackView {
    let editor = WorkspaceNotesTextView(frame: NSRect(x: 0, y: 0, width: 272, height: 64))
    private let strip = NSScrollView()
    private var files: [NoteFile] = []
    private let original: [NoteFile]
    private var editorHeight: NSLayoutConstraint?

    // Keep the ordinary notes column readable by all other workspace surfaces.
    private var document: (text: String, files: [NoteFile]) {
        let text = NSMutableString()
        var images: [NoteFile] = []
        if let storage = editor.textStorage {
            let source = storage.string as NSString
            storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
                if var file = (value as? NoteImageAttachment)?.file {
                    file.textOffset = text.length
                    images.append(file)
                } else {
                    text.append(source.substring(with: range))
                }
            }
        }
        return (text as String, images + files)
    }

    var plainNotes: String {
        let value = document
        return value.files.contains { $0.textOffset != nil }
            ? value.text : value.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var changedFiles: [NoteFile]? {
        let current = document.files
        return current == original ? nil : current
    }
    var onResize: (() -> Void)?

    init(notes: String?, files: [NoteFile]) {
        original = files
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .width
        spacing = 4
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .bezelBorder
        editor.isRichText = true
        editor.importsGraphics = false
        editor.textColor = .textColor
        editor.isAutomaticLinkDetectionEnabled = false
        editor.allowsUndo = true
        editor.font = .systemFont(ofSize: 12)
        editor.textContainerInset = NSSize(width: 4, height: 5)
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.autoresizingMask = [.width]
        editor.textContainer?.widthTracksTextView = true
        let text = notes ?? ""
        editor.string = text
        let length = text.utf16.count
        // Insert from the end so legacy attachments without an offset (which
        // belong at the end) cannot shift explicit offsets out of order.
        let source = text as NSString
        var images: [(offset: Int, index: Int, content: NSAttributedString)] = []
        for (index, file) in files.enumerated() {
            guard let image = NoteImageAttachment.make(file) else {
                // Documents stay in their saved order, independent of inline image positions.
                self.files.append(file)
                continue
            }
            var offset = max(0, min(length, file.textOffset ?? length))
            if offset < length {
                // Another editor may have changed the text without moving the attachments.
                offset = source.rangeOfComposedCharacterSequence(at: offset).location
            }
            images.append((offset, index, image))
        }
        for image in images.sorted(by: { ($0.offset, $0.index) > ($1.offset, $1.index) }) {
            editor.textStorage?.insert(image.content, at: image.offset)
        }
        editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
        editor.onEdit = { [weak self] in
            guard let self else { return }
            let previousHeight = self.editorHeight?.constant
            self.resizeEditor()
            if previousHeight != self.editorHeight?.constant { self.onResize?() }
        }
        editor.refreshLinks()
        editor.onFiles = { [weak self] board in
            guard let self else { return false }
            let remaining = NoteFile.byteLimit - self.document.files.reduce(0) { $0 + $1.data.count }
            let added = try NoteFile.pasted(from: board, remaining: remaining)
            guard !added.isEmpty else { return false }
            let content = NSMutableAttributedString()
            for file in added {
                if let image = NoteImageAttachment.make(file) {
                    content.append(image)
                } else {
                    self.files.append(file)
                }
            }
            if content.length > 0 {
                self.editor.insertText(content, replacementRange: self.editor.selectedRange())
                self.editor.scrollRangeToVisible(self.editor.selectedRange())
            }
            self.renderFiles()
            self.onResize?()
            return true
        }
        scroll.documentView = editor
        addArrangedSubview(scroll)
        editorHeight = scroll.heightAnchor.constraint(equalToConstant: 66)
        editorHeight?.isActive = true
        strip.drawsBackground = false
        strip.hasHorizontalScroller = true
        strip.autohidesScrollers = true
        addArrangedSubview(strip)
        strip.heightAnchor.constraint(equalToConstant: 60).isActive = true
        renderFiles()
        resizeEditor()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func resizeEditor() {
        let hasImages = editor.textStorage?.containsAttachments == true
        editorHeight?.constant = hasImages ? 184 : 66
    }

    private func renderFiles() {
        strip.isHidden = files.isEmpty
        let row = NSStackView()
        row.orientation = .horizontal
        row.spacing = 6
        for (index, file) in files.enumerated() {
            let open = NSButton(image: file.fileIcon, target: self, action: #selector(showFile))
            open.imageScaling = .scaleProportionallyUpOrDown
            open.isBordered = false
            open.tag = index
            open.toolTip = file.name
            open.setAccessibilityLabel(file.name)
            open.widthAnchor.constraint(equalToConstant: 42).isActive = true
            open.heightAnchor.constraint(equalToConstant: 42).isActive = true
            let remove = NSButton(image: NSImage(systemSymbolName: "xmark.circle.fill",
                                                 accessibilityDescription: Strings.Inbox.delete)
                                  ?? NSImage(systemSymbolName: "xmark", accessibilityDescription: Strings.Inbox.delete)
                                  ?? NSImage(),
                                  target: self, action: #selector(removeFile))
            remove.isBordered = false
            remove.tag = index
            remove.toolTip = Strings.Inbox.delete
            let label = NSTextField(labelWithString: file.name)
            label.lineBreakMode = .byTruncatingMiddle
            label.font = .systemFont(ofSize: 11)
            label.textColor = .secondaryLabelColor
            label.toolTip = file.name
            label.widthAnchor.constraint(lessThanOrEqualToConstant: 96).isActive = true
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let group = NSStackView(views: [open, label, remove])
            group.spacing = 4
            row.addArrangedSubview(group)
        }
        row.frame.size = row.fittingSize
        row.layoutSubtreeIfNeeded()
        strip.documentView = row
        if let last = row.arrangedSubviews.last { last.scrollToVisible(last.bounds) }
    }

    @objc private func showFile(_ sender: NSButton) {
        guard let file = files[safe: sender.tag] else { return }
        do { try file.show() }
        catch { NSAlert(error: error).runModal() }
    }

    @objc private func removeFile(_ sender: NSButton) {
        guard files.indices.contains(sender.tag) else { return }
        files.remove(at: sender.tag)
        renderFiles()
        onResize?()
    }
}
