import CoreAudio
import Foundation

struct OutputDevice: Equatable {
    let id: AudioDeviceID
    let uid: String
    let name: String
    let transport: String
    let sampleRate: Double

    /// Device name without the owner prefix ("notmnky’s AirPods Pro" → "AirPods Pro").
    var modelGuess: String {
        for sep in ["’s ", "'s "] {
            if let r = name.range(of: sep) { return String(name[r.upperBound...]) }
        }
        return name
    }

    var isPersonalListening: Bool {
        transport == "BLUETOOTH" || transport == "USB" || transport == "WIRED"
    }
}

struct CoreAudioError: Error, CustomStringConvertible {
    let what: String
    let status: OSStatus
    var description: String {
        let n = UInt32(bitPattern: status)
        let bytes = [24, 16, 8, 0].map { UInt8((n >> UInt32($0)) & 0xFF) }
        let fourCC = bytes.allSatisfy { $0 >= 32 && $0 < 127 }
            ? "'" + String(bytes: bytes, encoding: .ascii)! + "'"
            : String(status)
        return "\(what) failed (\(fourCC))"
    }
}

enum CA {
    static let system = AudioObjectID(kAudioObjectSystemObject)

    static func address(_ selector: AudioObjectPropertySelector,
                        _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal)
        -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    static func get<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                       scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                       initial: T) -> T? {
        var addr = address(selector, scope)
        var value = initial
        var size = UInt32(MemoryLayout<T>.size)
        let err = withUnsafeMutableBytes(of: &value) { raw in
            AudioObjectGetPropertyData(object, &addr, 0, nil, &size, raw.baseAddress!)
        }
        return err == noErr ? value : nil
    }

    static func string(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var addr = address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let err = AudioObjectGetPropertyData(object, &addr, 0, nil, &size, &value)
        guard err == noErr, let v = value else { return nil }
        return v.takeRetainedValue() as String
    }

    static func streamCount(_ object: AudioObjectID, scope: AudioObjectPropertyScope) -> Int {
        var addr = address(kAudioDevicePropertyStreams, scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &addr, 0, nil, &size) == noErr else { return 0 }
        return Int(size) / MemoryLayout<AudioStreamID>.size
    }

    static func defaultOutputDevice() -> AudioDeviceID? {
        guard let id = get(system, kAudioHardwarePropertyDefaultOutputDevice,
                           initial: AudioDeviceID(kAudioObjectUnknown)),
              id != kAudioObjectUnknown else { return nil }
        return id
    }

    static func describe(_ id: AudioDeviceID) -> OutputDevice? {
        guard let uid = string(id, kAudioDevicePropertyDeviceUID) else { return nil }
        let name = string(id, kAudioObjectPropertyName) ?? "Unknown output"
        let rate = get(id, kAudioDevicePropertyNominalSampleRate, initial: Float64(0)) ?? 0
        let t = get(id, kAudioDevicePropertyTransportType, initial: UInt32(0)) ?? 0
        return OutputDevice(id: id, uid: uid, name: name, transport: transportLabel(t, uid: uid),
                            sampleRate: rate)
    }

    static func transportLabel(_ t: UInt32, uid: String) -> String {
        switch t {
        case kAudioDeviceTransportTypeBuiltIn:
            // Built-in headphone jack shows up as built-in too; its UID mentions headphones.
            return uid.localizedCaseInsensitiveContains("headphone") ? "WIRED" : "BUILT-IN"
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return "BLUETOOTH"
        case kAudioDeviceTransportTypeUSB: return "USB"
        case kAudioDeviceTransportTypeHDMI: return "HDMI"
        case kAudioDeviceTransportTypeDisplayPort: return "DISPLAYPORT"
        case kAudioDeviceTransportTypeAirPlay: return "AIRPLAY"
        case kAudioDeviceTransportTypeThunderbolt: return "THUNDERBOLT"
        case kAudioDeviceTransportTypeVirtual: return "VIRTUAL"
        case kAudioDeviceTransportTypeAggregate: return "AGGREGATE"
        default: return "OUTPUT"
        }
    }

    /// Core Audio's process object for a PID (kAudioObjectUnknown if not registered yet).
    static func processObject(for pid: pid_t) -> AudioObjectID {
        var addr = address(kAudioHardwarePropertyTranslatePIDToProcessObject)
        var qualifier = pid
        var object = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let err = AudioObjectGetPropertyData(system, &addr, UInt32(MemoryLayout<pid_t>.size),
                                             &qualifier, &size, &object)
        return err == noErr ? object : AudioObjectID(kAudioObjectUnknown)
    }
}

/// Calls `onChange` (on the main queue) when the default output device changes,
/// or when the current device changes sample rate or disappears, and
/// `onServiceRestart` when coreaudiod restarts (every object ID is then stale).
final class DeviceWatcher {
    private let onChange: () -> Void
    private let onServiceRestart: () -> Void
    private var systemBlock: AudioObjectPropertyListenerBlock?
    private var restartBlock: AudioObjectPropertyListenerBlock?
    private var deviceBlock: AudioObjectPropertyListenerBlock?
    private var watchedDevice = AudioDeviceID(kAudioObjectUnknown)
    private let deviceSelectors = [kAudioDevicePropertyNominalSampleRate,
                                   kAudioDevicePropertyDeviceIsAlive]

    init(onChange: @escaping () -> Void, onServiceRestart: @escaping () -> Void) {
        self.onChange = onChange
        self.onServiceRestart = onServiceRestart
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.onChange() }
        systemBlock = block
        var addr = CA.address(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectAddPropertyListenerBlock(CA.system, &addr, .main, block)

        let restart: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self else { return }
            self.watchedDevice = AudioDeviceID(kAudioObjectUnknown)   // its listeners died with the daemon
            self.deviceBlock = nil
            self.onServiceRestart()
        }
        restartBlock = restart
        var raddr = CA.address(kAudioHardwarePropertyServiceRestarted)
        AudioObjectAddPropertyListenerBlock(CA.system, &raddr, .main, restart)
    }

    func watch(device: AudioDeviceID) {
        guard device != watchedDevice else { return }
        unwatchDevice()
        watchedDevice = device
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.onChange() }
        deviceBlock = block
        for sel in deviceSelectors {
            var addr = CA.address(sel)
            AudioObjectAddPropertyListenerBlock(device, &addr, .main, block)
        }
    }

    private func unwatchDevice() {
        guard watchedDevice != kAudioObjectUnknown, let block = deviceBlock else { return }
        for sel in deviceSelectors {
            var addr = CA.address(sel)
            AudioObjectRemovePropertyListenerBlock(watchedDevice, &addr, .main, block)
        }
        watchedDevice = AudioDeviceID(kAudioObjectUnknown)
        deviceBlock = nil
    }

    deinit {
        unwatchDevice()
        if let block = systemBlock {
            var addr = CA.address(kAudioHardwarePropertyDefaultOutputDevice)
            AudioObjectRemovePropertyListenerBlock(CA.system, &addr, .main, block)
        }
        if let block = restartBlock {
            var addr = CA.address(kAudioHardwarePropertyServiceRestarted)
            AudioObjectRemovePropertyListenerBlock(CA.system, &addr, .main, block)
        }
    }
}
