// parity-motion.swift — one interaction in the native app above the same one on the web, frame by
// frame, with how long each took to come to rest (ADEV-1018). `scripts/parity-check.sh` runs it on
// the simulator recording it made while WebParityCaptureUITests did the interactions.
//
//   swift scripts/parity-motion.swift <recording> <its first frame, epoch seconds> \
//       <attachments dir> <out dir> <family>
//   swift scripts/parity-motion.swift --self-test
//
// The attachments dir is an `xcresulttool export attachments` folder. Each interaction left a text
// there, `motion-<screen>-app` / `motion-<screen>-web`, holding the times just before and just after
// the gesture. The finger lands somewhere between, by as much as XCUITest takes, so neither side is
// timed from it: both strips start at the last still frame before anything moved, which on web is
// often the row shrinking under the finger. For each pair it writes `<family>-<screen>.png` and a row
// in `summary.md`. The row has no match score: a frame caught 10 ms later would change the number,
// and the nightly check would report it.
//
// Coming to rest is the first frame after which the screen keeps looking the way it ends up.

import AVFoundation
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// How long before the gesture and after it to look, in seconds. The test leaves the screen alone
/// for longer than `tail` (`WebParityCaptureUITests.playOut`), so the next launch is never in it.
let lead = 0.5, tail = 3.8
/// The screen has arrived once no more than this share still differs from how it ends up: a
/// spinner stopping or a line of text loading is not the movement.
let arrivedShare = 0.005
let oneFrame = 1.0 / 60
/// Frames are compared this wide; a change is more than `changedShare` of the pixels moving by more
/// than `channelTolerance` of 255, so a blinking caret or the clock is not one.
let compareWidth = 100
let channelTolerance = 32
let changedShare = 0.002
let columns = 8
let frameWidth = 300, gap = 12, labelHeight = 34

struct Moment {
    let time: Double
    let small: [UInt8]
}

struct Motion: Equatable {
    /// The last still frame, and the last frame that changed, in the recording's own time.
    let start: Double
    let rest: Double
    var duration: Double { rest - start }
}

func changed(_ a: [UInt8], _ b: [UInt8], share: Double = changedShare) -> Bool {
    guard a.count == b.count, !a.isEmpty else { return true }
    var differing = 0
    for p in stride(from: 0, to: a.count, by: 4) {
        for c in 0..<3 where abs(Int(a[p + c]) - Int(b[p + c])) > channelTolerance {
            differing += 1
            break
        }
    }
    return Double(differing) > Double(a.count / 4) * share
}

/// The first movement in `moments`, or nil when nothing moved.
func findMotion(_ moments: [Moment]) -> Motion? {
    guard let first = moments.first else { return nil }
    // Against the first frame, not the one before: a slow start moves too little between two frames.
    guard let onset = moments.indices.dropFirst().first(where: { changed(first.small, moments[$0].small) }) else { return nil }
    // Arrived for good: every later frame looks like the last one.
    let end = moments[moments.count - 1].small
    let moving = moments.indices[onset...].last { changed(end, moments[$0].small, share: arrivedShare) }
    let arrived = moving.map { $0 + 1 } ?? onset
    // The frame before can be seconds old: nothing is recorded while nothing moves.
    return Motion(start: max(moments[onset - 1].time, moments[onset].time - oneFrame), rest: moments[arrived].time)
}

/// When each column is, in seconds after the start: evenly spread over the slower side.
func columnTimes(_ longest: Double) -> [Double] {
    (0..<columns).map { Double($0) / Double(columns - 1) * longest }
}

/// `motion-swiperow-app_0_<uuid>.txt` → ("swiperow", "app"); anything else → nil.
func motionName(_ suggested: String) -> (screen: String, side: String)? {
    var name = (suggested as NSString).deletingPathExtension
    if let range = name.range(of: #"_\d+_[0-9A-Fa-f-]{36}$"#, options: .regularExpression) { name.removeSubrange(range) }
    guard name.hasPrefix("motion-") else { return nil }
    name.removeFirst("motion-".count)
    for side in ["app", "web"] where name.hasSuffix("-" + side) {
        let screen = String(name.dropLast(side.count + 1))
        return screen.isEmpty ? nil : (screen, side)
    }
    return nil
}

func context(_ width: Int, _ height: Int) -> CGContext {
    CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
}

func scaled(_ image: CGImage, width: Int) -> CGImage {
    let height = max(1, image.height * width / image.width)
    let canvas = context(width, height)
    canvas.interpolationQuality = .medium
    canvas.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    return canvas.makeImage()!
}

func pixels(_ image: CGImage) -> [UInt8] {
    let canvas = context(image.width, image.height)
    canvas.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    return [UInt8](UnsafeRawBufferPointer(start: canvas.data!, count: image.width * image.height * 4))
}

/// Every frame between `from` and `to`, scaled for the strip, with its time, after the one already
/// on screen at `from`: a recording holds no new frame while nothing moves.
func frames(of recording: URL, from: Double, to: Double) throws -> [(time: Double, image: CGImage)] {
    let asset = AVURLAsset(url: recording)
    guard let track = asset.tracks(withMediaType: .video).first else {
        throw NSError(domain: "parity-motion", code: 1, userInfo: [NSLocalizedDescriptionKey: "no video in \(recording.path)"])
    }
    let reader = try AVAssetReader(asset: asset)
    let start = max(0, from - 10)
    guard to > start else { return [] }
    reader.timeRange = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 6000),
                                   end: CMTime(seconds: to, preferredTimescale: 6000))
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
    output.alwaysCopiesSampleData = false
    reader.add(output)
    guard reader.startReading() else { throw reader.error ?? NSError(domain: "parity-motion", code: 2) }
    var found: [(Double, CGImage)] = []
    while let sample = output.copyNextSampleBuffer() {
        guard let buffer = CMSampleBufferGetImageBuffer(sample) else { continue }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let canvas = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: CVPixelBufferGetWidth(buffer),
                                     height: CVPixelBufferGetHeight(buffer), bitsPerComponent: 8,
                                     bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                                     space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info),
              let image = canvas.makeImage() else { continue }
        let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
        // Of the frames before `from`, the last: what a screen that stood still was showing.
        if found.count == 1, time <= from { found.removeAll() }
        found.append((time, scaled(image, width: frameWidth)))
    }
    if reader.status == .failed { throw reader.error ?? NSError(domain: "parity-motion", code: 3) }
    return found
}

func write(_ image: CGImage, to url: URL) -> Bool {
    guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return false }
    CGImageDestinationAddImage(destination, image, nil)
    return CGImageDestinationFinalize(destination)
}

func milliseconds(_ seconds: Double) -> String { "\(Int((seconds * 1000).rounded())) ms" }

/// The rows one above the other, each frame under its time.
func strip(_ rows: [(name: String, images: [CGImage])], times: [Double]) -> CGImage {
    let tallest = rows.flatMap(\.images).map(\.height).max() ?? 1
    let rowHeight = labelHeight + tallest + gap
    let width = columns * (frameWidth + gap) + gap
    let canvas = context(width, rowHeight * rows.count + gap)
    canvas.setFillColor(CGColor(red: 0.9, green: 0.9, blue: 0.9, alpha: 1))
    canvas.fill(CGRect(x: 0, y: 0, width: width, height: rowHeight * rows.count + gap))
    for (r, row) in rows.enumerated() {
        let top = rowHeight * (rows.count - r) + gap
        for (c, image) in row.images.enumerated() {
            let x = gap + c * (frameWidth + gap)
            canvas.draw(image, in: CGRect(x: x, y: top - labelHeight - image.height, width: image.width, height: image.height))
            let text = NSAttributedString(string: "\(row.name) \(milliseconds(times[c]))", attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, 20, nil)])
            canvas.textPosition = CGPoint(x: x, y: top - labelHeight + 10)
            CTLineDraw(CTLineCreateWithAttributedString(text), canvas)
        }
    }
    return canvas.makeImage()!
}

func compose(recording: URL, began: Double, attachments: URL, out: URL, family: String) -> Int32 {
    guard let data = try? Data(contentsOf: attachments.appendingPathComponent("manifest.json")),
          let manifest = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
        print("parity-motion: no manifest.json in \(attachments.path)")
        return 1
    }
    var marks: [String: [String: (from: Double, to: Double)]] = [:]
    for test in manifest {
        for attachment in test["attachments"] as? [[String: Any]] ?? [] {
            guard let suggested = attachment["suggestedHumanReadableName"] as? String,
                  let file = attachment["exportedFileName"] as? String,
                  let (screen, side) = motionName(suggested),
                  let text = try? String(contentsOf: attachments.appendingPathComponent(file), encoding: .utf8),
                  case let times = text.split(whereSeparator: \.isWhitespace).compactMap({ Double($0) }), times.count == 2
            else { continue }
            marks[screen, default: [:]][side] = (times[0] - began, times[1] - began)
        }
    }
    var rows: [String] = []
    var failed = false
    func fail(_ screen: String, _ why: String) {
        print("\(family) \(screen): \(why)")
        rows.append("| \(family) | \(screen) | \(why) | |")
        failed = true
    }
    if marks.isEmpty {
        print("\(family): no motion-* marks in \(attachments.path)")
        failed = true
    }
    // ADEV-1216, measuring only: each side against the finger, from the square the app draws at the
    // left edge (magenta while the finger is down, green once it lifts).
    for screen in marks.keys.sorted() {
        for (side, mark) in marks[screen]!.sorted(by: { $0.key < $1.key }) {
            guard let found = try? frames(of: recording, from: mark.from - lead, to: mark.to + tail), !found.isEmpty else { continue }
            func dot(_ image: CGImage) -> (r: Int, g: Int, b: Int) {
                let all = pixels(image), at = ((image.height * 45 / 100 + 2) * image.width + 1) * 4
                return (Int(all[at]), Int(all[at + 1]), Int(all[at + 2]))
            }
            let dots = found.map { (time: $0.time, dot: dot($0.image)) }
            let down = dots.first { $0.dot.r > 170 && $0.dot.b > 170 && $0.dot.g < 110 }?.time
            let up = dots.first { $0.dot.g > 170 && $0.dot.r < 110 && $0.dot.b < 110 }?.time
            let motion = findMotion(found.map { Moment(time: $0.time, small: pixels(scaled($0.image, width: compareWidth))) })
            func ms(_ a: Double?, _ b: Double?) -> String {
                guard let a, let b else { return "?" }
                return "\(Int(((b - a) * 1000).rounded()))"
            }
            print("TIMING \(family) \(screen) \(side): down→up \(ms(down, up)), down→first change \(ms(down, motion?.start)), "
                + "up→first change \(ms(up, motion?.start)), up→rest \(ms(up, motion?.rest)), first change→rest \(ms(motion?.start, motion?.rest)), "
                + "down seen at epoch \(down.map { String(format: "%.3f", began + $0) } ?? "?")")
        }
    }
    for screen in marks.keys.sorted() where !screen.hasPrefix("tap") {
        guard let app = marks[screen]?["app"], let web = marks[screen]?["web"] else {
            fail(screen, "one side only")
            continue
        }
        var sides: [(name: String, motion: Motion, frames: [(time: Double, image: CGImage)])] = []
        do {
            for (name, mark) in [("app", app), ("web", web)] {
                let found = try frames(of: recording, from: mark.from - lead, to: mark.to + tail)
                let moments = found.map { Moment(time: $0.time, small: pixels(scaled($0.image, width: compareWidth))) }
                guard let motion = findMotion(moments) else {
                    fail(screen, "nothing moved on the \(name) side")
                    break
                }
                sides.append((name, motion, found))
            }
        } catch {
            fail(screen, "could not read the recording (\(error.localizedDescription))")
            continue
        }
        guard sides.count == 2 else { continue }
        let times = columnTimes(sides.map(\.motion.duration).max()!)
        let strips = sides.map { side in
            (name: side.name, images: times.map { time in
                // The frame that was on screen then: the last one at or before it.
                (side.frames.last { $0.time <= side.motion.start + time + 0.001 } ?? side.frames[0]).image
            })
        }
        let file = out.appendingPathComponent("\(family)-\(screen).png")
        guard write(strip(strips, times: times), to: file) else {
            fail(screen, "could not write \(file.path)")
            continue
        }
        let took = sides.map { "\($0.name) \(milliseconds($0.motion.duration))" }.joined(separator: ", ")
        print("\(family) \(screen): at rest after \(took) -> \(file.path)")
        rows.append("| \(family) | \(screen) | \(took) | `\(file.lastPathComponent)` (frames: app above, web below) |")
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

// MARK: - Self-test

/// A black square crossing a white screen on each side: still for a second, then moving.
func writeMovie(to url: URL, moves: [(start: Double, end: Double)], length: Double) throws {
    let width = 200, height = 400, rate = 30.0
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height])
    writer.add(input)
    guard writer.startWriting() else { throw writer.error! }
    writer.startSession(atSourceTime: .zero)
    for index in 0..<Int(length * rate) {
        let now = Double(index) / rate
        // Back to the left for each move, as a new launch would be.
        var x = 0.0
        for move in moves where now >= move.start { x = min(1, (now - move.start) / (move.end - move.start)) * 140 }
        if let next = moves.first(where: { $0.end < now }), let after = moves.last, after.start > now, now > next.end + 5 { x = 0 }
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer)
        CVPixelBufferLockBaseAddress(buffer!, [])
        let canvas = CGContext(data: CVPixelBufferGetBaseAddress(buffer!), width: width, height: height, bitsPerComponent: 8,
                               bytesPerRow: CVPixelBufferGetBytesPerRow(buffer!), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                               bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        canvas.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        canvas.fill(CGRect(x: 0, y: 0, width: width, height: height))
        canvas.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        canvas.fill(CGRect(x: x, y: 150, width: 60, height: 60))
        CVPixelBufferUnlockBaseAddress(buffer!, [])
        while !input.isReadyForMoreMediaData { Thread.sleep(forTimeInterval: 0.002) }
        adaptor.append(buffer!, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: CMTimeScale(rate)))
    }
    input.markAsFinished()
    let done = DispatchSemaphore(value: 0)
    writer.finishWriting { done.signal() }
    done.wait()
    if writer.status != .completed { throw writer.error! }
}

func selfTest() -> Int32 {
    var failures: [String] = []
    func check(_ ok: Bool, _ what: String) { if !ok { failures.append(what) } }
    let id = "0E50967F-86D9-4AC5-B346-BA85B9F7EE3A"

    check(motionName("motion-swiperow-app_0_\(id).txt")! == ("swiperow", "app"), "mark name")
    check(motionName("parity-list-app_0_\(id).png") == nil, "a still is no mark")
    check(columnTimes(0.7).first == 0 && abs(columnTimes(0.7).last! - 0.7) < 1e-9, "the columns span the slower side")

    func shade(_ value: UInt8) -> [UInt8] { [UInt8](repeating: value, count: 4000) }
    let still = [Moment(time: 0, small: shade(0)), Moment(time: 1, small: shade(0))]
    check(findMotion(still) == nil, "a still screen has no motion")
    func about(_ motion: Motion?, _ start: Double, _ rest: Double) -> Bool {
        motion.map { abs($0.start - start) < 0.02 && abs($0.rest - rest) < 0.001 } ?? false
    }
    // It moves from 1.1 s to 1.2 s, after a still second the recording holds no frames for, and a
    // spinner stops two seconds later.
    var spinner = shade(160)
    spinner[0] = 0
    let late = [still[0], Moment(time: 1.1, small: shade(80)), Moment(time: 1.2, small: spinner), Moment(time: 3.2, small: shade(160))]
    check(about(findMotion(late), 1.1, 1.2), "a spinner is not the animation, got \(String(describing: findMotion(late)))")
    // The web's row shrinks under the finger, and its page opens a second later.
    let pressed = [still[0], Moment(time: 1, small: shade(60)), Moment(time: 2, small: shade(120)), Moment(time: 2.3, small: shade(200))]
    check(about(findMotion(pressed), 1, 2.3), "a press effect is not the whole of it, got \(String(describing: findMotion(pressed)))")
    // A slow start: each step is under the tolerance, the sum is not.
    let slow = [0, 20, 40, 60, 60].enumerated().map { Moment(time: Double($0.offset) / 10, small: shade(UInt8($0.element))) }
    check(about(findMotion(slow), 0.2, 0.2), "a slow start is still found, got \(String(describing: findMotion(slow)))")

    // End to end: the app takes 0.5 s, the web 1 s, and each mark is 0.4 s before its movement.
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("parity-motion-\(UUID().uuidString)")
    let shots = dir.appendingPathComponent("shots"), out = dir.appendingPathComponent("out")
    for folder in [shots, out] { try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    let movie = dir.appendingPathComponent("film.mov")
    do { try writeMovie(to: movie, moves: [(2, 2.5), (12, 13)], length: 15) } catch { check(false, "test movie: \(error)") }
    try? "1001.6 1002.0".write(to: shots.appendingPathComponent("A.txt"), atomically: true, encoding: .utf8)
    try? "1011.6 1012.0".write(to: shots.appendingPathComponent("B.txt"), atomically: true, encoding: .utf8)
    func manifest(_ files: [(String, String)]) {
        let entries = files.map { ["exportedFileName": $0.0, "suggestedHumanReadableName": $0.1] }
        try? JSONSerialization.data(withJSONObject: [["attachments": entries]]).write(to: shots.appendingPathComponent("manifest.json"))
    }
    manifest([("A.txt", "motion-swiperow-app_0_\(id).txt"), ("B.txt", "motion-swiperow-web_0_\(id).txt")])
    check(compose(recording: movie, began: 1000, attachments: shots, out: out, family: "iphone") == 0, "compose exits 0")
    let summary = (try? String(contentsOf: out.appendingPathComponent("summary.md"), encoding: .utf8)) ?? ""
    let took = summary.split(separator: "\n").last.map(String.init)?.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) } ?? []
    check(took.count == 2 && abs(took[0] - 500) <= 100 && abs(took[1] - 1000) <= 100, "times each side, got: \(summary)")
    check(!summary.contains("%"), "a strip has no match score, or the nightly check would compare it")
    if let source = CGImageSourceCreateWithURL(out.appendingPathComponent("iphone-swiperow.png") as CFURL, nil),
       let image = CGImageSourceCreateImageAtIndex(source, 0, nil) {
        check(image.width == columns * (frameWidth + gap) + gap && image.height == (labelHeight + 600 + gap) * 2 + gap, "strip size, got \(image.width)x\(image.height)")
    } else {
        check(false, "strip written")
    }
    manifest([("A.txt", "motion-swiperow-app_0_\(id).txt")])
    check(compose(recording: movie, began: 1000, attachments: shots, out: out, family: "ipad") == 1, "one side only fails")
    if ProcessInfo.processInfo.environment["ASTRID_KEEP_TEST_FIXTURES"] != "1" { try? FileManager.default.removeItem(at: dir) }

    if failures.isEmpty {
        print("✓ parity-motion: finds each side's movement in the recording, times it, writes the frames app above web")
        return 0
    }
    failures.forEach { print("✗ parity-motion: \($0)") }
    return 1
}

let arguments = Array(CommandLine.arguments.dropFirst())
if arguments.first == "--self-test" { exit(selfTest()) }
guard arguments.count == 5, let began = Double(arguments[1]) else {
    print("usage: swift scripts/parity-motion.swift <recording> <epoch of its first frame> <attachments dir> <out dir> <family> | --self-test")
    exit(2)
}
exit(compose(recording: URL(fileURLWithPath: arguments[0]), began: began, attachments: URL(fileURLWithPath: arguments[2]),
             out: URL(fileURLWithPath: arguments[3]), family: arguments[4]))
