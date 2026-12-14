import AppKit

/// Scroll snap: scrolls a chosen area by itself and stitches one tall image.
///
/// Sidesnap sends scroll-wheel events to the area (this needs the
/// Accessibility permission), captures it after each step and keeps only the
/// rows that scrolled into view (see Stitch). It stops when the page stops
/// moving, when you click or press Esc, or at the size limit.
@MainActor
final class ScrollSnap {
    private static var running: ScrollSnap?
    nonisolated(unsafe) private(set) static var isRunning = false     // read from the shortcut handler, set on main

    private let rect: NSRect
    private let screen: NSScreen
    private let grab: (NSRect, NSScreen) async throws -> CGImage
    private var stopped = false
    private var monitors: [Any] = []

    /// About 20,000 pixels tall, or less for very wide areas, so memory stays sane.
    private static let maxPixels = 120_000_000
    private static let maxHeight = 20_000
    private static let maxSteps = 120

    private init(rect: NSRect, screen: NSScreen, grab: @escaping (NSRect, NSScreen) async throws -> CGImage) {
        self.rect = rect
        self.screen = screen
        self.grab = grab
    }

    /// Runs one Scroll snap and hands back the stitched image (nil if nothing was captured).
    static func run(_ rect: NSRect, on screen: NSScreen,
                    grab: @escaping (NSRect, NSScreen) async throws -> CGImage) async -> (CGImage, String)? {
        guard running == nil else { return nil }
        // Whole points (so whole pixels): a trackpad drag ends between pixels, and a
        // fractional area gets resampled differently in every capture, so no row matches.
        let snap = ScrollSnap(rect: rect.integral, screen: screen, grab: grab)
        running = snap
        isRunning = true
        defer { running = nil; isRunning = false }
        return await snap.go()
    }

    private func go() async -> (CGImage, String)? {
        let mouseBefore = NSEvent.mouseLocation
        var note: String? = nil
        startListening()
        defer {
            monitors.forEach(NSEvent.removeMonitor)
            if note == nil { TextHUD.hide() }                        // a note replaces the progress panel; leave it up
            CGWarpMouseCursorPosition(cg(mouseBefore))
        }
        CGWarpMouseCursorPosition(cg(NSPoint(x: rect.midX, y: rect.midY)))   // hover effects show up before the first capture
        try? await Task.sleep(nanoseconds: 150_000_000)             // let the picker fade and the app come forward
        guard var first = try? await grab(rect, screen), var prevRows = rows(first) else { return nil }
        // The app you picked from turns active again just now (its selection colours change)
        // and the pointer's hover effects appear: start from a picture that has stopped changing.
        for _ in 0..<6 {
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard let img = try? await grab(rect, screen), let r = rows(img) else { break }
            let settled = r.hash == prevRows.hash
            first = img; prevRows = r
            if settled { break }
        }
        let limit = min(Self.maxHeight, Self.maxPixels / max(1, first.width))
        var parts: [(CGImage, Int)] = []
        var height = first.height
        var stuck = 0

        progress(1)
        for _ in 0..<Self.maxSteps where !stopped {
            scroll(by: rect.height * 0.6)
            // Apps show the move at different speeds (Dia can take most of a second),
            // so look again every 150 ms for up to 1.2 s before calling it stuck.
            var next: CGImage?, nextRows: Stitch.Rows?, found = Stitch.Match.same
            for _ in 0..<8 where !stopped {
                try? await Task.sleep(nanoseconds: 150_000_000)
                guard let img = try? await grab(rect, screen), let r = rows(img) else { break }
                next = img; nextRows = r
                found = Stitch.match(prevRows, r)
                if found != .same { break }
            }
            if stopped { break }
            guard let next, let nextRows else { break }
            switch found {
            case .same:
                stuck += 1
                if stuck >= 2 { stopped = true }        // still nothing after two tries: the bottom (or it can't scroll)
                if parts.isEmpty && stuck >= 2 { note = "This area didn't scroll" }
            case let .moved(n):
                stuck = 0
                let take = min(n, limit - height)
                if take > 0 { parts.append((next, take)); height += take }
                prevRows = nextRows
                progress(parts.count + 1)
                if height >= limit { note = "Stopped at the size limit"; stopped = true }
            case .lost:
                note = "Stopped: the page jumped too far to line up"
                stopped = true
            }
        }
        if let note { TextHUD.show(note, detail: parts.isEmpty ? "Saved what was on screen." : nil, near: rect) }
        guard let image = parts.isEmpty ? first : Stitch.join(first, parts) else { return nil }
        return (image, parts.isEmpty ? "Area" : "Scroll")
    }

    // MARK: Pieces

    private func rows(_ image: CGImage) -> Stitch.Rows? {
        Stitch.rows(of: image, ignoringRight: Int(18 * screen.backingScaleFactor))
    }

    private func progress(_ screens: Int) {
        TextHUD.show(screens == 1 ? "Scrolling…" : "Scrolling… \(screens) screens",
                     detail: "Click or press Esc to stop", near: rect, hold: true)
    }

    /// Esc or any click stops it and keeps what's been captured so far.
    private func startListening() {
        let stop: (NSEvent) -> Void = { [weak self] e in
            if e.type == .keyDown && e.keyCode != 53 { return }
            Task { @MainActor in self?.stopped = true }
        }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown], handler: stop) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown], handler: { stop($0); return nil }) { monitors.append(m) }
    }

    /// Scrolls the content under the middle of the area down by about `points`,
    /// in small steps so apps with smooth scrolling follow along.
    private func scroll(by points: CGFloat) {
        let p = cg(NSPoint(x: rect.midX, y: rect.midY))
        CGWarpMouseCursorPosition(p)                                 // scroll goes to what's under the pointer
        let steps = 8
        for _ in 0..<steps {
            guard let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                                  wheel1: Int32(-(points / CGFloat(steps)).rounded()), wheel2: 0, wheel3: 0) else { continue }
            e.location = p
            e.post(tap: .cghidEventTap)
        }
    }

    /// AppKit's bottom-left global coordinates to CoreGraphics' top-left ones.
    private func cg(_ p: NSPoint) -> CGPoint {
        CGPoint(x: p.x, y: (NSScreen.screens.first?.frame.height ?? 0) - p.y)
    }
}
