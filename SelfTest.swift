import AppKit
import ScreenCaptureKit

/// `Squint --selftest`: checks the logic, then covers the main display for about 15 seconds and checks what Squint does to it.
@MainActor
func selfTest() async {
    var restore: () -> Void = {}
    func expect(_ ok: Bool, _ what: String) {
        print(ok ? "ok   \(what)" : "FAIL \(what)")
        if !ok { restore(); exit(1) }
    }
    func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }

    func light(_ pixel: [UInt8]) -> Double {
        // Two pixels a row, plus padding that must be ignored.
        averageLight((0..<3).flatMap { _ in pixel + pixel + [255, 255, 255, 255] }, width: 2, height: 3, bytesPerRow: 12)
    }
    expect(light([0, 0, 0, 255]) == 0 && abs(light([255, 255, 255, 255]) - 1) < 1e-9, "black is 0, white is 1")
    expect(abs(light([128, 128, 128, 255]) - 0.216) < 0.001, "mid grey is a fifth of the light")
    expect(light([255, 0, 0, 255]) < light([0, 0, 255, 255]), "channels are read as BGRA")
    expect(dimLevel(light: 0.02, limit: 0.4) == 1 && dimLevel(light: 0.4, limit: 0.4) == 1, "dark screens are left alone")
    for l in [0.41, 0.7, 1] {
        expect(abs(l * pow(Double(dimLevel(light: l, limit: 0.4)), 2.2) - 0.4) < 0.001, "light \(l) is brought down to the limit")
    }
    func fade(_ from: Float, _ to: Float) -> Double {
        var level = from, steps = 0
        while level != to, steps < 1000 {
            let next = fadeStep(from: level, to: to, seconds: 1 / 60)
            expectQuietly((next - level) * (to - level) > 0 && min(from, to)...max(from, to) ~= next)
            level = next
            steps += 1
        }
        return Double(steps) / 60
    }
    func expectQuietly(_ ok: Bool) { if !ok { expect(false, "fades never overshoot or stall") } }
    let down = fade(1, 0.6), up = fade(0.6, 1)
    expect(down < 0.5 && up > 1 && up < 4, "fades down in \(down)s and up in \(up)s")

    guard CGPreflightScreenCaptureAccess() else { print("SKIP display checks: no permission to record the screen"); exit(0) }
    let others = NSRunningApplication.runningApplications(withBundleIdentifier: "one.aryaman.squint").filter { $0 != .current }
    expect(others.isEmpty, "no other copy of Squint is running")
    let id = CGMainDisplayID(), base = GammaTable.read(id)!, limit = 0.4
    func level() -> Float { GammaTable.read(id)!.green.last! / base.green.last! }
    let window = NSWindow(contentRect: NSScreen.screens[0].frame, styleMask: .borderless, backing: .buffered, defer: false)
    window.level = .screenSaver
    window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    window.ignoresMouseEvents = true
    window.animationBehavior = .none
    window.backgroundColor = .black
    window.orderFrontRegardless()

    let dimmer = Dimmer()
    restore = { dimmer.stop() }
    var state = Dimmer.State.watching
    dimmer.limit = limit
    dimmer.onState = { state = $0 }
    dimmer.onFailure = { expect(false, "capture: \($0)") }
    do { try await dimmer.start() } catch { expect(false, "start: \(error)") }
    await pause(0.8)
    expect(level() == 1 && state == .watching, "black screen is left alone")

    let wanted = dimLevel(light: 1, limit: limit)
    var delays: [Double] = []
    for i in 0..<4 {
        await pause(0.07 * Double(i)) // so the changes don't line up with the polling
        window.backgroundColor = .white
        let start = Date.now
        while level() > wanted + 0.05, start.timeIntervalSinceNow > -2 { await pause(0.005) }
        delays.append(-start.timeIntervalSinceNow)
        if i < 3 { window.backgroundColor = .black; await pause(0.6) }
    }
    print("     white screen softened after \(delays.map { "\(Int($0 * 1000))" }.joined(separator: ", ")) ms")
    expect(delays.max()! < 0.8, "white screen is softened quickly")
    await pause(0.8)
    let screen = dimmer.screens.first { $0.id == id }!
    expect(abs(level() - wanted) < 0.02 && state == .dimming, "and held at the limit")
    expect(screen.light > 0.97, "the picture is measured before dimming")

    CGDisplayRestoreColorSyncSettings()
    await pause(0.8)
    expect(abs(level() - wanted) < 0.02, "softened again after something resets the colors")
    for _ in 0..<4 { CGDisplayRestoreColorSyncSettings(); await pause(0.4) }
    expect(level() == 1 && state == .yielding, "gives way to an app that keeps changing the colors")
    window.backgroundColor = .black
    await pause(0.6)
    window.backgroundColor = .white
    await pause(1)
    expect(abs(level() - wanted) < 0.02, "and works again for the next bright screen")
    window.backgroundColor = .black
    await pause(3)
    expect(GammaTable.read(id)!.looksLike(base) && state == .watching, "colors are back to normal once it's dark")
    window.backgroundColor = .white
    await pause(0.8)
    dimmer.stop()
    expect(GammaTable.read(id)!.looksLike(base), "and right after switching off")
    window.orderOut(nil)
    print("PASS")
    exit(0)
}
