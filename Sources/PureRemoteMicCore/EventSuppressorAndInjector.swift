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

// MARK: - 按键动作与语音键软件注入器

enum ActionInjector {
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
            postKey(36, flags: .maskCommand)
        case .controlReturn:
            postKey(36, flags: .maskControl)
        case .shiftReturn:
            postKey(36, flags: .maskShift)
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
            postRightClickAtCursor()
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
            postKey(103) // F11 显示桌面
        case .switchApp:
            postKey(48, flags: .maskCommand) // ⌘Tab
        case .missionControl:
            postKey(126, flags: .maskControl) // ⌃↑
        case .minimizeWindow:
            postKey(46, flags: .maskCommand) // ⌘M
        case .toggleFullScreen:
            postKey(3, flags: [.maskCommand, .maskControl]) // ⌃⌘F
        case .lockScreen:
            postKey(12, flags: [.maskCommand, .maskControl]) // ⌃⌘Q
        case .screenshot:
            postKey(21, flags: [.maskCommand, .maskShift]) // ⇧⌘4
        case .copy:
            postKey(8, flags: .maskCommand) // ⌘C
        case .paste:
            postKey(9, flags: .maskCommand) // ⌘V
        case .cut:
            postKey(7, flags: .maskCommand) // ⌘X
        case .undo:
            postKey(6, flags: .maskCommand) // ⌘Z
        case .redo:
            postKey(6, flags: [.maskCommand, .maskShift]) // ⇧⌘Z
        case .selectAll:
            postKey(0, flags: .maskCommand) // ⌘A
        case .refresh:
            postKey(15, flags: .maskCommand) // ⌘R
        case .newTab:
            postKey(17, flags: .maskCommand) // ⌘T
        case .closeTab:
            postKey(13, flags: .maskCommand) // ⌘W
        case .previousTab:
            postKey(48, flags: [.maskControl, .maskShift]) // ⌃⇧Tab
        case .nextTab:
            postKey(48, flags: .maskControl) // ⌃Tab
        case .scrollUp:
            postScroll(lines: 5)
        case .scrollDown:
            postScroll(lines: -5)
        case .customShortcut(let shortcut):
            postKey(shortcut.keyCode, flags: CGEventFlags(rawValue: shortcut.modifiersRawValue))
        }
    }

    static func postKey(_ keyCode: CGKeyCode, flags: CGEventFlags = []) {
        let source = CGEventSource(stateID: .hidSystemState)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false)
        else { return }
        down.flags = flags
        up.flags = flags
        down.setIntegerValueField(.eventSourceUserData, value: pureRemoteSyntheticEventMarker)
        up.setIntegerValueField(.eventSourceUserData, value: pureRemoteSyntheticEventMarker)
        down.post(tap: .cghidEventTap)
        usleep(12_000)
        up.post(tap: .cghidEventTap)
    }

    static func postModifierKey(mode: VoiceKeyMode, isDown: Bool) {
        let source = CGEventSource(stateID: .hidSystemState)
        guard let event = CGEvent(keyboardEventSource: source, virtualKey: mode.keyCode, keyDown: isDown) else {
            return
        }
        event.type = .flagsChanged
        event.flags = isDown ? mode.eventFlags : []
        event.setIntegerValueField(.eventSourceUserData, value: pureRemoteSyntheticEventMarker)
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
            cgEvent.post(tap: .cghidEventTap)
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
        event.post(tap: .cghidEventTap)
    }
}
