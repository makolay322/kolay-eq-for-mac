import CoreAudio
import Foundation
import os

let log = Logger(subsystem: "io.github.makolay322.kolayeq", category: "audio")

func address(_ selector: AudioObjectPropertySelector,
             _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
}

private func read<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ initial: T) -> T? {
    var a = address(selector), value = initial, size = UInt32(MemoryLayout<T>.size)
    let status = withUnsafeMutablePointer(to: &value) {
        AudioObjectGetPropertyData(object, &a, 0, nil, &size, $0)
    }
    return status == noErr ? value : nil
}

private func readString(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
    read(object, selector, nil as Unmanaged<CFString>?)??.takeRetainedValue() as String?
}

struct OutputDevice: Equatable {
    var id: AudioObjectID
    var uid, name: String
    var sampleRate: Double

    static func defaultUID() -> String? {
        read(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice, AudioObjectID(0))
            .flatMap { readString($0, kAudioDevicePropertyDeviceUID) }
    }

    static func all() -> [OutputDevice] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var a = address(kAudioHardwarePropertyDevices), size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &a, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &a, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            var streams = address(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput)
            var bytes: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(id, &streams, 0, nil, &bytes) == noErr, bytes > 0,
                  read(id, kAudioDevicePropertyTransportType, UInt32(0)) != kAudioDeviceTransportTypeAggregate,
                  let uid = readString(id, kAudioDevicePropertyDeviceUID),
                  let name = readString(id, kAudioObjectPropertyName),
                  let rate = read(id, kAudioDevicePropertyNominalSampleRate, Float64(0))
            else { return nil }
            return OutputDevice(id: id, uid: uid, name: name.trimmingCharacters(in: .whitespaces), sampleRate: rate)
        }
    }
}

/// Taps only the audio going to the selected device, mutes the original and writes the
/// equalized signal back to the same device. Other outputs are untouched. If the app
/// quits, the mute is lifted automatically.
final class Engine {
    let processor = Processor()
    private(set) var device: OutputDevice?
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var aggregate = AudioObjectID(kAudioObjectUnknown)
    private var ioProc: AudioDeviceIOProcID?
    /// Diagnostics: written by the audio thread, read by the app.
    let peak = UnsafeMutablePointer<Float>.allocate(capacity: 1)
    let callbacks = UnsafeMutablePointer<Int>.allocate(capacity: 1)

    private func check(_ status: OSStatus, _ what: String) throws {
        if status != noErr { throw EQError(L("\(what) failed (\(status))", "\(what) başarısız (\(status))")) }
    }

    func start(_ target: OutputDevice) throws {
        stop()
        do {
            // Tapping our own output would feed back, so refuse to start without our process object.
            var a = address(kAudioHardwarePropertyTranslatePIDToProcessObject)
            var pid = getpid(), me = AudioObjectID(kAudioObjectUnknown)
            var size = UInt32(MemoryLayout<AudioObjectID>.size)
            try check(AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a,
                      UInt32(MemoryLayout<pid_t>.size), &pid, &size, &me), L("Process lookup", "Süreç sorgusu"))
            guard me != kAudioObjectUnknown else { throw EQError(L("Process object not found", "Süreç nesnesi bulunamadı")) }

            let description = CATapDescription(__excludingProcesses: [NSNumber(value: me)],
                                               andDeviceUID: target.uid, withStream: 0)
            description.name = "Kolay EQ"
            description.isPrivate = true
            description.muteBehavior = .mutedWhenTapped
            try check(AudioHardwareCreateProcessTap(description, &tap), L("Audio capture", "Ses yakalama"))

            let config: [String: Any] = [
                kAudioAggregateDeviceNameKey: "Kolay EQ",
                kAudioAggregateDeviceUIDKey: "io.github.makolay322.kolayeq." + UUID().uuidString,
                kAudioAggregateDeviceMainSubDeviceKey: target.uid,
                kAudioAggregateDeviceIsPrivateKey: true,
                kAudioAggregateDeviceTapAutoStartKey: true,
                kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: target.uid]],
                kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString,
                                                   kAudioSubTapDriftCompensationKey: true]],
            ]
            try check(AudioHardwareCreateAggregateDevice(config as CFDictionary, &aggregate), L("Aggregate device", "Ara cihaz"))

            processor.reset()
            peak.pointee = 0
            callbacks.pointee = 0
            let processor = processor, peak = peak, callbacks = callbacks
            try check(AudioDeviceCreateIOProcIDWithBlock(&ioProc, aggregate, nil) { _, input, _, output, _ in
                let ins = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
                let outs = UnsafeMutableAudioBufferListPointer(output)
                for b in outs { if let d = b.mData { memset(d, 0, Int(b.mDataByteSize)) } }
                // The tap is the last input buffer, after the device's own inputs.
                guard ins.count > 0 else { return }
                let source = ins[ins.count - 1]
                let inChannels = Int(source.mNumberChannels)
                guard inChannels > 0, let data = source.mData else { return }
                let samples = data.assumingMemoryBound(to: Float.self)
                let inFrames = Int(source.mDataByteSize) / (MemoryLayout<Float>.size * inChannels)
                for i in 0..<(inFrames * inChannels) { peak.pointee = max(peak.pointee, abs(samples[i])) }
                callbacks.pointee &+= 1

                processor.prepare()
                var channel = 0
                for b in outs {
                    let outChannels = Int(b.mNumberChannels)
                    guard outChannels > 0, let d = b.mData else { continue }
                    let out = d.assumingMemoryBound(to: Float.self)
                    let frames = min(inFrames, Int(b.mDataByteSize) / (MemoryLayout<Float>.size * outChannels))
                    for c in 0..<outChannels {
                        if channel < inChannels {
                            processor.process(samples + channel, out + c, frames: frames,
                                              inStride: inChannels, outStride: outChannels, channel: channel)
                        }
                        channel += 1
                    }
                }
                processor.advance(frames: inFrames)
            }, L("Audio processor", "Ses işleyici"))
            try check(AudioDeviceStart(aggregate, ioProc), L("Start", "Başlatma"))
            device = target
            log.notice("running: \(target.name, privacy: .public) \(target.sampleRate) Hz")
        } catch {
            stop()
            throw error
        }
    }

    func stop() {
        if let ioProc {
            AudioDeviceStop(aggregate, ioProc)
            AudioDeviceDestroyIOProcID(aggregate, ioProc)
        }
        ioProc = nil
        if aggregate != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(aggregate) }
        if tap != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tap) }
        aggregate = AudioObjectID(kAudioObjectUnknown)
        tap = AudioObjectID(kAudioObjectUnknown)
        device = nil
    }
}
