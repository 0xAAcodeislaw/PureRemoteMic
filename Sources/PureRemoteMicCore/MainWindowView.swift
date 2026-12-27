import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ActionPickerTarget: Identifiable, Equatable {
    let button: RemoteButton
    let trigger: ButtonTrigger
    var id: String { "\(button.rawValue)-\(trigger.rawValue)" }
}

final class MainWindowUIState: ObservableObject {
    @Published var selectedTab: MainWindowView.MainTab = .mapping
    @Published var selectedButton: RemoteButton?
    @Published var pickerTarget: ActionPickerTarget?
    @Published var recorderTarget: (button: RemoteButton, trigger: ButtonTrigger)?
    @Published var recorder = ShortcutRecorderController()
}

public struct MainWindowView: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var uiState: MainWindowUIState

    enum MainTab: String, CaseIterable, Identifiable {
        case mapping = "按键映射"
        case audio = "音频与通用"
        var id: String { rawValue }
    }

    public init(model: AppModel) {
        self.model = model
        self.uiState = MainWindowUIState()
    }

    public var body: some View {
        VStack(spacing: 0) {
            headerBar
            if needsPermissionBanner {
                permissionBanner
            }
            if needsDefaultInputBanner {
                defaultInputBanner
            }
            Divider()

            Group {
                switch uiState.selectedTab {
                case .mapping:
                    mappingPage
                case .audio:
                    audioSettingsPage
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 900, height: 640)
        .background(Color(nsColor: .windowBackgroundColor))
        .sheet(isPresented: Binding(
            get: { uiState.recorderTarget != nil },
            set: { if !$0 { uiState.recorderTarget = nil } }
        )) {
            if let target = uiState.recorderTarget {
                ShortcutRecorderView(
                    controller: uiState.recorder,
                    onRecorded: { shortcut in
                        model.updateButtonAction(
                            button: target.button,
                            trigger: target.trigger,
                            action: .customShortcut(shortcut)
                        )
                        uiState.recorderTarget = nil
                    },
                    onCancel: {
                        uiState.recorderTarget = nil
                    }
                )
            }
        }
    }

    private var needsPermissionBanner: Bool {
        model.settings.customMappingEnabled && (!model.inputMonitoringGranted || !model.accessibilityGranted)
    }

    private var needsDefaultInputBanner: Bool {
        model.bleState.isReady && model.hasVirtualMicrophoneInstalled && !model.isDefaultInputMatchingVirtual
    }

    // MARK: - 顶部状态栏

    private var headerBar: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text("PureRemoteMic")
                        .font(.system(size: 18, weight: .bold))
                    Text("v\(AppModel.appVersion)")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.primary.opacity(0.07)))
                }
                Text(model.hidStatusText)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Picker("", selection: $uiState.selectedTab) {
                ForEach(MainTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 210)

            Spacer()

            appearanceMenuButton

            deviceStatusCard
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private var appearanceMenuButton: some View {
        Menu {
            ForEach(AppAppearance.allCases) { appearance in
                Button {
                    model.setAppearance(appearance)
                } label: {
                    HStack {
                        Label(appearance.displayName, systemImage: appearance.systemImage)
                        if model.settings.appearance == appearance {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        } label: {
            Image(systemName: model.settings.appearance.systemImage)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(0.055))
                )
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("切换外观主题（跟随系统 / 浅色 / 深色）")
    }

    private var deviceStatusCard: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(model.bleState.isReady ? Color.green : Color.orange)
                        .frame(width: 7, height: 7)
                    Text(model.connectedDeviceName)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                }
                HStack(spacing: 8) {
                    Text(model.bleState.displayText)
                        .font(.system(size: 11))
                        .foregroundStyle(model.bleState.isReady ? .green : .secondary)

                    if let level = model.batteryLevel, model.bleState.isReady {
                        HStack(spacing: 3) {
                            Image(systemName: batterySymbol(for: level))
                                .foregroundStyle(level <= 20 ? .red : .secondary)
                            Text("\(level)%")
                                .monospacedDigit()
                        }
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                    }
                }
            }

            // 语音实时电平条
            if model.isVoiceStreaming {
                AudioLevelBar(level: model.audioLevel)
                    .frame(width: 44, height: 10)
            }

            Button {
                model.reconnectBluetooth()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(.borderless)
            .help("重新连接遥控器蓝牙")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.05))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(model.isVoiceStreaming ? Color.accentColor : Color.primary.opacity(0.08), lineWidth: 1)
                )
        )
    }

    private var permissionBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "lock.shield")
                .foregroundStyle(.orange)
            Text("按键映射需要以下权限：")
                .font(.system(size: 12, weight: .medium))

            if !model.inputMonitoringGranted {
                Button("授予输入监控") {
                    model.openInputMonitoringSettings()
                }
                .controlSize(.small)
            }
            if !model.accessibilityGranted {
                Button("授予辅助功能") {
                    model.openAccessibilitySettings()
                }
                .controlSize(.small)
            }
            Spacer()
            Text("授权后若仍未生效请重启")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Button("重启应用") {
                model.relaunchApp()
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .background(Color.orange.opacity(0.10))
    }

    private var defaultInputBanner: some View {
        let targetName = model.selectedOutputDevice?.name ?? "MiRemoteV 2ch"
        return HStack(spacing: 12) {
            Image(systemName: "mic.badge.plus")
                .foregroundStyle(Color.accentColor)
            Text("当前系统默认输入是「\(model.currentDefaultInputName)」，语音输入法可能收不到遥控器声音。")
                .font(.system(size: 12, weight: .medium))
            Spacer()
            Button("切到 \(targetName)") {
                model.setVirtualAsSystemDefaultInput()
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .background(Color.accentColor.opacity(0.10))
    }

    // MARK: - 按键映射页

    private var mappingPage: some View {
        VStack(spacing: 12) {
            HStack {
                Toggle("自定义按键映射", isOn: Binding(
                    get: { model.settings.customMappingEnabled },
                    set: { model.setCustomMappingEnabled($0) }
                ))
                .toggleStyle(.switch)
                .font(.system(size: 13, weight: .medium))

                Text("单击点击卡片可修改动作；语音键独立设置触发修饰键。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 8)

                Spacer()

                Button("恢复默认") {
                    model.resetMappingsToDefaults()
                }
                .controlSize(.small)
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)

            ScrollView {
                HStack(alignment: .center, spacing: 18) {
                    // 左列 6 键
                    VStack(spacing: 8) {
                        ForEach(RemoteButton.leftColumn) { button in
                            ButtonMappingCard(
                                button: button,
                                config: model.settings.config(for: button),
                                isSelected: uiState.selectedButton == button,
                                isPressed: model.activeButtons.contains(button),
                                isEnabled: model.settings.customMappingEnabled,
                                activePickerTrigger: uiState.pickerTarget?.button == button ? uiState.pickerTarget?.trigger : nil,
                                onSelect: { uiState.selectedButton = button },
                                onOpenPicker: { trigger in
                                    uiState.selectedButton = button
                                    uiState.pickerTarget = ActionPickerTarget(button: button, trigger: trigger)
                                },
                                onDismissPicker: {
                                    if uiState.pickerTarget?.button == button {
                                        uiState.pickerTarget = nil
                                    }
                                },
                                onActionChange: { trigger, action in
                                    model.updateButtonAction(button: button, trigger: trigger, action: action)
                                    uiState.pickerTarget = nil
                                },
                                onRepeatChange: { repeatOnHold in
                                    model.updateButtonRepeat(button: button, repeatOnHold: repeatOnHold)
                                },
                                onRecordShortcut: { trigger in
                                    uiState.pickerTarget = nil
                                    uiState.recorderTarget = (button, trigger)
                                },
                                onPickApp: { trigger in
                                    uiState.pickerTarget = nil
                                    pickApplication(for: button, trigger: trigger)
                                }
                            )
                        }
                    }
                    .frame(maxWidth: .infinity)

                    // 中央遥控器示意图
                    VStack(spacing: 10) {
                        RemoteVisualView(
                            activeButtons: model.activeButtons,
                            isVoiceStreaming: model.isVoiceStreaming,
                            selectedButton: uiState.selectedButton,
                            onSelectButton: { uiState.selectedButton = $0 }
                        )
                        Text(model.isVoiceStreaming ? "正在接收语音…" : "按下实体键可实时高亮")
                            .font(.system(size: 11))
                            .foregroundStyle(model.isVoiceStreaming ? Color.accentColor : .secondary)
                    }

                    // 右列：语音键 + 6 个普通键
                    VStack(spacing: 8) {
                        voiceKeyCard
                        ForEach(RemoteButton.rightColumn) { button in
                            ButtonMappingCard(
                                button: button,
                                config: model.settings.config(for: button),
                                isSelected: uiState.selectedButton == button,
                                isPressed: model.activeButtons.contains(button),
                                isEnabled: model.settings.customMappingEnabled,
                                activePickerTrigger: uiState.pickerTarget?.button == button ? uiState.pickerTarget?.trigger : nil,
                                onSelect: { uiState.selectedButton = button },
                                onOpenPicker: { trigger in
                                    uiState.selectedButton = button
                                    uiState.pickerTarget = ActionPickerTarget(button: button, trigger: trigger)
                                },
                                onDismissPicker: {
                                    if uiState.pickerTarget?.button == button {
                                        uiState.pickerTarget = nil
                                    }
                                },
                                onActionChange: { trigger, action in
                                    model.updateButtonAction(button: button, trigger: trigger, action: action)
                                    uiState.pickerTarget = nil
                                },
                                onRepeatChange: { repeatOnHold in
                                    model.updateButtonRepeat(button: button, repeatOnHold: repeatOnHold)
                                },
                                onRecordShortcut: { trigger in
                                    uiState.pickerTarget = nil
                                    uiState.recorderTarget = (button, trigger)
                                },
                                onPickApp: { trigger in
                                    uiState.pickerTarget = nil
                                    pickApplication(for: button, trigger: trigger)
                                }
                            )
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 10)
            }

            HStack(spacing: 6) {
                Text("PureRemoteMic v\(AppModel.appVersion)")
                Text("·")
                Text("作者 \(AppModel.authorName)")
                Text("·")
                Link("github.com/0xAAcodeislaw/PureRemoteMic", destination: AppModel.repositoryURL)
                Spacer()
                Text("GPL-3.0 · 永久免费开源")
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 20)
            .padding(.bottom, 8)
        }
    }

    private var voiceKeyCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("语音键", systemImage: "mic.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(model.isVoiceStreaming ? Color.accentColor : .primary)
                Spacer()
                Text("语音触发")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.primary.opacity(0.07)))
            }

            HStack(spacing: 8) {
                Picker("触发键", selection: Binding(
                    get: { model.settings.voiceKeyMode },
                    set: { model.setVoiceKeyMode($0) }
                )) {
                    ForEach(VoiceKeyMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .labelsHidden()
                .controlSize(.small)

                Picker("方式", selection: Binding(
                    get: { model.settings.voiceTriggerStyle },
                    set: { model.setVoiceTriggerStyle($0) }
                )) {
                    ForEach(VoiceTriggerStyle.allCases) { style in
                        Text(style.displayName).tag(style)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 96)
            }

            if model.settings.voiceKeyMode == .function &&
                (UserDefaults(suiteName: "com.apple.HIToolbox")?.integer(forKey: "AppleFnUsageType") == 1)
            {
                Text("提示：系统「地球键」设为切换输入法，短按可能切走豆包输入法；建议在键盘设置改为「不执行任何操作」或改用左/右 Option。")
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(model.isVoiceStreaming ? Color.accentColor.opacity(0.10) : Color.primary.opacity(0.045))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(model.isVoiceStreaming ? Color.accentColor : Color.primary.opacity(0.09), lineWidth: 1)
                )
        )
    }

    // MARK: - 音频与通用页

    private var audioSettingsPage: some View {
        Form {
            Section("虚拟麦克风输出") {
                Picker("目标输出设备", selection: Binding(
                    get: { model.selectedOutputDevice?.uid ?? "" },
                    set: { model.selectOutputDevice(uid: $0) }
                )) {
                    ForEach(model.availableOutputDevices) { device in
                        Text(device.isVirtualLoopback ? "\(device.name)（推荐）" : device.name)
                            .tag(device.uid)
                    }
                }

                if !model.hasVirtualMicrophoneInstalled {
                    Label(
                        "未检测到虚拟音频设备（MiRemoteV 2ch 或 BlackHole 2ch）。语音转文字前请先安装 BlackHole 2ch 或保留原有驱动。",
                        systemImage: "exclamationmark.triangle"
                    )
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
                }

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("系统当前默认输入")
                        Text(model.currentDefaultInputName)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("将虚拟麦设为系统默认输入") {
                        model.setVirtualAsSystemDefaultInput()
                    }
                    .disabled(!model.hasVirtualMicrophoneInstalled)
                    Button("刷新设备") {
                        model.refreshAudioDevices()
                    }
                }

                Toggle(
                    "遥控器连接时自动切换系统默认输入（断开 / 退出时自动恢复）",
                    isOn: Binding(
                        get: { model.settings.autoSwitchDefaultInput },
                        set: { model.setAutoSwitchDefaultInput($0) }
                    )
                )

                if let device = model.selectedOutputDevice {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(model.isAudioEngineReady ? Color.green : Color.orange)
                            .frame(width: 7, height: 7)
                        Text(model.isAudioEngineReady ? "音频引擎运行中 · \(device.name)" : "音频引擎未就绪")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section("音量增益与测试") {
                HStack(spacing: 12) {
                    Text("麦克风增益")
                    Slider(
                        value: Binding(
                            get: { model.settings.outputGainPercent },
                            set: { model.updateGainPercent($0) }
                        ),
                        in: 0...AppSettings.maxGainPercent,
                        step: 10
                    )
                    Text("\(Int(model.settings.outputGainPercent))%")
                        .monospacedDigit()
                        .frame(width: 48, alignment: .trailing)
                }

                Text("提示：小米遥控器原始音量偏小，推荐设置在 300% – 400%（默认 400%，约 +12 dB）。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)

                HStack(spacing: 12) {
                    Text("实时输入电平")
                    AudioLevelBar(level: model.audioLevel)
                        .frame(height: 12)
                    Button("播放测试音") {
                        model.playTestTone()
                    }
                }

                if let status = model.testToneStatus {
                    Text(status)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }

            Section("蓝牙与通用") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("遥控器连接状态")
                        Text(model.bleState.displayText + (model.connectedModelText.map { "（\($0)）" } ?? ""))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let level = model.batteryLevel, model.bleState.isReady {
                        Text("电量 \(level)%")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    Button("刷新电量") {
                        model.refreshBattery()
                    }
                    .disabled(!model.bleState.isReady)
                    Button("重新连接") {
                        model.reconnectBluetooth()
                    }
                }

                Toggle("开机自动启动", isOn: Binding(
                    get: { model.launchAtLogin },
                    set: { model.toggleLaunchAtLogin($0) }
                ))

                Toggle("按键触发时显示极简 HUD 浮窗提示", isOn: Binding(
                    get: { model.settings.showActionHUD },
                    set: { model.setShowActionHUD($0) }
                ))

                Picker("外观主题", selection: Binding(
                    get: { model.settings.appearance },
                    set: { model.setAppearance($0) }
                )) {
                    ForEach(AppAppearance.allCases) { appearance in
                        Text(appearance.displayName).tag(appearance)
                    }
                }
                .pickerStyle(.segmented)
            }

            Section("配置备份与恢复") {
                HStack(spacing: 10) {
                    Text("将所有按键映射与偏好保存为 JSON 文件，方便重装或换机恢复（不包含本机蓝牙 UUID）。")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("导出配置…") {
                        model.exportSettingsBackup()
                    }
                    Button("导入配置…") {
                        model.importSettingsBackup()
                    }
                }
                if let message = model.backupStatusMessage {
                    Text(message)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }

            Section("系统权限") {
                HStack {
                    Label(
                        "输入监控（读取遥控器按键）",
                        systemImage: model.inputMonitoringGranted ? "checkmark.circle.fill" : "xmark.circle.fill"
                    )
                    .foregroundStyle(model.inputMonitoringGranted ? .green : .orange)
                    Spacer()
                    if !model.inputMonitoringGranted {
                        Button("前往设置") {
                            model.openInputMonitoringSettings()
                        }
                    }
                }
                HStack {
                    Label(
                        "辅助功能（注入按键与拦截 TV 键）",
                        systemImage: model.accessibilityGranted ? "checkmark.circle.fill" : "xmark.circle.fill"
                    )
                    .foregroundStyle(model.accessibilityGranted ? .green : .orange)
                    Spacer()
                    if !model.accessibilityGranted {
                        Button("前往设置") {
                            model.openAccessibilitySettings()
                        }
                    }
                }
            }

            Section("关于") {
                LabeledContent("版本", value: "v\(AppModel.appVersion)")
                LabeledContent("作者", value: AppModel.authorName)
                LabeledContent("开源仓库") {
                    Link(
                        "github.com/0xAAcodeislaw/PureRemoteMic",
                        destination: AppModel.repositoryURL
                    )
                }
                LabeledContent("许可协议", value: "GPL-3.0 · 永久免费开源")
            }
        }
        .formStyle(.grouped)
        .padding(.bottom, 8)
    }

    private func pickApplication(for button: RemoteButton, trigger: ButtonTrigger) {
        DispatchQueue.main.async {
            let panel = NSOpenPanel()
            panel.title = "选择要打开或切换的应用"
            panel.allowedContentTypes = [.application]
            panel.allowsMultipleSelection = false
            panel.canChooseDirectories = false
            panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)

            guard panel.runModal() == .OK, let url = panel.url else { return }
            let target = AppLaunchTarget.fromAppURL(url)
            model.updateButtonAction(button: button, trigger: trigger, action: .launchApp(target))
        }
    }

    private func batterySymbol(for level: Int) -> String {
        switch level {
        case 0...10: return "battery.0percent"
        case 11...35: return "battery.25percent"
        case 36...65: return "battery.50percent"
        case 66...89: return "battery.75percent"
        default: return "battery.100percent"
        }
    }
}

// MARK: - 单个按键卡片

private struct ButtonMappingCard: View {
    let button: RemoteButton
    let config: ButtonConfig
    let isSelected: Bool
    let isPressed: Bool
    let isEnabled: Bool
    let activePickerTrigger: ButtonTrigger?
    let onSelect: () -> Void
    let onOpenPicker: (ButtonTrigger) -> Void
    let onDismissPicker: () -> Void
    let onActionChange: (ButtonTrigger, ButtonAction) -> Void
    let onRepeatChange: (Bool) -> Void
    let onRecordShortcut: (ButtonTrigger) -> Void
    let onPickApp: (ButtonTrigger) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: button.systemImage)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(isPressed ? Color.accentColor : .secondary)
                        .frame(width: 14)
                    Text(button.displayName)
                        .font(.system(size: 12, weight: .semibold))
                }
                .contentShape(Rectangle())
                .onTapGesture(perform: onSelect)

                Spacer()
                if config.singleClick.isRepeatable && config.doubleClick == .none && config.longPress == .none {
                    Button {
                        onRepeatChange(!config.repeatOnHold)
                    } label: {
                        Text(config.repeatOnHold ? "按住连发" : "单次")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(config.repeatOnHold ? Color.accentColor : .secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(
                                Capsule().fill(config.repeatOnHold ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.06))
                            )
                    }
                    .buttonStyle(.plain)
                    .help("切换按住时是否重复执行单击动作")
                }
            }

            HStack(spacing: 6) {
                ForEach(ButtonTrigger.allCases) { trigger in
                    triggerButton(for: trigger)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isPressed ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.045))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(
                            isPressed || isSelected ? Color.accentColor : Color.primary.opacity(0.08),
                            lineWidth: isPressed || isSelected ? 1.5 : 1
                        )
                )
        )
        .opacity(isEnabled ? 1 : 0.55)
    }

    private func triggerButton(for trigger: ButtonTrigger) -> some View {
        let action = config.action(for: trigger)
        let isPresenting = activePickerTrigger == trigger
        return Button {
            onOpenPicker(trigger)
        } label: {
            VStack(spacing: 1) {
                Text(trigger.displayName)
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
                Text(action.displayName)
                    .font(.system(size: 11, weight: action == .none ? .regular : .semibold))
                    .foregroundStyle(action == .none ? Color.secondary : Color.accentColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 5)
            .padding(.horizontal, 4)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isPresenting ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.055))
            )
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .popover(
            isPresented: Binding(
                get: { isPresenting },
                set: { presented in
                    if !presented { onDismissPicker() }
                }
            ),
            arrowEdge: .bottom
        ) {
            ActionPickerPopoverView(
                title: "\(button.displayName) · \(trigger.displayName)",
                currentAction: action,
                onSelect: { selected in
                    onActionChange(trigger, selected)
                },
                onRecordShortcut: {
                    onRecordShortcut(trigger)
                },
                onPickApp: {
                    onPickApp(trigger)
                }
            )
        }
    }
}

private struct ActionPickerPopoverView: View {
    let title: String
    let currentAction: ButtonAction
    let onSelect: (ButtonAction) -> Void
    let onRecordShortcut: () -> Void
    let onPickApp: () -> Void

    private var launchAppTitle: String {
        if case .launchApp(let target) = currentAction {
            return "打开 \(target.displayName)（点击重选…）"
        }
        return "打开 / 切换指定 App…"
    }

    private var isLaunchAppSelected: Bool {
        if case .launchApp = currentAction { return true }
        return false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .padding(.top, 10)

            VStack(spacing: 6) {
                HStack(spacing: 8) {
                    Button {
                        onSelect(.none)
                    } label: {
                        HStack(spacing: 4) {
                            Text("无动作")
                            if currentAction == .none {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 10, weight: .bold))
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .controlSize(.small)

                    Button {
                        onRecordShortcut()
                    } label: {
                        Label("自定义录制…", systemImage: "keyboard")
                            .frame(maxWidth: .infinity)
                    }
                    .controlSize(.small)
                }

                Button {
                    onPickApp()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "app.badge")
                        Text(launchAppTitle)
                            .lineLimit(1)
                        if isLaunchAppSelected {
                            Image(systemName: "checkmark")
                                .font(.system(size: 10, weight: .bold))
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .controlSize(.small)
            }
            .padding(.horizontal, 12)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(ButtonActionCategory.allCases) { category in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(category.rawValue)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 4)

                            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 4) {
                                ForEach(category.actions, id: \.self) { candidate in
                                    let selected = candidate == currentAction
                                    Button {
                                        onSelect(candidate)
                                    } label: {
                                        HStack(spacing: 4) {
                                            Text(candidate.displayName)
                                                .font(.system(size: 11, weight: selected ? .semibold : .regular))
                                                .lineLimit(1)
                                            Spacer(minLength: 0)
                                            if selected {
                                                Image(systemName: "checkmark")
                                                    .font(.system(size: 9, weight: .bold))
                                            }
                                        }
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 5)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .background(
                                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                .fill(selected ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.05))
                                        )
                                        .foregroundStyle(selected ? Color.accentColor : Color.primary)
                                        .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 10)
            }
        }
        .frame(width: 280, height: 340)
    }
}

// MARK: - 实时音频电平条

private struct AudioLevelBar: View {
    let level: Float

    var body: some View {
        GeometryReader { proxy in
            let clamped = CGFloat(min(1.0, max(0.0, level)))
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(0.10))
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [.green, .yellow, .red],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: max(4, proxy.size.width * clamped))
                    .animation(.easeOut(duration: 0.08), value: clamped)
            }
        }
    }
}
