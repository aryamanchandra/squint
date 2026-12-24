import Combine
import ScreenCaptureKit
import ServiceManagement
import SwiftUI

@MainActor
final class Model: ObservableObject {
    enum Status: Equatable { case off, lightMode, paused, needsPermission, starting, on(Dimmer.State), failed(String) }

    @AppStorage("enabled") var enabled = true { didSet { sync() } }
    @AppStorage("onlyInDarkMode") var onlyInDarkMode = true { didSet { sync() } }
    @AppStorage("limit") var limit = 0.4 { didSet { dimmer.limit = limit } }
    @AppStorage("askedForPermission") private var askedForPermission = false
    @Published private(set) var status = Status.off
    @Published private(set) var loginError: String?
    @Published private(set) var opensAtLogin = SMAppService.mainApp.status == .enabled

    private let dimmer = Dimmer()
    private var work: Task<Void, Never>?
    private var pauses: Set<String> = []
    private var appearance: AnyCancellable?
    private var displays: [Display] = []

    func start() {
        dimmer.limit = limit
        dimmer.onState = { [weak self] state in
            if let self, self.status != .on(state) { self.status = .on(state) }
        }
        dimmer.onFailure = { [weak self] in self?.failed($0) }

        let lock = DistributedNotificationCenter.default(), workspace = NSWorkspace.shared.notificationCenter
        pause("locked", from: .init("com.apple.screenIsLocked"), until: .init("com.apple.screenIsUnlocked"), lock)
        pause("asleep", from: NSWorkspace.screensDidSleepNotification, until: NSWorkspace.screensDidWakeNotification, workspace)
        pause("switched", from: NSWorkspace.sessionDidResignActiveNotification, until: NSWorkspace.sessionDidBecomeActiveNotification, workspace)
        on(NSApplication.didChangeScreenParametersNotification, .default) {
            // Also sent when only the brightness changes, and restarting then would let the glare back in.
            if $0.displays != Display.connected() { $0.sync() }
        }
        on(NSWorkspace.didActivateApplicationNotification, workspace) { $0.dimmer.lookNow() }
        on(NSWorkspace.activeSpaceDidChangeNotification, workspace) { $0.dimmer.lookNow() }
        appearance = NSApp.publisher(for: \.effectiveAppearance).map(\.isDark).removeDuplicates().dropFirst()
            .receive(on: DispatchQueue.main).sink { [weak self] _ in MainActor.assumeIsolated { self?.sync() } }
        sync()
    }

    private func on(_ name: Notification.Name, _ center: NotificationCenter, _ action: @escaping @MainActor (Model) -> Void) {
        center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self { action(self) } }
        }
    }

    private func pause(_ reason: String, from: Notification.Name, until: Notification.Name, _ center: NotificationCenter) {
        on(from, center) { $0.pauses.insert(reason); $0.sync() }
        on(until, center) { $0.pauses.remove(reason); $0.sync() }
    }

    /// Starts or stops watching to match the settings and displays.
    func sync() {
        work?.cancel()
        dimmer.stop()
        displays = Display.connected()
        if !enabled { status = .off; return }
        guard CGPreflightScreenCaptureAccess() else {
            status = .needsPermission
            return sync(after: 2) // starts by itself once it's allowed
        }
        if onlyInDarkMode, !NSApp.effectiveAppearance.isDark { status = .lightMode; return }
        if !pauses.isEmpty { status = .paused; return }
        status = .starting
        work = Task {
            do { try await dimmer.start() } catch { if !Task.isCancelled { failed(error) } }
        }
    }

    private func failed(_ error: Error) {
        status = .failed(error.localizedDescription)
        sync(after: 3)
    }

    private func sync(after seconds: Double) {
        work?.cancel()
        work = Task {
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { sync() }
        }
    }

    func askForPermission() {
        // macOS shows its prompt, and lists the app in System Settings, only the first time.
        if !askedForPermission {
            askedForPermission = true
            CGRequestScreenCaptureAccess()
        } else {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
        }
    }

    func setOpensAtLogin(_ on: Bool) {
        loginError = nil
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch { loginError = error.localizedDescription }
        opensAtLogin = SMAppService.mainApp.status == .enabled
    }

    var statusText: String {
        switch status {
        case .off: "Off"
        case .lightMode: "Waiting for Dark Mode"
        case .paused: "Paused while the screen is locked or asleep"
        case .needsPermission: "Needs permission to see how bright the screen is"
        case .starting, .on(.watching): "Watching for bright screens"
        case .on(.dimming): "Softening a bright screen"
        case .on(.yielding): "Paused: another app is changing the screen's colors"
        case .failed(let why): "\(why) Trying again…"
        }
    }

    var icon: String {
        switch status {
        case .starting, .on(.watching): "eye"
        case .on(.dimming): "eye.half.closed"
        case .off, .lightMode, .paused, .on(.yielding): "eye.slash"
        case .needsPermission, .failed: "exclamationmark.triangle"
        }
    }
}

extension NSAppearance {
    var isDark: Bool { bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }
}

struct Panel: View {
    @ObservedObject var model: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Squint").font(.headline)
                    Text(model.statusText).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Toggle("Soften bright screens", isOn: $model.enabled).toggleStyle(.switch).labelsHidden()
            }
            if model.status == .needsPermission {
                Text("macOS calls this screen recording. Squint only measures the average brightness. Nothing is saved or sent.")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
                Button("Allow Screen Recording…") { model.askForPermission() }.buttonStyle(.borderedProminent)
            }
            Divider()
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("White screen brightness")
                    Spacer()
                    Text(model.limit, format: .percent.precision(.fractionLength(0))).monospacedDigit().foregroundStyle(.secondary)
                }
                Slider(value: $model.limit, in: 0.1...0.9).accessibilityLabel("White screen brightness")
                Text("Screens darker than this aren't changed.").font(.caption).foregroundStyle(.secondary)
            }
            .disabled(!model.enabled)
            Divider()
            Toggle("Only in Dark Mode", isOn: $model.onlyInDarkMode)
            Toggle("Open at login", isOn: Binding(get: { model.opensAtLogin }, set: model.setOpensAtLogin))
            if let error = model.loginError {
                Text(error).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            HStack {
                Text("Version \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }.controlSize(.small)
            }
        }
        .padding(16)
        .frame(width: 300)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor static let model = Model()
    @MainActor private lazy var window: NSWindow = {
        let window = NSWindow(contentViewController: NSHostingController(rootView: Panel(model: Self.model)))
        window.title = "Squint"
        window.titleVisibility = .hidden // the panel shows the name already
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.center()
        return window
    }()

    func applicationDidFinishLaunching(_: Notification) {
        MainActor.assumeIsolated {
            Self.model.start()
            if Self.model.status == .needsPermission { showWindow() }
        }
    }

    /// Opening the app again shows its settings, in case the menu bar is too full for the icon.
    func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows _: Bool) -> Bool {
        MainActor.assumeIsolated { showWindow() }
        return false
    }

    @MainActor private func showWindow() {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
}

struct SquintApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @ObservedObject private var model = AppDelegate.model

    var body: some Scene {
        MenuBarExtra { Panel(model: model) } label: {
            // Otherwise VoiceOver reads the symbol's own name, "Show".
            Image(systemName: model.icon).accessibilityLabel("Squint, \(model.statusText)")
        }
        .menuBarExtraStyle(.window)
    }
}
