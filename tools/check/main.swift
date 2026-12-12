// Self-check for Sources/Sidesnap/Stitch.swift. Run: tools/check_stitch.sh
import CoreGraphics
import Foundation

func page(_ w: Int, _ h: Int) -> CGImage {               // a made-up tall "document"
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
    var seed: UInt64 = 7
    for y in stride(from: 0, to: h, by: 23) where (y / 23) % 5 != 0 {       // "lines of text" with gaps
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        let len = 40 + Int(seed >> 33) % (w - 60)
        ctx.setFillColor(CGColor(red: 0.1, green: CGFloat(seed >> 56) / 255, blue: 0.3, alpha: 1))
        ctx.fill(CGRect(x: 10, y: y, width: len, height: 11))
    }
    return ctx.makeImage()!
}
func view(_ img: CGImage, top: Int, h: Int, header: Int = 0) -> CGImage {
    let part = img.cropping(to: CGRect(x: 0, y: top, width: img.width, height: h))!
    guard header > 0 else { return part }
    let ctx = CGContext(data: nil, width: img.width, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(part, in: CGRect(x: 0, y: 0, width: img.width, height: h))
    ctx.setFillColor(CGColor(red: 0.9, green: 0.2, blue: 0.2, alpha: 1))    // a pinned bar at the top
    ctx.fill(CGRect(x: 0, y: h - header, width: img.width, height: header))
    return ctx.makeImage()!
}
func rows(_ i: CGImage) -> Stitch.Rows { Stitch.rows(of: i, ignoringRight: 0)! }
func same(_ a: CGImage, _ b: CGImage) -> Bool { rows(a).hash == rows(b).hash }

let doc = page(300, 1600), h = 400
// Scroll by 240 rows each step, the last step shorter (end of page).
var tops = [0], shots = [view(doc, top: 0, h: h)]
while tops.last! + h < doc.height { tops.append(min(tops.last! + 240, doc.height - h)); shots.append(view(doc, top: tops.last!, h: h)) }
var parts: [(CGImage, Int)] = []
for i in 1..<shots.count {
    let m = Stitch.match(rows(shots[i - 1]), rows(shots[i]))
    assert(m == .moved(tops[i] - tops[i - 1]), "step \(i): \(m), expected \(tops[i] - tops[i - 1])")
    if case let .moved(n) = m { parts.append((shots[i], n)) }
}
let out = Stitch.join(shots[0], parts)!
assert(out.height == doc.height && same(out, doc), "joined image differs from the page")
assert(Stitch.match(rows(shots[0]), rows(shots[0])) == .same, "no scroll should be .same")
// A pinned header of 30 rows still lines up.
let a = view(doc, top: 100, h: h, header: 30), b = view(doc, top: 300, h: h, header: 30)
assert(Stitch.match(rows(a), rows(b)) == .moved(200), "pinned header: \(Stitch.match(rows(a), rows(b)))")
// Unrelated pictures don't line up.
let unrelated = Stitch.match(rows(view(doc, top: 0, h: h)), rows(view(page(300, 900), top: 500, h: h)))
assert(unrelated == .lost, "unrelated should be .lost, got \(unrelated)")
print("stitch self-check passed")
