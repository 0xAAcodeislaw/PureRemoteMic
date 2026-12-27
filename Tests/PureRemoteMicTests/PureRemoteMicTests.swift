import CoreGraphics
import Foundation
import Testing
@testable import PureRemoteMicCore

@Suite("PureRemoteMic 核心单元测试")
struct PureRemoteMicTests {
    // MARK: - ATVV 能力解析

    @Test("解析 16kHz ATVV 能力响应")
    func parseATVVCapabilities16kHz() {
        let packet = Data([0x0B, 0x01, 0x00, 0x02, 0x03, 0x00, 0x78, 0x00, 0x14])
        let caps = ATVVCapabilities.parse(packet)
        #expect(caps != nil)
        #expect(caps?.version == 0x0100)
        #expect(caps?.selectedCodec == 0x02)
        #expect(caps?.sampleRate == 16_000)
        #expect(caps?.frameSize == 120)
        #expect(ATVVProtocol.supportsAudio(sampleRate: caps!.sampleRate))
    }

    @Test("无效 ATVV 能力响应返回 nil")
    func parseATVVCapabilitiesInvalidReturnsNil() {
        #expect(ATVVCapabilities.parse(Data([0x0A, 0x01, 0x00])) == nil)
        #expect(ATVVCapabilities.parse(Data([0x0B, 0x01, 0x00])) == nil)
    }

    @Test("开麦与关麦命令编码")
    func microphoneOpenCloseCommands() {
        #expect(ATVVProtocol.microphoneOpen(version: 0x0100, codec: 0x02) == Data([0x0C, 0x00]))
        #expect(ATVVProtocol.microphoneClose(version: 0x0100, sessionID: 5) == Data([0x0D, 0x05]))
        #expect(ATVVProtocol.microphoneOpen(version: 0x0004, codec: 0x02) == Data([0x0C, 0x00, 0x02]))
    }

    // MARK: - IMA/DVI ADPCM 解码

    @Test("ADPCM 高/低半字节解码顺序差异")
    func adpcmHighVsLowNibbleOrder() {
        let input = Data([0x7F, 0x3A])
        let highFirst = IMAADPCMDecoder()
        highFirst.lowNibbleFirst = false
        let outHigh = highFirst.decode(input)

        let lowFirst = IMAADPCMDecoder()
        lowFirst.lowNibbleFirst = true
        let outLow = lowFirst.decode(input)

        #expect(outHigh.count == 4)
        #expect(outLow.count == 4)
        #expect(outHigh != outLow)
    }

    @Test("ADPCM 同步状态重置与边界限幅")
    func adpcmResetAndSync() {
        let decoder = IMAADPCMDecoder()
        decoder.reset(predictor: 1000, stepIndex: 10)
        #expect(decoder.predictor == 1000)
        #expect(decoder.stepIndex == 10)
        decoder.reset(predictor: 99999, stepIndex: 999)
        #expect(decoder.predictor == 32_767)
        #expect(decoder.stepIndex == 88)
    }

    // MARK: - FrameAccumulator & PCM 平滑

    @Test("FrameAccumulator 帧累积切分与重置")
    func frameAccumulatorSplitsFramesAndResets() {
        var acc = FrameAccumulator()
        let f1 = acc.append(Data(repeating: 1, count: 100), frameSize: 120)
        #expect(f1.isEmpty)
        #expect(acc.pending.count == 100)

        let f2 = acc.append(Data(repeating: 2, count: 150), frameSize: 120)
        #expect(f2.count == 2)
        #expect(f2[0].count == 120)
        #expect(f2[1].count == 120)
        #expect(acc.pending.count == 10)

        acc.reset()
        #expect(acc.pending.isEmpty)
    }

    @Test("PCM 三点平滑与 RMS 电平计算")
    func pcmSmoothAndLevel() {
        let smoothed = PCMPostprocessor.smooth([0, 1000, 0])
        #expect(smoothed == [0, 500, 0])
        #expect(PCMPostprocessor.normalizedRMSLevel([]) == 0)
        #expect(PCMPostprocessor.normalizedRMSLevel([10_000, -10_000]) > 0.5)
    }

    // MARK: - HID 报告解析与 50ms 去重

    @Test("HID 报告剥离 reportID 并解析按键 usage")
    func hidReportParserStripsReportIDAndParsesUsages() {
        let data = Data([0x01, 0x28, 0x00, 0x35, 0x00, 0x00, 0x00])
        let usages = RemoteHIDReportParser.usages(reportID: 1, data: data)
        #expect(usages == Set([0x28, 0x35]))

        let buttons = Set(usages!.compactMap { RemoteButton.usageMap[$0] })
        #expect(buttons == Set([.ok, .tv]))
    }

    @Test("HID 50ms 去重窗口")
    func hidDeduplicationCache50msWindow() {
        var cache = HIDReportDeduplicationCache()
        let key = HIDReportDeduplicationKey(devicePointer: 0x100, reportID: 1, data: Data([0x28, 0x00]))
        let first = cache.shouldDrop(key: key, timestampNanoseconds: 1_000_000_000)
        let second = cache.shouldDrop(key: key, timestampNanoseconds: 1_020_000_000)
        let third = cache.shouldDrop(key: key, timestampNanoseconds: 1_080_000_000)
        #expect(!first)
        #expect(second)  // 20ms -> drop
        #expect(!third)  // 80ms -> accept
    }

    // MARK: - 按键映射策略

    @Test("TV 键 0x35 不写入内核 UserKeyMapping")
    func tvKeyExcludedFromKernelMappings() {
        let desired = HIDKeyRemappingPolicy.desiredMappings(
            existing: [],
            customMappingEnabled: true,
            useHardwareFn: true
        )
        let tvSource: UInt64 = 0x0000_0007_0000_0035
        #expect(!desired.contains { $0.source == tvSource })
        #expect(desired.contains {
            $0.source == HIDKeyRemappingPolicy.voiceSource && $0.destination == HIDKeyRemappingPolicy.fnDestination
        })
    }

    // MARK: - 手势状态机

    @Test("手势状态机识别单击、双击与长按")
    func gestureRecognizerSingleDoubleAndLongPress() {
        var rec = ButtonGestureRecognizer()

        // 仅单击：松手立即触发
        let okPress = rec.handle(.press, button: .ok, recognizesDoubleClick: false, recognizesLongPress: false)
        let okRelease = rec.handle(.release, button: .ok, recognizesDoubleClick: false, recognizesLongPress: false)
        #expect(okPress == [])
        #expect(okRelease == [.trigger(.ok, .singleClick)])

        // 双击流程
        let p1 = rec.handle(.press, button: .power, recognizesDoubleClick: true, recognizesLongPress: false)
        let r1 = rec.handle(.release, button: .power, recognizesDoubleClick: true, recognizesLongPress: false)
        let p2 = rec.handle(.press, button: .power, recognizesDoubleClick: true, recognizesLongPress: false)
        let r2 = rec.handle(.release, button: .power, recognizesDoubleClick: true, recognizesLongPress: false)
        #expect(p1 == [])
        #expect(r1 == [.scheduleDoubleClickTimeout(.power)])
        #expect(p2 == [.cancelDoubleClickTimeout(.power)])
        #expect(r2 == [.trigger(.power, .doubleClick)])

        // 长按流程：触发后松手不再触发单击
        let hp = rec.handle(.press, button: .home, recognizesDoubleClick: false, recognizesLongPress: true)
        let ht = rec.longPressTimedOut(.home)
        let hr = rec.handle(.release, button: .home, recognizesDoubleClick: false, recognizesLongPress: true)
        #expect(hp == [.scheduleLongPressTimeout(.home)])
        #expect(ht == [.trigger(.home, .longPress)])
        #expect(hr == [.cancelLongPressTimeout(.home)])
    }

    // MARK: - SettingsStore 序列化与默认键位

    @Test("SettingsStore 持久化与默认键位")
    func settingsStoreRoundTripAndDefaults() {
        let suiteName = "com.pureremotemic.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = SettingsStore(defaults: defaults)
        var settings = store.load()
        #expect(settings.config(for: .power).singleClick == .escape)
        #expect(settings.config(for: .ok).singleClick == .returnKey)
        #expect(settings.config(for: .back).singleClick == .deleteBackward)
        #expect(settings.config(for: .home).singleClick == .showDesktop)
        #expect(settings.config(for: .menu).singleClick == .contextMenu)
        #expect(settings.config(for: .tv).singleClick == .switchApp)
        #expect(settings.config(for: .up).repeatOnHold == true)

        settings.outputGainPercent = 180
        settings.voiceKeyMode = .rightOption
        settings.appearance = .dark
        settings.updateButtonForTest(.tv, .missionControl)
        store.save(settings)

        let reloaded = store.load()
        #expect(reloaded.outputGainPercent == 180)
        #expect(reloaded.voiceKeyMode == .rightOption)
        #expect(reloaded.appearance == .dark)
        #expect(reloaded.autoSwitchDefaultInput == true)
        #expect(reloaded.config(for: .tv).singleClick == .missionControl)

        var lightSettings = reloaded
        lightSettings.appearance = .light
        store.save(lightSettings)
        #expect(store.load().appearance == .light)
    }

    @Test("默认增益 400% 且旧版 v1 配置自动迁移")
    func settingsV1MigrationToV2() throws {
        #expect(AppSettings.defaults.outputGainPercent == 400)
        #expect(AppSettings.defaults.autoSwitchDefaultInput == true)

        let suiteName = "com.pureremotemic.tests.migration.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let legacyJSON = #"{"outputGainPercent":100,"selectedOutputDeviceUID":"MiRemoteV2ch_UID"}"#
        defaults.set(Data(legacyJSON.utf8), forKey: SettingsStore.storageKey)

        let store = SettingsStore(defaults: defaults)
        let reloaded = store.load()
        #expect(reloaded.settingsVersion == AppSettings.currentVersion)
        #expect(reloaded.outputGainPercent == 400)
        #expect(reloaded.autoSwitchDefaultInput == true)
        #expect(reloaded.selectedOutputDeviceUID == "MiRemoteV2ch_UID")
    }

    @Test("音频引擎配置变更重连策略避免死循环")
    func virtualAudioReconfigurePolicy() {
        #expect(!VirtualAudioReconfigurePolicy.shouldReconfigure(
            isEngineRunning: true,
            boundDeviceID: 66,
            targetDeviceID: 66
        ))
        #expect(VirtualAudioReconfigurePolicy.shouldReconfigure(
            isEngineRunning: false,
            boundDeviceID: 66,
            targetDeviceID: 66
        ))
        #expect(VirtualAudioReconfigurePolicy.shouldReconfigure(
            isEngineRunning: true,
            boundDeviceID: 113,
            targetDeviceID: 66
        ))
        #expect(VirtualAudioReconfigurePolicy.shouldReconfigure(
            isEngineRunning: true,
            boundDeviceID: nil,
            targetDeviceID: 66
        ))
        #expect(VirtualAudioReconfigurePolicy.shouldReconfigure(
            isEngineRunning: true,
            boundDeviceID: 66,
            targetDeviceID: 66,
            routeInvalidated: true
        ))
    }

    @Test("HID 映射遵循两步写入顺序（先语音单条表，再合并表）")
    func hidKeyRemapperTwoStepWriteOrder() {
        var writes: [[HIDUsageMapping]] = []
        let service = HIDMappingService(
            registryID: 1001,
            readMappings: { [] },
            setMappings: { table in
                writes.append(table)
                return true
            }
        )
        let suiteName = "com.pureremotemic.tests.remap.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let remapper = HIDKeyRemapper(
            serviceProvider: { [service] },
            defaults: defaults,
            bootSession: "test-boot"
        )
        let applied = remapper.apply(customMappingEnabled: true, useHardwareFn: true)
        #expect(applied)
        #expect(writes.count == 2)
        // 第一步必须是只含语音键的单条表
        #expect(writes[0] == [HIDUsageMapping(
            source: HIDKeyRemappingPolicy.voiceSource,
            destination: HIDKeyRemappingPolicy.fnDestination
        )])
        // 第二步合并表不含 TV 标点键 0x35
        #expect(writes[1].count > 1)
        #expect(!writes[1].contains { $0.source == 0x0000_0007_0000_0035 })
    }

    @Test("发送与换行快捷动作序列化与展示名")
    func sendAndNewlineActionsCodable() throws {
        let actions: [(ButtonAction, String)] = [
            (.returnKey, "回车 (↩)"),
            (.commandReturn, "发送 (⌘↩)"),
            (.controlReturn, "发送 (⌃↩)"),
            (.shiftReturn, "换行 (⇧↩)"),
        ]
        for (action, expectedName) in actions {
            #expect(action.displayName == expectedName)
            let data = try JSONEncoder().encode(action)
            let decoded = try JSONDecoder().decode(ButtonAction.self, from: data)
            #expect(decoded == action)
        }
        #expect(ButtonActionCategory.common.actions.contains(.commandReturn))
    }

    // MARK: - 自定义快捷键全局捕获

    @MainActor
    private func waitOnMainQueue(for seconds: TimeInterval = 0.02) async {
        let ns = UInt64(max(0.005, seconds) * 1_000_000_000)
        try? await Task.sleep(nanoseconds: ns)
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async {
                continuation.resume()
            }
        }
    }

    @Test("全局录制器捕获 ⌘空格 并拦截自动重复与 keyUp")
    @MainActor
    func shortcutRecorderCapturesCommandSpaceAndSuppressesEvents() async {
        let controller = ShortcutRecorderController()
        var recorded: [CustomShortcut] = []
        var cancelCount = 0
        controller.prepareForTesting(
            onRecorded: { recorded.append($0) },
            onCancel: { cancelCount += 1 }
        )

        let source = CGEventSource(stateID: .hidSystemState)
        let cmdDown = CGEvent(keyboardEventSource: source, virtualKey: 55, keyDown: true)!
        cmdDown.type = .flagsChanged
        cmdDown.flags = .maskCommand
        #expect(controller.processCGEventForTesting(type: .flagsChanged, event: cmdDown) == true)
        #expect(controller.previewText == "⌘ + 请按主键…")
        #expect(controller.isHighlightingPreview == true)

        let spaceDown = CGEvent(keyboardEventSource: source, virtualKey: 49, keyDown: true)!
        spaceDown.flags = .maskCommand
        #expect(controller.processCGEventForTesting(type: .keyDown, event: spaceDown) == true)

        let spaceRepeat = CGEvent(keyboardEventSource: source, virtualKey: 49, keyDown: true)!
        spaceRepeat.flags = .maskCommand
        spaceRepeat.setIntegerValueField(.keyboardEventAutorepeat, value: 1)
        #expect(controller.processCGEventForTesting(type: .keyDown, event: spaceRepeat) == true)

        let spaceUp = CGEvent(keyboardEventSource: source, virtualKey: 49, keyDown: false)!
        spaceUp.flags = .maskCommand
        #expect(controller.processCGEventForTesting(type: .keyUp, event: spaceUp) == true)

        await waitOnMainQueue()
        #expect(cancelCount == 0)
        #expect(recorded == [
            CustomShortcut(
                keyCode: 49,
                modifiersRawValue: CGEventFlags.maskCommand.rawValue,
                displayText: "⌘空格"
            ),
        ])
    }

    @Test("全局录制器捕获 ⌃⌥⌘4、固定解析 ⇧⌘4 键名，并区分 Esc 取消与 ⌥⌘Esc")
    @MainActor
    func shortcutRecorderComplexChordsAndEscapeHandling() async {
        let source = CGEventSource(stateID: .hidSystemState)

        // 1. ⌃⌥⌘4
        let c1 = ShortcutRecorderController()
        var r1: [CustomShortcut] = []
        c1.prepareForTesting(onRecorded: { r1.append($0) }, onCancel: {})
        let allMods = CGEventFlags([.maskControl, .maskAlternate, .maskCommand])
        let modsDown = CGEvent(keyboardEventSource: source, virtualKey: 55, keyDown: true)!
        modsDown.type = .flagsChanged
        modsDown.flags = allMods
        #expect(c1.processCGEventForTesting(type: .flagsChanged, event: modsDown) == true)
        #expect(c1.previewText == "⌃⌥⌘ + 请按主键…")

        let key4Down = CGEvent(keyboardEventSource: source, virtualKey: 21, keyDown: true)!
        key4Down.flags = allMods
        #expect(c1.processCGEventForTesting(type: .keyDown, event: key4Down) == true)

        let key4Up = CGEvent(keyboardEventSource: source, virtualKey: 21, keyDown: false)!
        key4Up.flags = allMods
        #expect(c1.processCGEventForTesting(type: .keyUp, event: key4Up) == true)
        await waitOnMainQueue()
        #expect(r1.count == 1)
        #expect(r1.first?.displayText == "⌃⌥⌘4")
        #expect(r1.first?.keyCode == 21)

        // 2. ⇧⌘4 必须保持数字 "4" 而不是 "$"
        let shiftCmd4 = ShortcutRecorderController.makeShortcut(
            keyCode: 21,
            flags: [.maskShift, .maskCommand],
            fallbackCharacters: "$"
        )
        #expect(shiftCmd4.displayText == "⇧⌘4")

        // 3. 单按 Esc 取消
        let c2 = ShortcutRecorderController()
        var r2: [CustomShortcut] = []
        var c2Cancelled = false
        c2.prepareForTesting(onRecorded: { r2.append($0) }, onCancel: { c2Cancelled = true })
        let escDown = CGEvent(keyboardEventSource: source, virtualKey: 53, keyDown: true)!
        escDown.flags = []
        let escUp = CGEvent(keyboardEventSource: source, virtualKey: 53, keyDown: false)!
        escUp.flags = []
        #expect(c2.processCGEventForTesting(type: .keyDown, event: escDown) == true)
        #expect(c2.processCGEventForTesting(type: .keyUp, event: escUp) == true)
        await waitOnMainQueue()
        #expect(c2Cancelled == true)
        #expect(r2.isEmpty)

        // 4. ⌥⌘Esc 正常录制而非取消
        let c3 = ShortcutRecorderController()
        var r3: [CustomShortcut] = []
        var c3Cancelled = false
        c3.prepareForTesting(onRecorded: { r3.append($0) }, onCancel: { c3Cancelled = true })
        let optCmdEscDown = CGEvent(keyboardEventSource: source, virtualKey: 53, keyDown: true)!
        optCmdEscDown.flags = [.maskAlternate, .maskCommand]
        let optCmdEscUp = CGEvent(keyboardEventSource: source, virtualKey: 53, keyDown: false)!
        optCmdEscUp.flags = [.maskAlternate, .maskCommand]
        #expect(c3.processCGEventForTesting(type: .keyDown, event: optCmdEscDown) == true)
        #expect(c3.processCGEventForTesting(type: .keyUp, event: optCmdEscUp) == true)
        await waitOnMainQueue()
        #expect(c3Cancelled == false)
        #expect(r3.first?.displayText == "⌥⌘Esc")
    }

    @Test("全局录制器放行自身合成事件并支持手动点选 ⌃⌥⌘4")
    @MainActor
    func shortcutRecorderIgnoresSyntheticEventsAndCommitsManual() {
        let controller = ShortcutRecorderController()
        var recorded: [CustomShortcut] = []
        var cancelled = false
        controller.prepareForTesting(onRecorded: { recorded.append($0) }, onCancel: { cancelled = true })

        let source = CGEventSource(stateID: .hidSystemState)
        let synthetic = CGEvent(keyboardEventSource: source, virtualKey: 49, keyDown: true)!
        synthetic.flags = .maskCommand
        synthetic.setIntegerValueField(.eventSourceUserData, value: pureRemoteSyntheticEventMarker)
        #expect(controller.processCGEventForTesting(type: .keyDown, event: synthetic) == false)
        #expect(recorded.isEmpty)
        #expect(!cancelled)

        controller.manualControl = true
        controller.manualOption = true
        controller.manualShift = false
        controller.manualCommand = true
        controller.manualFunction = false
        controller.manualKeyCode = 21
        #expect(controller.manualShortcut.displayText == "⌃⌥⌘4")
        controller.commitManualShortcut()
        #expect(recorded == [
            CustomShortcut(
                keyCode: 21,
                modifiersRawValue: CGEventFlags([.maskControl, .maskAlternate, .maskCommand]).rawValue,
                displayText: "⌃⌥⌘4"
            ),
        ])
    }

    @Test("导航与功能键自动忽略硬件自带 Fn 标志位")
    func shortcutRecorderStripsIntrinsicFnFlag() {
        let f11 = ShortcutRecorderController.makeShortcut(keyCode: 103, flags: .maskSecondaryFn)
        #expect(f11.displayText == "F11")
        #expect(f11.modifiersRawValue == 0)

        let cmdArrowUp = ShortcutRecorderController.makeShortcut(
            keyCode: 126,
            flags: [.maskCommand, .maskSecondaryFn, .maskNumericPad]
        )
        #expect(cmdArrowUp.displayText == "⌘↑")
        #expect(cmdArrowUp.modifiersRawValue == CGEventFlags.maskCommand.rawValue)

        let fnE = ShortcutRecorderController.makeShortcut(keyCode: 14, flags: .maskSecondaryFn)
        #expect(fnE.displayText == "🌐E")
        #expect(fnE.modifiersRawValue == CGEventFlags.maskSecondaryFn.rawValue)
    }

    // MARK: - 打开 App / HUD 格式化 / 配置备份

    @Test("AppLaunchTarget 与 launchApp 动作序列化和展示名")
    func launchAppActionCodableAndDisplayName() throws {
        let target = AppLaunchTarget(
            bundleIdentifier: "com.apple.Safari",
            bundlePath: "/Applications/Safari.app",
            displayName: "Safari"
        )
        let action = ButtonAction.launchApp(target)
        #expect(action.displayName == "打开 Safari")
        #expect(!action.isRepeatable)

        let data = try JSONEncoder().encode(action)
        let decoded = try JSONDecoder().decode(ButtonAction.self, from: data)
        #expect(decoded == action)
    }

    @Test("SettingsStore 导出备份剥离本机 UUID，导入保留本机 UUID 并兼容 v1")
    func settingsBackupRoundTripAndSanitization() throws {
        let store = SettingsStore(defaults: UserDefaults(suiteName: "com.pureremotemic.tests.backup.\(UUID().uuidString)")!)
        let safari = AppLaunchTarget(
            bundleIdentifier: "com.apple.Safari",
            bundlePath: "/Applications/Safari.app",
            displayName: "Safari"
        )
        var source = AppSettings.defaults
        source.appearance = .dark
        source.showActionHUD = false
        source.outputGainPercent = 320
        source.lastPeripheralUUID = "11111111-1111-1111-1111-111111111111"
        source.fallbackInputDeviceUID = "Source-Mic-UID"
        source.updateButtonForTest(.tv, .launchApp(safari))
        source.updateButtonForTest(.menu, .customShortcut(CustomShortcut(
            keyCode: 21,
            modifiersRawValue: CGEventFlags([.maskControl, .maskAlternate, .maskCommand]).rawValue,
            displayText: "⌃⌥⌘4"
        )))

        let exported = try store.encodeBackup(settings: source, appVersion: "1.0.0", exportedAt: Date(timeIntervalSince1970: 1_700_000_000))
        let exportedString = String(data: exported, encoding: .utf8)!
        #expect(!exportedString.contains("11111111-1111-1111-1111-111111111111"))
        #expect(!exportedString.contains("Source-Mic-UID"))

        var current = AppSettings.defaults
        current.lastPeripheralUUID = "22222222-2222-2222-2222-222222222222"
        current.fallbackInputDeviceUID = "Current-Mic-UID"

        let imported = try store.decodeBackup(data: exported, preserving: current)
        #expect(imported.appearance == .dark)
        #expect(imported.showActionHUD == false)
        #expect(imported.outputGainPercent == 320)
        #expect(imported.config(for: .tv).singleClick == .launchApp(safari))
        #expect(imported.config(for: .menu).singleClick == source.config(for: .menu).singleClick)
        #expect(imported.lastPeripheralUUID == "22222222-2222-2222-2222-222222222222")
        #expect(imported.fallbackInputDeviceUID == "Current-Mic-UID")

        // 兼容裸 v1 JSON 导入并自动迁移 100% -> 400%
        let legacyJSON = Data(#"{"outputGainPercent":100,"appearance":"light"}"#.utf8)
        let migrated = try store.decodeBackup(data: legacyJSON, preserving: current)
        #expect(migrated.settingsVersion == AppSettings.currentVersion)
        #expect(migrated.outputGainPercent == 400)
        #expect(migrated.appearance == .light)
        #expect(migrated.showActionHUD == true)
        #expect(migrated.lastPeripheralUUID == "22222222-2222-2222-2222-222222222222")

        // 非法 JSON 抛错
        let invalidData = Data("not-a-valid-json".utf8)
        #expect(throws: SettingsBackupError.invalidFormat) {
            _ = try store.decodeBackup(data: invalidData, preserving: current)
        }
    }

    @Test("ActionHUDFormatter 正确生成单击、双击、长按提示，无动作返回 nil")
    func actionHUDFormatterPayloads() {
        #expect(ActionHUDFormatter.payload(for: .ok, trigger: .singleClick, action: .none) == nil)

        let single = ActionHUDFormatter.payload(for: .ok, trigger: .singleClick, action: .commandReturn)
        #expect(single == ActionHUDPayload(symbolName: "circle.circle", title: "发送 (⌘↩)", subtitle: "确定键"))

        let doubleTap = ActionHUDFormatter.payload(
            for: .tv,
            trigger: .doubleClick,
            action: .launchApp(AppLaunchTarget(bundleIdentifier: "com.apple.Terminal", bundlePath: "/System/Applications/Utilities/Terminal.app", displayName: "终端"))
        )
        #expect(doubleTap == ActionHUDPayload(symbolName: "app.badge", title: "打开 终端", subtitle: "TV 键 · 双击"))

        let longPress = ActionHUDFormatter.payload(
            for: .menu,
            trigger: .longPress,
            action: .customShortcut(CustomShortcut(keyCode: 49, modifiersRawValue: CGEventFlags.maskCommand.rawValue, displayText: "⌘空格"))
        )
        #expect(longPress == ActionHUDPayload(symbolName: "keyboard", title: "⌘空格", subtitle: "菜单键 · 长按"))
    }
}

private extension AppSettings {
    mutating func updateButtonForTest(_ button: RemoteButton, _ action: ButtonAction) {
        var cfg = config(for: button)
        cfg.singleClick = action
        setConfig(cfg, for: button)
    }
}
