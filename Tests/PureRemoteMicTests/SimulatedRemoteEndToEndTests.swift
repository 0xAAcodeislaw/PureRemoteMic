import CoreGraphics
import Foundation
import IOKit.hidsystem
import Testing
@testable import PureRemoteMicCore

private final class EventRecorderBox {
    var events: [RecordedInjectedEvent] = []
}

@Suite("遥控器全按键端到端模拟测试", .serialized)
struct SimulatedRemoteEndToEndTests {
    private static let fnBit = CGEventFlags.maskSecondaryFn.rawValue
    private static let numPadBit = CGEventFlags.maskNumericPad.rawValue
    private static let cmdLeftMask = CGEventFlags.maskCommand.rawValue | UInt64(NX_DEVICELCMDKEYMASK)
    private static let ctrlLeftMask = CGEventFlags.maskControl.rawValue | UInt64(NX_DEVICELCTLKEYMASK)
    private static let shiftLeftMask = CGEventFlags.maskShift.rawValue | UInt64(NX_DEVICELSHIFTKEYMASK)
    private static let optLeftMask = CGEventFlags.maskAlternate.rawValue | UInt64(NX_DEVICELALTKEYMASK)
    private static let optRightMask = CGEventFlags.maskAlternate.rawValue | UInt64(NX_DEVICERALTKEYMASK)

    /// Swift Testing 在协作线程池上运行，RunLoop.main.run 不会排空 libdispatch 的 main queue；
    /// 通过让出执行权并使用 Task.sleep，让 DispatchQueue.main.async 与 DispatchSourceTimer 正常触发。
    @MainActor
    private func waitOnMainQueue(for seconds: TimeInterval) async {
        let ns = UInt64(max(0.005, seconds) * 1_000_000_000)
        try? await Task.sleep(nanoseconds: ns)
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async {
                continuation.resume()
            }
        }
    }

    @MainActor
    private func withRecorder(_ body: (EventRecorderBox) async throws -> Void) async rethrows {
        let box = EventRecorderBox()
        ActionInjector.testEventRecorder = { event in
            box.events.append(event)
        }
        defer { ActionInjector.testEventRecorder = nil }
        try await body(box)
    }

    // MARK: - 1. 全部 12 颗实体按键默认映射逐键端到端模拟

    @Test("全部 12 颗物理按键默认映射逐键模拟（含高亮、释放、键码、标志位与防自拦截标记）")
    @MainActor
    func allTwelvePhysicalButtonsDefaultMappingEndToEnd() async {
        let listener = HIDRemoteListener(
            doubleClickDelay: 0.08,
            longPressDelay: 0.16,
            repeatInitialDelay: 0.30,
            repeatInterval: 0.10,
            configProvider: { (true, defaultButtonConfigs) }
        )

        var activeHistory: [Set<RemoteButton>] = []
        var triggered: [(RemoteButton, ButtonTrigger, ButtonAction)] = []

        listener.onActiveButtonsChanged = { buttons in
            activeHistory.append(buttons)
        }
        listener.onActionTriggered = { button, trigger, action in
            triggered.append((button, trigger, action))
            ActionInjector.perform(action)
        }

        let expectedActions: [(RemoteButton, ButtonAction)] = [
            (.power, .escape),
            (.up, .arrowUp),
            (.down, .arrowDown),
            (.left, .arrowLeft),
            (.right, .arrowRight),
            (.ok, .returnKey),
            (.back, .deleteBackward),
            (.home, .showDesktop),
            (.menu, .contextMenu),
            (.volumeUp, .volumeUp),
            (.volumeDown, .volumeDown),
            (.tv, .switchApp),
        ]

        var timestamp: UInt64 = 1_000_000_000

        for (button, expectedAction) in expectedActions {
            activeHistory.removeAll()
            triggered.removeAll()

            await withRecorder { box in
                timestamp += 200_000_000
                listener.simulateHIDReport(usages: [button.hidUsage], timestampNanoseconds: timestamp)
                await waitOnMainQueue(for: 0.015)

                timestamp += 20_000_000
                listener.simulateHIDReport(usages: [], timestampNanoseconds: timestamp)
                await waitOnMainQueue(for: 0.015)

                let recorded = box.events

                // 按下高亮 + 松开清空
                #expect(activeHistory.contains(Set([button])), "\(button.displayName) 按下应高亮")
                #expect(activeHistory.last == Set<RemoteButton>(), "\(button.displayName) 松开应清空高亮")

                // 精确触发 1 次预期动作
                #expect(triggered.count == 1, "\(button.displayName) 应触发 1 次动作")
                #expect(triggered.first?.0 == button)
                #expect(triggered.first?.1 == .singleClick)
                #expect(triggered.first?.2 == expectedAction)

                // 逐项核对真实构造出的 CGEvent
                #expect(!recorded.isEmpty, "\(button.displayName) 应生成注入事件")
                for ev in recorded {
                    switch ev {
                    case let .key(_, _, _, userData),
                         let .flagsChanged(_, _, userData),
                         let .systemKey(_, _, userData),
                         let .scroll(_, userData):
                        #expect(userData == pureRemoteSyntheticEventMarker, "\(button.displayName) 必须带防自拦截标记")
                    }
                }

                switch button {
                case .power:
                    #expect(recorded == [
                        .key(keyCode: 53, isDown: true, flags: 0, userData: pureRemoteSyntheticEventMarker),
                        .key(keyCode: 53, isDown: false, flags: 0, userData: pureRemoteSyntheticEventMarker),
                    ])
                case .up:
                    let flags = Self.fnBit | Self.numPadBit
                    #expect(recorded == [
                        .key(keyCode: 126, isDown: true, flags: flags, userData: pureRemoteSyntheticEventMarker),
                        .key(keyCode: 126, isDown: false, flags: flags, userData: pureRemoteSyntheticEventMarker),
                    ])
                case .down:
                    let flags = Self.fnBit | Self.numPadBit
                    #expect(recorded == [
                        .key(keyCode: 125, isDown: true, flags: flags, userData: pureRemoteSyntheticEventMarker),
                        .key(keyCode: 125, isDown: false, flags: flags, userData: pureRemoteSyntheticEventMarker),
                    ])
                case .left:
                    let flags = Self.fnBit | Self.numPadBit
                    #expect(recorded == [
                        .key(keyCode: 123, isDown: true, flags: flags, userData: pureRemoteSyntheticEventMarker),
                        .key(keyCode: 123, isDown: false, flags: flags, userData: pureRemoteSyntheticEventMarker),
                    ])
                case .right:
                    let flags = Self.fnBit | Self.numPadBit
                    #expect(recorded == [
                        .key(keyCode: 124, isDown: true, flags: flags, userData: pureRemoteSyntheticEventMarker),
                        .key(keyCode: 124, isDown: false, flags: flags, userData: pureRemoteSyntheticEventMarker),
                    ])
                case .ok:
                    #expect(recorded == [
                        .key(keyCode: 36, isDown: true, flags: 0, userData: pureRemoteSyntheticEventMarker),
                        .key(keyCode: 36, isDown: false, flags: 0, userData: pureRemoteSyntheticEventMarker),
                    ])
                case .back:
                    #expect(recorded == [
                        .key(keyCode: 51, isDown: true, flags: 0, userData: pureRemoteSyntheticEventMarker),
                        .key(keyCode: 51, isDown: false, flags: 0, userData: pureRemoteSyntheticEventMarker),
                    ])
                case .home:
                    // Home → 显示桌面：F11(103) 带 .maskSecondaryFn，且不发送多余 Fn flagsChanged 边沿
                    #expect(recorded == [
                        .key(keyCode: 103, isDown: true, flags: Self.fnBit, userData: pureRemoteSyntheticEventMarker),
                        .key(keyCode: 103, isDown: false, flags: Self.fnBit, userData: pureRemoteSyntheticEventMarker),
                    ])
                case .menu:
                    // Menu → macOS 原生上下文菜单键(110)
                    #expect(recorded == [
                        .key(keyCode: 110, isDown: true, flags: 0, userData: pureRemoteSyntheticEventMarker),
                        .key(keyCode: 110, isDown: false, flags: 0, userData: pureRemoteSyntheticEventMarker),
                    ])
                case .volumeUp:
                    #expect(recorded == [
                        .systemKey(keyType: 0, isDown: true, userData: pureRemoteSyntheticEventMarker),
                        .systemKey(keyType: 0, isDown: false, userData: pureRemoteSyntheticEventMarker),
                    ])
                case .volumeDown:
                    #expect(recorded == [
                        .systemKey(keyType: 1, isDown: true, userData: pureRemoteSyntheticEventMarker),
                        .systemKey(keyType: 1, isDown: false, userData: pureRemoteSyntheticEventMarker),
                    ])
                case .tv:
                    // TV → 切换 App（⌘Tab，带 LCMD 设备位与完整按下/松开边沿）
                    #expect(recorded == [
                        .flagsChanged(keyCode: 55, flags: Self.cmdLeftMask, userData: pureRemoteSyntheticEventMarker),
                        .key(keyCode: 48, isDown: true, flags: Self.cmdLeftMask, userData: pureRemoteSyntheticEventMarker),
                        .key(keyCode: 48, isDown: false, flags: Self.cmdLeftMask, userData: pureRemoteSyntheticEventMarker),
                        .flagsChanged(keyCode: 55, flags: 0, userData: pureRemoteSyntheticEventMarker),
                    ])
                }
            }
        }
    }

    // MARK: - 2. OK 键三态手势模拟（单击发送 ⌘↩ / 双击调度中心 / 长按截图）

    @Test("OK 键三态手势端到端模拟（单击发送 ⌘↩ / 双击调度中心 / 长按区域截图）")
    @MainActor
    func okButtonSingleDoubleLongPressEndToEnd() async {
        var configs = defaultButtonConfigs
        configs[.ok] = ButtonConfig(
            singleClick: .commandReturn,
            doubleClick: .missionControl,
            longPress: .screenshot,
            repeatOnHold: false
        )

        let listener = HIDRemoteListener(
            doubleClickDelay: 0.15,
            longPressDelay: 0.18,
            repeatInitialDelay: 0.40,
            repeatInterval: 0.10,
            configProvider: { (true, configs) }
        )

        var triggered: [(ButtonTrigger, ButtonAction)] = []
        listener.onActionTriggered = { _, trigger, action in
            triggered.append((trigger, action))
            ActionInjector.perform(action)
        }

        var ts: UInt64 = 5_000_000_000

        // (A) 单击 → 发送 (⌘↩)
        await withRecorder { box in
            triggered.removeAll()
            listener.simulateHIDReport(usages: [RemoteButton.ok.hidUsage], timestampNanoseconds: ts)
            ts += 20_000_000
            listener.simulateHIDReport(usages: [], timestampNanoseconds: ts)
            await waitOnMainQueue(for: 0.24)

            #expect(triggered.count == 1)
            #expect(triggered.first?.0 == .singleClick)
            #expect(triggered.first?.1 == .commandReturn)
            #expect(box.events == [
                .flagsChanged(keyCode: 55, flags: Self.cmdLeftMask, userData: pureRemoteSyntheticEventMarker),
                .key(keyCode: 36, isDown: true, flags: Self.cmdLeftMask, userData: pureRemoteSyntheticEventMarker),
                .key(keyCode: 36, isDown: false, flags: Self.cmdLeftMask, userData: pureRemoteSyntheticEventMarker),
                .flagsChanged(keyCode: 55, flags: 0, userData: pureRemoteSyntheticEventMarker),
            ])
        }

        // (B) 双击 → 调度中心 (⌃↑ + Fn + NumericPad)
        await withRecorder { box in
            triggered.removeAll()
            ts += 250_000_000
            listener.simulateHIDReport(usages: [RemoteButton.ok.hidUsage], timestampNanoseconds: ts)
            ts += 25_000_000
            listener.simulateHIDReport(usages: [], timestampNanoseconds: ts)
            await waitOnMainQueue(for: 0.04)

            // 真实双击第二次按下距第一次按下 > 50ms（避开 macOS 27 双回调去重窗口）且 < 150ms 双击超时
            ts += 60_000_000
            listener.simulateHIDReport(usages: [RemoteButton.ok.hidUsage], timestampNanoseconds: ts)
            ts += 25_000_000
            listener.simulateHIDReport(usages: [], timestampNanoseconds: ts)
            await waitOnMainQueue(for: 0.08)

            #expect(triggered.count == 1)
            #expect(triggered.first?.0 == .doubleClick)
            #expect(triggered.first?.1 == .missionControl)
            let expectedKeyFlags = Self.ctrlLeftMask | Self.fnBit | Self.numPadBit
            #expect(box.events == [
                .flagsChanged(keyCode: 59, flags: Self.ctrlLeftMask, userData: pureRemoteSyntheticEventMarker),
                .key(keyCode: 126, isDown: true, flags: expectedKeyFlags, userData: pureRemoteSyntheticEventMarker),
                .key(keyCode: 126, isDown: false, flags: expectedKeyFlags, userData: pureRemoteSyntheticEventMarker),
                .flagsChanged(keyCode: 59, flags: 0, userData: pureRemoteSyntheticEventMarker),
            ])
        }

        // (C) 长按 → 区域截图 (⇧⌘4)，松手绝不补发单击
        await withRecorder { box in
            triggered.removeAll()
            ts += 250_000_000
            listener.simulateHIDReport(usages: [RemoteButton.ok.hidUsage], timestampNanoseconds: ts)
            await waitOnMainQueue(for: 0.25) // 超过 0.18s 长按阈值
            ts += 250_000_000
            listener.simulateHIDReport(usages: [], timestampNanoseconds: ts)
            await waitOnMainQueue(for: 0.18)

            #expect(triggered.count == 1)
            #expect(triggered.first?.0 == .longPress)
            #expect(triggered.first?.1 == .screenshot)
            let bothMods = Self.shiftLeftMask | Self.cmdLeftMask
            #expect(box.events == [
                .flagsChanged(keyCode: 56, flags: Self.shiftLeftMask, userData: pureRemoteSyntheticEventMarker),
                .flagsChanged(keyCode: 55, flags: bothMods, userData: pureRemoteSyntheticEventMarker),
                .key(keyCode: 21, isDown: true, flags: bothMods, userData: pureRemoteSyntheticEventMarker),
                .key(keyCode: 21, isDown: false, flags: bothMods, userData: pureRemoteSyntheticEventMarker),
                .flagsChanged(keyCode: 55, flags: Self.shiftLeftMask, userData: pureRemoteSyntheticEventMarker),
                .flagsChanged(keyCode: 56, flags: 0, userData: pureRemoteSyntheticEventMarker),
            ])
        }
    }

    // MARK: - 3. 按住连发模拟

    @Test("按住上键、退格、音量+ 自动连发，松开后立即停止")
    @MainActor
    func holdToRepeatEndToEnd() async {
        let listener = HIDRemoteListener(
            doubleClickDelay: 0.08,
            longPressDelay: 0.16,
            repeatInitialDelay: 0.045,
            repeatInterval: 0.025,
            configProvider: { (true, defaultButtonConfigs) }
        )

        var countByButton: [RemoteButton: Int] = [:]
        listener.onActionTriggered = { button, _, _ in
            countByButton[button, default: 0] += 1
        }

        var ts: UInt64 = 9_000_000_000
        for button in [RemoteButton.up, .back, .volumeUp] {
            countByButton[button] = 0
            ts += 200_000_000
            listener.simulateHIDReport(usages: [button.hidUsage], timestampNanoseconds: ts)
            await waitOnMainQueue(for: 0.14) // 立即 1 次 + 多次连发

            ts += 140_000_000
            listener.simulateHIDReport(usages: [], timestampNanoseconds: ts)
            await waitOnMainQueue(for: 0.02)

            let countAtRelease = countByButton[button] ?? 0
            #expect(countAtRelease >= 3, "\(button.displayName) 按住应触发多次连发，实际=\(countAtRelease)")

            // 松开后等待一段时间确认绝无继续连发
            await waitOnMainQueue(for: 0.08)
            #expect(countByButton[button] == countAtRelease, "\(button.displayName) 松开后必须立即停止连发")
        }
    }

    // MARK: - 4. TV 键原生事件拦截与合成事件放行

    @Test("TV 键原生 keyCode 10/50 被拦截，合成事件与普通键盘按键放行")
    @MainActor
    func tvKeyNativeSuppressionAndSyntheticPassthrough() {
        let suppressor = NativeEventSuppressor()
        suppressor.setEnabled(true)

        let listener = HIDRemoteListener(configProvider: { (true, defaultButtonConfigs) })
        listener.onNativeEventPrearm = { events in
            suppressor.arm(events)
        }

        // 模拟按下 TV 键（0x35），在报告线程同步提前登记拦截
        listener.simulateHIDReport(usages: [RemoteButton.tv.hidUsage], timestampNanoseconds: 2_000_000_000)

        let source = CGEventSource(stateID: .hidSystemState)
        let tvNative10 = CGEvent(keyboardEventSource: source, virtualKey: 10, keyDown: true)!
        let tvNative50 = CGEvent(keyboardEventSource: source, virtualKey: 50, keyDown: true)!
        let normalKeyA = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true)!
        let syntheticTV10 = CGEvent(keyboardEventSource: source, virtualKey: 10, keyDown: true)!
        syntheticTV10.setIntegerValueField(.eventSourceUserData, value: pureRemoteSyntheticEventMarker)

        #expect(suppressor.processEventForTesting(type: .keyDown, event: tvNative10) == true)
        #expect(suppressor.processEventForTesting(type: .keyDown, event: tvNative50) == true)
        #expect(suppressor.processEventForTesting(type: .keyDown, event: syntheticTV10) == false)
        #expect(suppressor.processEventForTesting(type: .keyDown, event: normalKeyA) == false)
    }

    // MARK: - 5. macOS 27 双回调 50ms 去重模拟

    @Test("macOS 27 Manager + Device 双回调 5ms 内仅执行 1 次，80ms 后正常执行")
    @MainActor
    func dualCallbackDeduplicationEndToEnd() async {
        let listener = HIDRemoteListener(configProvider: { (true, defaultButtonConfigs) })
        var triggeredCount = 0
        listener.onActionTriggered = { _, _, _ in
            triggeredCount += 1
        }

        // 第一次按下+松开，各自间隔 5ms 重复投递 2 次（模拟 manager+device 双回调）→ 只应执行 1 次
        listener.simulateHIDReport(usages: [RemoteButton.power.hidUsage], timestampNanoseconds: 3_000_000_000)
        listener.simulateHIDReport(usages: [RemoteButton.power.hidUsage], timestampNanoseconds: 3_005_000_000)
        listener.simulateHIDReport(usages: [], timestampNanoseconds: 3_020_000_000)
        listener.simulateHIDReport(usages: [], timestampNanoseconds: 3_025_000_000)
        await waitOnMainQueue(for: 0.02)
        #expect(triggeredCount == 1)

        // 再隔 80ms 再次按下+松开 → 正常执行第 2 次
        listener.simulateHIDReport(usages: [RemoteButton.power.hidUsage], timestampNanoseconds: 3_110_000_000)
        listener.simulateHIDReport(usages: [], timestampNanoseconds: 3_130_000_000)
        await waitOnMainQueue(for: 0.02)
        #expect(triggeredCount == 2)
    }

    // MARK: - 6. 全量内置动作与自定义快捷键遍历校验

    @Test("全部内置动作与自定义组合键均能产出完整成对事件且零修饰键残留")
    @MainActor
    func allBuiltinAndCustomActionsBalanceModifiers() async {
        let allActions: [ButtonAction] = ButtonActionCategory.allCases.flatMap(\.actions) + [
            .customShortcut(CustomShortcut(
                keyCode: 49, // 空格
                modifiersRawValue: CGEventFlags([.maskCommand, .maskAlternate]).rawValue,
                displayText: "⌥⌘空格"
            )),
        ]

        for action in allActions {
            await withRecorder { box in
                ActionInjector.perform(action)
                let recorded = box.events
                #expect(!recorded.isEmpty, "动作 \(action.displayName) 应产出至少一条事件")

                // 所有事件必须携带防自拦截标记
                for ev in recorded {
                    switch ev {
                    case let .key(_, _, _, userData),
                         let .flagsChanged(_, _, userData),
                         let .systemKey(_, _, userData),
                         let .scroll(_, userData):
                        #expect(userData == pureRemoteSyntheticEventMarker)
                    }
                }

                // 若涉及修饰键，结束时最后一个 flagsChanged 的 flags 必须归零（绝不卡键）
                let modEvents = recorded.compactMap { ev -> UInt64? in
                    if case let .flagsChanged(_, flags, _) = ev { return flags }
                    return nil
                }
                if let lastModFlags = modEvents.last {
                    #expect(lastModFlags == 0, "动作 \(action.displayName) 结束时修饰键必须归零")
                }
            }
        }
    }

    // MARK: - 7. 语音键 + ATVV 蓝牙语音全链路模拟（含丢 0x00 包静默恢复）

    @Test("ATVV 语音会话全链路模拟（协商 → 开麦 → 开流 → 同步 → ADPCM 解码 → 丢包 watchdog 收尾）")
    @MainActor
    func atvvVoicePipelineAndWatchdogEndToEnd() async {
        final class MockBLEDelegate: XiaomiBLEManagerDelegate {
            var states: [BLEConnectionState] = []
            var voiceStarted = 0
            var voiceStopped = 0
            var totalSamples = 0

            func bleManager(_ manager: XiaomiBLEManager, didChangeState state: BLEConnectionState) {
                states.append(state)
            }
            func bleManager(_ manager: XiaomiBLEManager, didUpdateBatteryLevel level: Int?) {}
            func bleManager(_ manager: XiaomiBLEManager, didRememberPeripheralUUID uuid: UUID) {}
            func bleManagerDidStartVoice(_ manager: XiaomiBLEManager) { voiceStarted += 1 }
            func bleManagerDidStopVoice(_ manager: XiaomiBLEManager) { voiceStopped += 1 }
            func bleManager(_ manager: XiaomiBLEManager, didDecodeSamples samples: [Int16], rmsLevel: Float) {
                totalSamples += samples.count
            }
        }

        let manager = XiaomiBLEManager()
        let delegate = MockBLEDelegate()
        manager.delegate = delegate
        manager.simulatedAudioWatchdogTimeout = 0.08

        var sentCommands: [Data] = []
        manager.simulatedWriteHandler = { cmd in
            sentCommands.append(cmd)
        }

        // 1. 能力协商 0x0B（16kHz, frame=120）
        manager.simulateCapabilitiesAndReady(Data([0x0B, 0x01, 0x00, 0x02, 0x03, 0x00, 0x78, 0x00, 0x14]))

        // 2. 远端请求开麦 0x08 → 回写 [0x0C, 0x00]
        manager.simulateControlPacket(Data([0x08]))
        #expect(sentCommands == [Data([0x0C, 0x00])])

        // 3. 开始语音流 0x04（session=1, codec=16kHz）
        manager.simulateControlPacket(Data([0x04, 0x03, 0x02, 0x01]))
        #expect(delegate.voiceStarted == 1)

        // 4. SYNC 同步包 0x0A + 两帧 120 字节 ADPCM 音频（共 480 个 16kHz 样本）
        manager.simulateControlPacket(Data([0x0A, 0x00, 0x01, 0x00, 0x00, 0x64, 0x05]))
        manager.simulateAudioPacket(Data(repeating: 0x35, count: 120))
        manager.simulateAudioPacket(Data(repeating: 0xA2, count: 120))
        #expect(delegate.totalSamples == 480)

        // 5. 正常停止 0x00
        manager.simulateControlPacket(Data([0x00, 0x00]))
        #expect(delegate.voiceStopped == 1)

        // 6. 模拟丢 0x00 包：开启新会话并发送一帧音频，等待 watchdog 自动收尾
        manager.simulateControlPacket(Data([0x04, 0x03, 0x02, 0x02]))
        manager.simulateAudioPacket(Data(repeating: 0x5A, count: 120))
        #expect(delegate.voiceStarted == 2)
        await waitOnMainQueue(for: 0.14)
        #expect(delegate.voiceStopped == 2)

        // 7. 验证软件语音键（右 Option 按住/释放）注入精确 flagsChanged
        await withRecorder { box in
            ActionInjector.postModifierKey(mode: .rightOption, isDown: true)
            ActionInjector.postModifierKey(mode: .rightOption, isDown: false)
            #expect(box.events == [
                .flagsChanged(keyCode: 61, flags: Self.optRightMask, userData: pureRemoteSyntheticEventMarker),
                .flagsChanged(keyCode: 61, flags: 0, userData: pureRemoteSyntheticEventMarker),
            ])
        }
        // 验证左 Option 常量也被引用并正确编码
        #expect(VoiceKeyMode.leftOption.eventFlags.rawValue == Self.optLeftMask)
    }

    // MARK: - 8. 录制后的 ⌘空格 与 ⌃⌥⌘4 绑定到实体键的端到端触发

    @Test("录制的 ⌘空格 与 ⌃⌥⌘4 绑定到遥控器按键后完整成对注入且修饰键归零")
    @MainActor
    func recordedGlobalHotkeysBoundToRemoteButtonsEndToEnd() async {
        let cmdSpace = ShortcutRecorderController.makeShortcut(keyCode: 49, flags: .maskCommand)
        let ctrlOptCmd4 = ShortcutRecorderController.makeShortcut(
            keyCode: 21,
            flags: [.maskControl, .maskAlternate, .maskCommand]
        )
        #expect(cmdSpace.displayText == "⌘空格")
        #expect(ctrlOptCmd4.displayText == "⌃⌥⌘4")

        var configs = defaultButtonConfigs
        configs[.tv] = ButtonConfig(singleClick: .customShortcut(cmdSpace))
        configs[.menu] = ButtonConfig(singleClick: .customShortcut(ctrlOptCmd4))

        let listener = HIDRemoteListener(
            doubleClickDelay: 0.08,
            longPressDelay: 0.16,
            repeatInitialDelay: 0.30,
            repeatInterval: 0.10,
            configProvider: { (true, configs) }
        )
        listener.onActionTriggered = { _, _, action in
            ActionInjector.perform(action)
        }

        // TV 键 → ⌘空格
        await withRecorder { box in
            listener.simulateHIDReport(usages: [RemoteButton.tv.hidUsage], timestampNanoseconds: 12_000_000_000)
            await waitOnMainQueue(for: 0.015)
            listener.simulateHIDReport(usages: [], timestampNanoseconds: 12_020_000_000)
            await waitOnMainQueue(for: 0.015)

            #expect(box.events == [
                .flagsChanged(keyCode: 55, flags: Self.cmdLeftMask, userData: pureRemoteSyntheticEventMarker),
                .key(keyCode: 49, isDown: true, flags: Self.cmdLeftMask, userData: pureRemoteSyntheticEventMarker),
                .key(keyCode: 49, isDown: false, flags: Self.cmdLeftMask, userData: pureRemoteSyntheticEventMarker),
                .flagsChanged(keyCode: 55, flags: 0, userData: pureRemoteSyntheticEventMarker),
            ])
        }

        // 菜单键 → ⌃⌥⌘4
        await withRecorder { box in
            let ctrlOpt = Self.ctrlLeftMask | Self.optLeftMask
            let ctrlOptCmd = ctrlOpt | Self.cmdLeftMask
            listener.simulateHIDReport(usages: [RemoteButton.menu.hidUsage], timestampNanoseconds: 12_300_000_000)
            await waitOnMainQueue(for: 0.015)
            listener.simulateHIDReport(usages: [], timestampNanoseconds: 12_320_000_000)
            await waitOnMainQueue(for: 0.015)

            #expect(box.events == [
                .flagsChanged(keyCode: 59, flags: Self.ctrlLeftMask, userData: pureRemoteSyntheticEventMarker),
                .flagsChanged(keyCode: 58, flags: ctrlOpt, userData: pureRemoteSyntheticEventMarker),
                .flagsChanged(keyCode: 55, flags: ctrlOptCmd, userData: pureRemoteSyntheticEventMarker),
                .key(keyCode: 21, isDown: true, flags: ctrlOptCmd, userData: pureRemoteSyntheticEventMarker),
                .key(keyCode: 21, isDown: false, flags: ctrlOptCmd, userData: pureRemoteSyntheticEventMarker),
                .flagsChanged(keyCode: 55, flags: ctrlOpt, userData: pureRemoteSyntheticEventMarker),
                .flagsChanged(keyCode: 58, flags: Self.ctrlLeftMask, userData: pureRemoteSyntheticEventMarker),
                .flagsChanged(keyCode: 59, flags: 0, userData: pureRemoteSyntheticEventMarker),
            ])
        }
    }

    // MARK: - 9. 一键打开 / 切换指定 App 端到端模拟

    @Test("绑定 launchApp 到遥控器按键后精确触发目标应用且不产生键盘事件")
    @MainActor
    func launchAppBoundToRemoteButtonEndToEnd() async {
        let target = AppLaunchTarget(
            bundleIdentifier: "com.apple.Safari",
            bundlePath: "/Applications/Safari.app",
            displayName: "Safari"
        )
        var configs = defaultButtonConfigs
        configs[.tv] = ButtonConfig(singleClick: .launchApp(target))

        let listener = HIDRemoteListener(
            doubleClickDelay: 0.08,
            longPressDelay: 0.16,
            repeatInitialDelay: 0.30,
            repeatInterval: 0.10,
            configProvider: { (true, configs) }
        )
        listener.onActionTriggered = { _, _, action in
            ActionInjector.perform(action)
        }

        var launched: [AppLaunchTarget] = []
        ActionInjector.testAppLauncher = { app in
            launched.append(app)
        }
        defer { ActionInjector.testAppLauncher = nil }

        await withRecorder { box in
            listener.simulateHIDReport(usages: [RemoteButton.tv.hidUsage], timestampNanoseconds: 13_000_000_000)
            await waitOnMainQueue(for: 0.015)
            listener.simulateHIDReport(usages: [], timestampNanoseconds: 13_020_000_000)
            await waitOnMainQueue(for: 0.015)

            #expect(launched == [target])
            #expect(box.events.isEmpty)
        }
    }
}
