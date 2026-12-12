import CoreGraphics

/// Lines up two captures of the same area taken before and after a scroll,
/// and glues them into one tall image. Pure pixel maths, no AppKit, so
/// tools/check_stitch.sh can test it on its own.
enum Stitch {
    /// Each pixel row is fingerprinted in `strips` side-by-side parts, so a
    /// hover effect or a playing video spoils only its own part of the row.
    /// `plain` parts (all one colour, e.g. empty background) match anything,
    /// so they don't count as evidence.
    static let strips = 8
    struct Rows {
        var hash: [UInt64]          // row y, strip k at y * strips + k
        var plain: [Bool]
        var count: Int { hash.count / strips }
    }

    /// The right edge is left out of the fingerprints: macOS shows its overlay
    /// scroll bar there while scrolling, at a different place in every capture.
    static func rows(of image: CGImage, ignoringRight margin: Int) -> Rows? {
        guard let px = rgba(image) else { return nil }
        let w = image.width, h = image.height, used = max(strips, w - margin)
        var hash = [UInt64](repeating: 0, count: h * strips), plain = [Bool](repeating: true, count: h * strips)
        px.withUnsafeBufferPointer { p in
            for y in 0..<h {
                for k in 0..<strips {
                    let from = (y * w + used * k / strips) * 4, to = (y * w + used * (k + 1) / strips) * 4
                    var x: UInt64 = 0xcbf2_9ce4_8422_2325                  // FNV-1a
                    var flat = true
                    for i in from..<to {
                        x = (x ^ UInt64(p[i])) &* 0x100_0000_01b3
                        if flat && p[i] != p[from + (i - from) % 4] { flat = false }
                    }
                    hash[y * strips + k] = x
                    plain[y * strips + k] = flat
                }
            }
        }
        return Rows(hash: hash, plain: plain)
    }

    enum Match: Equatable {
        case same              // nothing moved: the bottom was reached
        case moved(Int)        // the content moved up by this many pixel rows
        case lost              // couldn't line them up
    }

    /// How far the content moved up between `a` and `b` (same size).
    static func match(_ a: Rows, _ b: Rows) -> Match {
        let h = a.count
        guard h == b.count, h > 8 else { return .lost }
        func score(_ s: Int) -> (Double, Int) {             // parts of b's row i == a's row i+s
            var hit = 0, seen = 0
            for j in 0..<((h - s) * strips) where !(a.plain[j + s * strips] && b.plain[j]) {
                seen += 1
                if a.hash[j + s * strips] == b.hash[j] { hit += 1 }
            }
            return (seen == 0 ? 0 : Double(hit) / Double(seen), seen)
        }
        let (still, stillSeen) = score(0)
        if stillSeen == 0 || still > 0.97 { return .same }
        let minOverlap = max(8, h / 12)
        var scores: [(s: Int, score: Double, hits: Int)] = []
        for s in 1...(h - minOverlap) {
            let (sc, seen) = score(s)
            if seen >= min(12, h - s) * 2 { scores.append((s, sc, Int(sc * Double(seen)))) }
        }
        // On a tie the smaller move wins (repeating patterns).
        guard let best = scores.max(by: { $0.score < $1.score || ($0.score == $1.score && $0.s > $1.s) }) else { return .lost }
        if still >= best.score { return still >= 0.2 ? .same : .lost }   // only something like a video changed
        if best.score >= 0.8 { return .moved(best.s) }
        // Below 80%: something in the area changes on its own (a video, an animation,
        // a pinned bar). Still fine if this shift clearly beats every other one.
        // Shifts a few rows off score a bit too (soft edges), so compare with ones further away.
        let runnerUp = scores.filter { abs($0.s - best.s) > 16 }.map(\.score).max() ?? 0
        return best.hits >= 48 && best.score >= 0.2 && best.score >= runnerUp * 1.8 ? .moved(best.s) : .lost
    }

    /// Stacks the pieces: the first capture whole, then from each later one
    /// only the rows that scrolled into view (its bottom `newRows`).
    static func join(_ first: CGImage, _ more: [(CGImage, Int)]) -> CGImage? {
        let w = first.width
        let total = first.height + more.reduce(0) { $0 + $1.1 }
        guard let ctx = CGContext(data: nil, width: w, height: total, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: first.colorSpace ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        // CoreGraphics counts y from the bottom: the first piece goes at the top.
        var top = total
        ctx.draw(first, in: CGRect(x: 0, y: top - first.height, width: w, height: first.height))
        top -= first.height
        for (img, n) in more {
            guard let part = img.cropping(to: CGRect(x: 0, y: img.height - n, width: w, height: n)) else { continue }
            ctx.draw(part, in: CGRect(x: 0, y: top - n, width: w, height: n))
            top -= n
        }
        return ctx.makeImage()
    }

    private static func rgba(_ image: CGImage) -> [UInt8]? {
        let w = image.width, h = image.height
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        let ok = buf.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return ok ? buf : nil
    }
}
