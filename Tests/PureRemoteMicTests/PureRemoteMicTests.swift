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
}

private extension AppSettings {
    mutating func updateButtonForTest(_ button: RemoteButton, _ action: ButtonAction) {
        var cfg = config(for: button)
        cfg.singleClick = action
        setConfig(cfg, for: button)
    }
}
