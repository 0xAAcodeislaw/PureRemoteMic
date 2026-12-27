import AppKit
import Combine
import Foundation
import ServiceManagement
import UniformTypeIdentifiers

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
    @Published var backupStatusMessage: String?
    @Published var launchAtLogin = false
    @Published var settings: AppSettings

    private let settingsStore = SettingsStore()
    private let audioEngine = VirtualAudioEngine()
    private let keyRemapper = HIDKeyRemapper()
    private let eventSuppressor = NativeEventSuppressor()
    private let actionHUD = ActionHUDController()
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
        listener.onActionTriggered = { [weak self] button, trigger, action in
            guard self != nil else { return }
            ActionInjector.perform(action)
            if action != .none {
                Task { @MainActor in
                    self?.showActionHUDIfEnabled(button: button, trigger: trigger, action: action)
                }
            }
        }
        listener.onStatusChanged = { [weak self] text in
            Task { @MainActor in
                self?.hidStatusText = text
            }
        }
        listener.onNativeEventPrearm = { [weak self] events in
            self?.eventSuppressor.arm(events)
        }
        listener.onBeforeDeviceOpen = { [weak self] in
            // 在 HID 报告线程打开设备前同步写入映射，避开语音按住期间重写。
            guard let self else { return }
            self.keyRemapper.apply(
                customMappingEnabled: self.mappingEnabledForWorker,
                useHardwareFn: self.hardwareFnForWorker
            )
        }
        return listener
    }()

    private let workerStateLock = NSLock()
    private var mappingEnabledForWorker = false
    private var hardwareFnForWorker = true
    private var isHIDListenerRunning = false

    private var softwareVoiceKeyHeld = false
    private var monitorTimer: Timer?
    private var audioDecayTimer: Timer?
    private var backupStatusClearWorkItem: DispatchWorkItem?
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
            RuntimeLogger.log("AUDIO engine_ready=\(ready)")
            self?.isAudioEngineReady = ready
        }
        refreshAudioDevices()
        refreshPermissions()
        RuntimeLogger.log("APP start version=\(Self.appVersion) input=\(inputMonitoringGranted) ax=\(accessibilityGranted) defaultInput=\(currentDefaultInputName)")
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
        backupStatusClearWorkItem?.cancel()
        backupStatusClearWorkItem = nil
        actionHUD.hideImmediately()

        releaseSoftwareVoiceKeyIfNeeded()
        restoreFallbackDefaultInputIfNeeded()
        isHIDListenerRunning = false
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
            RuntimeLogger.log("PERMISSIONS changed input=\(newInput) ax=\(newAx)")
            reapplyHIDPipeline()
        }
    }

    func relaunchApp() {
        let bundleURL = Bundle.main.bundleURL
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "sleep 0.4; /usr/bin/open -n \"$1\"", "_", bundleURL.path]
        try? task.run()
        NSApp.terminate(nil)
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

    func setShowActionHUD(_ enabled: Bool) {
        settings.showActionHUD = enabled
        settingsStore.save(settings)
        if enabled {
            actionHUD.show(
                ActionHUDPayload(
                    symbolName: "sparkles",
                    title: "HUD 浮窗提示已开启",
                    subtitle: "按键触发时轻提示"
                ),
                duration: 1.0
            )
        } else {
            actionHUD.hideImmediately()
        }
    }

    func exportSettingsBackup() {
        let panel = NSSavePanel()
        panel.title = "导出 PureRemoteMic 配置"
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "PureRemoteMic-config.json"
        panel.canCreateDirectories = true

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try settingsStore.encodeBackup(settings: settings, appVersion: Self.appVersion)
            try data.write(to: url, options: .atomic)
            showBackupStatus("已导出配置至 \(url.lastPathComponent)")
        } catch {
            showBackupStatus("导出失败：\(error.localizedDescription)")
        }
    }

    func importSettingsBackup() {
        let panel = NSOpenPanel()
        panel.title = "导入 PureRemoteMic 配置"
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            let imported = try settingsStore.decodeBackup(data: data, preserving: settings)
            settings = imported
            settingsStore.save(imported)
            applyAppearance()
            configureAudioOutput()
            reapplyHIDPipeline()
            showBackupStatus("已导入配置（\(url.lastPathComponent)）")
            if settings.showActionHUD {
                actionHUD.show(
                    ActionHUDPayload(
                        symbolName: "square.and.arrow.down",
                        title: "已导入配置",
                        subtitle: url.lastPathComponent
                    ),
                    duration: 1.0
                )
            }
        } catch {
            showBackupStatus("导入失败：\(error.localizedDescription)")
        }
    }

    private func showActionHUDIfEnabled(button: RemoteButton, trigger: ButtonTrigger, action: ButtonAction) {
        guard settings.showActionHUD,
              let payload = ActionHUDFormatter.payload(for: button, trigger: trigger, action: action)
        else { return }
        actionHUD.show(payload)
    }

    private func showBackupStatus(_ message: String) {
        backupStatusMessage = message
        backupStatusClearWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.backupStatusMessage = nil
        }
        backupStatusClearWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.0, execute: item)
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

    private func syncWorkerMappingSnapshot() {
        let enabled = canRunCustomMapping
        let hwFn = shouldUseHardwareFn
        workerStateLock.lock()
        mappingEnabledForWorker = enabled
        hardwareFnForWorker = hwFn
        workerStateLock.unlock()
    }

    private func applyKeyMappings() {
        syncWorkerMappingSnapshot()
        // 对齐上游 2026-12-25：语音键按住期间绝不重写整张 UserKeyMapping 表，避免打断当前收音。
        guard !isVoiceStreaming else {
            RuntimeLogger.log("KEYMAP apply skipped reason=voice_streaming")
            return
        }
        // 未齐备「输入监控」+「辅助功能」权限时绝不在内核中和普通键，
        // 避免遥控器按键既无法被拦截重映射又失去了原生功能。
        let ok = keyRemapper.apply(
            customMappingEnabled: canRunCustomMapping,
            useHardwareFn: shouldUseHardwareFn
        )
        RuntimeLogger.log("KEYMAP apply customMapping=\(canRunCustomMapping) hardwareFn=\(shouldUseHardwareFn) ok=\(ok)")
    }

    private func reapplyHIDPipeline() {
        applyKeyMappings()
        eventSuppressor.setEnabled(canRunCustomMapping)
        if canRunCustomMapping {
            _ = eventSuppressor.start()
            // 对齐上游 2026-11-15：避免启动与 BLE ready 重复重启 HID 监听器导致 macOS 27 设备回调静默。
            if !isHIDListenerRunning {
                isHIDListenerRunning = true
                hidListener.start()
            }
        } else {
            eventSuppressor.stop()
            if isHIDListenerRunning {
                isHIDListenerRunning = false
                hidListener.stop()
            }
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
