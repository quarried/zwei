import CoreAudio
import Foundation

enum AudioDevices {
    private static func prop<T: BitwiseCopyable>(
        _ id: AudioObjectID, _ sel: AudioObjectPropertySelector,
        _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, _ value: inout T
    ) -> Bool {
        var addr = AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value) == noErr
    }

    private static func current(output: Bool) -> AudioDeviceID {
        var device: AudioDeviceID = 0
        _ = prop(
            AudioObjectID(kAudioObjectSystemObject),
            output ? kAudioHardwarePropertyDefaultOutputDevice : kAudioHardwarePropertyDefaultInputDevice,
            kAudioObjectPropertyScopeGlobal, &device)
        return device
    }

    static func muteInput(_ muted: Bool) -> Bool {
        let device = current(output: false)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute, mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain)
        var value: UInt32 = 0
        guard device != 0, prop(device, addr.mSelector, addr.mScope, &value) else { return false }
        if (value != 0) != muted {
            value = muted ? 1 : 0
            guard
                AudioObjectSetPropertyData(device, &addr, 0, nil, UInt32(MemoryLayout.size(ofValue: value)), &value)
                    == noErr,
                prop(device, addr.mSelector, addr.mScope, &value)
            else { return false }
        }
        return (value != 0) == muted && current(output: false) == device
    }

    static func list(output: Bool) -> [[String: Any]] {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr
        else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids)
        let current = current(output: output)
        return ids.compactMap { id in
            var saddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyStreams,
                mScope: output ? kAudioDevicePropertyScopeOutput : kAudioDevicePropertyScopeInput,
                mElement: kAudioObjectPropertyElementMain)
            var ssize: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(id, &saddr, 0, nil, &ssize) == noErr, ssize > 0 else { return nil }
            var name: Unmanaged<CFString>?
            guard prop(id, kAudioObjectPropertyName, kAudioObjectPropertyScopeGlobal, &name),
                let n = name?.takeRetainedValue()
            else { return nil }
            return ["id": Int(id), "name": n as String, "current": id == current]
        }
    }

    static func setDefault(_ id: AudioDeviceID, output: Bool) -> Bool {
        var addr = AudioObjectPropertyAddress(
            mSelector: output ? kAudioHardwarePropertyDefaultOutputDevice : kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var dev = id
        return AudioObjectSetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, UInt32(MemoryLayout<AudioDeviceID>.size), &dev)
            == noErr
    }
}
