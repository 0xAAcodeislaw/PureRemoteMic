import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

/// 标记由 PureRemoteMic 主动注入的合成事件，防止 CGEventTap 自拦截。
let pureRemoteSyntheticEventMarker: Int64 = 0x5052_4D43 // "PRMC"

// MARK: - 原生系统事件抑制器（重点拦截 TV 键及泄漏原生按键）

final class NativeEventSuppressor {
    private static let systemDefinedEventTypeRawValue: UInt32 = 14
    private static let suppressWindowSeconds: TimeInterval = 0.35

    private let lock = NSLock()
    private var armedEvents: [RemoteNativeEvent: TimeInterval] = [:]
    private var isEnabled = false
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?

    deinit {
        stop()
    }

    func setEnabled(_ enabled: Bool) {
        lock.lock()
        isEnabled = enabled
        if !enabled {
            armedEvents.removeAll()
        }
        lock.unlock()
    }

    func arm(_ events: Set<RemoteNativeEvent>) {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        guard isEnabled else {
            lock.unlock()
            return
        }
        for event in events {
            armedEvents[event] = now + Self.suppressWindowSeconds
        }
        lock.unlock()
    }

    @discardableResult
    func start() -> Bool {
        if eventTap != nil { return true }
        guard ActionInjector.isAccessibilityTrusted else { return false }

        let mask =
            (CGEventMask(1) << CGEventType.keyDown.rawValue) |
            (CGEventMask(1) << CGEventType.keyUp.rawValue) |
            (CGEventMask(1) << Self.systemDefinedEventTypeRawValue)

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, userInfo in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                let suppressor = Unmanaged<NativeEventSuppressor>.fromOpaque(userInfo).takeUnretainedValue()
                return suppressor.handleTapEvent(type: type, event: event)
            },
            userInfo: selfPtr
        ) else {
            return false
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        eventTap = tap
        runLoopSource = source
        return true
    }

    func stop() {
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            runLoopSource = nil
        }
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
            eventTap = nil
        }
        lock.lock()
        armedEvents.removeAll()
        lock.unlock()
    }

    private func handleTapEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }

        // 放行自己注入的事件
        if event.getIntegerValueField(.eventSourceUserData) == pureRemoteSyntheticEventMarker {
            return Unmanaged.passUnretained(event)
        }

        guard let nativeEvent = decode(type: type, event: event) else {
            return Unmanaged.passUnretained(event)
        }

        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        defer { lock.unlock() }
        guard isEnabled else {
            return Unmanaged.passUnretained(event)
        }
        if let expireAt = armedEvents[nativeEvent] {
            if now <= expireAt {
                return nil // 吞掉遥控器泄漏的原生事件
            } else {
                armedEvents.removeValue(forKey: nativeEvent)
            }
        }
        return Unmanaged.passUnretained(event)
    }

    /// 供端到端模拟测试使用：返回 true 表示事件被拦截吞掉，false 表示放行。
    func processEventForTesting(type: CGEventType, event: CGEvent) -> Bool {
        handleTapEvent(type: type, event: event) == nil
    }

    private func decode(type: CGEventType, event: CGEvent) -> RemoteNativeEvent? {
        if type.rawValue == Self.systemDefinedEventTypeRawValue {
            guard let nsEvent = NSEvent(cgEvent: event), nsEvent.subtype.rawValue == 8 else {
                return nil
            }
            let keyType = Int32((nsEvent.data1 & 0xFFFF_0000) >> 16)
            return .systemKey(type: keyType)
        }
        switch type {
        case .keyDown, .keyUp:
            return .keyboard(keyCode: UInt16(event.getIntegerValueField(.keyboardEventKeycode)))
        default:
            return nil
        }
    }
}

enum RecordedInjectedEvent: Equatable {
    case key(keyCode: CGKeyCode, isDown: Bool, flags: UInt64, userData: Int64)
    case flagsChanged(keyCode: CGKeyCode, flags: UInt64, userData: Int64)
    case systemKey(keyType: Int32, isDown: Bool, userData: Int64)
    case scroll(lines: Int32, userData: Int64)
}

// MARK: - 按键动作与语音键软件注入器

enum ActionInjector {
    static let contextualMenuKeyCode: CGKeyCode = 110
    /// 供模拟测试拦截真实构造完成的 CGEvent，避免向用户当前桌面发送真实按键。
    static var testEventRecorder: ((RecordedInjectedEvent) -> Void)?
    /// 供模拟测试拦截打开 App 动作，避免弹出真实应用。
    static var testAppLauncher: ((AppLaunchTarget) -> Void)?

    static var isAccessibilityTrusted: Bool {
        AXIsProcessTrusted()
    }

    static func requestAccessibilityAccess() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    static func perform(_ action: ButtonAction) {
        switch action {
        case .none:
            break
        case .escape:
            postKey(53)
        case .returnKey:
            postKey(36)
        case .commandReturn:
            postShortcut(36, modifiers: .maskCommand)
        case .controlReturn:
            postShortcut(36, modifiers: .maskControl)
        case .shiftReturn:
            postShortcut(36, modifiers: .maskShift)
        case .deleteBackward:
            postKey(51)
        case .space:
            postKey(49)
        case .tab:
            postKey(48)
        case .arrowUp:
            postKey(126)
        case .arrowDown:
            postKey(125)
        case .arrowLeft:
            postKey(123)
        case .arrowRight:
            postKey(124)
        case .contextMenu:
            // 对齐上游 KeyboardInjector：使用 macOS 原生上下文菜单键（110），避免盲点鼠标位置。
            postKey(contextualMenuKeyCode)
        case .volumeUp:
            postSystemKey(0) // NX_KEYTYPE_SOUND_UP
        case .volumeDown:
            postSystemKey(1) // NX_KEYTYPE_SOUND_DOWN
        case .volumeMute:
            postSystemKey(7) // NX_KEYTYPE_MUTE
        case .playPause:
            postSystemKey(16) // NX_KEYTYPE_PLAY
        case .nextTrack:
            postSystemKey(17) // NX_KEYTYPE_NEXT
        case .previousTrack:
            postSystemKey(18) // NX_KEYTYPE_PREVIOUS
        case .showDesktop:
            // F11 需要携带 .maskSecondaryFn；不发送 Fn 的 flagsChanged 边沿，防止误触发听写。
            postKey(103, flags: .maskSecondaryFn)
        case .switchApp:
            postShortcut(48, modifiers: .maskCommand) // ⌘Tab
        case .missionControl:
            postShortcut(126, modifiers: .maskControl, extraKeyFlags: [.maskSecondaryFn, .maskNumericPad])
        case .minimizeWindow:
            postShortcut(46, modifiers: .maskCommand) // ⌘M
        case .toggleFullScreen:
            postShortcut(3, modifiers: [.maskCommand, .maskControl]) // ⌃⌘F
        case .lockScreen:
            postShortcut(12, modifiers: [.maskCommand, .maskControl]) // ⌃⌘Q
        case .screenshot:
            postShortcut(21, modifiers: [.maskCommand, .maskShift]) // ⇧⌘4
        case .copy:
            postShortcut(8, modifiers: .maskCommand) // ⌘C
        case .paste:
            postShortcut(9, modifiers: .maskCommand) // ⌘V
        case .cut:
            postShortcut(7, modifiers: .maskCommand) // ⌘X
        case .undo:
            postShortcut(6, modifiers: .maskCommand) // ⌘Z
        case .redo:
            postShortcut(6, modifiers: [.maskCommand, .maskShift]) // ⇧⌘Z
        case .selectAll:
            postShortcut(0, modifiers: .maskCommand) // ⌘A
        case .refresh:
            postShortcut(15, modifiers: .maskCommand) // ⌘R
        case .newTab:
            postShortcut(17, modifiers: .maskCommand) // ⌘T
        case .closeTab:
            postShortcut(13, modifiers: .maskCommand) // ⌘W
        case .previousTab:
            postShortcut(48, modifiers: [.maskControl, .maskShift]) // ⌃⇧Tab
        case .nextTab:
            postShortcut(48, modifiers: .maskControl) // ⌃Tab
        case .scrollUp:
            postScroll(lines: 5)
        case .scrollDown:
            postScroll(lines: -5)
        case .customShortcut(let shortcut):
            let mods = CGEventFlags(rawValue: shortcut.modifiersRawValue)
            if mods.isEmpty {
                postKey(shortcut.keyCode)
            } else {
                postShortcut(shortcut.keyCode, modifiers: mods)
            }
        case .launchApp(let target):
            launchApp(target)
        }
    }

    static func launchApp(_ target: AppLaunchTarget) {
        if let launcher = testAppLauncher {
            launcher(target)
            return
        }

        let resolvedURL: URL? = {
            if let bundleID = target.bundleIdentifier,
               let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
            {
                return url
            }
            let fallback = URL(fileURLWithPath: target.bundlePath)
            if FileManager.default.fileExists(atPath: fallback.path) {
                return fallback
            }
            return nil
        }()

        DispatchQueue.main.async {
            if let url = resolvedURL {
                let config = NSWorkspace.OpenConfiguration()
                config.activates = true
                config.hidesOthers = false
                NSWorkspace.shared.openApplication(at: url, configuration: config, completionHandler: nil)
                return
            }
            if let bundleID = target.bundleIdentifier,
               let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first
            {
                running.activate(options: [.activateAllWindows])
            }
        }
    }

    static func postKey(_ keyCode: CGKeyCode, flags: CGEventFlags = []) {
        let source = CGEventSource(stateID: .hidSystemState)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false)
        else { return }
        // 对齐上游 ShortcutEventSequence：方向键（123...126）需显式携带 Fn + NumericPad 位；
        // 功能/导航键携带内在 Fn 位，小键盘键携带 NumericPad 位（Esc=53 / 菜单=110 不受影响）。
        var effectiveFlags = flags
        if (123...126).contains(keyCode) {
            effectiveFlags.formUnion([.maskSecondaryFn, .maskNumericPad])
        } else {
            if ShortcutKeyCatalog.intrinsicFnKeyCodes.contains(keyCode) {
                effectiveFlags.insert(.maskSecondaryFn)
            }
            if ShortcutKeyCatalog.intrinsicNumericPadKeyCodes.contains(keyCode) {
                effectiveFlags.insert(.maskNumericPad)
            }
        }
        down.flags = effectiveFlags
        up.flags = effectiveFlags
        down.setIntegerValueField(.eventSourceUserData, value: pureRemoteSyntheticEventMarker)
        up.setIntegerValueField(.eventSourceUserData, value: pureRemoteSyntheticEventMarker)

        if let recorder = testEventRecorder {
            recorder(.key(
                keyCode: keyCode,
                isDown: true,
                flags: down.flags.rawValue,
                userData: down.getIntegerValueField(.eventSourceUserData)
            ))
            recorder(.key(
                keyCode: keyCode,
                isDown: false,
                flags: up.flags.rawValue,
                userData: up.getIntegerValueField(.eventSourceUserData)
            ))
            return
        }

        down.post(tap: .cghidEventTap)
        usleep(12_000)
        up.post(tap: .cghidEventTap)
    }

    /// 完整发送组合快捷键的修饰键按下/松开边沿（含左右设备侧位），
    /// 确保 Electron/聊天/AI 工具稳定识别，同时不携带残留的伪 Fn 位。
    static func postShortcut(
        _ keyCode: CGKeyCode,
        modifiers: CGEventFlags,
        extraKeyFlags: CGEventFlags = []
    ) {
        let source = CGEventSource(stateID: .hidSystemState)
        let modifierSpecs: [(flag: CGEventFlags, deviceBit: CGEventFlags, keyCode: CGKeyCode)] = [
            (.maskSecondaryFn, [], 63),
            (.maskControl, CGEventFlags(rawValue: UInt64(NX_DEVICELCTLKEYMASK)), 59),
            (.maskAlternate, CGEventFlags(rawValue: UInt64(NX_DEVICELALTKEYMASK)), 58),
            (.maskShift, CGEventFlags(rawValue: UInt64(NX_DEVICELSHIFTKEYMASK)), 56),
            (.maskCommand, CGEventFlags(rawValue: UInt64(NX_DEVICELCMDKEYMASK)), 55),
        ]
        let activeModifiers = modifierSpecs.filter { modifiers.contains($0.flag) }

        var currentFlags: CGEventFlags = []
        for spec in activeModifiers {
            currentFlags.insert(spec.flag)
            currentFlags.insert(spec.deviceBit)
            if let modDown = CGEvent(keyboardEventSource: source, virtualKey: spec.keyCode, keyDown: true) {
                modDown.type = .flagsChanged
                modDown.flags = currentFlags
                modDown.setIntegerValueField(.eventSourceUserData, value: pureRemoteSyntheticEventMarker)
                if let recorder = testEventRecorder {
                    recorder(.flagsChanged(
                        keyCode: spec.keyCode,
                        flags: modDown.flags.rawValue,
                        userData: modDown.getIntegerValueField(.eventSourceUserData)
                    ))
                } else {
                    modDown.post(tap: .cghidEventTap)
                }
            }
        }
        if testEventRecorder == nil {
            usleep(5_000)
        }

        let combinedFlags = currentFlags.union(extraKeyFlags)
        postKey(keyCode, flags: combinedFlags)

        if testEventRecorder == nil {
            usleep(5_000)
        }
        for spec in activeModifiers.reversed() {
            currentFlags.remove(spec.flag)
            currentFlags.remove(spec.deviceBit)
            if let modUp = CGEvent(keyboardEventSource: source, virtualKey: spec.keyCode, keyDown: false) {
                modUp.type = .flagsChanged
                modUp.flags = currentFlags
                modUp.setIntegerValueField(.eventSourceUserData, value: pureRemoteSyntheticEventMarker)
                if let recorder = testEventRecorder {
                    recorder(.flagsChanged(
                        keyCode: spec.keyCode,
                        flags: modUp.flags.rawValue,
                        userData: modUp.getIntegerValueField(.eventSourceUserData)
                    ))
                } else {
                    modUp.post(tap: .cghidEventTap)
                }
            }
        }
    }

    static func postModifierKey(mode: VoiceKeyMode, isDown: Bool) {
        let source = CGEventSource(stateID: .hidSystemState)
        guard let event = CGEvent(keyboardEventSource: source, virtualKey: mode.keyCode, keyDown: isDown) else {
            return
        }
        event.type = .flagsChanged
        event.flags = isDown ? mode.eventFlags : []
        event.setIntegerValueField(.eventSourceUserData, value: pureRemoteSyntheticEventMarker)
        if let recorder = testEventRecorder {
            recorder(.flagsChanged(
                keyCode: mode.keyCode,
                flags: event.flags.rawValue,
                userData: event.getIntegerValueField(.eventSourceUserData)
            ))
            return
        }
        event.post(tap: .cghidEventTap)
    }

    static func postVoiceTapPulse(mode: VoiceKeyMode) {
        postModifierKey(mode: mode, isDown: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.045) {
            postModifierKey(mode: mode, isDown: false)
        }
    }

    static func postSystemKey(_ keyType: Int32) {
        for state in [0xA, 0xB] { // keyDown / keyUp
            let data1 = Int((keyType << 16) | Int32(state << 8))
            guard let nsEvent = NSEvent.otherEvent(
                with: .systemDefined,
                location: .zero,
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: 0,
                context: nil,
                subtype: 8,
                data1: data1,
                data2: -1
            ), let cgEvent = nsEvent.cgEvent else { continue }
            cgEvent.setIntegerValueField(.eventSourceUserData, value: pureRemoteSyntheticEventMarker)
            if let recorder = testEventRecorder {
                recorder(.systemKey(
                    keyType: keyType,
                    isDown: state == 0xA,
                    userData: cgEvent.getIntegerValueField(.eventSourceUserData)
                ))
            } else {
                cgEvent.post(tap: .cghidEventTap)
            }
        }
    }

    static func postRightClickAtCursor() {
        let point = CGEvent(source: nil)?.location ?? .zero
        let source = CGEventSource(stateID: .hidSystemState)
        guard let down = CGEvent(mouseEventSource: source, mouseType: .rightMouseDown, mouseCursorPosition: point, mouseButton: .right),
              let up = CGEvent(mouseEventSource: source, mouseType: .rightMouseUp, mouseCursorPosition: point, mouseButton: .right)
        else { return }
        down.setIntegerValueField(.eventSourceUserData, value: pureRemoteSyntheticEventMarker)
        up.setIntegerValueField(.eventSourceUserData, value: pureRemoteSyntheticEventMarker)
        down.post(tap: .cghidEventTap)
        usleep(12_000)
        up.post(tap: .cghidEventTap)
    }

    static func postScroll(lines: Int32) {
        let source = CGEventSource(stateID: .hidSystemState)
        guard let event = CGEvent(
            scrollWheelEvent2Source: source,
            units: .line,
            wheelCount: 1,
            wheel1: lines,
            wheel2: 0,
            wheel3: 0
        ) else { return }
        event.setIntegerValueField(.eventSourceUserData, value: pureRemoteSyntheticEventMarker)
        if let recorder = testEventRecorder {
            recorder(.scroll(
                lines: lines,
                userData: event.getIntegerValueField(.eventSourceUserData)
            ))
            return
        }
        event.post(tap: .cghidEventTap)
    }
}
