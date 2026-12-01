import CoreAudio
import Foundation

/// System-wide correction without a driver:
///   all process audio → global process tap (muted when tapped, excludes TrueOut)
///   → private aggregate device [tap + current output, one clock]
///   → IOProc: preamp → biquads → soft clip → output.
final class AudioEngine {
    private let dsp: OpaquePointer = TOEngineCreate()!
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?

    private(set) var device: OutputDevice?
    private(set) var sampleRate: Double = 48_000
    var isRunning: Bool { procID != nil }

    deinit {
        stop()
        TOEngineDestroy(dsp)
    }

    func start(on device: OutputDevice, profile: Profile) throws {
        stop()

        // Exclude our own process so our output never feeds back into the tap.
        let me = CA.processObject(for: getpid())
        let excluded: [AudioObjectID] = me == kAudioObjectUnknown ? [] : [me]
        let tapDescription = CATapDescription(stereoGlobalTapButExcludeProcesses: excluded)
        tapDescription.uuid = UUID()
        tapDescription.name = "TrueOut"
        tapDescription.isPrivate = true
        tapDescription.muteBehavior = CATapMuteBehavior.mutedWhenTapped

        var tap = AudioObjectID(kAudioObjectUnknown)
        var err = AudioHardwareCreateProcessTap(tapDescription, &tap)
        guard err == noErr else { throw CoreAudioError(what: "Creating the audio tap", status: err) }
        tapID = tap

        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "TrueOut",
            kAudioAggregateDeviceUIDKey: "io.github.notmnky.trueout.aggregate." + UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: device.uid,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: device.uid]],
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapDriftCompensationKey: true,
                kAudioSubTapUIDKey: tapDescription.uuid.uuidString,
            ]],
        ]
        var agg = AudioObjectID(kAudioObjectUnknown)
        err = AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &agg)
        guard err == noErr else {
            stop()
            throw CoreAudioError(what: "Creating the aggregate device", status: err)
        }
        aggregateID = agg

        sampleRate = CA.get(agg, kAudioDevicePropertyNominalSampleRate, initial: Float64(0))
            .flatMap { $0 > 0 ? $0 : nil } ?? (device.sampleRate > 0 ? device.sampleRate : 48_000)

        // Coefficients for this device's rate are in place before the first render cycle.
        TOEngineReset(self.dsp)
        apply(profile)

        let aggInputs = CA.streamCount(agg, scope: kAudioObjectPropertyScopeInput)
        let devInputs = CA.streamCount(device.id, scope: kAudioObjectPropertyScopeInput)

        let dsp = self.dsp
        var proc: AudioDeviceIOProcID?
        err = AudioDeviceCreateIOProcIDWithBlock(&proc, agg, nil) { _, input, _, output, _ in
            TOEngineProcess(dsp, input, output)
        }
        guard err == noErr, let proc else {
            stop()
            throw CoreAudioError(what: "Creating the render callback", status: err)
        }
        procID = proc

        // The aggregate also carries the output device's own inputs (the AirPods or
        // headset mic). Switch those off for our IOProc so the HAL doesn't run them;
        // the DSP reads only the tap, the last input stream, either way.
        if aggInputs > 1 {
            let st = Self.useOnlyLastInputStream(agg, proc, streams: aggInputs)
            if st != noErr {
                trueOutLog.error("stream usage not set (\(st, privacy: .public)); mic stream stays on")
            }
        }

        err = AudioDeviceStart(agg, proc)
        guard err == noErr else {
            stop()
            throw CoreAudioError(what: "Starting audio", status: err)
        }
        self.device = device
        let rate = Int(sampleRate)
        trueOutLog.notice("engine started: \(device.name, privacy: .public) [\(device.transport, privacy: .public)] \(rate, privacy: .public) Hz, aggregate inputs \(aggInputs, privacy: .public), device's own inputs \(devInputs, privacy: .public), profile \(profile.name, privacy: .public)")
    }

    func stop() {
        let wasRunning = procID != nil
        if let proc = procID {
            AudioDeviceStop(aggregateID, proc)
            AudioDeviceDestroyIOProcID(aggregateID, proc)
            procID = nil
        }
        if aggregateID != kAudioObjectUnknown {
            AudioHardwareDestroyAggregateDevice(aggregateID)
            aggregateID = AudioObjectID(kAudioObjectUnknown)
        }
        if tapID != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tapID)
            tapID = AudioObjectID(kAudioObjectUnknown)
        }
        device = nil
        if wasRunning { trueOutLog.notice("engine stopped") }
    }

    /// Writes an AudioHardwareIOProcStreamUsage (a variable-length C struct) that enables
    /// only the last of `streams` input streams for `proc`.
    private static func useOnlyLastInputStream(_ device: AudioObjectID, _ proc: AudioDeviceIOProcID,
                                               streams: Int) -> OSStatus {
        let base = MemoryLayout<AudioHardwareIOProcStreamUsage>
            .offset(of: \AudioHardwareIOProcStreamUsage.mStreamIsOn) ?? 12
        let size = base + 4 * streams
        let raw = UnsafeMutableRawPointer.allocate(
            byteCount: max(size, MemoryLayout<AudioHardwareIOProcStreamUsage>.size), alignment: 8)
        defer { raw.deallocate() }
        raw.storeBytes(of: unsafeBitCast(proc, to: UnsafeMutableRawPointer.self),
                       as: UnsafeMutableRawPointer.self)
        raw.storeBytes(of: UInt32(streams), toByteOffset: 8, as: UInt32.self)
        for i in 0..<streams {
            raw.storeBytes(of: UInt32(i == streams - 1 ? 1 : 0), toByteOffset: base + 4 * i, as: UInt32.self)
        }
        var addr = CA.address(kAudioDevicePropertyIOProcStreamUsage, kAudioObjectPropertyScopeInput)
        return AudioObjectSetPropertyData(device, &addr, 0, nil, UInt32(size), raw)
    }

    func apply(_ profile: Profile) {
        var params = EQ.parameters(for: profile, sampleRate: sampleRate)
        TOEngineSetParams(dsp, &params)
    }

    func setBypass(_ on: Bool) {
        TOEngineSetBypass(dsp, on ? 1 : 0)
    }
}
