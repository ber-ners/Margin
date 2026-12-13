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

    var thumbnail: NSImage {
        if let source = CGImageSourceCreateWithData(data as CFData, nil),
           let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 88
           ] as CFDictionary) {
            return NSImage(cgImage: image, size: .zero)
        }
        return NSWorkspace.shared.icon(for: UTType(filenameExtension: (name as NSString).pathExtension) ?? .data)
    }

    func show() throws {
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/") else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                               attributes: [.posixPermissions: 0o700])
        let url = folder.appendingPathComponent(name)
        try data.write(to: url, options: .atomic)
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

final class WorkspaceNotesTextView: NSTextView {
    var onFiles: ((NSPasteboard) throws -> Bool)?
    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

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

    override func didChangeText() {
        super.didChangeText()
        refreshLinks()
    }

    func refreshLinks() {
        guard let storage = textStorage else { return }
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
        let point = convert(event.locationInWindow, from: nil)
        if let manager = layoutManager, let container = textContainer, let storage = textStorage {
            let position = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
            let glyph = manager.glyphIndex(for: position, in: container)
            if glyph < manager.numberOfGlyphs,
               manager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container).contains(position),
               let url = storage.attribute(.link, at: manager.characterIndexForGlyph(at: glyph), effectiveRange: nil) as? URL {
                NSWorkspace.shared.open(url)
                return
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
    private(set) var changedFiles: [NoteFile]?
    var onResize: (() -> Void)?

    init(notes: String?, files: [NoteFile]) {
        super.init(frame: .zero)
        self.files = files
        orientation = .vertical
        alignment = .width
        spacing = 4
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .bezelBorder
        editor.isRichText = false
        editor.allowsUndo = true
        editor.font = .systemFont(ofSize: 12)
        editor.textContainerInset = NSSize(width: 4, height: 5)
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.autoresizingMask = [.width]
        editor.textContainer?.widthTracksTextView = true
        editor.string = notes ?? ""
        editor.refreshLinks()
        editor.onFiles = { [weak self] board in
            guard let self else { return false }
            let remaining = NoteFile.byteLimit - self.files.reduce(0) { $0 + $1.data.count }
            let added = try NoteFile.pasted(from: board, remaining: remaining)
            guard !added.isEmpty else { return false }
            self.files.append(contentsOf: added)
            self.updateFiles()
            return true
        }
        scroll.documentView = editor
        addArrangedSubview(scroll)
        scroll.heightAnchor.constraint(equalToConstant: 66).isActive = true
        strip.drawsBackground = false
        strip.hasHorizontalScroller = true
        strip.autohidesScrollers = true
        addArrangedSubview(strip)
        strip.heightAnchor.constraint(equalToConstant: 60).isActive = true
        renderFiles()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func updateFiles() {
        changedFiles = files
        renderFiles()
        onResize?()
    }

    private func renderFiles() {
        strip.isHidden = files.isEmpty
        let row = NSStackView()
        row.orientation = .horizontal
        row.spacing = 6
        for (index, file) in files.enumerated() {
            let open = NSButton(image: file.thumbnail, target: self, action: #selector(showFile))
            open.imageScaling = .scaleProportionallyUpOrDown
            open.isBordered = false
            open.tag = index
            open.toolTip = file.name
            open.setAccessibilityLabel(file.name)
            open.widthAnchor.constraint(equalToConstant: 42).isActive = true
            open.heightAnchor.constraint(equalToConstant: 42).isActive = true
            let remove = NSButton(image: NSImage(systemSymbolName: "xmark.circle.fill",
                                                 accessibilityDescription: Strings.Inbox.delete)!,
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
        do { try files[sender.tag].show() }
        catch { NSAlert(error: error).runModal() }
    }

    @objc private func removeFile(_ sender: NSButton) {
        files.remove(at: sender.tag)
        updateFiles()
    }
}
