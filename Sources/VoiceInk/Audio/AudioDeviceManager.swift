import CoreAudio
import Foundation

struct AudioInputDevice: Identifiable, Equatable {
    let id: AudioDeviceID
    let uid: String
    let name: String
}

@MainActor
final class AudioDeviceManager: ObservableObject, @unchecked Sendable {
    @Published private(set) var inputDevices: [AudioInputDevice] = []
    @Published var selectedDeviceUID: String? {
        didSet { UserDefaults.standard.set(selectedDeviceUID, forKey: "selectedMicrophoneUID") }
    }

    private var listenerBlock: AudioObjectPropertyListenerBlock?

    init() {
        selectedDeviceUID = UserDefaults.standard.string(forKey: "selectedMicrophoneUID")
        refreshDevices()
        installDeviceChangeListener()
    }

    var selectedDeviceID: AudioDeviceID? {
        guard let uid = selectedDeviceUID else { return nil }
        return inputDevices.first { $0.uid == uid }?.id
    }

    func refreshDevices() {
        inputDevices = Self.listInputDevices()
        if let uid = selectedDeviceUID, !inputDevices.contains(where: { $0.uid == uid }) {
            selectedDeviceUID = nil
        }
    }

    // MARK: - Device change listener

    private func installDeviceChangeListener() {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor [weak self] in self?.refreshDevices() }
        }
        listenerBlock = block
        AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject), &address, DispatchQueue.main, block
        )
    }

    // MARK: - CoreAudio enumeration

    private static func listInputDevices() -> [AudioInputDevice] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size
        ) == noErr else { return [] }

        let count = Int(size) / MemoryLayout<AudioDeviceID>.size
        var ids = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &ids
        ) == noErr else { return [] }

        return ids.compactMap(inputDevice(for:))
    }

    private static func inputDevice(for id: AudioDeviceID) -> AudioInputDevice? {
        guard hasInputChannels(id) else { return nil }
        guard let name = cfStringProperty(kAudioObjectPropertyName, of: id),
              let uid = cfStringProperty(kAudioDevicePropertyDeviceUID, of: id) else { return nil }
        return AudioInputDevice(id: id, uid: uid, name: name)
    }

    private static func hasInputChannels(_ id: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioObjectPropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr, size > 0 else { return false }

        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, raw) == noErr else { return false }

        let abl = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return abl.contains { $0.mNumberChannels > 0 }
    }

    private static func cfStringProperty(_ selector: AudioObjectPropertySelector, of id: AudioDeviceID) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr, size > 0 else { return nil }

        let ptr = UnsafeMutablePointer<UInt8>.allocate(capacity: Int(size))
        defer { ptr.deallocate() }
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, ptr) == noErr else { return nil }

        return ptr.withMemoryRebound(to: CFString.self, capacity: 1) { $0.pointee as String }
    }
}
