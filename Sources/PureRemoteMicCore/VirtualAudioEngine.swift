import AppKit
import AudioGuard
import AudioToolbox
import AVFoundation
import CoreAudio
import Foundation

struct AudioDeviceInfo: Identifiable, Equatable, Hashable {
    let id: AudioDeviceID
    let uid: String
    let name: String
    let isVirtualLoopback: Bool
    let hasInput: Bool
    let hasOutput: Bool
}

enum CoreAudioHelper {
    static let preferredVirtualUIDs = ["MiRemoteV2ch_UID", "BlackHole2ch_UID"]
    static let preferredVirtualNames = ["MiRemoteV 2ch", "SayAll", "BlackHole 2ch"]

    static func outputDevices() -> [AudioDeviceInfo] {
        allDevices().filter(\.hasOutput)
    }

    static func inputDevices() -> [AudioDeviceInfo] {
        allDevices().filter(\.hasInput)
    }

    static func device(withUID uid: String) -> AudioDeviceInfo? {
        allDevices().first { $0.uid == uid }
    }

    static func preferredFallbackInputDevice(excludingUID: String, preferredUID: String?) -> AudioDeviceInfo? {
        let candidates = inputDevices().filter { $0.uid != excludingUID && !$0.isVirtualLoopback }
        if let preferredUID, let matched = candidates.first(where: { $0.uid == preferredUID }) {
            return matched
        }
        return candidates.first
    }

    static func preferredVirtualDevice(in devices: [AudioDeviceInfo]) -> AudioDeviceInfo? {
        for uid in preferredVirtualUIDs {
            if let match = devices.first(where: { $0.uid == uid }) {
                return match
            }
        }
        for name in preferredVirtualNames {
            if let match = devices.first(where: { $0.name == name }) {
                return match
            }
        }
        return nil
    }

    static func allDevices() -> [AudioDeviceInfo] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size
        ) == noErr, size > 0 else {
            return []
        }

        let count = Int(size) / MemoryLayout<AudioDeviceID>.size
        var deviceIDs = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &deviceIDs
        ) == noErr else {
            return []
        }

        return deviceIDs.compactMap { info(for: $0) }
    }

    static func info(for deviceID: AudioDeviceID) -> AudioDeviceInfo? {
        guard deviceID != kAudioObjectUnknown,
              let uid = stringProperty(deviceID, selector: kAudioDevicePropertyDeviceUID),
              let name = stringProperty(deviceID, selector: kAudioObjectPropertyName)
        else { return nil }

        let hasIn = channelCount(deviceID, scope: kAudioDevicePropertyScopeInput) > 0
        let hasOut = channelCount(deviceID, scope: kAudioDevicePropertyScopeOutput) > 0
        let isVirtual = preferredVirtualUIDs.contains(uid) || preferredVirtualNames.contains(name)
        return AudioDeviceInfo(
            id: deviceID,
            uid: uid,
            name: name,
            isVirtualLoopback: isVirtual,
            hasInput: hasIn,
            hasOutput: hasOut
        )
    }

    static func currentDefaultInputDevice() -> AudioDeviceInfo? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &deviceID
        ) == noErr else {
            return nil
        }
        return info(for: deviceID)
    }

    @discardableResult
    static func setDefaultInputDevice(deviceID: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var id = deviceID
        return AudioObjectSetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            UInt32(MemoryLayout<AudioDeviceID>.size),
            &id
        ) == noErr
    }

    /// 确保虚拟音频设备未被静音且音量满格（1.0），避免系统静音导致语音工具收不到音频。
    static func ensureDeviceAudible(deviceID: AudioDeviceID) {
        let scopes: [AudioObjectPropertyScope] = [
            kAudioDevicePropertyScopeOutput,
            kAudioDevicePropertyScopeInput,
        ]
        for scope in scopes {
            setMute(deviceID: deviceID, scope: scope, muted: false)
            setScalarVolume(deviceID: deviceID, scope: scope, volume: 1.0)
        }
    }

    private static func setMute(deviceID: AudioDeviceID, scope: AudioObjectPropertyScope, muted: Bool) {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(deviceID, &address) else { return }
        var isSettable: DarwinBoolean = false
        guard AudioObjectIsPropertySettable(deviceID, &address, &isSettable) == noErr,
              isSettable.boolValue
        else { return }
        var value: UInt32 = muted ? 1 : 0
        AudioObjectSetPropertyData(
            deviceID,
            &address,
            0,
            nil,
            UInt32(MemoryLayout<UInt32>.size),
            &value
        )
    }

    private static func setScalarVolume(deviceID: AudioDeviceID, scope: AudioObjectPropertyScope, volume: Float32) {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(deviceID, &address) else { return }
        var isSettable: DarwinBoolean = false
        guard AudioObjectIsPropertySettable(deviceID, &address, &isSettable) == noErr,
              isSettable.boolValue
        else { return }
        var value = min(1.0, max(0.0, volume))
        AudioObjectSetPropertyData(
            deviceID,
            &address,
            0,
            nil,
            UInt32(MemoryLayout<Float32>.size),
            &value
        )
    }

    private static func stringProperty(_ deviceID: AudioDeviceID, selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size = UInt32(MemoryLayout<CFString?>.size)
        var cfString: Unmanaged<CFString>?
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &cfString)
        guard status == noErr, let cfString else { return nil }
        return cfString.takeRetainedValue() as String
    }

    private static func channelCount(_ deviceID: AudioDeviceID, scope: AudioObjectPropertyScope) -> Int {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &size) == noErr,
              size > 0
        else { return 0 }

        let rawPointer = UnsafeMutableRawPointer.allocate(
            byteCount: Int(size),
            alignment: MemoryLayout<AudioBufferList>.alignment
        )
        defer { rawPointer.deallocate() }
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, rawPointer) == noErr else {
            return 0
        }
        let bufferList = UnsafeMutableAudioBufferListPointer(
            rawPointer.assumingMemoryBound(to: AudioBufferList.self)
        )
        return bufferList.reduce(0) { $0 + Int($1.mNumberChannels) }
    }
}

enum VirtualAudioReconfigurePolicy {
    /// 仅在引擎已停止、绑定输出设备偏离目标、或默认输出路由变更/唤醒后失效时才重建，
    /// 避免 macOS 异步补发的良性通知引发死循环。
    static func shouldReconfigure(
        isEngineRunning: Bool,
        boundDeviceID: AudioDeviceID?,
        targetDeviceID: AudioDeviceID,
        routeInvalidated: Bool = false
    ) -> Bool {
        if routeInvalidated { return true }
        guard isEngineRunning else { return true }
        guard let boundDeviceID else { return true }
        return boundDeviceID != targetDeviceID
    }
}

final class VirtualAudioEngine {
    var onRunningStateChanged: ((Bool) -> Void)?

    private let engineQueue = DispatchQueue(label: "com.pureremotemic.audio", qos: .userInitiated)
    private let sourceFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: 16_000,
        channels: 1,
        interleaved: false
    )!

    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var selectedDevice: AudioDeviceInfo?
    private var configObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    private var defaultOutputListener: AudioObjectPropertyListenerBlock?
    private var pendingReconfigureWorkItem: DispatchWorkItem?
    private var routeInvalidated = false
    private var isReady = false

    init() {
        registerRouteAndWakeObservers()
    }

    deinit {
        unregisterRouteAndWakeObservers()
        stop()
    }

    private func registerRouteAndWakeObservers() {
        // 对齐上游 2026-12-24（#1454）：系统默认输出切换（如蓝牙耳机/音箱重连）后，
        // 旧 AVAudioEngine 可能静默把音频播到默认输出而不是虚拟麦，因此必须重建。
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.engineQueue.async { [weak self] in
                guard let self, let device = self.selectedDevice else { return }
                self.routeInvalidated = true
                RuntimeLogger.log("AUDIO route_invalidated reason=default_output_changed")
                self.scheduleReconfigureOnQueue(device: device)
            }
        }
        defaultOutputListener = listener
        AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            engineQueue,
            listener
        )

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.engineQueue.async { [weak self] in
                guard let self, let device = self.selectedDevice else { return }
                self.routeInvalidated = true
                RuntimeLogger.log("AUDIO route_invalidated reason=system_wake")
                self.scheduleReconfigureOnQueue(device: device)
            }
        }
    }

    private func unregisterRouteAndWakeObservers() {
        if let listener = defaultOutputListener {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject),
                &address,
                engineQueue,
                listener
            )
            defaultOutputListener = nil
        }
        if let observer = wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            wakeObserver = nil
        }
    }

    func configure(device: AudioDeviceInfo?) {
        engineQueue.async { [weak self] in
            self?.configureOnQueue(device: device)
        }
    }

    func stop() {
        engineQueue.async { [weak self] in
            self?.teardownOnQueue()
        }
    }

    func writeSamples(_ samples: [Int16], gainPercent: Double) {
        guard !samples.isEmpty else { return }
        engineQueue.async { [weak self] in
            guard let self, self.isReady, let player = self.player else { return }
            guard let engine = self.engine, engine.isRunning else {
                if let device = self.selectedDevice {
                    self.configureOnQueue(device: device)
                }
                return
            }
            if !player.isPlaying {
                _ = PureRemoteTryPlayAudioPlayerNode(player)
            }
            guard let buffer = self.makeBuffer(samples: samples, gainPercent: gainPercent) else { return }
            player.scheduleBuffer(buffer, completionHandler: nil)
        }
    }

    func flush() {
        engineQueue.async { [weak self] in
            guard let self, let player = self.player else { return }
            player.stop()
            _ = PureRemoteTryPlayAudioPlayerNode(player)
        }
    }

    func playTestTone(gainPercent: Double, completion: @escaping (Bool) -> Void) {
        engineQueue.async { [weak self] in
            guard let self, self.isReady, let player = self.player, let engine = self.engine, engine.isRunning else {
                DispatchQueue.main.async { completion(false) }
                return
            }
            let sampleRate = self.sourceFormat.sampleRate
            let frameCount = Int(sampleRate * 0.35)
            let fadeFrames = Int(sampleRate * 0.025)
            let frequency = 440.0
            var samples = [Int16](repeating: 0, count: frameCount)
            for index in 0..<frameCount {
                var envelope = 1.0
                if index < fadeFrames {
                    envelope = Double(index) / Double(fadeFrames)
                } else if index >= frameCount - fadeFrames {
                    envelope = Double(frameCount - 1 - index) / Double(fadeFrames)
                }
                let value = sin(2.0 * Double.pi * frequency * Double(index) / sampleRate)
                samples[index] = Int16(value * envelope * 14_000.0)
            }
            guard let buffer = self.makeBuffer(samples: samples, gainPercent: gainPercent) else {
                DispatchQueue.main.async { completion(false) }
                return
            }
            if !player.isPlaying {
                _ = PureRemoteTryPlayAudioPlayerNode(player)
            }
            player.scheduleBuffer(buffer, at: nil, options: [], completionCallbackType: .dataPlayedBack) { type in
                DispatchQueue.main.async {
                    completion(type == .dataPlayedBack)
                }
            }
        }
    }

    // MARK: - Queue Internals

    private func configureOnQueue(device: AudioDeviceInfo?) {
        teardownOnQueue()
        selectedDevice = device
        guard let device else { return }

        if device.isVirtualLoopback {
            CoreAudioHelper.ensureDeviceAudible(deviceID: device.id)
        }

        let newEngine = AVAudioEngine()
        guard let outputUnit = newEngine.outputNode.audioUnit else {
            return
        }

        var deviceID = device.id
        let setStatus = AudioUnitSetProperty(
            outputUnit,
            kAudioOutputUnitProperty_CurrentDevice,
            kAudioUnitScope_Global,
            0,
            &deviceID,
            UInt32(MemoryLayout<AudioDeviceID>.size)
        )
        guard setStatus == noErr else { return }

        let newPlayer = AVAudioPlayerNode()
        newEngine.attach(newPlayer)
        newEngine.connect(newPlayer, to: newEngine.mainMixerNode, format: sourceFormat)

        newEngine.prepare()
        var startError: NSError?
        guard PureRemoteTryStartAudioEngine(newEngine, &startError) else {
            newEngine.stop()
            return
        }

        guard PureRemoteTryPlayAudioPlayerNode(newPlayer) else {
            newEngine.stop()
            return
        }

        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: newEngine,
            queue: nil
        ) { [weak self, weak newEngine] _ in
            self?.engineQueue.async { [weak self, weak newEngine] in
                guard let self,
                      let currentEngine = self.engine,
                      let notifyingEngine = newEngine,
                      currentEngine === notifyingEngine,
                      let targetDevice = self.selectedDevice
                else { return }
                let boundID = self.currentOutputDeviceID(for: currentEngine)
                guard VirtualAudioReconfigurePolicy.shouldReconfigure(
                    isEngineRunning: currentEngine.isRunning,
                    boundDeviceID: boundID,
                    targetDeviceID: targetDevice.id,
                    routeInvalidated: self.routeInvalidated
                ) else {
                    return
                }
                self.scheduleReconfigureOnQueue(device: targetDevice)
            }
        }

        engine = newEngine
        player = newPlayer
        routeInvalidated = false
        isReady = true
        notifyRunningState(true)
    }

    private func scheduleReconfigureOnQueue(device: AudioDeviceInfo) {
        pendingReconfigureWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingReconfigureWorkItem = nil
            guard let current = self.selectedDevice, current.uid == device.uid else { return }
            self.configureOnQueue(device: current)
        }
        pendingReconfigureWorkItem = item
        engineQueue.asyncAfter(deadline: .now() + 0.4, execute: item)
    }

    private func currentOutputDeviceID(for engine: AVAudioEngine) -> AudioDeviceID? {
        guard let outputUnit = engine.outputNode.audioUnit else { return nil }
        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioUnitGetProperty(
            outputUnit,
            kAudioOutputUnitProperty_CurrentDevice,
            kAudioUnitScope_Global,
            0,
            &deviceID,
            &size
        ) == noErr, deviceID != kAudioObjectUnknown else {
            return nil
        }
        return deviceID
    }

    private func teardownOnQueue() {
        pendingReconfigureWorkItem?.cancel()
        pendingReconfigureWorkItem = nil
        let wasReady = isReady
        isReady = false
        if let observer = configObserver {
            NotificationCenter.default.removeObserver(observer)
            configObserver = nil
        }
        player?.stop()
        engine?.stop()
        player = nil
        engine = nil
        if wasReady {
            notifyRunningState(false)
        }
    }

    private func notifyRunningState(_ ready: Bool) {
        let callback = onRunningStateChanged
        DispatchQueue.main.async {
            callback?(ready)
        }
    }

    private func makeBuffer(samples: [Int16], gainPercent: Double) -> AVAudioPCMBuffer? {
        guard let buffer = AVAudioPCMBuffer(
            pcmFormat: sourceFormat,
            frameCapacity: AVAudioFrameCount(samples.count)
        ), let channel = buffer.floatChannelData?[0] else {
            return nil
        }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        let safeGain = Float(min(AppSettings.maxGainPercent / 100.0, max(0.0, gainPercent / 100.0)))
        for index in samples.indices {
            let scaled = (Float(samples[index]) / 32_768.0) * safeGain
            channel[index] = min(1.0, max(-1.0, scaled))
        }
        return buffer
    }
}
