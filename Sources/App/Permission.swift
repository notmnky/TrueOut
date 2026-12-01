import Foundation
import os

let trueOutLog = Logger(subsystem: "io.github.notmnky.trueout", category: "engine")

/// The "System Audio Recording" permission (TCC service kTCCServiceAudioCapture).
///
/// It must be checked before the tap exists: a muted-when-tapped tap without permission
/// delivers silence, so every app on the Mac would go quiet. Apple has no public API for
/// this yet, so this uses the TCC preflight/request calls that audio-capture apps use,
/// loaded at runtime. If they're missing, the status is `.unavailable` and the app
/// falls back to creating the tap and letting macOS prompt.
enum AudioCapturePermission {
    enum Status: String { case granted, denied, unknown, unavailable }

    private typealias PreflightFn = @convention(c) (CFString, CFDictionary?) -> Int32
    private typealias RequestFn = @convention(c) (CFString, CFDictionary?,
                                                  @escaping @convention(block) (Bool) -> Void) -> Void

    private static let service = "kTCCServiceAudioCapture" as CFString
    private static let tcc = dlopen("/System/Library/PrivateFrameworks/TCC.framework/Versions/A/TCC", RTLD_NOW)

    static var status: Status {
        guard let tcc, let sym = dlsym(tcc, "TCCAccessPreflight") else { return .unavailable }
        let preflight = unsafeBitCast(sym, to: PreflightFn.self)
        switch preflight(service, nil) {
        case 0: return .granted
        case 1: return .denied
        default: return .unknown
        }
    }

    /// Shows the system prompt. `done` runs on the main queue.
    static func request(_ done: @escaping (Bool) -> Void) {
        guard let tcc, let sym = dlsym(tcc, "TCCAccessRequest") else {
            DispatchQueue.main.async { done(true) }
            return
        }
        let request = unsafeBitCast(sym, to: RequestFn.self)
        request(service, nil) { granted in
            DispatchQueue.main.async { done(granted) }
        }
    }
}
