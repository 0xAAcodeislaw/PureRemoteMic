import AppKit
import Combine
import Foundation
import ServiceManagement

@MainActor
public final class AppModel: ObservableObject {
    public static let authorName = "0xaa.codeislaw"
    public static let repositoryURL = URL(string: "https://github.com/0xAAcodeislaw/PureRemoteMic")!
    public static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
    }

    @Published var bleState: BLEConnectionState = .stopped
    @Published public var batteryLevel: Int?
    @Published public var isVoiceStreaming = false
    @Published var audioLevel: Float = 0
    @Published var activeButtons: Set<RemoteButton> = []
    @Published var availableOutputDevices: [AudioDeviceInfo] = []
    @Published var isAudioEngineReady = false
    @Published var currentDefaultInputName: String = "未知"
    @Published var currentDefaultInputUID: String?
    @Published var inputMonitoringGranted = false
    @Published var accessibilityGranted = false
    @Published var hidStatusText = "未启动"
    @Published var testToneStatus: String?
    @Published var launchAtLogin = false
    @Published var settings: AppSettings

    private let settingsStore = SettingsStore()
    private let audioEngine = VirtualAudioEngine()
    private let keyRemapper = HIDKeyRemapper()
    private let eventSuppressor = NativeEventSuppressor()
    private lazy var bleManager: XiaomiBLEManager = {
        let remembered = settings.lastPeripheralUUID.flatMap(UUID.init(uuidString:))
        let manager = XiaomiBLEManager(rememberedPeripheralUUID: remembered)
        manager.delegate = self
        return manager
    }()
    private lazy var hidListener: HIDRemoteListener = {
        let listener = HIDRemoteListener { [weak self] in
            guard let self else { return (false, [:]) }
            return (self.settings.customMappingEnabled, self.settings.buttonConfigs)
        }
        listener.onActiveButtonsChanged = { [weak self] buttons in
            Task { @MainActor in
                self?.activeButtons = buttons
            }
        }
        listener.onActionTriggered = { [weak self] _, _, action in
            guard self != nil else { return }
            ActionInjector.perform(action)
        }
        listener.onStatusChanged = { [weak self] text in
            Task { @MainActor in
                self?.hidStatusText = text
            }
        }
        listener.onNativeEventPrearm = { [weak self] events in
            self?.eventSuppressor.arm(events)
        }
        listener.onDeviceMatched = { [weak self] in
            Task { @MainActor in
                self?.applyKeyMappings()
            }
        }
        return listener
    }()

    private var softwareVoiceKeyHeld = false
    private var monitorTimer: Timer?
    private var audioDecayTimer: Timer?
    private var lastAudioLevelPublishedAt: TimeInterval = 0
    private var hasStarted = false

    public init() {
        self.settings = settingsStore.load()
        refreshLaunchAtLoginStatus()
    }

    var connectedDeviceName: String {
        if case .ready(let name, _) = bleState {
            return name
        }
        return "小米蓝牙语音遥控器 2 Pro"
    }

    var connectedModelText: String? {
        if case .ready(_, let model) = bleState {
            return model
        }
        return nil
    }

    var selectedOutputDevice: AudioDeviceInfo? {
        if !settings.selectedOutputDeviceUID.isEmpty,
           let matched = availableOutputDevices.first(where: { $0.uid == settings.selectedOutputDeviceUID })
        {
            return matched
        }
        return CoreAudioHelper.preferredVirtualDevice(in: availableOutputDevices)
    }

    var hasVirtualMicrophoneInstalled: Bool {
        CoreAudioHelper.preferredVirtualDevice(in: availableOutputDevices) != nil
    }

    var isDefaultInputMatchingVirtual: Bool {
        guard let virtual = selectedOutputDevice, virtual.isVirtualLoopback else {
            return true
        }
        return currentDefaultInputUID == virtual.uid
    }

    public var menuBarSymbolName: String {
        if isVoiceStreaming {
            return "mic.fill"
        }
        return bleState.isReady ? "mic" : "mic.slash"
    }

    public var menuBarBatteryTitle: String {
        guard bleState.isReady, let batteryLevel else { return "" }
        return " \(batteryLevel)%"
    }

    public var statusMenuSummary: String {
        let batteryPart = batteryLevel.map { " · 电量 \($0)%" } ?? ""
        return "状态：\(bleState.displayText)\(batteryPart)"
    }

    public var virtualMicSummary: String {
        "虚拟麦：\(selectedOutputDevice?.name ?? "未检测到")"
    }

    public func start() {
        guard !hasStarted else { return }
        hasStarted = true

        applyAppearance()
        audioEngine.onRunningStateChanged = { [weak self] ready in
            self?.isAudioEngineReady = ready
        }
        refreshAudioDevices()
        refreshPermissions()
        configureAudioOutput()
        bleManager.start()
        reapplyHIDPipeline()
        startPeriodicRefresh()
    }

    public func shutdown() {
        monitorTimer?.invalidate()
        monitorTimer = nil
        audioDecayTimer?.invalidate()
        audioDecayTimer = nil

        releaseSoftwareVoiceKeyIfNeeded()
        restoreFallbackDefaultInputIfNeeded()
        hidListener.stop()
        eventSuppressor.stop()
        keyRemapper.restoreAll()
        bleManager.stop()
        audioEngine.stop()
        hasStarted = false
    }

    // MARK: - 用户操作

    public func reconnectBluetooth() {
        bleManager.reconnect()
    }

    func refreshBattery() {
        bleManager.refreshBattery()
    }

    func refreshAudioDevices() {
        let devices = CoreAudioHelper.outputDevices()
        availableOutputDevices = devices
        let defaultInput = CoreAudioHelper.currentDefaultInputDevice()
        currentDefaultInputName = defaultInput?.name ?? "未检测到"
        currentDefaultInputUID = defaultInput?.uid

        if settings.selectedOutputDeviceUID.isEmpty,
           let preferred = CoreAudioHelper.preferredVirtualDevice(in: devices)
        {
            settings.selectedOutputDeviceUID = preferred.uid
            settingsStore.save(settings)
        }
    }

    func selectOutputDevice(uid: String) {
        settings.selectedOutputDeviceUID = uid
        settingsStore.save(settings)
        configureAudioOutput()
        if bleState.isReady && settings.autoSwitchDefaultInput {
            activateVirtualDefaultInputIfNeeded()
        }
    }

    func setAutoSwitchDefaultInput(_ enabled: Bool) {
        settings.autoSwitchDefaultInput = enabled
        settingsStore.save(settings)
        if enabled {
            if bleState.isReady {
                activateVirtualDefaultInputIfNeeded()
            }
        } else {
            restoreFallbackDefaultInputIfNeeded()
        }
    }

    func setVirtualAsSystemDefaultInput() {
        let target = selectedOutputDevice.flatMap { $0.hasInput ? $0 : nil }
            ?? CoreAudioHelper.preferredVirtualDevice(in: availableOutputDevices)
        guard let target else { return }
        rememberNonVirtualDefaultInputIfNeeded()
        _ = CoreAudioHelper.setDefaultInputDevice(deviceID: target.id)
        refreshAudioDevices()
    }

    func updateGainPercent(_ value: Double) {
        let clamped = min(AppSettings.maxGainPercent, max(0, value))
        settings.outputGainPercent = clamped
        settingsStore.save(settings)
    }

    func playTestTone() {
        testToneStatus = "正在播放测试音…"
        audioEngine.playTestTone(gainPercent: settings.outputGainPercent) { [weak self] ok in
            self?.testToneStatus = ok ? "测试音已发送至虚拟麦克风" : "播放失败，请检查输出设备"
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                self?.testToneStatus = nil
            }
        }
    }

    func setCustomMappingEnabled(_ enabled: Bool) {
        settings.customMappingEnabled = enabled
        settingsStore.save(settings)
        reapplyHIDPipeline()
    }

    func setVoiceKeyMode(_ mode: VoiceKeyMode) {
        releaseSoftwareVoiceKeyIfNeeded()
        settings.voiceKeyMode = mode
        settingsStore.save(settings)
        applyKeyMappings()
    }

    func setVoiceTriggerStyle(_ style: VoiceTriggerStyle) {
        releaseSoftwareVoiceKeyIfNeeded()
        settings.voiceTriggerStyle = style
        settingsStore.save(settings)
        applyKeyMappings()
    }

    func updateButtonAction(button: RemoteButton, trigger: ButtonTrigger, action: ButtonAction) {
        var config = settings.config(for: button)
        config.setAction(action, for: trigger)
        settings.setConfig(config, for: button)
        settingsStore.save(settings)
    }

    func updateButtonRepeat(button: RemoteButton, repeatOnHold: Bool) {
        var config = settings.config(for: button)
        config.repeatOnHold = repeatOnHold
        settings.setConfig(config, for: button)
        settingsStore.save(settings)
    }

    func resetMappingsToDefaults() {
        settings.buttonConfigs = defaultButtonConfigs
        settings.voiceKeyMode = .function
        settings.voiceTriggerStyle = .holdToTalk
        settingsStore.save(settings)
        applyKeyMappings()
    }

    func refreshPermissions() {
        let oldInput = inputMonitoringGranted
        let oldAx = accessibilityGranted
        let newInput = HIDRemoteListener.isInputMonitoringGranted
        let newAx = ActionInjector.isAccessibilityTrusted
        if oldInput != newInput { inputMonitoringGranted = newInput }
        if oldAx != newAx { accessibilityGranted = newAx }

        if hasStarted && (oldInput != newInput || oldAx != newAx) {
            reapplyHIDPipeline()
        }
    }

    func openInputMonitoringSettings() {
        _ = HIDRemoteListener.requestInputMonitoringAccess()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") {
            NSWorkspace.shared.open(url)
        }
    }

    func openAccessibilitySettings() {
        ActionInjector.requestAccessibilityAccess()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func toggleLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            // 若在未正式签名或非标准路径下运行，刷新真实状态即可
        }
        refreshLaunchAtLoginStatus()
    }

    func setAppearance(_ appearance: AppAppearance) {
        settings.appearance = appearance
        settingsStore.save(settings)
        applyAppearance()
    }

    func applyAppearance() {
        NSApp?.appearance = settings.appearance.nsAppearance
    }

    // MARK: - 内部协调

    private var shouldUseHardwareFn: Bool {
        settings.voiceKeyMode == .function && settings.voiceTriggerStyle == .holdToTalk
    }

    private var canRunCustomMapping: Bool {
        settings.customMappingEnabled && inputMonitoringGranted && accessibilityGranted
    }

    private func configureAudioOutput() {
        audioEngine.configure(device: selectedOutputDevice)
    }

    private func rememberNonVirtualDefaultInputIfNeeded() {
        guard let current = CoreAudioHelper.currentDefaultInputDevice(),
              !current.isVirtualLoopback
        else { return }
        if settings.fallbackInputDeviceUID != current.uid {
            settings.fallbackInputDeviceUID = current.uid
            settingsStore.save(settings)
        }
    }

    private func activateVirtualDefaultInputIfNeeded() {
        guard settings.autoSwitchDefaultInput,
              let target = selectedOutputDevice,
              target.isVirtualLoopback,
              target.hasInput
        else { return }
        rememberNonVirtualDefaultInputIfNeeded()
        if CoreAudioHelper.currentDefaultInputDevice()?.uid != target.uid {
            _ = CoreAudioHelper.setDefaultInputDevice(deviceID: target.id)
        }
        refreshAudioDevices()
    }

    private func restoreFallbackDefaultInputIfNeeded() {
        guard let current = CoreAudioHelper.currentDefaultInputDevice(),
              current.isVirtualLoopback
        else { return }
        guard let fallback = CoreAudioHelper.preferredFallbackInputDevice(
            excludingUID: current.uid,
            preferredUID: settings.fallbackInputDeviceUID
        ) else { return }
        _ = CoreAudioHelper.setDefaultInputDevice(deviceID: fallback.id)
        refreshAudioDevices()
    }

    private func applyKeyMappings() {
        // 未齐备「输入监控」+「辅助功能」权限时绝不在内核中和普通键，
        // 避免遥控器按键既无法被拦截重映射又失去了原生功能。
        _ = keyRemapper.apply(
            customMappingEnabled: canRunCustomMapping,
            useHardwareFn: shouldUseHardwareFn
        )
    }

    private func reapplyHIDPipeline() {
        applyKeyMappings()
        eventSuppressor.setEnabled(canRunCustomMapping)
        if canRunCustomMapping {
            _ = eventSuppressor.start()
            hidListener.start()
        } else {
            eventSuppressor.stop()
            hidListener.stop()
            if !settings.customMappingEnabled {
                hidStatusText = "自定义映射已关闭（系统原生）"
            } else if !inputMonitoringGranted {
                hidStatusText = "缺少「输入监控」权限"
            } else if !accessibilityGranted {
                hidStatusText = "缺少「辅助功能」权限"
            }
        }
    }

    private func refreshLaunchAtLoginStatus() {
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    private func startPeriodicRefresh() {
        monitorTimer?.invalidate()
        monitorTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.refreshPermissions()
                let defaultInput = CoreAudioHelper.currentDefaultInputDevice()
                let newName = defaultInput?.name ?? "未检测到"
                let newUID = defaultInput?.uid
                if self.currentDefaultInputName != newName {
                    self.currentDefaultInputName = newName
                }
                if self.currentDefaultInputUID != newUID {
                    self.currentDefaultInputUID = newUID
                }
            }
        }
    }

    private func handleVoiceStarted() {
        isVoiceStreaming = true
        audioDecayTimer?.invalidate()
        audioDecayTimer = nil

        if !shouldUseHardwareFn {
            guard accessibilityGranted else { return }
            if settings.voiceTriggerStyle == .tapToToggle {
                ActionInjector.postVoiceTapPulse(mode: settings.voiceKeyMode)
            } else {
                ActionInjector.postModifierKey(mode: settings.voiceKeyMode, isDown: true)
                softwareVoiceKeyHeld = true
            }
        }
    }

    private func handleVoiceStopped() {
        isVoiceStreaming = false
        if settings.voiceTriggerStyle == .tapToToggle && !shouldUseHardwareFn {
            if accessibilityGranted {
                ActionInjector.postVoiceTapPulse(mode: settings.voiceKeyMode)
            }
        } else {
            releaseSoftwareVoiceKeyIfNeeded()
        }

        audioDecayTimer?.invalidate()
        audioDecayTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] timer in
            Task { @MainActor in
                guard let self else {
                    timer.invalidate()
                    return
                }
                self.audioLevel *= 0.65
                if self.audioLevel < 0.02 {
                    self.audioLevel = 0
                    timer.invalidate()
                    self.audioDecayTimer = nil
                }
            }
        }
    }

    private func releaseSoftwareVoiceKeyIfNeeded() {
        guard softwareVoiceKeyHeld else { return }
        softwareVoiceKeyHeld = false
        ActionInjector.postModifierKey(mode: settings.voiceKeyMode, isDown: false)
    }
}

extension AppModel: XiaomiBLEManagerDelegate {
    nonisolated func bleManager(_ manager: XiaomiBLEManager, didChangeState state: BLEConnectionState) {
        Task { @MainActor in
            let wasReady = self.bleState.isReady
            self.bleState = state
            if state.isReady {
                self.applyKeyMappings()
                self.activateVirtualDefaultInputIfNeeded()
            } else if wasReady {
                self.restoreFallbackDefaultInputIfNeeded()
            }
        }
    }

    nonisolated func bleManager(_ manager: XiaomiBLEManager, didUpdateBatteryLevel level: Int?) {
        Task { @MainActor in
            self.batteryLevel = level
        }
    }

    nonisolated func bleManager(_ manager: XiaomiBLEManager, didRememberPeripheralUUID uuid: UUID) {
        Task { @MainActor in
            if self.settings.lastPeripheralUUID != uuid.uuidString {
                self.settings.lastPeripheralUUID = uuid.uuidString
                self.settingsStore.save(self.settings)
            }
        }
    }

    nonisolated func bleManagerDidStartVoice(_ manager: XiaomiBLEManager) {
        Task { @MainActor in
            self.handleVoiceStarted()
        }
    }

    nonisolated func bleManagerDidStopVoice(_ manager: XiaomiBLEManager) {
        Task { @MainActor in
            self.handleVoiceStopped()
        }
    }

    nonisolated func bleManager(_ manager: XiaomiBLEManager, didDecodeSamples samples: [Int16], rmsLevel: Float) {
        Task { @MainActor in
            self.audioEngine.writeSamples(samples, gainPercent: self.settings.outputGainPercent)
            let now = ProcessInfo.processInfo.systemUptime
            guard now - self.lastAudioLevelPublishedAt >= 0.065 else { return }
            let smoothedLevel = max(rmsLevel, self.audioLevel * 0.72)
            if abs(smoothedLevel - self.audioLevel) >= 0.015 {
                self.lastAudioLevelPublishedAt = now
                self.audioLevel = smoothedLevel
            }
        }
    }
}
