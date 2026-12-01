import AppKit
import CoreAudio
import Foundation
import ServiceManagement
import SwiftUI

final class AppState: ObservableObject {
    enum Screen { case main, picker }

    @Published var screen: Screen = .main
    @Published private(set) var device: OutputDevice?
    @Published private(set) var profile: Profile?
    @Published private(set) var running = false
    @Published private(set) var errorText: String?
    /// The permission couldn't be checked, so silence may mean it's missing.
    @Published private(set) var showSilenceHint = false

    @Published var enabled: Bool {
        didSet { defaults.set(enabled, forKey: Keys.enabled); reconcile() }
    }
    @Published var comparing = false {
        didSet { engine.setBypass(comparing) }
    }
    @Published var launchAtLogin: Bool {
        didSet {
            guard launchAtLogin != (SMAppService.mainApp.status == .enabled) else { return }
            do {
                if launchAtLogin { try SMAppService.mainApp.register() }
                else { try SMAppService.mainApp.unregister() }
            } catch {
                errorText = "Launch at login: \(error.localizedDescription)"
            }
        }
    }

    let store = ProfileStore()
    let picker = PickerUI()
    private let engine = AudioEngine()
    private var watcher: DeviceWatcher?
    private let defaults = UserDefaults.standard
    /// Device UID → the profile chosen for it. Stored whole, so launch never loads the database.
    private var bindings: [String: Profile] = [:]
    private var requestingCapture = false
    private var captureAnswer: Bool?          // the user's answer to this session's prompt
    private var pickerVisible = false

    private enum Keys {
        static let enabled = "enabled"
        static let bindings = "bindings"
    }

    init() {
        // Log the font each style actually resolves to, so a silent system-font fallback shows up.
        for family in [Theme.sansFamily, Theme.monoFamily] {
            for (label, w) in [("regular", Font.Weight.regular), ("semibold", .semibold)] {
                let f = Theme.nsFont(family, 12, w)
                let axis = (f?.fontDescriptor.object(forKey: NSFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String)) as? [NSNumber: NSNumber])?[0x7767_6874]
                trueOutLog.notice("font \(family, privacy: .public) \(label, privacy: .public): \(f.map { "\($0.fontName) wght=\(axis?.stringValue ?? "?")" } ?? "MISSING, using system font", privacy: .public)")
            }
        }
        let stored = UserDefaults.standard
        enabled = stored.object(forKey: Keys.enabled) as? Bool ?? true
        launchAtLogin = SMAppService.mainApp.status == .enabled
        if let data = stored.data(forKey: Keys.bindings),
           let saved = try? JSONDecoder().decode([String: Profile].self, from: data) {
            bindings = saved
        }
        // Restarts only when something we depend on actually changed (device, UID or
        // sample rate are all part of OutputDevice's equality), so no restart loops.
        watcher = DeviceWatcher(
            onChange: { [weak self] in self?.reconcile() },
            onServiceRestart: { [weak self] in
                trueOutLog.notice("coreaudiod restarted: rebuilding the engine")
                self?.reconcile(forceRestart: true)
            })
        let center = NotificationCenter.default
        center.addObserver(forName: NSApplication.willTerminateNotification,
                           object: nil, queue: .main) { [weak self] _ in
            self?.engine.stop()
        }
        // The user may have just allowed the permission in System Settings.
        center.addObserver(forName: NSApplication.didBecomeActiveNotification,
                           object: nil, queue: .main) { [weak self] _ in
            guard let self, self.enabled, !self.running, self.errorText != nil else { return }
            self.reconcile()
        }
        // Tear down before sleep, rebuild after wake: the output's clock and the
        // Bluetooth link don't survive sleep reliably, and a stale aggregate is silent.
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            trueOutLog.notice("sleep: stopping engine")
            self?.engine.stop()
            self?.running = false
        }
        ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            trueOutLog.notice("wake: rebuilding engine in 1.5 s")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self?.reconcile(forceRestart: true) }
        }
        DispatchQueue.main.async { self.reconcile() }
    }

    // MARK: Actions

    func choose(_ newProfile: Profile?) {
        guard let device else { return }
        bindings[device.uid] = newProfile
        if let data = try? JSONEncoder().encode(bindings) {
            defaults.set(data, forKey: Keys.bindings)
        }
        screen = .main
        reconcile()
    }

    func openPicker() {
        store.loadIfNeeded()
        screen = .picker
    }

    func closePicker() {
        screen = .main
    }

    func pickerAppeared() {
        pickerVisible = true
        store.loadIfNeeded()
    }

    /// Called when the picker leaves the screen for any reason: back, a choice, or the
    /// panel closing. Frees the database if it isn't reopened within 30 s.
    func pickerDisappeared() {
        pickerVisible = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in
            guard let self, !self.pickerVisible, self.store.loaded else { return }
            self.store.unload()
            trueOutLog.notice("profile database unloaded")
        }
    }

    func openAudioCapturePrivacy() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!
        NSWorkspace.shared.open(url)
    }

    // MARK: Engine lifecycle

    /// Brings the engine in line with: enabled? which output? which profile for it?
    /// The engine only runs while it has something to correct, so "off" costs nothing.
    func reconcile(forceRestart: Bool = false) {
        let current = CA.defaultOutputDevice().flatMap(CA.describe)
        let deviceChanged = current != device
        device = current
        if let current { watcher?.watch(device: current.id) }
        profile = current.flatMap { bindings[$0.uid] }

        guard enabled, let current, let profile else {
            if engine.isRunning, let current {
                trueOutLog.notice("no profile for \(current.name, privacy: .public): engine off")
            }
            engine.stop()
            running = false
            if enabled { errorText = nil }
            return
        }

        guard captureAllowed() else {
            engine.stop()
            running = false
            return
        }

        do {
            engine.setBypass(comparing)
            if forceRestart || deviceChanged || !engine.isRunning || engine.device != current {
                try engine.start(on: current, profile: profile)
            } else {
                engine.apply(profile)
            }
            running = true
            errorText = nil
        } catch {
            engine.stop()
            running = false
            errorText = String(describing: error)
            trueOutLog.error("engine failed: \(String(describing: error), privacy: .public)")
        }
    }

    /// Whether it's safe to create the tap. A muted tap without the permission plays
    /// silence for every app, so the engine stays off until the answer is yes.
    private func captureAllowed() -> Bool {
        let status = AudioCapturePermission.status
        showSilenceHint = status == .unavailable
        let denied = "TrueOut isn't allowed to record system audio, so correction is off. Allow it under System Audio Recording Only."
        switch status {
        case .granted, .unavailable:
            return true
        case .denied:
            errorText = denied
            return false
        case .unknown:
            if captureAnswer == true { return true }
            if captureAnswer == false { errorText = denied; return false }
            if !requestingCapture {
                requestingCapture = true
                trueOutLog.notice("asking for the system audio recording permission")
                AudioCapturePermission.request { [weak self] granted in
                    guard let self else { return }
                    self.requestingCapture = false
                    self.captureAnswer = granted
                    trueOutLog.notice("permission answer: \(granted, privacy: .public)")
                    self.reconcile()
                }
            }
            return false
        }
    }
}
