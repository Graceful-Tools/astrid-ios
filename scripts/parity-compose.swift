// parity-compose.swift — the native app and the web side by side, with a difference image and a
// score (ADEV-1018). `scripts/parity-check.sh` runs it on the screenshots it exported.
//
//   swift scripts/parity-compose.swift <screenshots dir> <out dir> [<family>]
//   swift scripts/parity-compose.swift --self-test
//
// <screenshots dir> is an `xcresulttool export attachments` folder. Its manifest names each
// capture `parity-<screen>-app` / `parity-<screen>-web` (WebParityCaptureUITests). For each pair
// it writes `<family>-<screen>.png`: app | web | difference. The difference image is the app,
// faded, with every pixel that differs drawn in magenta. It also prints one line per screen and
// writes `summary.md` (appended, so the families of one run share a table).
//
// The score is the share of pixels that match, where a pixel matches when no channel differs by
// more than `channelTolerance` of 255: anti-aliasing and the web's font smoothing are not
// findings, a different colour or a missing row is.
//
// CoreGraphics and ImageIO only: no package to install on either Mac.

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let channelTolerance = 32
let gap = 24

struct Bitmap {
    let width: Int
    let height: Int
    var pixels: [UInt8]  // RGBA, 8 bits a channel

    init(width: Int, height: Int, fill: (UInt8, UInt8, UInt8)) {
        self.width = width
        self.height = height
        pixels = [UInt8](repeating: 255, count: width * height * 4)
        for i in 0..<(width * height) {
            pixels[i * 4] = fill.0; pixels[i * 4 + 1] = fill.1; pixels[i * 4 + 2] = fill.2
        }
    }

    init?(image: CGImage, width: Int? = nil, height: Int? = nil) {
        self.width = width ?? image.width
        self.height = height ?? image.height
        pixels = [UInt8](repeating: 0, count: self.width * self.height * 4)
        let w = self.width, h = self.height
        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: w, height: h,
                                          bitsPerComponent: 8, bytesPerRow: w * 4,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        if !drawn { return nil }
    }

    func cgImage() -> CGImage? {
        let data = Data(pixels) as CFData
        guard let provider = CGDataProvider(data: data) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    mutating func paste(_ other: Bitmap, x: Int) {
        for row in 0..<min(height, other.height) {
            for col in 0..<other.width where x + col < width {
                let from = (row * other.width + col) * 4, to = (row * width + x + col) * 4
                for c in 0..<4 { pixels[to + c] = other.pixels[from + c] }
            }
        }
    }
}

struct Comparison {
    let differing: Int
    let total: Int
    let diff: Bitmap
    /// Percent of pixels that match, one decimal.
    var score: Double { total == 0 ? 0 : (Double(total - differing) / Double(total) * 1000).rounded() / 10 }
}

/// `web` must already be `app`'s size.
func compare(_ app: Bitmap, _ web: Bitmap) -> Comparison {
    var diff = app
    var differing = 0
    for i in 0..<(app.width * app.height) {
        let p = i * 4
        var worst = 0
        for c in 0..<3 { worst = max(worst, abs(Int(app.pixels[p + c]) - Int(web.pixels[p + c]))) }
        if worst > channelTolerance {
            differing += 1
            diff.pixels[p] = 255; diff.pixels[p + 1] = 0; diff.pixels[p + 2] = 255
        } else {
            // The app's own picture, faded towards white, so the magenta reads against it.
            for c in 0..<3 { diff.pixels[p + c] = UInt8(255 - (255 - Int(app.pixels[p + c])) / 4) }
        }
        diff.pixels[p + 3] = 255
    }
    return Comparison(differing: differing, total: app.width * app.height, diff: diff)
}

/// `parity-list-app_0_<uuid>.png` → ("list", "app"); anything else → nil.
func parityName(_ suggested: String) -> (screen: String, side: String)? {
    var name = (suggested as NSString).deletingPathExtension
    // xcresulttool appends `_<index>_<uuid>`.
    if let range = name.range(of: #"_\d+_[0-9A-Fa-f-]{36}$"#, options: .regularExpression) {
        name.removeSubrange(range)
    }
    guard name.hasPrefix("parity-") else { return nil }
    name.removeFirst("parity-".count)
    for side in ["app", "web"] where name.hasSuffix("-" + side) {
        let screen = String(name.dropLast(side.count + 1))
        return screen.isEmpty ? nil : (screen, side)
    }
    return nil
}

func load(_ url: URL) -> CGImage? {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
    return CGImageSourceCreateImageAtIndex(source, 0, nil)
}

func writePNG(_ bitmap: Bitmap, to url: URL) -> Bool {
    guard let image = bitmap.cgImage(),
          let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { return false }
    CGImageDestinationAddImage(destination, image, nil)
    return CGImageDestinationFinalize(destination)
}

/// app | web | diff on a light grey ground.
func sideBySide(_ app: Bitmap, _ web: Bitmap, _ diff: Bitmap) -> Bitmap {
    var sheet = Bitmap(width: app.width * 3 + gap * 2, height: app.height, fill: (230, 230, 230))
    sheet.paste(app, x: 0)
    sheet.paste(web, x: app.width + gap)
    sheet.paste(diff, x: (app.width + gap) * 2)
    return sheet
}

/// Screen → side → capture, from one exported folder. Nil when it holds no manifest.
func readPairs(_ screenshots: URL) -> [String: [String: URL]]? {
    guard let data = try? Data(contentsOf: screenshots.appendingPathComponent("manifest.json")),
          let manifest = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return nil }
    var pairs: [String: [String: URL]] = [:]
    for test in manifest {
        for attachment in test["attachments"] as? [[String: Any]] ?? [] {
            guard let suggested = attachment["suggestedHumanReadableName"] as? String,
                  let file = attachment["exportedFileName"] as? String,
                  let (screen, side) = parityName(suggested) else { continue }
            pairs[screen, default: [:]][side] = screenshots.appendingPathComponent(file)
        }
    }
    return pairs
}

func compose(screenshots: URL, out: URL, family: String) -> Int32 {
    let first = readPairs(screenshots), retry = readPairs(screenshots.appendingPathComponent("retry"))
    if first == nil && retry == nil {
        print("parity-compose: no manifest.json in \(screenshots.path)")
        return 1
    }
    // The second pass (`lib/parity-capture.sh`) fills in only what the first did not finish, and
    // both sides of a pair come from the same pass.
    let pairs = (first ?? [:]).merging(retry ?? [:]) { $0.count == 2 ? $0 : $1.count == 2 ? $1 : $0 }
    try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    var rows: [String] = []
    var failed = false
    for screen in pairs.keys.sorted() {
        guard let appURL = pairs[screen]?["app"], let webURL = pairs[screen]?["web"] else {
            print("\(family) \(screen): only one side was captured")
            rows.append("| \(family) | \(screen) | one side only | |")
            failed = true
            continue
        }
        guard let appImage = load(appURL), let webImage = load(webURL),
              let app = Bitmap(image: appImage),
              let web = Bitmap(image: webImage, width: app.width, height: app.height) else {
            print("\(family) \(screen): could not read the captures")
            failed = true
            continue
        }
        let result = compare(app, web)
        let file = out.appendingPathComponent("\(family)-\(screen).png")
        guard writePNG(sideBySide(app, web, result.diff), to: file) else {
            print("\(family) \(screen): could not write \(file.path)")
            failed = true
            continue
        }
        let sized = appImage.width == webImage.width && appImage.height == webImage.height
            ? "" : " (web was \(webImage.width)x\(webImage.height), scaled)"
        print("\(family) \(screen): \(result.score)% of pixels match\(sized) -> \(file.path)")
        rows.append("| \(family) | \(screen) | \(result.score)% | `\(file.lastPathComponent)` |")
    }
    if pairs.isEmpty {
        print("\(family): no parity-* captures in \(screenshots.path)")
        failed = true
    }
    let summary = out.appendingPathComponent("summary.md")
    var text = (try? String(contentsOf: summary, encoding: .utf8)) ?? ""
    if text.isEmpty {
        text = "| Family | Screen | Pixels matching | Side by side (app, web, difference) |\n|---|---|---|---|\n"
    }
    text += rows.map { $0 + "\n" }.joined()
    try? text.write(to: summary, atomically: true, encoding: .utf8)
    return failed ? 1 : 0
}

func selfTest() -> Int32 {
    var failures: [String] = []
    func check(_ ok: Bool, _ what: String) { if !ok { failures.append(what) } }

    check(parityName("parity-list-app_0_0E50967F-86D9-4AC5-B346-BA85B9F7EE3A.png")! == ("list", "app"), "app name")
    check(parityName("parity-task-details-web_1_0E50967F-86D9-4AC5-B346-BA85B9F7EE3A.png")! == ("task-details", "web"), "dashed screen")
    check(parityName("parity-list-app-unreached_0_0E50967F-86D9-4AC5-B346-BA85B9F7EE3A.png") == nil, "unreached is no pair")
    check(parityName("board - typed_0_0E50967F-86D9-4AC5-B346-BA85B9F7EE3A.png") == nil, "other attachments")
    check(parityName("parity--web.png") == nil, "empty screen")
    // ADEV-1018: a variant is part of the screen's name, so each variant is its own pair.
    check(parityName("parity-list-dark-landscape-web_3_0E50967F-86D9-4AC5-B346-BA85B9F7EE3A.png")! == ("list-dark-landscape", "web"), "variant screen")

    let white = Bitmap(width: 10, height: 10, fill: (255, 255, 255))
    var half = white
    for row in 0..<10 { for col in 0..<5 { let p = (row * 10 + col) * 4; half.pixels[p] = 0; half.pixels[p + 1] = 0; half.pixels[p + 2] = 0 } }
    var faint = white
    faint.pixels[0] = 255 - UInt8(channelTolerance)  // within tolerance: not a finding
    check(compare(white, white).score == 100, "identical scores 100")
    check(compare(white, faint).score == 100, "tolerance")
    check(compare(white, half).score == 50, "half differs scores 50, got \(compare(white, half).score)")
    check(compare(white, half).diff.pixels[0...2] == [255, 0, 255], "difference drawn magenta")

    let sheet = sideBySide(white, half, compare(white, half).diff)
    check(sheet.width == 30 + gap * 2 && sheet.height == 10, "sheet size")

    // End to end through a manifest, as xcresulttool writes it.
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("parity-compose-\(UUID().uuidString)")
    let shots = dir.appendingPathComponent("shots"), out = dir.appendingPathComponent("out")
    try? FileManager.default.createDirectory(at: shots, withIntermediateDirectories: true)
    _ = writePNG(white, to: shots.appendingPathComponent("A.png"))
    _ = writePNG(half, to: shots.appendingPathComponent("B.png"))
    let manifest: [[String: Any]] = [["attachments": [
        ["exportedFileName": "A.png", "suggestedHumanReadableName": "parity-list-app_0_0E50967F-86D9-4AC5-B346-BA85B9F7EE3A.png"],
        ["exportedFileName": "B.png", "suggestedHumanReadableName": "parity-list-web_0_1E50967F-86D9-4AC5-B346-BA85B9F7EE3A.png"],
    ]]]
    try? JSONSerialization.data(withJSONObject: manifest).write(to: shots.appendingPathComponent("manifest.json"))
    check(compose(screenshots: shots, out: out, family: "iphone") == 0, "compose exits 0")
    check(FileManager.default.fileExists(atPath: out.appendingPathComponent("iphone-list.png").path), "sheet written")
    let summary = (try? String(contentsOf: out.appendingPathComponent("summary.md"), encoding: .utf8)) ?? ""
    check(summary.contains("| iphone | list | 50.0% |"), "summary row, got: \(summary)")

    // ADEV-1321: the second pass finishes what the first lost, and leaves what it had alone.
    func write(_ files: [(String, String)], to folder: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        _ = writePNG(white, to: folder.appendingPathComponent("A.png"))
        _ = writePNG(half, to: folder.appendingPathComponent("B.png"))
        let entries = files.map { ["exportedFileName": $0.0, "suggestedHumanReadableName": "parity-\($0.1)_0_0E50967F-86D9-4AC5-B346-BA85B9F7EE3A.png"] }
        try? JSONSerialization.data(withJSONObject: [["attachments": entries]]).write(to: folder.appendingPathComponent("manifest.json"))
    }
    let twice = dir.appendingPathComponent("twice"), merged = dir.appendingPathComponent("merged")
    write([("A.png", "list-app"), ("B.png", "list-web"), ("B.png", "lists-app")], to: twice)
    write([("A.png", "list-app"), ("A.png", "list-web"), ("A.png", "lists-app"), ("A.png", "lists-web"),
           ("A.png", "board-app"), ("A.png", "board-web")], to: twice.appendingPathComponent("retry"))
    check(compose(screenshots: twice, out: merged, family: "iphone") == 0, "a pair completed on the second try composes")
    let both = (try? String(contentsOf: merged.appendingPathComponent("summary.md"), encoding: .utf8)) ?? ""
    check(both.contains("| iphone | list | 50.0% |"), "the first complete pair stands, got: \(both)")
    check(both.contains("| iphone | lists | 100.0% |"), "a half pair is replaced whole, got: \(both)")
    check(both.contains("| iphone | board | 100.0% |"), "a pair only the second try has is used, got: \(both)")

    if ProcessInfo.processInfo.environment["ASTRID_KEEP_TEST_FIXTURES"] != "1" {
        try? FileManager.default.removeItem(at: dir)
    }

    if failures.isEmpty {
        print("✓ parity-compose: pairs app/web captures by name, scores within tolerance, writes app | web | difference")
        return 0
    }
    failures.forEach { print("✗ parity-compose: \($0)") }
    return 1
}

let arguments = Array(CommandLine.arguments.dropFirst())
if arguments.first == "--self-test" {
    exit(selfTest())
}
guard arguments.count >= 2 else {
    print("usage: swift scripts/parity-compose.swift <screenshots dir> <out dir> [<family>] | --self-test")
    exit(2)
}
exit(compose(screenshots: URL(fileURLWithPath: arguments[0]), out: URL(fileURLWithPath: arguments[1]),
             family: arguments.count > 2 ? arguments[2] : "device"))
