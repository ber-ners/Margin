//
//  DigitFlipView.swift
//  Calendr
//
//  A flip-clock style character renderer for the date heading. Characters are
//  independent cells with stable identity; only cells whose glyph changed
//  rotate around the X axis. Unchanged digits and separators never move.
//

import AppKit
import QuartzCore

final class DigitFlipView: NSView {

    var font: NSFont = .systemFont(ofSize: 30, weight: .bold) {
        didSet { rebuildCells(preserveGlyphs: true) }
    }

    var textColor: NSColor = .labelColor {
        didSet {
            for cell in cells {
                cell.color = textColor
            }
        }
    }

    var stringValue: String = "" {
        didSet { applyValue(stringValue) }
    }

    private let runner = MotionRunner()
    private let instanceID = UUID()
    private var cells: [DigitCell] = []
    private var cellWidths: [CGFloat] = []

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.isGeometryFlipped = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        runner.cancelAll()
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: cellWidths.reduce(0, +), height: ceil(font.ascender + font.descender + 4))
    }

    override func layout() {
        super.layout()
        var x: CGFloat = 0
        for (index, cell) in cells.enumerated() {
            let width = index < cellWidths.count ? cellWidths[index] : cell.bounds.width
            cell.frame = NSRect(x: x, y: 0, width: width, height: bounds.height)
            x += width
        }
    }

    // MARK: - Value application

    private func applyValue(_ newValue: String) {
        let oldGlyphs = cells.map(\.glyph)
        let oldValue = oldGlyphs.joined()

        guard oldValue != newValue else { return }

        // Different length, first layout, or Reduce Motion: rebuild in place
        // with no animation. The visual result is byte-for-byte the same string.
        if oldGlyphs.count != Array(newValue).count || MarginMotion.reduceMotionEnabled {
            setGlyphs(Array(newValue).map(String.init))
            return
        }

        let forward = numericValue(newValue) >= numericValue(oldValue)
        for (index, character) in Array(newValue).enumerated() {
            let glyph = String(character)
            let cell = cells[index]
            guard cell.glyph != glyph else { continue }
            cell.flip(
                to: glyph,
                forward: forward,
                runner: runner,
                key: "\(instanceID.uuidString)-\(index)"
            )
        }
    }

    private func setGlyphs(_ glyphs: [String]) {
        for cell in cells {
            runner.cancel("\(instanceID.uuidString)-\(cells.firstIndex(where: { $0 === cell }) ?? 0)")
            cell.removeFromSuperview()
        }
        cells = glyphs.map { glyph in
            let cell = DigitCell(glyph: glyph, font: font, color: textColor)
            addSubview(cell)
            return cell
        }
        cellWidths = glyphs.map { width(for: $0) }
        invalidateIntrinsicContentSize()
        needsLayout = true
    }

    private func rebuildCells(preserveGlyphs: Bool) {
        let glyphs = preserveGlyphs ? cells.map(\.glyph) : Array(stringValue).map(String.init)
        setGlyphs(glyphs.isEmpty ? Array(stringValue).map(String.init) : glyphs)
    }

    private func width(for glyph: String) -> CGFloat {
        (glyph as NSString).size(withAttributes: [.font: font]).width
    }

    /// Used only to choose flip direction; stable across formatting changes.
    private func numericValue(_ text: String) -> Int64 {
        let digits = text.unicodeScalars.filter { $0.value >= 48 && $0.value <= 57 }
        guard !digits.isEmpty else { return 0 }
        return digits.reduce(Int64(0)) { $0 * 10 + Int64($1.value - 48) }
    }
}

// MARK: - One character cell

private final class DigitCell: NSView {

    var glyph: String {
        get { front.glyph }
        set {
            front.glyph = newValue
            flipView?.removeFromSuperview()
            flipView = nil
        }
    }

    var font: NSFont {
        didSet {
            front.font = font
            flipView?.font = font
        }
    }

    var color: NSColor {
        didSet {
            front.color = color
            flipView?.color = color
        }
    }

    private let front = GlyphView()
    private var flipView: GlyphView?

    override var isFlipped: Bool { true }

    init(glyph: String, font: NSFont, color: NSColor) {
        self.font = font
        self.color = color
        super.init(frame: .zero)
        wantsLayer = true
        layer?.isGeometryFlipped = true
        layer?.masksToBounds = true

        // Perspective lives on the cell so it applies to its glyph sublayers.
        var perspective = CATransform3DIdentity
        perspective.m34 = CGFloat(-1.0 / 600.0)
        layer?.sublayerTransform = perspective

        front.glyph = glyph
        front.font = font
        front.color = color
        addSubview(front)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        front.frame = bounds
        flipView?.frame = bounds
    }

    func flip(
        to newGlyph: String,
        forward: Bool,
        runner: MotionRunner,
        key: String
    ) {
        guard newGlyph != glyph else { return }

        // Retarget: remove a half-finished incoming glyph and continue from the
        // angle at which the currently visible glyph was actually rendered.
        flipView?.removeFromSuperview()
        let incoming = GlyphView()
        incoming.glyph = newGlyph
        incoming.font = font
        incoming.color = color
        incoming.frame = bounds
        addSubview(incoming)
        flipView = incoming

        let direction: CGFloat = forward ? 1 : -1
        let startingAngle = Self.angle(of: front.layer?.presentation()?.transform)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        front.layer?.transform = Self.rotation(startingAngle)
        front.layer?.opacity = 1
        incoming.layer?.transform = Self.rotation(-direction * .pi / 2)
        incoming.layer?.opacity = 0
        CATransaction.commit()

        runner.run(key, timing: MarginMotion.digitFlip, update: { [weak self] progress in
            guard let self else { return }
            let firstFraction = CGFloat(MarginMotion.digitFlipFirstPhase / MarginMotion.digitFlip.duration)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            if progress <= firstFraction {
                let q = MarginMotion.easeInCubic(min(1, progress / firstFraction))
                front.layer?.transform = Self.rotation(startingAngle + (direction * .pi / 2) * q)
                front.layer?.opacity = Float(1 - q)
                incoming.layer?.opacity = 0
            } else {
                let q = MarginMotion.easeOutCubic(min(1, (progress - firstFraction) / (1 - firstFraction)))
                incoming.layer?.transform = Self.rotation(-direction * .pi / 2 * (1 - q))
                incoming.layer?.opacity = Float(q)
                front.layer?.opacity = 0
            }
            CATransaction.commit()
        }, completion: { [weak self] in
            guard let self else { return }
            incoming.removeFromSuperview()
            if flipView === incoming { flipView = nil }
            front.glyph = newGlyph
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            front.layer?.transform = CATransform3DIdentity
            front.layer?.opacity = 1
            CATransaction.commit()
        })
    }

    private static func rotation(_ angle: CGFloat) -> CATransform3D {
        CATransform3DRotate(CATransform3DIdentity, angle, 1, 0, 0)
    }

    private static func angle(of transform: CATransform3D?) -> CGFloat {
        guard let transform else { return 0 }
        let value = CGFloat(transform.m12)
        return asin(min(1, max(-1, value)))
    }
}

// MARK: - Glyph drawing

private final class GlyphView: NSView {

    var glyph: String = "" {
        didSet { needsDisplay = true }
    }

    var font: NSFont = .systemFont(ofSize: 30, weight: .bold) {
        didSet { needsDisplay = true }
    }

    var color: NSColor = .labelColor {
        didSet { needsDisplay = true }
    }

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !glyph.isEmpty else { return }
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color
        ]
        let size = (glyph as NSString).size(withAttributes: attributes)
        let origin = NSPoint(
            x: (bounds.width - size.width) / 2,
            y: (bounds.height - size.height) / 2
        )
        (glyph as NSString).draw(at: origin, withAttributes: attributes)
    }
}
