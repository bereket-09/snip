import AppKit
import Carbon.HIToolbox
import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI
import UniformTypeIdentifiers
import os

let snipLog = Logger(subsystem: "app.snip.Snip", category: "capture")

// Snip: a FastStone-style "capture a region, mark it up, copy or save" tool.
// The region picker is macOS's own (`screencapture -i`: drag a region, Space for
// a window, Esc to cancel); everything after that is ours.

// MARK: - Capture

@MainActor
enum Snip {
    private static var capturing = false

    static func capture() {
        snipLog.notice("capture requested (busy: \(capturing), screen access: \(CGPreflightScreenCaptureAccess()))")
        guard !capturing else { return }
        guard ensureScreenAccess() else { return }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("snip-\(UUID().uuidString).png")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        // -i interactive (region, or Space for a window) · -o no window shadow · -x no sound
        p.arguments = ["-i", "-o", "-x", url.path]
        p.terminationHandler = { proc in
            snipLog.notice("screencapture exited \(proc.terminationStatus), file: \(FileManager.default.fileExists(atPath: url.path))")
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    capturing = false
                    finish(url)
                }
            }
        }
        do {
            capturing = true
            try p.run()
        } catch {
            capturing = false
            NSSound.beep()
        }
    }

    /// Opens the editor on a captured file, then deletes it. No file means the user pressed Esc.
    static func finish(_ url: URL, deleteAfter: Bool = true) {
        defer { if deleteAfter { try? FileManager.default.removeItem(at: url) } }
        guard let img = NSImage(contentsOf: url) else { return }
        edit(img)
    }

    static func edit(_ img: NSImage) {
        guard let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { NSSound.beep(); return }
        SnipEditorController.show(cg, pointSize: img.size)
    }

    /// Annotate an existing image file.
    static func openImage() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        for url in panel.urls { if let img = NSImage(contentsOf: url) { edit(img) } }
    }

    /// Annotate whatever image is on the clipboard (e.g. after a plain ⌃⇧⌘4).
    static func fromClipboard() {
        guard let img = NSImage(pasteboard: NSPasteboard.general) else {
            let a = NSAlert()
            a.messageText = "No image on the clipboard"
            a.informativeText = "Copy a screenshot or image first, then choose Annotate Clipboard."
            NSApp.activate(ignoringOtherApps: true)
            a.runModal()
            return
        }
        edit(img)
    }

    /// Without Screen Recording permission `screencapture` only sees the wallpaper.
    private static func ensureScreenAccess() -> Bool {
        if CGPreflightScreenCaptureAccess() { return true }
        // Adds Snip to the Screen Recording list (and shows macOS's own prompt the first time).
        CGRequestScreenCaptureAccess()
        if CGPreflightScreenCaptureAccess() { return true }
        // Never fail silently: say what's missing and take the user straight there.
        let a = NSAlert()
        a.icon = NSImage(systemSymbolName: "record.circle", accessibilityDescription: nil)
        a.messageText = "Snip needs Screen Recording permission"
        a.informativeText = """
        1. Click Open System Settings.
        2. Turn on Snip under Screen & System Audio Recording.
        3. Choose Quit & Reopen when macOS asks (or quit Snip from its menu bar icon and open it again).

        Then press \(SnipHotKey.label) again.
        """
        NSApp.activate(ignoringOtherApps: true)
        a.addButton(withTitle: "Open System Settings")
        a.addButton(withTitle: "Cancel")
        if a.runModal() == .alertFirstButtonReturn,
           let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(u)
        }
        return false
    }
}

/// ⌥⇧⌘4 from any app — "⇧⌘4, but with markup".
enum SnipHotKey {
    nonisolated(unsafe) private static var ref: EventHotKeyRef?
    static let label = "⌥⇧⌘4"

    static func register() {
        guard ref == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            snipLog.notice("hotkey pressed")
            DispatchQueue.main.async { MainActor.assumeIsolated { Snip.capture() } }
            return noErr
        }, 1, &spec, nil, nil)
        let id = EventHotKeyID(signature: OSType(0x5444_5350), id: 1)  // 'TDSP'
        let err = RegisterEventHotKey(UInt32(kVK_ANSI_4), UInt32(cmdKey | optionKey | shiftKey), id,
                                      GetApplicationEventTarget(), 0, &ref)
        snipLog.notice("hotkey \(label) registered: \(err == noErr) (\(err))")
    }
}

// MARK: - Model

enum SnipTool: String, CaseIterable, Identifiable {
    case select, arrow, rect, ellipse, line, marker, text, step, pixelate, crop
    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .select: "cursorarrow"
        case .arrow: "arrow.up.right"
        case .rect: "rectangle"
        case .ellipse: "circle"
        case .line: "line.diagonal"
        case .marker: "highlighter"
        case .text: "textformat"
        case .step: "1.circle"
        case .pixelate: "checkerboard.rectangle"
        case .crop: "crop"
        }
    }

    var label: String {
        switch self {
        case .select: "Select & Move"
        case .arrow: "Arrow"
        case .rect: "Box"
        case .ellipse: "Ellipse"
        case .line: "Line"
        case .marker: "Highlight"
        case .text: "Text"
        case .step: "Step Number"
        case .pixelate: "Blur / Redact"
        case .crop: "Crop"
        }
    }

    var key: String {
        switch self {
        case .select: "v"
        case .arrow: "a"
        case .rect: "r"
        case .ellipse: "o"
        case .line: "l"
        case .marker: "h"
        case .text: "t"
        case .step: "n"
        case .pixelate: "b"
        case .crop: "c"
        }
    }
}

enum SnipPalette {
    struct Swatch { let name: String; let color: Color; let light: Bool }
    static let swatches: [Swatch] = [
        Swatch(name: "Red", color: Color(red: 1.00, green: 0.23, blue: 0.19), light: false),
        Swatch(name: "Orange", color: Color(red: 1.00, green: 0.58, blue: 0.00), light: true),
        Swatch(name: "Yellow", color: Color(red: 1.00, green: 0.84, blue: 0.04), light: true),
        Swatch(name: "Green", color: Color(red: 0.20, green: 0.78, blue: 0.35), light: true),
        Swatch(name: "Blue", color: Color(red: 0.04, green: 0.52, blue: 1.00), light: false),
        Swatch(name: "Purple", color: Color(red: 0.69, green: 0.32, blue: 0.87), light: false),
        Swatch(name: "Pink", color: Color(red: 1.00, green: 0.18, blue: 0.57), light: false),
        Swatch(name: "Black", color: Color(white: 0.08), light: false),
        Swatch(name: "White", color: .white, light: true),
    ]
    static let red = 0, yellow = 2
    static func color(_ i: Int) -> Color { swatches[max(0, min(i, swatches.count - 1))].color }
    static func light(_ i: Int) -> Bool { swatches[max(0, min(i, swatches.count - 1))].light }
}

struct SnipMark: Identifiable, Equatable {
    enum Kind: Equatable { case arrow, rect, ellipse, line, marker, text, step, pixelate }
    var id = UUID()
    var kind: Kind
    var a: CGPoint
    var b: CGPoint
    var color: Int
    var size: Int  // 0 S · 1 M · 2 L
    var text = ""
    var number = 0

    var stroke: CGFloat { [2.5, 4, 7][size] }
    var fontSize: CGFloat { [15, 21, 30][size] }
    var radius: CGFloat { [11, 14, 19][size] }
    var rect: CGRect { CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y)) }
    var isBox: Bool { [.rect, .ellipse, .marker, .pixelate].contains(kind) }

    static func font(_ size: CGFloat) -> NSFont { .systemFont(ofSize: size, weight: .bold) }
    static func textSize(_ s: String, _ fs: CGFloat) -> CGSize {
        let str = s.isEmpty ? " " : s
        return (str as NSString).size(withAttributes: [.font: font(fs)])
    }

    var bounds: CGRect {
        switch kind {
        case .text: CGRect(origin: a, size: Self.textSize(text, fontSize))
        case .step: CGRect(x: a.x - radius, y: a.y - radius, width: radius * 2, height: radius * 2)
        default: rect
        }
    }

    /// Drag handles: endpoints for lines, corners for boxes, none for text and steps.
    var handles: [CGPoint] {
        switch kind {
        case .arrow, .line: [a, b]
        case .text, .step: []
        default: [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
                  CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.maxX, y: rect.maxY)]
        }
    }

    func hit(_ p: CGPoint) -> Bool {
        switch kind {
        case .arrow, .line: return Self.distance(p, a, b) <= max(8, stroke + 4)
        default: return bounds.insetBy(dx: -6, dy: -6).contains(p)
        }
    }

    func offset(_ dx: CGFloat, _ dy: CGFloat) -> SnipMark {
        var m = self
        m.a = CGPoint(x: a.x + dx, y: a.y + dy)
        m.b = CGPoint(x: b.x + dx, y: b.y + dy)
        return m
    }

    static func distance(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let len2 = dx * dx + dy * dy
        guard len2 > 0 else { return hypot(p.x - a.x, p.y - a.y) }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2))
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }
}

@MainActor
final class SnipModel: ObservableObject {
    struct Doc {
        var base: CGImage
        var size: CGSize  // points
        var marks: [SnipMark]
    }

    @Published private(set) var doc: Doc
    @Published private(set) var pixelated: CGImage?
    @Published var tool: SnipTool = .arrow { didSet { if tool != .crop { cropRect = nil } } }
    @Published var size = 1
    @Published var selectedID: UUID?
    @Published var editingID: UUID?
    @Published var cropRect: CGRect?
    @Published var toast: String?
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false

    private var toolColors: [SnipTool: Int] = [.marker: SnipPalette.yellow]
    private var undoStack: [Doc] = [] { didSet { canUndo = !undoStack.isEmpty } }
    private var redoStack: [Doc] = [] { didSet { canRedo = !redoStack.isEmpty } }
    private var drag: Drag?
    private var pre: Doc?
    /// A click (not a drag) on text opens it for typing; a drag moves it.
    private var editOnClick: UUID?

    private enum Drag {
        case idle
        case create(UUID)
        case move(UUID, SnipMark, CGPoint)
        case handle(UUID, Int, SnipMark)
        case crop(CGPoint)
    }

    init(base: CGImage, pointSize: CGSize) {
        doc = Doc(base: base, size: pointSize, marks: [])
        pixelated = Self.pixelate(base, block: 12 * scaleOf(base, pointSize))
    }

    var scale: CGFloat { scaleOf(doc.base, doc.size) }
    var selected: SnipMark? { doc.marks.first { $0.id == selectedID } }
    func mark(_ id: UUID) -> SnipMark? { doc.marks.first { $0.id == id } }

    /// The color the palette shows: the selected mark's, else the tool's.
    var color: Int {
        if let s = selected { return s.color }
        return toolColors[tool] ?? SnipPalette.red
    }

    func setColor(_ i: Int) {
        toolColors[tool == .select ? (selected.map(toolFor) ?? .arrow) : tool] = i
        if let s = selected, s.color != i { edit(s.id) { $0.color = i } }
        objectWillChange.send()
    }

    func setSize(_ i: Int) {
        size = i
        if let s = selected, s.size != i { edit(s.id) { $0.size = i } }
    }

    private func toolFor(_ m: SnipMark) -> SnipTool {
        switch m.kind {
        case .arrow: .arrow
        case .rect: .rect
        case .ellipse: .ellipse
        case .line: .line
        case .marker: .marker
        case .text: .text
        case .step: .step
        case .pixelate: .pixelate
        }
    }

    private func edit(_ id: UUID, _ f: (inout SnipMark) -> Void) {
        guard let i = doc.marks.firstIndex(where: { $0.id == id }) else { return }
        pushUndo()
        f(&doc.marks[i])
    }

    // MARK: Gestures (points in image coordinates)

    func dragChanged(start: CGPoint, location p: CGPoint) {
        if drag == nil { begin(start) }
        let shift = NSEvent.modifierFlags.contains(.shift)
        switch drag {
        case .create(let id):
            guard let i = doc.marks.firstIndex(where: { $0.id == id }) else { return }
            let a = doc.marks[i].a
            doc.marks[i].b = shift ? constrain(a, p, line: !doc.marks[i].isBox) : p
        case .move(let id, let orig, let s):
            guard let i = doc.marks.firstIndex(where: { $0.id == id }) else { return }
            doc.marks[i] = orig.offset(p.x - s.x, p.y - s.y)
        case .handle(let id, let h, let orig):
            guard let i = doc.marks.firstIndex(where: { $0.id == id }) else { return }
            if orig.isBox {
                let corners = orig.handles
                let fixed = corners[3 - h]
                doc.marks[i].a = fixed
                doc.marks[i].b = shift ? constrain(fixed, p, line: false) : p
            } else {
                let anchor = h == 0 ? orig.b : orig.a
                let q = shift ? constrain(anchor, p, line: true) : p
                if h == 0 { doc.marks[i].a = q } else { doc.marks[i].b = q }
            }
        case .crop(let s):
            let full = CGRect(origin: .zero, size: doc.size)
            let r = CGRect(x: min(s.x, p.x), y: min(s.y, p.y), width: abs(p.x - s.x), height: abs(p.y - s.y))
            cropRect = r.intersection(full)
        case .idle, .none: break
        }
    }

    func dragEnded() {
        if case .create(let id) = drag, let m = mark(id), m.kind != .text, m.kind != .step,
           hypot(m.b.x - m.a.x, m.b.y - m.a.y) < 4 {
            doc.marks.removeAll { $0.id == id }
            selectedID = nil
        }
        if case .crop = drag, let r = cropRect, r.width < 4 || r.height < 4 { cropRect = nil }
        if case .move(let id, let orig, _) = drag, editOnClick == id, let m = mark(id),
           hypot(m.a.x - orig.a.x, m.a.y - orig.a.y) < 3 {
            doc.marks = doc.marks.map { $0.id == id ? orig : $0 }  // undo the tiny wiggle
            editingID = id
        }
        editOnClick = nil
        if let pre, pre.marks != doc.marks { undoStack.append(pre); redoStack = [] }
        drag = nil
        pre = nil
    }

    private func begin(_ p: CGPoint) {
        pre = doc
        if editingID != nil {  // a click outside the text field finishes typing
            commitText()
            // …and grabbing a text label right away still drags it.
            guard doc.marks.last(where: { $0.hit(p) })?.kind == .text else { drag = .idle; return }
        }
        let double = (NSApp?.currentEvent?.clickCount ?? 1) >= 2
        if let s = selected, let h = s.handles.firstIndex(where: { hypot($0.x - p.x, $0.y - p.y) <= 8 / zoomHint }) {
            drag = .handle(s.id, h, s)
            return
        }
        if tool == .crop { drag = .crop(p); cropRect = nil; return }
        let hit = doc.marks.last { $0.hit(p) }
        if let hit, tool == .select || hit.id == selectedID || double || (tool == .text && hit.kind == .text) {
            selectedID = hit.id
            if hit.kind == .text, double || tool == .text { editOnClick = hit.id }
            drag = .move(hit.id, hit, p)
            return
        }
        switch tool {
        case .select:
            selectedID = nil
            drag = .idle
        case .text:
            let m = SnipMark(kind: .text, a: CGPoint(x: p.x, y: p.y - SnipMark.textSize("X", [15, 21, 30][size]).height / 2),
                             b: p, color: color, size: size)
            doc.marks.append(m)
            selectedID = m.id
            editingID = m.id
            drag = .idle
        case .step:
            let n = (doc.marks.filter { $0.kind == .step }.map(\.number).max() ?? 0) + 1
            let m = SnipMark(kind: .step, a: p, b: p, color: color, size: size, number: n)
            doc.marks.append(m)
            selectedID = m.id
            drag = .idle
        default:
            let kind: SnipMark.Kind = switch tool {
            case .rect: .rect
            case .ellipse: .ellipse
            case .line: .line
            case .marker: .marker
            case .pixelate: .pixelate
            default: .arrow
            }
            let m = SnipMark(kind: kind, a: p, b: p, color: color, size: size)
            doc.marks.append(m)
            selectedID = m.id
            drag = .create(m.id)
        }
    }

    /// Kept in sync by the view so handles stay the same size on screen at any zoom.
    var zoomHint: CGFloat = 1

    private func constrain(_ a: CGPoint, _ p: CGPoint, line: Bool) -> CGPoint {
        let dx = p.x - a.x, dy = p.y - a.y
        if line {
            let ang = (atan2(dy, dx) / (.pi / 4)).rounded() * (.pi / 4)
            let len = hypot(dx, dy)
            return CGPoint(x: a.x + cos(ang) * len, y: a.y + sin(ang) * len)
        }
        let s = max(abs(dx), abs(dy))
        return CGPoint(x: a.x + (dx < 0 ? -s : s), y: a.y + (dy < 0 ? -s : s))
    }

    // MARK: Text

    func textBinding(_ id: UUID) -> Binding<String> {
        Binding(get: { [weak self] in self?.mark(id)?.text ?? "" },
                set: { [weak self] v in
                    guard let self, let i = self.doc.marks.firstIndex(where: { $0.id == id }) else { return }
                    self.doc.marks[i].text = v
                })
    }

    func commitText() {
        guard let id = editingID else { return }
        editingID = nil
        if let m = mark(id), m.text.trimmingCharacters(in: .whitespaces).isEmpty {
            doc.marks.removeAll { $0.id == id }
            if selectedID == id { selectedID = nil }
        }
    }

    // MARK: Commands

    func deleteSelected() {
        guard let id = selectedID else { return }
        pushUndo()
        doc.marks.removeAll { $0.id == id }
        selectedID = nil
    }

    func nudge(_ dx: CGFloat, _ dy: CGFloat) {
        guard let s = selected else { return }
        edit(s.id) { $0 = $0.offset(dx, dy) }
    }

    /// Esc: leave crop, then drop the selection. Returns false when there was nothing to cancel.
    func escape() -> Bool {
        if cropRect != nil || tool == .crop { cropRect = nil; tool = .select; return true }
        if selectedID != nil { selectedID = nil; return true }
        return false
    }

    func applyCrop() {
        guard let r0 = cropRect else { return }
        let s = scale
        let px = CGRect(x: r0.minX * s, y: r0.minY * s, width: r0.width * s, height: r0.height * s).integral
            .intersection(CGRect(x: 0, y: 0, width: doc.base.width, height: doc.base.height))
        guard px.width >= 2, px.height >= 2, let c = doc.base.cropping(to: px) else { return }
        pushUndo()
        let origin = CGPoint(x: px.minX / s, y: px.minY / s)
        setDoc(Doc(base: c, size: CGSize(width: px.width / s, height: px.height / s),
                   marks: doc.marks.map { $0.offset(-origin.x, -origin.y) }))
        cropRect = nil
        tool = .select
    }

    func undo() {
        commitText()
        guard let d = undoStack.popLast() else { return }
        redoStack.append(doc)
        setDoc(d)
    }

    func redo() {
        guard let d = redoStack.popLast() else { return }
        undoStack.append(doc)
        setDoc(d)
    }

    private func pushUndo() { undoStack.append(doc); redoStack = [] }

    private func setDoc(_ d: Doc) {
        let newBase = d.base !== doc.base
        doc = d
        if newBase { pixelated = Self.pixelate(d.base, block: 12 * scale) }
        if let s = selectedID, mark(s) == nil { selectedID = nil }
    }

    func flash(_ s: String) {
        toast = s
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self] in
            if self?.toast == s { self?.toast = nil }
        }
    }

    // MARK: Output

    func render() -> CGImage? {
        commitText()
        let view = SnipCanvas(doc: doc, pixelated: pixelated)
        let r = ImageRenderer(content: view)
        r.scale = scale
        return r.cgImage
    }

    func pngData() -> Data? {
        guard let cg = render() else { return nil }
        let rep = NSBitmapImageRep(cgImage: cg)
        rep.size = doc.size  // keeps Retina DPI so it pastes at the right size
        return rep.representation(using: .png, properties: [:])
    }

    @discardableResult
    func copyToClipboard() -> Bool {
        guard let png = pngData() else { NSSound.beep(); return false }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setData(png, forType: .png)
        if let img = NSImage(data: png), let tiff = img.tiffRepresentation { pb.setData(tiff, forType: .tiff) }
        flash("Copied to clipboard")
        return true
    }

    func save(from window: NSWindow?) {
        guard let cg = render() else { NSSound.beep(); return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png, .jpeg]
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        panel.nameFieldStringValue = "Snip \(f.string(from: Date())).png"
        let dirKey = "snip.saveDirectory"
        panel.directoryURL = UserDefaults.standard.url(forKey: dirKey)
            ?? FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
        let size = doc.size
        let done: (NSApplication.ModalResponse) -> Void = { [weak self] resp in
            guard resp == .OK, let url = panel.url else { return }
            let rep = NSBitmapImageRep(cgImage: cg)
            rep.size = size
            let jpeg = ["jpg", "jpeg"].contains(url.pathExtension.lowercased())
            let data = jpeg ? rep.representation(using: .jpeg, properties: [.compressionFactor: 0.9])
                            : rep.representation(using: .png, properties: [:])
            do {
                try data?.write(to: url)
                UserDefaults.standard.set(url.deletingLastPathComponent(), forKey: dirKey)
                self?.flash("Saved \(url.lastPathComponent)")
            } catch {
                NSAlert(error: error).runModal()
            }
        }
        if let window { panel.beginSheetModal(for: window, completionHandler: done) } else { done(panel.runModal()) }
    }

    static func pixelate(_ img: CGImage, block: CGFloat) -> CGImage? {
        let ci = CIImage(cgImage: img)
        let f = CIFilter.pixellate()
        f.inputImage = ci.clampedToExtent()
        f.scale = Float(max(4, block))
        f.center = .zero
        guard let out = f.outputImage?.cropped(to: ci.extent) else { return nil }
        return CIContext(options: [.useSoftwareRenderer: false]).createCGImage(out, from: ci.extent)
    }
}

private func scaleOf(_ img: CGImage, _ size: CGSize) -> CGFloat {
    size.width > 0 ? CGFloat(img.width) / size.width : 1
}

// MARK: - Drawing (shared by the editor and the exported image)

struct SnipCanvas: View {
    let doc: SnipModel.Doc
    let pixelated: CGImage?
    var hiddenID: UUID?

    var body: some View {
        Canvas { ctx, _ in
            let full = CGRect(origin: .zero, size: doc.size)
            ctx.draw(Image(decorative: doc.base, scale: 1), in: full)
            // Redactions under highlights under everything else, so arrows stay on top.
            let order: (SnipMark) -> Int = { $0.kind == .pixelate ? 0 : $0.kind == .marker ? 1 : 2 }
            let marks = doc.marks.enumerated().sorted { (order($0.element), $0.offset) < (order($1.element), $1.offset) }
            for (_, m) in marks where m.id != hiddenID {
                SnipDraw.mark(m, in: ctx, pixelated: pixelated, full: full)
            }
        }
        .frame(width: doc.size.width, height: doc.size.height)
    }
}

enum SnipDraw {
    static func mark(_ m: SnipMark, in ctx: GraphicsContext, pixelated: CGImage?, full: CGRect) {
        let color = SnipPalette.color(m.color)
        var shadowed = ctx
        shadowed.addFilter(.shadow(color: .black.opacity(0.35), radius: 2.5, x: 0, y: 1))
        let style = StrokeStyle(lineWidth: m.stroke, lineCap: .round, lineJoin: .round)

        switch m.kind {
        case .arrow:
            shadowed.fill(arrow(from: m.a, to: m.b, width: m.stroke), with: .color(color))
        case .line:
            var p = Path(); p.move(to: m.a); p.addLine(to: m.b)
            shadowed.stroke(p, with: .color(color), style: style)
        case .rect:
            shadowed.stroke(Path(roundedRect: m.rect, cornerRadius: 3), with: .color(color), style: style)
        case .ellipse:
            shadowed.stroke(Path(ellipseIn: m.rect), with: .color(color), style: style)
        case .marker:
            var c = ctx
            c.blendMode = .multiply
            c.fill(Path(roundedRect: m.rect, cornerRadius: 2), with: .color(color.opacity(0.5)))
        case .pixelate:
            guard let pixelated else { return }
            var c = ctx
            c.clip(to: Path(m.rect))
            c.draw(Image(decorative: pixelated, scale: 1), in: full)
        case .text:
            var c = ctx
            let halo: Color = SnipPalette.light(m.color) ? .black.opacity(0.75) : .white.opacity(0.9)
            c.addFilter(.shadow(color: halo, radius: 1.2))
            c.addFilter(.shadow(color: halo, radius: 1.2))
            let t = Text(m.text).font(.system(size: m.fontSize, weight: .bold)).foregroundColor(color)
            c.draw(t, at: m.a, anchor: .topLeading)
        case .step:
            let r = m.radius
            let circle = Path(ellipseIn: CGRect(x: m.a.x - r, y: m.a.y - r, width: r * 2, height: r * 2))
            shadowed.fill(circle, with: .color(color))
            ctx.stroke(circle, with: .color(.white), lineWidth: max(1.5, r * 0.14))
            let t = Text("\(m.number)").font(.system(size: r * 1.15, weight: .heavy, design: .rounded))
                .foregroundColor(SnipPalette.light(m.color) ? .black : .white)
            ctx.draw(t, at: m.a, anchor: .center)
        }
    }

    /// A filled, slightly tapered arrow with a proper head.
    static func arrow(from a: CGPoint, to b: CGPoint, width w: CGFloat) -> Path {
        let dx = b.x - a.x, dy = b.y - a.y
        let len = hypot(dx, dy)
        guard len > 1 else { return Path() }
        let ux = dx / len, uy = dy / len, px = -uy, py = ux
        let head = min(len * 0.9, max(w * 4.2, 16))
        let hw = head * 0.48
        let sw = w * 0.6
        let tail = w * 0.25
        let base = CGPoint(x: b.x - ux * head * 0.82, y: b.y - uy * head * 0.82)
        let wing = CGPoint(x: b.x - ux * head, y: b.y - uy * head)
        func at(_ o: CGPoint, _ k: CGFloat) -> CGPoint { CGPoint(x: o.x + px * k, y: o.y + py * k) }
        var p = Path()
        p.move(to: at(a, tail))
        p.addLine(to: at(base, sw))
        p.addLine(to: at(wing, hw))
        p.addLine(to: b)
        p.addLine(to: at(wing, -hw))
        p.addLine(to: at(base, -sw))
        p.addLine(to: at(a, -tail))
        p.closeSubpath()
        return p
    }
}

// MARK: - Editor window

@MainActor
final class SnipEditorController: NSObject, NSWindowDelegate {
    private static var open: [SnipEditorController] = []
    let window: NSWindow
    let model: SnipModel
    private var monitor: Any?

    static func show(_ cg: CGImage, pointSize: CGSize) {
        let c = SnipEditorController(cg, pointSize: pointSize)
        open.append(c)
        NSApp.setActivationPolicy(.regular)  // in the Dock and ⌘-Tab while editing
        c.window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private init(_ cg: CGImage, pointSize: CGSize) {
        model = SnipModel(base: cg, pointSize: pointSize)
        let screen = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let w = min(max(pointSize.width + 80, 800), screen.width * 0.92)
        let h = min(max(pointSize.height + 170, 520), screen.height * 0.92)
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: w, height: h),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        super.init()
        window.title = "Snip"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 780, height: 440)
        window.delegate = self
        window.contentView = NSHostingView(rootView: SnipEditorView(model: model, actions: .init(
            copy: { [weak self] in self?.model.copyToClipboard() },
            copyAndClose: { [weak self] in self?.copyAndClose() },
            save: { [weak self] in self?.model.save(from: self?.window) }
        )))
        window.center()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, e.window === self.window else { return e }
            return self.handle(e) ? nil : e
        }
    }

    private func copyAndClose() {
        if model.copyToClipboard() { window.close() }
    }

    func windowWillClose(_ notification: Notification) {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        Self.open.removeAll { $0 === self }
        if Self.open.isEmpty { NSApp.setActivationPolicy(.accessory) }  // back to menu bar only
    }

    private func handle(_ e: NSEvent) -> Bool {
        let code = Int(e.keyCode)
        if model.editingID != nil {
            if code == kVK_Escape { model.commitText(); return true }
            return false  // typing goes to the text field
        }
        let mods = e.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.numericPad, .function, .capsLock])
        let key = e.charactersIgnoringModifiers?.lowercased() ?? ""
        if mods.contains(.command) {
            switch key {
            case "z": mods.contains(.shift) ? model.redo() : model.undo(); return true
            case "c": model.copyToClipboard(); return true
            case "s": model.save(from: window); return true
            case "w": window.close(); return true
            default: return false
            }
        }
        let step: CGFloat = mods.contains(.shift) ? 10 : 1
        switch code {
        case kVK_Delete, kVK_ForwardDelete: model.deleteSelected(); return true
        case kVK_Escape: if !model.escape() { window.close() }; return true
        case kVK_Return, kVK_ANSI_KeypadEnter:
            if model.cropRect != nil { model.applyCrop() } else { copyAndClose() }
            return true
        case kVK_LeftArrow: model.nudge(-step, 0); return true
        case kVK_RightArrow: model.nudge(step, 0); return true
        case kVK_UpArrow: model.nudge(0, -step); return true
        case kVK_DownArrow: model.nudge(0, step); return true
        default: break
        }
        if mods.subtracting(.shift).isEmpty {
            if let t = SnipTool.allCases.first(where: { $0.key == key }) { model.tool = t; return true }
            if let d = Int(key), (1...SnipPalette.swatches.count).contains(d) { model.setColor(d - 1); return true }
        }
        return false
    }
}

struct SnipEditorView: View {
    struct Actions { let copy: () -> Void; let copyAndClose: () -> Void; let save: () -> Void }
    @ObservedObject var model: SnipModel
    let actions: Actions

    private let barSpace: CGFloat = 68  // room for the floating bars above and below the image

    var body: some View {
        ZStack {
            SnipBackdrop()
            GeometryReader { geo in
                let size = model.doc.size
                let availW = geo.size.width - 56, availH = geo.size.height - barSpace * 2
                let z = max(0.1, min(1, availW / max(size.width, 1), availH / max(size.height, 1)))
                stage(zoom: z)
                    .frame(width: size.width * z, height: size.height * z, alignment: .topLeading)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.08)))
                    .shadow(color: .black.opacity(0.28), radius: 24, y: 10)
                    .frame(width: geo.size.width, height: geo.size.height)
            }
        }
        .overlay(alignment: .top) { topBar }
        .overlay(alignment: .bottom) { bottomArea }
        .ignoresSafeArea()
        .frame(minWidth: 780, minHeight: 440)
    }

    // MARK: Top: tools in the middle, output actions on the right

    private var topBar: some View {
        HStack(spacing: 12) {
            Color.clear.frame(width: 64, height: 1)  // traffic lights
            Spacer(minLength: 0)
            HStack(spacing: 2) {
                ForEach(SnipTool.allCases) { t in
                    SnipToolButton(tool: t, selected: model.tool == t) { model.tool = t }
                    if t == .select || t == .step {
                        Rectangle().fill(Color.primary.opacity(0.12)).frame(width: 1, height: 18).padding(.horizontal, 4)
                    }
                }
            }
            .padding(5)
            .glassCapsule()
            Spacer(minLength: 0)
            HStack(spacing: 4) {
                SnipIconButton(symbol: "square.and.arrow.down", help: "Save as PNG or JPEG (⌘S)", action: actions.save)
                SnipIconButton(symbol: "doc.on.doc", help: "Copy to clipboard (⌘C)", action: actions.copy)
                Button(action: actions.copyAndClose) {
                    Label("Done", systemImage: "checkmark").font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 4)
                }
                .prominentGlassButton()
                .help("Copy to clipboard and close (⏎)")
            }
            .padding(5)
            .glassCapsule()
        }
        .padding(.horizontal, 12)
        .padding(.top, 12)
    }

    // MARK: Bottom: style controls, or crop actions; toast above

    private var bottomArea: some View {
        VStack(spacing: 10) {
            if let t = model.toast {
                Label(t, systemImage: "checkmark.circle.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .symbolRenderingMode(.multicolor)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .glassCapsule()
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if model.cropRect != nil {
                HStack(spacing: 10) {
                    Text("\(Int(model.cropRect?.width ?? 0)) × \(Int(model.cropRect?.height ?? 0))")
                        .font(.system(size: 12, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.leading, 8)
                    Button("Cancel") { _ = model.escape() }.buttonStyle(.borderless)
                    Button { model.applyCrop() } label: { Label("Crop", systemImage: "crop").font(.system(size: 12, weight: .semibold)) }
                        .prominentGlassButton()
                }
                .padding(5)
                .glassCapsule()
            } else {
                styleBar
            }
        }
        .padding(.bottom, 14)
        .animation(.snappy(duration: 0.22), value: model.toast)
        .animation(.snappy(duration: 0.22), value: model.cropRect == nil)
    }

    private var styleBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 4) {
                ForEach(Array(SnipPalette.swatches.enumerated()), id: \.offset) { i, s in
                    SnipSwatch(color: s.color, name: s.name, index: i, selected: model.color == i) { model.setColor(i) }
                }
            }
            divider
            HStack(spacing: 2) {
                ForEach(0..<3) { i in
                    SnipWeightButton(level: i, selected: (model.selected?.size ?? model.size) == i) { model.setSize(i) }
                }
            }
            divider
            HStack(spacing: 2) {
                SnipIconButton(symbol: "arrow.uturn.backward", help: "Undo (⌘Z)", action: model.undo).disabled(!model.canUndo)
                SnipIconButton(symbol: "arrow.uturn.forward", help: "Redo (⇧⌘Z)", action: model.redo).disabled(!model.canRedo)
            }
            divider
            Text("\(Int(model.doc.size.width)) × \(Int(model.doc.size.height))")
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(.secondary)
            SnipShortcutsButton()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .glassCapsule()
    }

    private var divider: some View {
        Rectangle().fill(Color.primary.opacity(0.12)).frame(width: 1, height: 18)
    }

    @ViewBuilder private func stage(zoom z: CGFloat) -> some View {
        let size = model.doc.size
        ZStack(alignment: .topLeading) {
            SnipCanvas(doc: model.doc, pixelated: model.pixelated, hiddenID: model.editingID)
            SnipOverlay(model: model, zoom: z)
            if let id = model.editingID, let m = model.mark(id) {
                SnipTextField(model: model, mark: m)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .clipped()
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { v in model.dragChanged(start: v.startLocation, location: v.location) }
            .onEnded { _ in model.dragEnded() })
        .onContinuousHover { phase in
            if case .active = phase { (model.tool == .select ? NSCursor.arrow : NSCursor.crosshair).set() }
        }
        .onAppear { model.zoomHint = z }
        .onChange(of: z) { _, nz in model.zoomHint = nz }
        .scaleEffect(z, anchor: .topLeading)
    }
}

// MARK: - Controls

/// A quiet backdrop with a faint dot grid, so the screenshot is the brightest thing in the window.
private struct SnipBackdrop: View {
    var body: some View {
        Canvas { ctx, size in
            let step: CGFloat = 18
            var dots = Path()
            var y: CGFloat = step / 2
            while y < size.height {
                var x: CGFloat = step / 2
                while x < size.width { dots.addEllipse(in: CGRect(x: x - 0.75, y: y - 0.75, width: 1.5, height: 1.5)); x += step }
                y += step
            }
            ctx.fill(dots, with: .color(.primary.opacity(0.07)))
        }
        .background(Color(nsColor: NSColor(name: nil) { a in
            a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 0.10, alpha: 1) : NSColor(white: 0.90, alpha: 1)
        }))
        .ignoresSafeArea()
    }
}

private struct SnipToolButton: View {
    let tool: SnipTool
    let selected: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: tool.symbol)
                .font(.system(size: 14, weight: selected ? .semibold : .regular))
                .frame(width: 32, height: 30)
                .foregroundStyle(selected ? Color.white : Color.primary.opacity(0.85))
                .background {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(selected ? Color.accentColor : Color.primary.opacity(hover ? 0.08 : 0))
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .animation(.snappy(duration: 0.15), value: selected)
        .help("\(tool.label)  \(tool.key.uppercased())")
        .accessibilityLabel(tool.label)
    }
}

private struct SnipIconButton: View {
    let symbol: String
    let help: String
    let action: () -> Void
    @State private var hover = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 30, height: 28)
                .foregroundStyle(Color.primary.opacity(enabled ? 0.85 : 0.3))
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(hover && enabled ? 0.08 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

private struct SnipSwatch: View {
    let color: Color
    let name: String
    let index: Int
    let selected: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().strokeBorder(Color.primary.opacity(selected ? 0.85 : 0), lineWidth: 2)
                    .frame(width: 24, height: 24)
                Circle().fill(color)
                    .overlay(Circle().strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.5))
                    .frame(width: selected ? 16 : 18, height: selected ? 16 : 18)
                    .scaleEffect(hover && !selected ? 1.12 : 1)
            }
            .frame(width: 26, height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .animation(.snappy(duration: 0.15), value: selected)
        .animation(.snappy(duration: 0.12), value: hover)
        .help("\(name)  \(index + 1)")
        .accessibilityLabel(name)
    }
}

private struct SnipWeightButton: View {
    let level: Int
    let selected: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Capsule()
                .fill(selected ? Color.white : Color.primary.opacity(0.8))
                .frame(width: 14, height: [2, 4, 6][level])
                .frame(width: 30, height: 28)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(selected ? Color.accentColor : Color.primary.opacity(hover ? 0.08 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(["Thin · small text", "Medium", "Thick · large text"][level])
    }
}

private struct SnipShortcutsButton: View {
    @State private var show = false

    var body: some View {
        SnipIconButton(symbol: "keyboard", help: "Keyboard shortcuts") { show.toggle() }
            .popover(isPresented: $show, arrowEdge: .top) {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 7) {
                    ForEach(SnipTool.allCases) { t in
                        GridRow {
                            key(t.key.uppercased())
                            Label(t.label, systemImage: t.symbol).font(.system(size: 12))
                        }
                    }
                    Divider().gridCellUnsizedAxes(.horizontal)
                    row("1–9", "Colour")
                    row("⇧", "Square, circle, 45° lines")
                    row("←→↑↓", "Nudge (⇧ 10 pt)")
                    row("⌫", "Delete selected")
                    row("⌘Z", "Undo  ·  ⇧⌘Z redo")
                    row("⌘C", "Copy  ·  ⌘S save")
                    row("⏎", "Done: copy & close")
                    row("esc", "Cancel crop, deselect, close")
                }
                .padding(16)
            }
    }

    private func key(_ s: String) -> some View {
        Text(s)
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .frame(minWidth: 22)
            .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.08)))
    }

    private func row(_ k: String, _ label: String) -> some View {
        GridRow {
            key(k)
            Text(label).font(.system(size: 12)).foregroundStyle(.secondary)
        }
    }
}

private extension View {
    /// Liquid Glass on macOS 26, a frosted capsule before that.
    @ViewBuilder func glassCapsule() -> some View {
        if #available(macOS 26, *) {
            self.glassEffect(.regular, in: Capsule())
        } else {
            self.background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.12)))
                .shadow(color: .black.opacity(0.2), radius: 14, y: 5)
        }
    }

    @ViewBuilder func prominentGlassButton() -> some View {
        if #available(macOS 26, *) {
            self.buttonStyle(.glassProminent).controlSize(.large)
        } else {
            self.buttonStyle(.borderedProminent).controlSize(.large).clipShape(Capsule())
        }
    }
}
/// Selection outline, handles and the crop mask — on screen only, never exported.
private struct SnipOverlay: View {
    @ObservedObject var model: SnipModel
    let zoom: CGFloat

    var body: some View {
        Canvas { ctx, size in
            let u = 1 / max(zoom, 0.1)  // one screen point in image points
            if let r = model.cropRect {
                var mask = Path(CGRect(origin: .zero, size: size))
                mask.addRect(r)
                ctx.fill(mask, with: .color(.black.opacity(0.5)), style: FillStyle(eoFill: true))
                ctx.stroke(Path(r), with: .color(.white), style: StrokeStyle(lineWidth: u, dash: [5 * u, 4 * u]))
                let label = Text("\(Int(r.width)) × \(Int(r.height))").font(.system(size: 11 * u, weight: .semibold)).foregroundColor(.white)
                ctx.draw(label, at: CGPoint(x: r.minX + 4 * u, y: max(r.minY - 4 * u, 14 * u)), anchor: .bottomLeading)
            }
            guard let m = model.selected, model.editingID == nil else { return }
            let b = m.bounds.insetBy(dx: -4 * u, dy: -4 * u)
            if m.kind != .arrow && m.kind != .line {
                ctx.stroke(Path(roundedRect: b, cornerRadius: 3 * u), with: .color(.accentColor),
                           style: StrokeStyle(lineWidth: u, dash: [4 * u, 3 * u]))
            }
            for h in m.handles {
                let r = CGRect(x: h.x - 4.5 * u, y: h.y - 4.5 * u, width: 9 * u, height: 9 * u)
                ctx.fill(Path(ellipseIn: r), with: .color(.white))
                ctx.stroke(Path(ellipseIn: r), with: .color(.accentColor), lineWidth: 1.5 * u)
            }
        }
        .allowsHitTesting(false)
    }
}

private struct SnipTextField: View {
    @ObservedObject var model: SnipModel
    let mark: SnipMark
    @FocusState private var focused: Bool

    var body: some View {
        let measured = SnipMark.textSize(mark.text, mark.fontSize)
        TextField("Type…", text: model.textBinding(mark.id))
            .textFieldStyle(.plain)
            .font(.system(size: mark.fontSize, weight: .bold))
            .foregroundStyle(SnipPalette.color(mark.color))
            .focused($focused)
            .onSubmit { model.commitText() }
            .frame(width: max(90, measured.width + mark.fontSize * 1.5), alignment: .leading)
            .padding(.horizontal, 3)
            .background(RoundedRectangle(cornerRadius: 4).fill(Color.black.opacity(0.15)))
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
            .offset(x: mark.a.x - 3, y: mark.a.y)
            .onAppear { DispatchQueue.main.async { focused = true } }
    }
}

// MARK: - Self-test: renders a synthetic shot with every mark type.

enum SnipSelfTest {
    @MainActor static func run(_ out: String) -> Int32 {
        let w = 800, h = 480
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return 1 }
        ctx.setFillColor(NSColor(white: 0.96, alpha: 1).cgColor); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        for i in 0..<12 {
            ctx.setFillColor(NSColor(hue: CGFloat(i) / 12, saturation: 0.35, brightness: 0.9, alpha: 1).cgColor)
            ctx.fill(CGRect(x: 30 + i * 60, y: 40 + (i % 3) * 40, width: 50, height: 300))
        }
        guard let base = ctx.makeImage() else { return 1 }
        let m = SnipModel(base: base, pointSize: CGSize(width: 400, height: 240))  // 2x, like Retina
        func drag(_ t: SnipTool, _ a: CGPoint, _ b: CGPoint) {
            m.tool = t; m.selectedID = nil
            m.dragChanged(start: a, location: b); m.dragEnded()
        }
        drag(.pixelate, CGPoint(x: 20, y: 150), CGPoint(x: 150, y: 220))
        drag(.marker, CGPoint(x: 160, y: 30), CGPoint(x: 330, y: 55))
        drag(.rect, CGPoint(x: 40, y: 20), CGPoint(x: 140, y: 120))
        drag(.ellipse, CGPoint(x: 250, y: 120), CGPoint(x: 370, y: 200))
        drag(.arrow, CGPoint(x: 200, y: 200), CGPoint(x: 290, y: 140))
        drag(.line, CGPoint(x: 170, y: 90), CGPoint(x: 360, y: 90))
        drag(.step, CGPoint(x: 40, y: 20), CGPoint(x: 40, y: 20))
        drag(.step, CGPoint(x: 250, y: 120), CGPoint(x: 250, y: 120))
        drag(.text, CGPoint(x: 165, y: 230), CGPoint(x: 165, y: 230))
        if let id = m.editingID { m.textBinding(id).wrappedValue = "Check this port" }
        m.commitText()
        guard m.doc.marks.count == 9 else { print("expected 9 marks, got \(m.doc.marks.count)"); return 1 }
        // Text: a drag moves it (with the Text tool too), a plain click opens it for typing.
        guard let label = m.doc.marks.first(where: { $0.kind == .text }) else { return 1 }
        let grab = CGPoint(x: label.a.x + 5, y: label.a.y + 5)
        drag(.text, grab, CGPoint(x: grab.x - 60, y: grab.y - 20))
        guard let moved = m.mark(label.id), abs(moved.a.x - (label.a.x - 60)) < 0.5, m.editingID == nil else {
            print("text did not move"); return 1
        }
        drag(.text, CGPoint(x: moved.a.x + 5, y: moved.a.y + 5), CGPoint(x: moved.a.x + 5, y: moved.a.y + 5))
        guard m.editingID == label.id else { print("click on text did not start editing"); return 1 }
        m.commitText()
        m.undo(); m.redo()
        guard let png = m.pngData() else { print("render failed"); return 1 }
        do { try png.write(to: URL(fileURLWithPath: out)) } catch { print(error); return 1 }
        print("snip ok: \(m.doc.marks.count) marks, \(png.count) bytes -> \(out)")
        return 0
    }
}
