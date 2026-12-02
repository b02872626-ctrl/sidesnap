import AppKit
import SwiftUI
import CoreImage

// MARK: - Model

enum Tool: String, CaseIterable {
    case select, arrow, text, box, blur, highlight, pen, step, crop, readText

    var key: String {
        switch self {
        case .select: return "V"
        case .arrow: return "A"
        case .text: return "T"
        case .box: return "R"
        case .blur: return "B"
        case .highlight: return "H"
        case .pen: return "P"
        case .step: return "N"
        case .crop: return "C"
        case .readText: return "O"
        }
    }
    var name: String {
        switch self {
        case .select: return "Select"
        case .arrow: return "Arrow"
        case .text: return "Text (drag for a pointer)"
        case .box: return "Box"
        case .blur: return "Blur"
        case .highlight: return "Highlight"
        case .pen: return "Pen"
        case .step: return "Numbered step"
        case .crop: return "Crop"
        case .readText: return "Copy text from an area"
        }
    }
    var symbol: String {
        switch self {
        case .select: return "cursorarrow"
        case .arrow: return "arrow.up.left"
        case .text: return "textformat"
        case .box: return "rectangle"
        case .blur: return "circle.grid.3x3"
        case .highlight: return "highlighter"
        case .pen: return "pencil.tip"
        case .step: return "1.circle"
        case .crop: return "crop"
        case .readText: return "text.viewfinder"
        }
    }
}

enum MarkKind: String, Codable { case arrow, box, text, bubble, blur, highlight, pen, step }

/// One annotation, in image pixel coordinates (top-left origin).
struct Mark: Identifiable, Codable {
    var id = UUID()
    var kind: MarkKind
    var a: CGPoint
    var b: CGPoint
    var points: [CGPoint] = []
    var color: Int
    var size: Int          // 0 thin, 1 medium, 2 thick
    var text = ""
    var number = 0

    var rect: CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    mutating func move(by d: CGSize) {
        a.x += d.width; a.y += d.height
        b.x += d.width; b.y += d.height
        points = points.map { CGPoint(x: $0.x + d.width, y: $0.y + d.height) }
    }

    /// Dragging a label with a pointer moves only the label; the pointer's tip stays on its target.
    mutating func drag(by d: CGSize) {
        if kind == .bubble { b.x += d.width; b.y += d.height } else { move(by: d) }
    }
}

enum Palette {
    static let colors: [Color] = [
        Color(red: 1, green: 0.23, blue: 0.19), Color(red: 1, green: 0.84, blue: 0.04),
        Color(red: 0.04, green: 0.52, blue: 1), .white, Color(white: 0.11)]
    static let names = ["Red", "Yellow", "Blue", "White", "Black"]
    static let hex = ["#FF3B30", "#FFD60A", "#0A84FF", "#FFFFFF", "#1D1D1F"]
    static let sizeNames = ["Thin", "Medium", "Thick"]
}

final class EditorModel: ObservableObject {
    let itemID: UUID
    let base: CGImage
    let pixelated: CGImage
    let pixelSize: CGSize
    let scale: CGFloat           // pixels per point (2 on Retina captures)
    /// One "point" of stroke in image pixels, so marks look the same on any capture.
    var unit: CGFloat { scale }

    @Published var marks: [Mark] = []
    @Published var crop: CGRect?
    @Published var tool: Tool = .arrow
    @Published var color = 0
    @Published var size = 1
    @Published var selected: UUID?
    @Published var draft: Mark?
    @Published var cropDraft: CGRect?
    @Published var readDraft: CGRect?
    /// Copies the text inside an area of the screenshot (set by the window).
    var readText: ((CGRect) -> Void)?
    @Published var editingText: UUID?
    /// The words in the open text box, so its label grows live as you type.
    @Published var draftText = ""
    /// What the editor shows: the picture plus room around it to draw into.
    @Published var world: CGRect = .zero
    /// Fills the space a drawing adds past the screenshot's edges.
    let edgeColor: Color
    @Published var hoverHex = "—"
    @Published var zoom: CGFloat = 1
    @Published var note: String?
    @Published var pinned: Bool
    var dirty = false

    private var undoStack: [([Mark], CGRect?)] = []
    private let rep: NSBitmapImageRep

    init(item: ShelfItem, image: CGImage, pointWidth: CGFloat) {
        itemID = item.id
        base = image
        pixelSize = CGSize(width: image.width, height: image.height)
        scale = max(1, CGFloat(image.width) / max(pointWidth, 1))
        pixelated = Self.pixelate(image)
        rep = NSBitmapImageRep(cgImage: image)
        edgeColor = Self.edgeColor(rep)
        pinned = item.isPinned
        refreshWorld()
    }

    var imageRect: CGRect { CGRect(origin: .zero, size: pixelSize) }

    /// The finished picture's area: the screenshot plus anything drawn past its
    /// edges (with a little breathing room), at most 6,000pt each way, like Shottr.
    var canvas: CGRect {
        var r = imageRect
        for m in marks where m.kind != .blur { r = r.union(bounds(m)) }
        let room = 12 * unit, img = imageRect
        if r.minX < img.minX { r.origin.x -= room; r.size.width += room }
        if r.minY < img.minY { r.origin.y -= room; r.size.height += room }
        if r.maxX > img.maxX { r.size.width += room }
        if r.maxY > img.maxY { r.size.height += room }
        return r.intersection(img.insetBy(dx: -6000 * unit, dy: -6000 * unit)).integral
    }

    /// What Copy and Save produce: the crop if one is set, else the whole canvas.
    var outputRect: CGRect {
        if let c = crop?.intersection(canvas).integral, c.width > 4, c.height > 4 { return c }
        return canvas
    }

    /// Closes the open label, keeping its words (an empty label is removed).
    func finishText() {
        guard let id = editingText, let i = marks.firstIndex(where: { $0.id == id }) else { return }
        let t = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !marks[i].text.isEmpty && t != marks[i].text { snapshot() }   // new labels already have their undo step
        if t.isEmpty { marks.remove(at: i) } else { marks[i].text = t }
        editingText = nil
        draftText = ""
        dirty = true
        refreshWorld()
    }

    /// Call after a gesture ends (not during one, so the view doesn't rescale under the pointer).
    func refreshWorld() {
        let margin = max(48 * unit, 0.06 * max(pixelSize.width, pixelSize.height))
        let w = canvas.insetBy(dx: -margin, dy: -margin).integral
        if w != world { world = w }
    }

    /// Everything a mark paints, in image pixels.
    func bounds(_ m: Mark) -> CGRect {
        let w = Self.strokeWidth(m.size) * unit
        switch m.kind {
        case .pen:
            let xs = m.points.map(\.x), ys = m.points.map(\.y)
            return CGRect(x: xs.min() ?? 0, y: ys.min() ?? 0, width: (xs.max() ?? 0) - (xs.min() ?? 0),
                          height: (ys.max() ?? 0) - (ys.min() ?? 0)).insetBy(dx: -w / 2, dy: -w / 2)
        case .text: return textBox(m)
        case .bubble: return textBox(m).union(CGRect(origin: m.a, size: .zero))
        case .step:
            let r = Self.stepRadius(m.size) * unit
            return CGRect(x: m.a.x - r, y: m.a.y - r, width: r * 2, height: r * 2)
        case .arrow:
            let pad = max(w * 4, 12 * unit) * 0.5 + w
            return m.rect.insetBy(dx: -pad, dy: -pad)
        case .box: return m.rect.insetBy(dx: -w / 2, dy: -w / 2)
        case .blur, .highlight: return m.rect
        }
    }

    /// The average color along the screenshot's border.
    static func edgeColor(_ rep: NSBitmapImageRep) -> Color {
        let w = rep.pixelsWide, h = rep.pixelsHigh
        var r = 0.0, g = 0.0, b = 0.0, n = 0.0
        func add(_ x: Int, _ y: Int) {
            guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return }
            r += c.redComponent; g += c.greenComponent; b += c.blueComponent; n += 1
        }
        let step = max(1, (w + h) / 200)
        for x in stride(from: 0, to: w, by: step) { add(x, 0); add(x, h - 1) }
        for y in stride(from: 0, to: h, by: step) { add(0, y); add(w - 1, y) }
        guard n > 0 else { return .white }
        return Color(.sRGB, red: r / n, green: g / n, blue: b / n)
    }

    var nextStep: Int { (marks.filter { $0.kind == .step }.map(\.number).max() ?? 0) + 1 }

    func snapshot() {
        undoStack.append((marks, crop))
        if undoStack.count > 100 { undoStack.removeFirst() }
        dirty = true
    }

    func undo() {
        guard let last = undoStack.popLast() else { return }
        marks = last.0
        crop = last.1
        selected = nil
        refreshWorld()
    }

    func deleteSelected() {
        guard let id = selected else { return }
        snapshot()
        marks.removeAll { $0.id == id }
        selected = nil
        refreshWorld()
    }

    func setColor(_ c: Int) {
        color = c
        if let id = selected, let i = marks.firstIndex(where: { $0.id == id }) {
            snapshot(); marks[i].color = c
        }
    }

    func setSize(_ s: Int) {
        size = s
        if let id = selected, let i = marks.firstIndex(where: { $0.id == id }) {
            snapshot(); marks[i].size = s
        }
    }

    func hit(_ p: CGPoint) -> UUID? {
        let pad = 8 * unit
        for m in marks.reversed() {
            let r = [.text, .bubble].contains(m.kind) ? textBox(m) : bounds(m)
            if r.insetBy(dx: -pad, dy: -pad).contains(p) { return m.id }
        }
        return nil
    }

    func hex(at p: CGPoint) -> String {
        let x = Int(p.x), y = Int(p.y)
        guard x >= 0, y >= 0, x < rep.pixelsWide, y < rep.pixelsHigh,
              let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return "—" }
        return String(format: "#%02X%02X%02X", Int(c.redComponent * 255), Int(c.greenComponent * 255), Int(c.blueComponent * 255))
    }

    static func strokeWidth(_ s: Int) -> CGFloat { [2, 4, 7][s] }

    // Typing, the screen and the export all lay words out with these, so a
    // label never jumps or resizes when you click in or out of it.
    static func labelFont(_ fs: CGFloat) -> NSFont { .systemFont(ofSize: fs, weight: .bold) }
    static func labelInk(_ color: Int) -> NSColor { color == 3 ? .black : .white }
    static func labelPad(_ fs: CGFloat) -> CGSize { CGSize(width: fs * 0.5, height: fs * 0.28) }
    static func labelRadius(_ fs: CGFloat) -> CGFloat { fs * 0.4 }

    /// Size of a label (several lines allowed), in image pixels.
    static func textBoxSize(_ text: String, size: Int, unit: CGFloat) -> CGSize {
        let fs = fontSize(size) * unit
        // An empty last line (just pressed Return) still takes room.
        let str = text.isEmpty || text.hasSuffix("\n") ? text + " " : text
        let r = NSAttributedString(string: str, attributes: [.font: labelFont(fs)])
            .boundingRect(with: CGSize(width: 100_000, height: 100_000), options: [.usesLineFragmentOrigin])
        let pad = labelPad(fs)
        return CGSize(width: ceil(r.width) + pad.width * 2, height: ceil(r.height) + pad.height * 2)
    }

    /// Where a label sits: a plain label at its point, one with a pointer at b (a is the pointer's tip).
    func textBox(_ m: Mark) -> CGRect {
        let origin = m.kind == .bubble ? m.b : m.a
        let text = m.id == editingText ? draftText : m.text
        return CGRect(origin: origin, size: Self.textBoxSize(text, size: m.size, unit: unit))
    }
    static func fontSize(_ s: Int) -> CGFloat { [13, 18, 26][s] }
    static func stepRadius(_ s: Int) -> CGFloat { [10, 13, 17][s] }

    static func pixelate(_ cg: CGImage) -> CGImage {
        let input = CIImage(cgImage: cg)
        let f = CIFilter(name: "CIPixellate")!
        f.setValue(input.clampedToExtent(), forKey: kCIInputImageKey)
        f.setValue(max(10, CGFloat(cg.width) / 70), forKey: kCIInputScaleKey)
        let ctx = CIContext()
        return f.outputImage.flatMap { ctx.createCGImage($0, from: input.extent) } ?? cg
    }

    /// The finished picture: base + marks, cropped if a crop is set.
    @MainActor
    func render() -> CGImage? {
        let area = outputRect
        let view = MarkupLayer(model: self, showUI: false, area: area, k: 1)
            .frame(width: area.width, height: area.height)
        let r = ImageRenderer(content: view)
        r.scale = 1
        return r.cgImage
    }
}

// MARK: - Drawing (shared by the screen and the export)

struct MarkupLayer: View {
    @ObservedObject var model: EditorModel
    var showUI: Bool
    /// The part of the picture shown, in image pixels (it can reach past the screenshot).
    var area: CGRect
    /// Screen points per image pixel (1 when exporting).
    var k: CGFloat

    var body: some View {
        let canvas = model.canvas
        ZStack(alignment: .topLeading) {
            // The space past the screenshot's edges, then the screenshot itself.
            Rectangle().fill(model.edgeColor)
                .frame(width: canvas.width * k, height: canvas.height * k)
                .offset(x: (canvas.minX - area.minX) * k, y: (canvas.minY - area.minY) * k)
            Image(decorative: model.base, scale: 1)
                .resizable()
                .frame(width: model.pixelSize.width * k, height: model.pixelSize.height * k)
                .offset(x: -area.minX * k, y: -area.minY * k)
            Canvas { ctx, _ in
                ctx.scaleBy(x: k, y: k)
                ctx.translateBy(x: -area.minX, y: -area.minY)
                var all = model.marks
                if let d = model.draft { all.append(d) }
                for m in all where m.kind == .blur { drawBlur(m, &ctx) }
                for m in all where m.kind != .blur { draw(m, &ctx) }
                if showUI {
                    if let id = model.selected, let m = model.marks.first(where: { $0.id == id }) { drawSelection(m, &ctx) }
                    if let c = model.cropDraft ?? model.crop { drawCrop(c, &ctx) }
                    if let r = model.readDraft {
                        ctx.stroke(Path(r), with: .color(.white), style: StrokeStyle(lineWidth: 1.5 / k, dash: [6 / k, 4 / k]))
                    }
                }
            }
        }
        .frame(width: area.width * k, height: area.height * k, alignment: .topLeading)
        .clipped()
    }

    private var u: CGFloat { model.unit }

    private func drawBlur(_ m: Mark, _ ctx: inout GraphicsContext) {
        ctx.drawLayer { layer in
            layer.clip(to: Path(roundedRect: m.rect.intersection(model.imageRect), cornerRadius: 4 * u))
            layer.draw(Image(decorative: model.pixelated, scale: 1), in: model.imageRect)
        }
    }

    private func draw(_ m: Mark, _ ctx: inout GraphicsContext) {
        let color = Palette.colors[m.color]
        let w = EditorModel.strokeWidth(m.size) * u
        let style = StrokeStyle(lineWidth: w, lineCap: .round, lineJoin: .round)
        switch m.kind {
        case .box:
            ctx.stroke(Path(roundedRect: m.rect, cornerRadius: 4 * u), with: .color(color), style: style)
        case .highlight:
            ctx.fill(Path(m.rect), with: .color(color.opacity(0.4)))
        case .arrow:
            let angle = atan2(m.b.y - m.a.y, m.b.x - m.a.x)
            let head = max(w * 4, 12 * u)
            var p = Path()
            p.move(to: m.a); p.addLine(to: m.b)
            p.move(to: CGPoint(x: m.b.x - head * cos(angle - 0.5), y: m.b.y - head * sin(angle - 0.5)))
            p.addLine(to: m.b)
            p.addLine(to: CGPoint(x: m.b.x - head * cos(angle + 0.5), y: m.b.y - head * sin(angle + 0.5)))
            ctx.stroke(p, with: .color(.white.opacity(0.85)), style: StrokeStyle(lineWidth: w + 2 * u, lineCap: .round, lineJoin: .round))
            ctx.stroke(p, with: .color(color), style: style)
        case .pen:
            guard let first = m.points.first else { return }
            var p = Path()
            p.move(to: first)
            for pt in m.points.dropFirst() { p.addLine(to: pt) }
            ctx.stroke(p, with: .color(color), style: style)
        case .text, .bubble:
            let fs = EditorModel.fontSize(m.size) * u
            let box = model.textBox(m)
            // Pointer and label are filled separately: as one path their overlap would cancel out.
            if m.kind == .bubble, let tail = Self.pointer(from: box, to: m.a, fs: fs) {
                ctx.fill(tail, with: .color(color))
                ctx.stroke(tail, with: .color(color), style: StrokeStyle(lineWidth: Self.tailRound(fs), lineJoin: .round))
            }
            ctx.fill(Path(roundedRect: box, cornerRadius: EditorModel.labelRadius(fs)), with: .color(color))
            // While typing, the text box on top shows the words.
            if showUI && m.id == model.editingText { return }
            let pad = EditorModel.labelPad(fs)
            let words = NSAttributedString(string: m.text, attributes: [
                .font: EditorModel.labelFont(fs), .foregroundColor: EditorModel.labelInk(m.color)])
            ctx.withCGContext { cg in
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)
                words.draw(with: CGRect(x: box.minX + pad.width, y: box.minY + pad.height, width: 100_000, height: 100_000),
                           options: [.usesLineFragmentOrigin])
                NSGraphicsContext.restoreGraphicsState()
            }
        case .step:
            let r = EditorModel.stepRadius(m.size) * u
            let c = CGRect(x: m.a.x - r, y: m.a.y - r, width: r * 2, height: r * 2)
            ctx.fill(Path(ellipseIn: c), with: .color(color))
            ctx.stroke(Path(ellipseIn: c), with: .color(.white), lineWidth: 1.5 * u)
            let fg: Color = m.color == 3 ? .black : .white
            let t = ctx.resolve(Text("\(m.number)").font(.system(size: r * 1.1, weight: .bold)).foregroundColor(fg))
            ctx.draw(t, at: m.a, anchor: .center)
        case .blur:
            break
        }
    }

    /// How much the tail's tip is rounded (it's also stroked with a round join).
    static func tailRound(_ fs: CGFloat) -> CGFloat { fs * 0.14 }

    /// A speech-bubble tail with straight sides: it leaves the label's edge
    /// nearest the tip through small rounded fillets, so every corner is soft.
    static func pointer(from box: CGRect, to tip: CGPoint, fs: CGFloat) -> Path? {
        if box.insetBy(dx: -2, dy: -2).contains(tip) { return nil }
        let half = fs * 0.4, flare = fs * 0.3
        let keep = EditorModel.labelRadius(fs) * 1.6 + half + flare   // well clear of the label's round corners
        let sink = tailRound(fs) / 2 + 0.5                            // the round stroke must not poke out of the edge
        func clamp(_ v: CGFloat, _ lo: CGFloat, _ hi: CGFloat) -> CGFloat { lo < hi ? min(max(v, lo), hi) : (lo + hi) / 2 }
        // Base corners (b0, b1) on the edge, and fillet starts (p0, p1) a little further out along it.
        let b0, b1, p0, p1: CGPoint
        if tip.y > box.maxY || tip.y < box.minY {
            let y = tip.y > box.maxY ? box.maxY - sink : box.minY + sink
            let x = clamp(tip.x, box.minX + keep, box.maxX - keep)
            b0 = CGPoint(x: x - half, y: y); b1 = CGPoint(x: x + half, y: y)
            p0 = CGPoint(x: x - half - flare, y: y); p1 = CGPoint(x: x + half + flare, y: y)
        } else {
            let x = tip.x > box.maxX ? box.maxX - sink : box.minX + sink
            let y = clamp(tip.y, box.minY + keep, box.maxY - keep)
            b0 = CGPoint(x: x, y: y - half); b1 = CGPoint(x: x, y: y + half)
            p0 = CGPoint(x: x, y: y - half - flare); p1 = CGPoint(x: x, y: y + half + flare)
        }
        // Where each straight side starts: `flare` along the way from its base corner to the tip.
        func toward(_ from: CGPoint) -> CGPoint {
            let dx = tip.x - from.x, dy = tip.y - from.y, len = max(hypot(dx, dy), 1)
            let d = min(flare, len / 2)
            return CGPoint(x: from.x + dx / len * d, y: from.y + dy / len * d)
        }
        var p = Path()
        p.move(to: p0)
        p.addQuadCurve(to: toward(b0), control: b0)
        p.addLine(to: tip)
        p.addLine(to: toward(b1))
        p.addQuadCurve(to: p1, control: b1)
        p.closeSubpath()
        return p
    }

    private func drawSelection(_ m: Mark, _ ctx: inout GraphicsContext) {
        let r = ([.text, .bubble].contains(m.kind) ? model.textBox(m) : model.bounds(m)).insetBy(dx: -4 / k, dy: -4 / k)
        ctx.stroke(Path(r), with: .color(.white), style: StrokeStyle(lineWidth: 1.2 / k, dash: [4 / k, 3 / k]))
        if m.kind == .bubble {
            // The pointer's tip: drag it to aim the label at something else.
            let h = EditorCanvas.tipHandle / k
            let dot = Path(ellipseIn: CGRect(x: m.a.x - h, y: m.a.y - h, width: h * 2, height: h * 2))
            ctx.fill(dot, with: .color(.white))
            ctx.stroke(dot, with: .color(.black.opacity(0.6)), lineWidth: 1 / k)
        }
    }

    private func drawCrop(_ c: CGRect, _ ctx: inout GraphicsContext) {
        var outside = Path(area)
        outside.addRect(c)
        ctx.fill(outside, with: .color(.black.opacity(0.55)), style: FillStyle(eoFill: true))
        ctx.stroke(Path(c), with: .color(.white), lineWidth: 1.5 / k)
    }
}

// MARK: - Window

final class EditorController: NSObject, NSWindowDelegate {
    private let store: ShelfStore
    private var windows: [UUID: NSWindow] = [:]
    private var models: [ObjectIdentifier: EditorModel] = [:]
    private var monitor: Any?

    init(store: ShelfStore) { self.store = store }

    func open(_ item: ShelfItem) {
        if let w = windows[item.id] { NSApp.activate(ignoringOtherApps: true); w.makeKeyAndOrderFront(nil); return }
        guard let ns = store.image(for: item),
              let cg = ns.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        let screen = CaptureController.screenUnderMouse()
        let pointWidth = CGFloat(cg.width) / screen.backingScaleFactor
        // Reopening an edited screenshot starts from the original with its marks
        // still movable, not from the flattened picture.
        let base = store.original(item.id) ?? cg
        let model = EditorModel(item: item, image: base, pointWidth: pointWidth)
        if let saved = store.loadEdits(item.id) {
            model.marks = saved.marks
            model.crop = saved.crop
            model.refreshWorld()
        }

        let imgPts = CGSize(width: model.world.width / model.scale, height: model.world.height / model.scale)
        let vf = screen.visibleFrame
        let maxW = vf.width * 0.85, maxH = vf.height * 0.85 - 38
        let fit = min(1, maxW / imgPts.width, maxH / imgPts.height)
        let size = NSSize(width: max(760, imgPts.width * fit), height: max(420, imgPts.height * fit + 38))

        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                         styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.title = "Edit · \(item.title)"
        w.isReleasedWhenClosed = false
        w.appearance = NSAppearance(named: .darkAqua)
        w.backgroundColor = .black
        w.delegate = self
        w.contentView = NSHostingView(rootView: EditorView(model: model, actions: EditorActions(
            copy: { [weak self, weak model, weak w] in if let model { self?.copy(model, closing: w) } },
            save: { [weak self, weak model] in if let model { self?.save(model) } },
            pin: { [weak self, weak model] in if let model { self?.togglePin(model) } })))
        model.readText = { [weak self, weak model] rect in if let model { self?.copyText(model, in: rect) } }
        w.center()
        windows[item.id] = w
        models[ObjectIdentifier(w)] = model
        installMonitor()
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }

    // MARK: Actions

    private func bake(_ model: EditorModel) -> CGImage? {
        // Always called from the main thread (buttons, keys, closing the window).
        model.finishText()
        guard let out = MainActor.assumeIsolated({ model.render() }) else { return nil }
        if model.dirty {
            store.saveEdits(model.itemID, original: model.base,
                            edits: SavedEdits(marks: model.marks, crop: model.crop), result: out)
            model.dirty = false
        }
        return out
    }

    /// Copies the edited picture and closes the editor: copying means you're done.
    private func copy(_ model: EditorModel, closing w: NSWindow?) {
        guard let out = bake(model) else { return }
        ShelfStore.copyToClipboard(NSImage(cgImage: out, size: NSSize(width: CGFloat(out.width) / model.scale, height: CGFloat(out.height) / model.scale)))
        w?.close()
    }

    private func save(_ model: EditorModel) {
        _ = bake(model)
        guard let item = store.item(model.itemID) else { return }
        flash(model, store.saveToPictures(item) == nil ? "Couldn't save" : "Saved")
    }

    /// Copies the words inside an area of the original (so marks don't get in the way).
    private func copyText(_ model: EditorModel, in rect: CGRect) {
        guard let part = model.base.cropping(to: rect.intersection(model.imageRect).integral) else { return }
        TextReader.read(part) { [weak self, weak model] found in
            guard let model else { return }
            switch found {
            case let .text(t), let .qr(t):
                CaptureController.copyString(t)
                self?.flash(model, "Copied text")
            case .nothing:
                self?.flash(model, "No text found")
            }
        }
    }

    private func togglePin(_ model: EditorModel) {
        model.pinned.toggle()
        store.setPinned(model.itemID, model.pinned)
        flash(model, model.pinned ? "Pinned. It won't be cleared." : "Unpinned")
    }

    private func flash(_ model: EditorModel, _ text: String) {
        model.note = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { [weak model] in
            if model?.note == text { model?.note = nil }
        }
    }

    // MARK: Keys

    private func installMonitor() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, let w = NSApp.keyWindow, let model = self.models[ObjectIdentifier(w)] else { return e }
            // While a text box is open, every key is typing, never a tool shortcut.
            if model.editingText != nil || w.firstResponder is NSText || w.firstResponder is NSTextField { return e }
            return self.handleKey(e, model, w) ? nil : e
        }
    }

    private func handleKey(_ e: NSEvent, _ model: EditorModel, _ w: NSWindow) -> Bool {
        let cmd = e.modifierFlags.contains(.command)
        let ch = (e.charactersIgnoringModifiers ?? "").lowercased()
        if cmd {
            switch ch {
            case "c": copy(model, closing: w)                     // ⌘C and ⇧⌘C
            case "s": save(model)
            case "z": model.undo()
            case "p": togglePin(model)
            case "w": w.performClose(nil)
            default: return false
            }
            return true
        }
        switch e.keyCode {
        case 51, 117: model.deleteSelected(); return true          // Delete
        case 53:                                                   // Esc
            if model.cropDraft != nil { model.cropDraft = nil } else { model.selected = nil }
            return true
        case 48:                                                   // Tab: copy picked color
            let pb = NSPasteboard.general
            pb.clearContents(); pb.setString(model.hoverHex, forType: .string)
            flash(model, "Copied \(model.hoverHex)")
            return true
        default: break
        }
        if let tool = Tool.allCases.first(where: { $0.key.lowercased() == ch }) {
            model.tool = tool
            if tool != .select { model.selected = nil }
            return true
        }
        return false
    }

    // MARK: Closing keeps your edits

    func windowWillClose(_ n: Notification) {
        guard let w = n.object as? NSWindow, let model = models[ObjectIdentifier(w)] else { return }
        if model.dirty { _ = bake(model) }
        models[ObjectIdentifier(w)] = nil
        windows[model.itemID] = nil
    }
}

// MARK: - Editor view

struct EditorActions {
    let copy: () -> Void
    let save: () -> Void
    let pin: () -> Void
}

struct EditorView: View {
    @ObservedObject var model: EditorModel
    let actions: EditorActions

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            GeometryReader { geo in
                let world = model.world
                let k = min(geo.size.width / world.width, geo.size.height / world.height, 1 / model.scale)
                ZStack {
                    Color.black
                    EditorCanvas(model: model, displayScale: k)
                        .frame(width: world.width * k, height: world.height * k)
                }
                .onAppear { model.zoom = k * model.scale }
                .onChange(of: geo.size) { _, _ in model.zoom = k * model.scale }
                .onChange(of: model.world) { _, _ in model.zoom = k * model.scale }
            }
        }
        .background(Color.black)
    }

    private var toolbar: some View {
        HStack(spacing: 2) {
            Color.clear.frame(width: 70, height: 1)    // traffic lights
            ToolButton(symbol: "doc.on.doc", label: "Copy", key: "⌘C", on: false, action: actions.copy)
            ToolButton(symbol: "square.and.arrow.down", label: "Save as a file", key: "⌘S", on: false, action: actions.save)
            ToolButton(symbol: model.pinned ? "pin.fill" : "pin", label: "Pin", key: "⌘P", on: model.pinned, action: actions.pin)
            divider
            ForEach(Tool.allCases, id: \.self) { t in
                ToolButton(symbol: t.symbol, label: t.name, key: t.key, on: model.tool == t) {
                    model.tool = t
                    if t != .select { model.selected = nil }
                }
            }
            divider
            Menu {
                ForEach(0..<Palette.colors.count, id: \.self) { i in
                    Button(Palette.names[i]) { model.setColor(i) }
                }
            } label: {
                Circle().fill(Palette.colors[model.color]).frame(width: 13, height: 13)
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.8), lineWidth: 1.5))
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 30, height: 28)
            .help("Color")
            Menu {
                ForEach(0..<3, id: \.self) { i in Button(Palette.sizeNames[i]) { model.setSize(i) } }
            } label: {
                RoundedRectangle(cornerRadius: 2).fill(Color.secondary).frame(width: 14, height: [1.5, 3, 5][model.size])
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 30, height: 28)
            .help("Thickness")
            ToolButton(symbol: "arrow.uturn.backward", label: "Undo", key: "⌘Z", on: false, action: model.undo)

            Spacer(minLength: 8)
            if let note = model.note {
                Text(note).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.secondary)
                    .transition(.opacity)
            }
            readout(model.hoverHex, "Tab to copy")
            readout("\(Int(model.outputRect.width / model.scale))×\(Int(model.outputRect.height / model.scale))", "Image size")
            readout("\(Int((model.zoom * 100).rounded()))%", "Zoom")
        }
        .padding(.trailing, 12)
        .frame(height: 38)
        .background(WindowDragArea().background(Color(white: 0.11)))
        .overlay(Rectangle().fill(Color.white.opacity(0.08)).frame(height: 0.5), alignment: .bottom)
    }

    private var divider: some View {
        Rectangle().fill(Color.white.opacity(0.12)).frame(width: 1, height: 16).padding(.horizontal, 6)
    }

    private func readout(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value).font(.system(size: 10.5, weight: .semibold)).monospacedDigit()
            Text(label).font(.system(size: 9.5)).foregroundStyle(.secondary)
        }
        .frame(minWidth: 58, alignment: .leading)
    }
}

struct ToolButton: View {
    let symbol: String
    let label: String
    let key: String
    let on: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13)).frame(width: 30, height: 28)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(on ? 0.16 : (hover ? 0.08 : 0))))
        }
        .buttonStyle(.plain)
        .foregroundStyle(on ? .primary : .secondary)
        .onHover { hover = $0 }
        .help("\(label)  \(key)")
        .accessibilityLabel(label)
    }
}

/// Lets the toolbar's empty space move the window, like a title bar.
struct WindowDragArea: NSViewRepresentable {
    final class DragView: NSView {
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
    }
    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

// MARK: - Canvas with gestures

struct EditorCanvas: View {
    @ObservedObject var model: EditorModel
    let displayScale: CGFloat
    /// Radius of a pointer's tip handle, in screen points.
    static let tipHandle: CGFloat = 5

    private enum Grab {
        case move(UUID), tip(UUID)
        var id: UUID { switch self { case let .move(id), let .tip(id): return id } }
    }
    @State private var dragStart: CGPoint?
    @State private var grab: Grab?
    @State private var wasSelected = false
    @State private var moved = false
    @State private var lastMove: CGPoint?
    @State private var closedTextThisClick = false

    private var k: CGFloat { displayScale }
    private func toPixels(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x / k + model.world.minX, y: p.y / k + model.world.minY) }

    var body: some View {
        // The text box sits beside the drawing layer, not inside it, so the
        // drawing gesture never steals its clicks or keyboard focus.
        ZStack(alignment: .topLeading) {
            Color(white: 0.13)    // room to draw past the screenshot
            MarkupLayer(model: model, showUI: true, area: model.world, k: k)
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    if case let .active(p) = phase { model.hoverHex = model.hex(at: toPixels(p)) }
                }
                .gesture(DragGesture(minimumDistance: 0).onChanged(changed).onEnded(ended))
            if let id = model.editingText, let m = model.marks.first(where: { $0.id == id }) {
                let fs = EditorModel.fontSize(m.size) * model.unit
                let box = model.textBox(m)
                let pad = EditorModel.labelPad(fs)
                // Return starts a new line; Esc or a click elsewhere finishes.
                LabelTextView(text: $model.draftText, font: EditorModel.labelFont(fs * k),
                              ink: EditorModel.labelInk(m.color), done: { model.finishText() })
                    .frame(width: (box.width - pad.width) * k, height: (box.height - pad.height * 2) * k)
                    .offset(x: (box.minX + pad.width - model.world.minX) * k, y: (box.minY + pad.height - model.world.minY) * k)
                    .id(id)
            }
        }
        .clipped()
        .onChange(of: model.tool) { _, _ in model.finishText() }
    }

    private func edit(_ id: UUID) {
        model.draftText = model.marks.first { $0.id == id }?.text ?? ""
        model.selected = nil
        model.editingText = id
    }

    /// What a press picks up: a pointer's tip first, then whatever is under it.
    private func grabAt(_ s: CGPoint) -> Grab? {
        let reach = (Self.tipHandle + 5) / k
        if let m = model.marks.last(where: { $0.kind == .bubble && hypot($0.a.x - s.x, $0.a.y - s.y) <= reach }) {
            return .tip(m.id)
        }
        guard let id = model.hit(s), let m = model.marks.first(where: { $0.id == id }) else { return nil }
        return model.tool == .select || [.text, .bubble].contains(m.kind) ? .move(id) : nil
    }

    /// A new label with a pointer from `tip`; it sits beside `p`, on the side away from the tip.
    private func labelWithPointer(from tip: CGPoint, at p: CGPoint) -> Mark {
        let size = EditorModel.textBoxSize("", size: model.size, unit: model.unit)
        let x = p.x < tip.x ? p.x - size.width : p.x
        return Mark(kind: .bubble, a: tip, b: CGPoint(x: x, y: p.y - size.height / 2), color: model.color, size: model.size)
    }

    private func changed(_ v: DragGesture.Value) {
        let p = toPixels(v.location)
        if model.editingText != nil { model.finishText(); closedTextThisClick = true }
        if dragStart == nil {
            let s = toPixels(v.startLocation)
            dragStart = s; lastMove = s; moved = false
            if model.tool == .select || model.tool == .text {
                grab = grabAt(s)
                wasSelected = grab != nil && model.selected == grab?.id
                if model.tool == .select || grab != nil { model.selected = grab?.id }
            }
        }
        guard let s = dragStart else { return }
        if let g = grab {
            guard let last = lastMove, let i = model.marks.firstIndex(where: { $0.id == g.id }) else { return }
            if !moved {
                guard hypot(v.translation.width, v.translation.height) > 3 else { return }
                model.snapshot(); moved = true
            }
            switch g {
            case .move: model.marks[i].drag(by: CGSize(width: p.x - last.x, height: p.y - last.y))
            case .tip: model.marks[i].a = p
            }
            lastMove = p
            return
        }
        switch model.tool {
        case .text:
            // Dragging out a label gives it a pointer to where you started.
            let far = hypot(v.translation.width, v.translation.height) > 12
            model.draft = far && !closedTextThisClick ? labelWithPointer(from: s, at: p) : nil
        case .arrow: model.draft = Mark(kind: .arrow, a: s, b: p, color: model.color, size: model.size)
        case .box: model.draft = Mark(kind: .box, a: s, b: p, color: model.color, size: model.size)
        case .blur: model.draft = Mark(kind: .blur, a: s, b: p, color: model.color, size: model.size)
        case .highlight: model.draft = Mark(kind: .highlight, a: s, b: p, color: 1, size: model.size)
        case .pen:
            if model.draft == nil { model.draft = Mark(kind: .pen, a: s, b: s, points: [s], color: model.color, size: model.size) }
            model.draft?.points.append(p)
        case .crop:
            model.cropDraft = CGRect(x: min(s.x, p.x), y: min(s.y, p.y), width: abs(p.x - s.x), height: abs(p.y - s.y))
        case .readText:
            model.readDraft = CGRect(x: min(s.x, p.x), y: min(s.y, p.y), width: abs(p.x - s.x), height: abs(p.y - s.y))
        case .select, .step:
            break
        }
    }

    private func ended(_ v: DragGesture.Value) {
        let p = toPixels(v.location)
        defer {
            dragStart = nil; grab = nil; moved = false; lastMove = nil; closedTextThisClick = false
            model.draft = nil
            model.refreshWorld()    // the picture grows (or shrinks back) once the gesture is over
        }
        if let g = grab {
            // A click on a label: the Text tool edits it; Select edits it once it's selected.
            if !moved, case let .move(id) = g, let m = model.marks.first(where: { $0.id == id }),
               [.text, .bubble].contains(m.kind), model.tool == .text || wasSelected {
                edit(id)
            }
            return
        }
        // A click that only closed an open label shouldn't start another one.
        if closedTextThisClick && model.tool == .text { return }
        switch model.tool {
        case .text:
            model.snapshot()
            let h = EditorModel.textBoxSize("", size: model.size, unit: model.unit).height
            let m = model.draft ?? Mark(kind: .text, a: CGPoint(x: p.x, y: p.y - h / 2), b: p, color: model.color, size: model.size)
            model.marks.append(m)
            edit(m.id)
        case .step:
            model.snapshot()
            model.marks.append(Mark(kind: .step, a: p, b: p, color: model.color, size: model.size, number: model.nextStep))
        case .crop:
            if let c = model.cropDraft?.intersection(model.canvas), c.width > 8, c.height > 8 { model.snapshot(); model.crop = c }
            model.cropDraft = nil
        case .readText:
            if let r = model.readDraft?.intersection(model.imageRect), r.width > 8, r.height > 8 { model.readText?(r) }
            model.readDraft = nil
        case .select:
            break
        default:
            if let d = model.draft {
                let big = d.kind == .pen ? d.points.count > 2 : (d.rect.width > 4 || d.rect.height > 4)
                if big { model.snapshot(); model.marks.append(d); model.selected = nil }
            }
        }
    }
}

/// The typing box for a label: no insets or padding and the same font as the
/// finished label, so the words sit exactly where they'll be drawn.
struct LabelTextView: NSViewRepresentable {
    @Binding var text: String
    let font: NSFont
    let ink: NSColor
    let done: () -> Void

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: LabelTextView
        init(_ parent: LabelTextView) { self.parent = parent }
        func textDidChange(_ n: Notification) {
            if let v = n.object as? NSTextView { parent.text = v.string }
        }
        func textView(_ v: NSTextView, doCommandBy sel: Selector) -> Bool {
            if sel == #selector(NSResponder.cancelOperation(_:)) { parent.done(); return true }    // Esc
            return false
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextView {
        let v = NSTextView(frame: .zero)
        v.isRichText = false
        v.drawsBackground = false
        v.allowsUndo = true
        v.isAutomaticQuoteSubstitutionEnabled = false
        v.isAutomaticDashSubstitutionEnabled = false
        v.isContinuousSpellCheckingEnabled = false
        v.textContainerInset = .zero
        v.textContainer?.lineFragmentPadding = 0
        v.textContainer?.widthTracksTextView = false
        v.textContainer?.containerSize = NSSize(width: 100_000, height: 100_000)
        v.isHorizontallyResizable = false
        v.isVerticallyResizable = false
        v.string = text
        v.delegate = context.coordinator
        style(v)
        // Focus once it's in the window, or macOS ignores it.
        DispatchQueue.main.async {
            v.window?.makeFirstResponder(v)
            v.setSelectedRange(NSRange(location: (v.string as NSString).length, length: 0))
        }
        return v
    }

    func updateNSView(_ v: NSTextView, context: Context) {
        context.coordinator.parent = self
        if v.string != text { v.string = text }
        style(v)
    }

    private func style(_ v: NSTextView) {
        guard v.font != font || v.textColor != ink else { return }
        v.font = font
        v.textColor = ink
        v.insertionPointColor = ink
        v.typingAttributes = [.font: font, .foregroundColor: ink]
    }
}
