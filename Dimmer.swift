import AppKit
import ScreenCaptureKit

/// What a pixel value means as light, from 0 (black) to 1 (white).
private let light: [Double] = (0...255).map {
    let v = Double($0) / 255
    return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
}

/// Average light of a BGRA picture. 1 is a completely white screen.
func averageLight(_ pixels: UnsafePointer<UInt8>, width: Int, height: Int, bytesPerRow: Int) -> Double {
    var total = 0.0
    for y in 0..<height {
        for x in 0..<width {
            let p = pixels + y * bytesPerRow + x * 4
            total += 0.0722 * light[Int(p[0])] + 0.7152 * light[Int(p[1])] + 0.2126 * light[Int(p[2])]
        }
    }
    return total / Double(width * height)
}

/// How far to turn the picture down so its average light stays within `limit`. 1 leaves it alone.
/// Displays turn signal into light with a power of about 2.2, so the signal needs the inverse.
func dimLevel(light: Double, limit: Double) -> Float {
    light <= limit ? 1 : Float(pow(limit / light, 1 / 2.2))
}

/// One step of a fade: quick going down, because that's the glare, and slow coming back up.
func fadeStep(from level: Float, to target: Float, seconds: Double) -> Float {
    let next = level + (target - level) * Float(1 - exp(-seconds / (target < level ? 0.07 : 0.5)))
    return abs(next - target) < 0.003 ? target : next
}

/// A display's colour table. Screenshots are taken before it's applied, so dimming never shows up in them.
/// macOS undoes a process's changes when it exits, so a crash can't leave the screen dark.
struct GammaTable {
    var red: [Float], green: [Float], blue: [Float]

    static func read(_ id: CGDirectDisplayID) -> GammaTable? {
        let size = Int(CGDisplayGammaTableCapacity(id))
        var r = [Float](repeating: 0, count: size), g = r, b = r, count: UInt32 = 0
        guard size > 0, CGGetDisplayTransferByTable(id, UInt32(size), &r, &g, &b, &count) == .success, count > 0 else { return nil }
        let n = Int(count)
        return GammaTable(red: Array(r.prefix(n)), green: Array(g.prefix(n)), blue: Array(b.prefix(n)))
    }

    func dimmed(_ level: Float) -> GammaTable {
        GammaTable(red: red.map { $0 * level }, green: green.map { $0 * level }, blue: blue.map { $0 * level })
    }

    func apply(to id: CGDirectDisplayID) { CGSetDisplayTransferByTable(id, UInt32(red.count), red, green, blue) }

    func looksLike(_ other: GammaTable) -> Bool {
        red.count == other.red.count && [(red, other.red), (green, other.green), (blue, other.blue)].allSatisfy { a, b in
            zip(a, b).allSatisfy { abs($0 - $1) < 0.004 }
        }
    }
}

/// A connected display. One that mirrors another shows the picture of its `source`; otherwise that's itself.
struct Display: Equatable {
    var id: CGDirectDisplayID, source: CGDirectDisplayID, bounds: CGRect

    static func connected() -> [Display] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 32), count: UInt32 = 0
        guard CGGetOnlineDisplayList(32, &ids, &count) == .success else { return [] }
        return ids.prefix(Int(count)).map { id in
            let source = CGDisplayMirrorsDisplay(id)
            return Display(id: id, source: source == kCGNullDirectDisplay ? id : source, bounds: CGDisplayBounds(id))
        }
    }
}

/// Watches one display and dims it.
@MainActor
final class DimmedScreen {
    let id: CGDirectDisplayID
    private let filter: SCContentFilter
    private let config = SCStreamConfiguration()
    private(set) var light = 0.0
    private(set) var level: Float = 1
    /// Another app keeps setting the colour table. Leave it alone until the bright picture is gone.
    private(set) var yielding = false
    private var normal: GammaTable?, written: GammaTable?
    private var overwritten: [Date] = []
    private var asked = 0, answered = 0

    init(_ id: CGDirectDisplayID, showing display: SCDisplay) {
        self.id = id
        filter = SCContentFilter(display: display, excludingWindows: [])
        config.width = 64
        config.height = max(1, 64 * display.height / max(1, display.width))
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.colorSpaceName = CGColorSpace.sRGB
        config.showsCursor = false
    }

    func measure() async throws {
        asked += 1
        let number = asked
        let sample = try await SCScreenshotManager.captureSampleBuffer(contentFilter: filter, configuration: config)
        guard number > answered, let picture = sample.imageBuffer else { return } // a later one was faster
        CVPixelBufferLockBaseAddress(picture, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(picture, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(picture) else { return }
        answered = number
        light = averageLight(base.assumingMemoryBound(to: UInt8.self), width: CVPixelBufferGetWidth(picture),
                             height: CVPixelBufferGetHeight(picture), bytesPerRow: CVPixelBufferGetBytesPerRow(picture))
    }

    func target(_ limit: Double) -> Float { dimLevel(light: light, limit: limit) }

    /// Moves towards the target. False once there's nothing left to do.
    func step(limit: Double, seconds: Double) -> Bool {
        let target = target(limit)
        if yielding {
            if target == 1 { yielding = false }
            return false
        }
        if written == nil, target == 1 { return false }
        guard let now = GammaTable.read(id) else { return false }
        if let written, !now.looksLike(written) {
            // Another app or macOS changed the colours, so that's the new normal. Don't fight over it.
            normal = now
            overwritten = overwritten.filter { $0.timeIntervalSinceNow > -5 } + [.now]
            if overwritten.count >= 3 {
                yielding = true
                forget()
                return false
            }
        } else if written == nil {
            normal = now
        } else if level == target {
            return false
        }
        level = fadeStep(from: level, to: target, seconds: seconds)
        if level == 1 { restore(); return false }
        written = normal?.dimmed(level)
        written?.apply(to: id)
        return level != target
    }

    func restore() {
        if written != nil { normal?.apply(to: id) }
        forget()
    }

    private func forget() {
        level = 1
        normal = nil
        written = nil
        overwritten = []
    }
}

/// Keeps every display's average light within `limit`.
@MainActor
final class Dimmer {
    enum State { case watching, dimming, yielding }

    var limit = 0.4 { didSet { fade() } }
    var onState: ((State) -> Void)?
    /// Watching stopped because macOS wouldn't give us a picture.
    var onFailure: ((Error) -> Void)?
    private(set) var screens: [DimmedScreen] = []
    private var loops: [Task<Void, Never>] = []
    private var timer: Timer?
    private var lastStep = Date.now
    private var activity: NSObjectProtocol?

    func start() async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        try Task.checkCancellation()
        stop()
        // macOS only offers pictures of displays that aren't mirroring another.
        screens = Display.connected().compactMap { display in
            content.displays.first { $0.displayID == display.source }.map { DimmedScreen(display.id, showing: $0) }
        }
        // Without this, macOS slows down an app that has no windows. The Mac and display can still sleep.
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Watching for bright screens")
        // Polling, not a stream: a stream keeps macOS's large "sharing your screen" button in the menu bar.
        loops = screens.map { screen in
            Task {
                while !Task.isCancelled {
                    await measure(screen)
                    try? await Task.sleep(for: .milliseconds(200))
                }
            }
        }
    }

    func stop() {
        loops.forEach { $0.cancel() }
        loops = []
        timer?.invalidate()
        timer = nil
        screens.forEach { $0.restore() }
        screens = []
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
    }

    /// Looks right away, for moments when the picture is likely to change. The second look is for windows slow to draw.
    func lookNow() {
        for screen in screens {
            Task {
                await measure(screen)
                try? await Task.sleep(for: .milliseconds(50))
                await measure(screen)
            }
        }
    }

    private func measure(_ screen: DimmedScreen) async {
        do {
            try await screen.measure()
            if isCurrent(screen) { fade() }
        } catch {
            guard isCurrent(screen) else { return }
            stop()
            onFailure?(error)
        }
    }

    private func isCurrent(_ screen: DimmedScreen) -> Bool { screens.contains { $0 === screen } }

    private func fade() {
        guard timer == nil else { return }
        lastStep = .now.addingTimeInterval(-1 / 60)
        guard step() else { return }
        let timer = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.step() else { return }
                self.timer?.invalidate()
                self.timer = nil
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func step() -> Bool {
        let now = Date.now
        let seconds = min(max(now.timeIntervalSince(lastStep), 0), 0.1)
        lastStep = now
        let moving = screens.map { $0.step(limit: limit, seconds: seconds) }.contains(true)
        onState?(screens.contains { $0.yielding } ? .yielding : screens.contains { $0.target(limit) < 0.97 } ? .dimming : .watching)
        return moving
    }
}
