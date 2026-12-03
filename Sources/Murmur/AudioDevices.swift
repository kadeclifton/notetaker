#if os(macOS)
import CoreAudio
import Foundation

/// A microphone Core Audio knows about.
struct InputDevice: Equatable {
    var id: AudioDeviceID
    /// Stable across restarts and replugging; what the choice is saved as.
    var uid: String
    var name: String
}

/// The Mac's microphones, and which one Murmur should use. "System default" follows the Sound
/// setting; a specific pick sticks even when the default changes (a webcam in clamshell mode, a
/// headset that grabs the default when it connects).
enum AudioDevices {
    static let preferenceKey = "microphoneUID"

    /// The picked microphone's UID, or nil for the system default.
    static var preferredUID: String? {
        get { UserDefaults.standard.string(forKey: preferenceKey) }
        set { UserDefaults.standard.set(newValue, forKey: preferenceKey) }
    }

    /// Starts the UID of the private device Murmur records a call's audio through, so it is never
    /// offered as a microphone or mistaken for one in use.
    static let callAudioUIDPrefix = "Murmur.CallAudio."

    /// Every device with input channels, in Core Audio's order. Murmur's own call-audio device is
    /// left out.
    static func inputs() -> [InputDevice] {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            guard inputChannels(of: id) > 0,
                  let uid = string(kAudioDevicePropertyDeviceUID, of: id), !uid.hasPrefix(callAudioUIDPrefix),
                  let name = string(kAudioObjectPropertyName, of: id) else { return nil }
            return InputDevice(id: id, uid: uid, name: name)
        }
    }

    /// The Sound setting's input device.
    static func systemDefault() -> InputDevice? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id) == noErr,
              id != 0 else { return nil }
        return inputs().first { $0.id == id }
    }

    /// The device to record from: the picked one if it is plugged in, else the system default.
    static func current() -> InputDevice? {
        if let uid = preferredUID, let picked = inputs().first(where: { $0.uid == uid }) { return picked }
        return systemDefault()
    }

    /// Calls `handler` on the main queue when microphones are plugged in or removed, or the
    /// default changes. Returns what stops it.
    static func observeChanges(_ handler: @escaping @MainActor () -> Void) -> () -> Void {
        let system = AudioObjectID(kAudioObjectSystemObject)
        let selectors = [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultInputDevice]
        let block: AudioObjectPropertyListenerBlock = { _, _ in
            MainActor.assumeIsolated { handler() }
        }
        for selector in selectors {
            var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                     mElement: kAudioObjectPropertyElementMain)
            AudioObjectAddPropertyListenerBlock(system, &address, .main, block)
        }
        return {
            for selector in selectors {
                var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                         mElement: kAudioObjectPropertyElementMain)
                AudioObjectRemovePropertyListenerBlock(system, &address, .main, block)
            }
        }
    }

    /// Calls `handler` on the main queue whenever any of these microphones starts or stops being
    /// used by some app. Returns what stops it.
    static func observeInUse(_ devices: [InputDevice], _ handler: @escaping @MainActor () -> Void) -> () -> Void {
        let block: AudioObjectPropertyListenerBlock = { _, _ in
            MainActor.assumeIsolated { handler() }
        }
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        for device in devices { AudioObjectAddPropertyListenerBlock(device.id, &address, .main, block) }
        return {
            var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
                                                     mScope: kAudioObjectPropertyScopeGlobal,
                                                     mElement: kAudioObjectPropertyElementMain)
            for device in devices { AudioObjectRemovePropertyListenerBlock(device.id, &address, .main, block) }
        }
    }

    /// Whether any app other than Murmur is recording from a microphone right now. Nil before
    /// macOS 14.2, which is when Core Audio started saying which process records.
    static func otherAppsUsingInput() -> Bool? {
        guard #available(macOS 14.2, *) else { return nil }
        let system = AudioObjectID(kAudioObjectSystemObject)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return nil }
        var processes = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &processes) == noErr else { return nil }
        let own = ProcessInfo.processInfo.processIdentifier
        return processes.contains { process in
            var pid: pid_t = 0
            var pidSize = UInt32(MemoryLayout<pid_t>.size)
            var pidAddress = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyPID, mScope: kAudioObjectPropertyScopeGlobal,
                                                        mElement: kAudioObjectPropertyElementMain)
            guard AudioObjectGetPropertyData(process, &pidAddress, 0, nil, &pidSize, &pid) == noErr, pid != own else { return false }
            var running: UInt32 = 0
            var runningSize = UInt32(MemoryLayout<UInt32>.size)
            var runningAddress = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyIsRunningInput,
                                                            mScope: kAudioObjectPropertyScopeGlobal,
                                                            mElement: kAudioObjectPropertyElementMain)
            return AudioObjectGetPropertyData(process, &runningAddress, 0, nil, &runningSize, &running) == noErr && running != 0
        }
    }

    /// Some app (possibly Murmur) is recording from a microphone right now.
    static func anyInputInUse() -> Bool {
        inputs().contains { device in
            var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
                                                     mScope: kAudioObjectPropertyScopeGlobal,
                                                     mElement: kAudioObjectPropertyElementMain)
            var running: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            return AudioObjectGetPropertyData(device.id, &address, 0, nil, &size, &running) == noErr && running != 0
        }
    }

    /// Calls `handler` on the main queue whenever some app starts or stops recording, or an app
    /// starts or stops using audio at all. A microphone device that was already running (a headset
    /// playing music) says nothing when a call starts recording from it; this does. macOS 14.2 and
    /// later, where Core Audio names the process that records. Returns what stops it.
    @available(macOS 14.2, *)
    static func observeAppsRecording(_ handler: @escaping @MainActor () -> Void) -> () -> Void {
        let listener = ProcessInputListener(notify: { MainActor.assumeIsolated { handler() } })
        listener.start()
        return { listener.stop() }
    }

    /// Core Audio's objects for the processes that use audio.
    @available(macOS 14.2, *)
    fileprivate static func processObjects() -> [AudioObjectID] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var processes = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &processes) == noErr else { return [] }
        return Array(processes.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    private static func inputChannels(of id: AudioDeviceID) -> Int {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamConfiguration,
                                                 mScope: kAudioDevicePropertyScopeInput,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, raw) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    private static func string(_ selector: AudioObjectPropertySelector, of id: AudioDeviceID) -> String? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }
}

/// Listens to every audio process's "recording" flag, and to processes coming and going.
/// Started, used and stopped on the main queue; its listeners run there too.
@available(macOS 14.2, *)
private final class ProcessInputListener {
    private let notify: () -> Void
    private var processes: [AudioObjectID] = []
    private var listBlock: AudioObjectPropertyListenerBlock?
    private var inputBlock: AudioObjectPropertyListenerBlock?

    init(notify: @escaping () -> Void) {
        self.notify = notify
    }

    func start() {
        let input: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.notify() }
        let list: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self else { return }
            self.watchProcesses()
            self.notify()
        }
        inputBlock = input
        listBlock = list
        var address = Self.listAddress
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, list)
        watchProcesses()
    }

    func stop() {
        if let listBlock {
            var address = Self.listAddress
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, listBlock)
        }
        if let inputBlock {
            var address = Self.inputAddress
            for process in processes { AudioObjectRemovePropertyListenerBlock(process, &address, .main, inputBlock) }
        }
        processes = []
        listBlock = nil
        inputBlock = nil
    }

    /// Listens to the processes there are now, and stops listening to those that have gone.
    private func watchProcesses() {
        guard let inputBlock else { return }
        let current = AudioDevices.processObjects()
        var address = Self.inputAddress
        for process in processes where !current.contains(process) {
            AudioObjectRemovePropertyListenerBlock(process, &address, .main, inputBlock)
        }
        for process in current where !processes.contains(process) {
            AudioObjectAddPropertyListenerBlock(process, &address, .main, inputBlock)
        }
        processes = current
    }

    private static var listAddress: AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList, mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    private static var inputAddress: AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyIsRunningInput, mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }
}
#endif
