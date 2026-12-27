import AppKit
import Carbon.HIToolbox
import Combine
import CoreGraphics
import SwiftUI

struct ShortcutKeyItem: Identifiable, Equatable {
    let keyCode: UInt16
    let label: String
    let category: String
    var id: UInt16 { keyCode }
}

enum ShortcutKeyCatalog {
    static let categories: [String] = [
        "常用键",
        "数字键",
        "字母键",
        "功能键",
        "符号与小键盘",
    ]

    static let allItems: [ShortcutKeyItem] = [
        // 常用键
        .init(keyCode: 49, label: "空格", category: "常用键"),
        .init(keyCode: 36, label: "↩", category: "常用键"),
        .init(keyCode: 48, label: "⇥", category: "常用键"),
        .init(keyCode: 51, label: "⌫", category: "常用键"),
        .init(keyCode: 117, label: "⌦", category: "常用键"),
        .init(keyCode: 53, label: "Esc", category: "常用键"),
        .init(keyCode: 126, label: "↑", category: "常用键"),
        .init(keyCode: 125, label: "↓", category: "常用键"),
        .init(keyCode: 123, label: "←", category: "常用键"),
        .init(keyCode: 124, label: "→", category: "常用键"),
        .init(keyCode: 115, label: "Home", category: "常用键"),
        .init(keyCode: 119, label: "End", category: "常用键"),
        .init(keyCode: 116, label: "PageUp", category: "常用键"),
        .init(keyCode: 121, label: "PageDown", category: "常用键"),

        // 数字键
        .init(keyCode: 29, label: "0", category: "数字键"),
        .init(keyCode: 18, label: "1", category: "数字键"),
        .init(keyCode: 19, label: "2", category: "数字键"),
        .init(keyCode: 20, label: "3", category: "数字键"),
        .init(keyCode: 21, label: "4", category: "数字键"),
        .init(keyCode: 23, label: "5", category: "数字键"),
        .init(keyCode: 22, label: "6", category: "数字键"),
        .init(keyCode: 26, label: "7", category: "数字键"),
        .init(keyCode: 28, label: "8", category: "数字键"),
        .init(keyCode: 25, label: "9", category: "数字键"),

        // 字母键
        .init(keyCode: 0, label: "A", category: "字母键"),
        .init(keyCode: 11, label: "B", category: "字母键"),
        .init(keyCode: 8, label: "C", category: "字母键"),
        .init(keyCode: 2, label: "D", category: "字母键"),
        .init(keyCode: 14, label: "E", category: "字母键"),
        .init(keyCode: 3, label: "F", category: "字母键"),
        .init(keyCode: 5, label: "G", category: "字母键"),
        .init(keyCode: 4, label: "H", category: "字母键"),
        .init(keyCode: 34, label: "I", category: "字母键"),
        .init(keyCode: 38, label: "J", category: "字母键"),
        .init(keyCode: 40, label: "K", category: "字母键"),
        .init(keyCode: 37, label: "L", category: "字母键"),
        .init(keyCode: 46, label: "M", category: "字母键"),
        .init(keyCode: 45, label: "N", category: "字母键"),
        .init(keyCode: 31, label: "O", category: "字母键"),
        .init(keyCode: 35, label: "P", category: "字母键"),
        .init(keyCode: 12, label: "Q", category: "字母键"),
        .init(keyCode: 15, label: "R", category: "字母键"),
        .init(keyCode: 1, label: "S", category: "字母键"),
        .init(keyCode: 17, label: "T", category: "字母键"),
        .init(keyCode: 32, label: "U", category: "字母键"),
        .init(keyCode: 9, label: "V", category: "字母键"),
        .init(keyCode: 13, label: "W", category: "字母键"),
        .init(keyCode: 7, label: "X", category: "字母键"),
        .init(keyCode: 16, label: "Y", category: "字母键"),
        .init(keyCode: 6, label: "Z", category: "字母键"),

        // 功能键
        .init(keyCode: 122, label: "F1", category: "功能键"),
        .init(keyCode: 120, label: "F2", category: "功能键"),
        .init(keyCode: 99, label: "F3", category: "功能键"),
        .init(keyCode: 118, label: "F4", category: "功能键"),
        .init(keyCode: 96, label: "F5", category: "功能键"),
        .init(keyCode: 97, label: "F6", category: "功能键"),
        .init(keyCode: 98, label: "F7", category: "功能键"),
        .init(keyCode: 100, label: "F8", category: "功能键"),
        .init(keyCode: 101, label: "F9", category: "功能键"),
        .init(keyCode: 109, label: "F10", category: "功能键"),
        .init(keyCode: 103, label: "F11", category: "功能键"),
        .init(keyCode: 111, label: "F12", category: "功能键"),
        .init(keyCode: 105, label: "F13", category: "功能键"),
        .init(keyCode: 107, label: "F14", category: "功能键"),
        .init(keyCode: 113, label: "F15", category: "功能键"),
        .init(keyCode: 106, label: "F16", category: "功能键"),
        .init(keyCode: 64, label: "F17", category: "功能键"),
        .init(keyCode: 79, label: "F18", category: "功能键"),
        .init(keyCode: 80, label: "F19", category: "功能键"),
        .init(keyCode: 90, label: "F20", category: "功能键"),

        // 符号与小键盘
        .init(keyCode: 50, label: "`", category: "符号与小键盘"),
        .init(keyCode: 27, label: "-", category: "符号与小键盘"),
        .init(keyCode: 24, label: "=", category: "符号与小键盘"),
        .init(keyCode: 33, label: "[", category: "符号与小键盘"),
        .init(keyCode: 30, label: "]", category: "符号与小键盘"),
        .init(keyCode: 42, label: "\\", category: "符号与小键盘"),
        .init(keyCode: 41, label: ";", category: "符号与小键盘"),
        .init(keyCode: 39, label: "'", category: "符号与小键盘"),
        .init(keyCode: 43, label: ",", category: "符号与小键盘"),
        .init(keyCode: 47, label: ".", category: "符号与小键盘"),
        .init(keyCode: 44, label: "/", category: "符号与小键盘"),
        .init(keyCode: 76, label: "小键盘↩", category: "符号与小键盘"),
        .init(keyCode: 71, label: "Clear", category: "符号与小键盘"),
        .init(keyCode: 81, label: "小键盘=", category: "符号与小键盘"),
        .init(keyCode: 75, label: "小键盘/", category: "符号与小键盘"),
        .init(keyCode: 67, label: "小键盘*", category: "符号与小键盘"),
        .init(keyCode: 78, label: "小键盘-", category: "符号与小键盘"),
        .init(keyCode: 69, label: "小键盘+", category: "符号与小键盘"),
        .init(keyCode: 65, label: "小键盘.", category: "符号与小键盘"),
        .init(keyCode: 82, label: "小键盘0", category: "符号与小键盘"),
        .init(keyCode: 83, label: "小键盘1", category: "符号与小键盘"),
        .init(keyCode: 84, label: "小键盘2", category: "符号与小键盘"),
        .init(keyCode: 85, label: "小键盘3", category: "符号与小键盘"),
        .init(keyCode: 86, label: "小键盘4", category: "符号与小键盘"),
        .init(keyCode: 87, label: "小键盘5", category: "符号与小键盘"),
        .init(keyCode: 88, label: "小键盘6", category: "符号与小键盘"),
        .init(keyCode: 89, label: "小键盘7", category: "符号与小键盘"),
        .init(keyCode: 91, label: "小键盘8", category: "符号与小键盘"),
        .init(keyCode: 92, label: "小键盘9", category: "符号与小键盘"),
    ]

    static let itemsByCategory: [String: [ShortcutKeyItem]] = Dictionary(
        grouping: allItems,
        by: \.category
    )

    static let labelByKeyCode: [UInt16: String] = {
        var map = Dictionary(uniqueKeysWithValues: allItems.map { ($0.keyCode, $0.label) })
        map[114] = "Help"
        map[110] = "菜单"
        return map
    }()

    /// 这些按键硬件自带 .maskSecondaryFn 位，不应被误识别为用户按住了 🌐/Fn 修饰键。
    static let intrinsicFnKeyCodes: Set<UInt16> = [
        // 方向键
        123, 124, 125, 126,
        // 导航键
        114, 115, 116, 117, 119, 121,
        // F1...F20
        122, 120, 99, 118, 96, 97, 98, 100, 101, 109,
        103, 111, 105, 107, 113, 106, 64, 79, 80, 90,
    ]

    static let intrinsicNumericPadKeyCodes: Set<UInt16> = [
        65, 67, 69, 71, 75, 76, 78, 81, 82, 83, 84, 85, 86, 87, 88, 89, 91, 92,
    ]

    static func label(for keyCode: UInt16, fallbackCharacters: String? = nil) -> String {
        if let fixed = labelByKeyCode[keyCode] {
            return fixed
        }
        if let chars = fallbackCharacters?.uppercased(), !chars.isEmpty {
            return chars
        }
        return "Key(\(keyCode))"
    }
}

final class ShortcutRecorderController: ObservableObject {
    static let defaultPrompt = "请按下快捷键组合…（Esc 取消）"
    private static let relevantModifiers: CGEventFlags = [
        .maskSecondaryFn,
        .maskControl,
        .maskAlternate,
        .maskShift,
        .maskCommand,
    ]
    private static let primaryModifiers: CGEventFlags = [
        .maskControl,
        .maskAlternate,
        .maskShift,
        .maskCommand,
    ]

    @Published var previewText = ShortcutRecorderController.defaultPrompt
    @Published var isHighlightingPreview = false
    @Published var captureHint = ""

    // 手动点选组合兜底状态（不使用 @State 宏以兼容 Command Line Tools 编译）
    @Published var manualControl = false
    @Published var manualOption = false
    @Published var manualShift = false
    @Published var manualCommand = true
    @Published var manualFunction = false
    @Published var manualKeyCode: UInt16 = 49

    /// 等待主键 keyUp 释放的兜底超时（防止极端情况无 keyUp；测试可调小）。
    var releaseDrainTimeout: TimeInterval = 0.18

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var localMonitor: Any?
    private var symbolicHotKeyToken: UnsafeMutableRawPointer?

    private var onRecorded: ((CustomShortcut) -> Void)?
    private var onCancel: (() -> Void)?
    private var activeModifierFlags: CGEventFlags = []
    private var pendingCaptured: (shortcut: CustomShortcut, keyCode: UInt16)?
    private var pendingCancel = false
    private var finishWorkItem: DispatchWorkItem?
    private var isCompleted = false

    deinit {
        stopMonitoring()
    }

    var manualShortcut: CustomShortcut {
        var flags: CGEventFlags = []
        if manualFunction { flags.insert(.maskSecondaryFn) }
        if manualControl { flags.insert(.maskControl) }
        if manualOption { flags.insert(.maskAlternate) }
        if manualShift { flags.insert(.maskShift) }
        if manualCommand { flags.insert(.maskCommand) }
        return Self.makeShortcut(keyCode: manualKeyCode, flags: flags)
    }

    func commitManualShortcut() {
        let shortcut = manualShortcut
        previewText = "已捕获：\(shortcut.displayText)"
        isHighlightingPreview = true
        completeCapture(shortcut)
    }

    func startMonitoring(onRecorded: @escaping (CustomShortcut) -> Void, onCancel: @escaping () -> Void) {
        stopMonitoring()
        self.onRecorded = onRecorded
        self.onCancel = onCancel
        isCompleted = false
        pendingCaptured = nil
        pendingCancel = false
        activeModifierFlags = []
        previewText = Self.defaultPrompt
        isHighlightingPreview = false

        // 临时挂起 macOS 系统 Symbolic HotKeys（如 Spotlight ⌘空格、系统截图、调度中心、⌘Tab 等）
        symbolicHotKeyToken = PushSymbolicHotKeyMode(OptionBits(kHIHotKeyModeAllDisabled))

        if startSessionEventTap() {
            captureHint = "已启用全局热键拦截录制：可直接按下 ⌘空格、⌃⌥⌘4 等已被系统或其他软件占用的快捷键"
            RuntimeLogger.log("SHORTCUT_RECORDER start mode=session_event_tap")
        } else {
            startLocalMonitorFallback()
            captureHint = "提示：尚未授予「辅助功能」权限，系统占用的全局热键可在下方手动点选组合"
            RuntimeLogger.log("SHORTCUT_RECORDER start mode=local_fallback")
        }
    }

    /// 供单元测试直接投递待捕获状态与回调（不安装真实系统 EventTap）。
    func prepareForTesting(onRecorded: @escaping (CustomShortcut) -> Void, onCancel: @escaping () -> Void) {
        stopMonitoring()
        self.onRecorded = onRecorded
        self.onCancel = onCancel
        isCompleted = false
        pendingCaptured = nil
        pendingCancel = false
        activeModifierFlags = []
        previewText = Self.defaultPrompt
        isHighlightingPreview = false
    }

    func stopMonitoring() {
        finishWorkItem?.cancel()
        finishWorkItem = nil

        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            runLoopSource = nil
        }
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
            eventTap = nil
        }
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
            self.localMonitor = nil
        }
        if let token = symbolicHotKeyToken {
            symbolicHotKeyToken = nil
            PopSymbolicHotKeyMode(token)
        }

        activeModifierFlags = []
        pendingCaptured = nil
        pendingCancel = false
    }

    /// 供单元测试直接驱动 CGEvent 捕获逻辑：返回 true 表示事件被拦截吞掉，false 表示放行。
    func processCGEventForTesting(type: CGEventType, event: CGEvent) -> Bool {
        handleTapEvent(type: type, event: event) == nil
    }

    private func startSessionEventTap() -> Bool {
        guard ActionInjector.isAccessibilityTrusted else { return false }
        let mask =
            (CGEventMask(1) << CGEventType.keyDown.rawValue) |
            (CGEventMask(1) << CGEventType.keyUp.rawValue) |
            (CGEventMask(1) << CGEventType.flagsChanged.rawValue)

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, userInfo in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                let recorder = Unmanaged<ShortcutRecorderController>.fromOpaque(userInfo).takeUnretainedValue()
                return recorder.handleTapEvent(type: type, event: event)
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

    private func startLocalMonitorFallback() {
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            guard let self else { return event }
            if event.type == .flagsChanged {
                let flags = CGEventFlags(rawValue: UInt64(event.modifierFlags.rawValue))
                self.updateActiveModifiers(from: flags)
                return nil
            }
            if event.isARepeat {
                return nil
            }
            let eventFlags = CGEventFlags(rawValue: UInt64(event.modifierFlags.rawValue))
                .union(self.activeModifierFlags)
            let primaryMods = eventFlags.intersection(Self.primaryModifiers)
            if event.keyCode == UInt16(kVK_Escape) && primaryMods.isEmpty {
                self.completeCancel()
                return nil
            }
            let fallbackChars = ShortcutKeyCatalog.labelByKeyCode[event.keyCode] == nil
                ? event.charactersIgnoringModifiers
                : nil
            let shortcut = Self.makeShortcut(
                keyCode: event.keyCode,
                flags: eventFlags,
                fallbackCharacters: fallbackChars
            )
            self.previewText = "已捕获：\(shortcut.displayText)"
            self.isHighlightingPreview = true
            self.completeCapture(shortcut)
            return nil
        }
    }

    private func handleTapEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = eventTap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return Unmanaged.passUnretained(event)
        }

        // 放行应用自身注入的合成事件，防止误录
        if event.getIntegerValueField(.eventSourceUserData) == pureRemoteSyntheticEventMarker {
            return Unmanaged.passUnretained(event)
        }

        switch type {
        case .flagsChanged:
            if pendingCaptured != nil || pendingCancel {
                return nil
            }
            updateActiveModifiers(from: event.flags)
            return nil

        case .keyDown:
            if pendingCaptured != nil || pendingCancel {
                return nil
            }
            if event.getIntegerValueField(.keyboardEventAutorepeat) != 0 {
                return nil
            }

            let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
            let combinedFlags = event.flags.union(activeModifierFlags)
            let primaryMods = combinedFlags.intersection(Self.primaryModifiers)

            if keyCode == UInt16(kVK_Escape) && primaryMods.isEmpty {
                pendingCancel = true
                scheduleFallbackFinish { [weak self] in
                    self?.completeCancel()
                }
                return nil
            }

            // 仅对未知键码且处于主线程时读取字符，防止后台线程调用 HIToolbox 输入源 API 断言崩溃
            let fallbackChars: String?
            if ShortcutKeyCatalog.labelByKeyCode[keyCode] == nil && Thread.isMainThread {
                fallbackChars = NSEvent(cgEvent: event)?.charactersIgnoringModifiers
            } else {
                fallbackChars = nil
            }

            let shortcut = Self.makeShortcut(
                keyCode: keyCode,
                flags: combinedFlags,
                fallbackCharacters: fallbackChars
            )
            pendingCaptured = (shortcut, keyCode)
            updatePreview(text: "已捕获：\(shortcut.displayText)", highlighted: true)
            scheduleFallbackFinish { [weak self] in
                self?.completeCapture(shortcut)
            }
            return nil

        case .keyUp:
            let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
            if pendingCancel && keyCode == UInt16(kVK_Escape) {
                finishWorkItem?.cancel()
                finishWorkItem = nil
                DispatchQueue.main.async { [weak self] in
                    self?.completeCancel()
                }
                return nil
            }
            if let pending = pendingCaptured, keyCode == pending.keyCode {
                finishWorkItem?.cancel()
                finishWorkItem = nil
                let shortcut = pending.shortcut
                DispatchQueue.main.async { [weak self] in
                    self?.completeCapture(shortcut)
                }
                return nil
            }
            return nil

        default:
            return Unmanaged.passUnretained(event)
        }
    }

    private func updateActiveModifiers(from flags: CGEventFlags) {
        let filtered = flags.intersection(Self.relevantModifiers)
        activeModifierFlags = filtered
        let parts = Self.modifierSymbols(for: filtered)
        if parts.isEmpty {
            updatePreview(text: Self.defaultPrompt, highlighted: false)
        } else {
            updatePreview(text: "\(parts.joined()) + 请按主键…", highlighted: true)
        }
    }

    private func updatePreview(text: String, highlighted: Bool) {
        if Thread.isMainThread {
            previewText = text
            isHighlightingPreview = highlighted
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.previewText = text
                self?.isHighlightingPreview = highlighted
            }
        }
    }

    private func scheduleFallbackFinish(_ work: @escaping () -> Void) {
        finishWorkItem?.cancel()
        let item = DispatchWorkItem(block: work)
        finishWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + releaseDrainTimeout, execute: item)
    }

    private func completeCapture(_ shortcut: CustomShortcut) {
        guard !isCompleted else { return }
        isCompleted = true
        let callback = onRecorded
        onRecorded = nil
        onCancel = nil
        stopMonitoring()
        callback?(shortcut)
    }

    private func completeCancel() {
        guard !isCompleted else { return }
        isCompleted = true
        let callback = onCancel
        onRecorded = nil
        onCancel = nil
        stopMonitoring()
        callback?()
    }

    private static func modifierSymbols(for flags: CGEventFlags) -> [String] {
        var parts: [String] = []
        if flags.contains(.maskSecondaryFn) { parts.append("🌐") }
        if flags.contains(.maskControl) { parts.append("⌃") }
        if flags.contains(.maskAlternate) { parts.append("⌥") }
        if flags.contains(.maskShift) { parts.append("⇧") }
        if flags.contains(.maskCommand) { parts.append("⌘") }
        return parts
    }

    static func makeShortcut(
        keyCode: UInt16,
        flags: CGEventFlags,
        fallbackCharacters: String? = nil
    ) -> CustomShortcut {
        var cgFlags: CGEventFlags = []
        var parts: [String] = []

        if flags.contains(.maskSecondaryFn) && !ShortcutKeyCatalog.intrinsicFnKeyCodes.contains(keyCode) {
            cgFlags.insert(.maskSecondaryFn)
            parts.append("🌐")
        }
        if flags.contains(.maskControl) {
            cgFlags.insert(.maskControl)
            parts.append("⌃")
        }
        if flags.contains(.maskAlternate) {
            cgFlags.insert(.maskAlternate)
            parts.append("⌥")
        }
        if flags.contains(.maskShift) {
            cgFlags.insert(.maskShift)
            parts.append("⇧")
        }
        if flags.contains(.maskCommand) {
            cgFlags.insert(.maskCommand)
            parts.append("⌘")
        }

        let keyName = ShortcutKeyCatalog.label(for: keyCode, fallbackCharacters: fallbackCharacters)
        parts.append(keyName)
        return CustomShortcut(
            keyCode: keyCode,
            modifiersRawValue: cgFlags.rawValue,
            displayText: parts.joined()
        )
    }
}

struct ShortcutRecorderView: View {
    @ObservedObject var controller: ShortcutRecorderController
    let onRecorded: (CustomShortcut) -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Text("录制自定义快捷键")
                .font(.headline)

            VStack(spacing: 8) {
                Text(controller.previewText)
                    .font(.system(.title3, design: .rounded).weight(.medium))
                    .foregroundStyle(controller.isHighlightingPreview ? Color.accentColor : Color.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 18)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(controller.isHighlightingPreview ? Color.accentColor.opacity(0.10) : Color.primary.opacity(0.06))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(
                                controller.isHighlightingPreview ? Color.accentColor : Color.primary.opacity(0.08),
                                lineWidth: controller.isHighlightingPreview ? 1.5 : 1
                            )
                    )

                if !controller.captureHint.isEmpty {
                    Text(controller.captureHint)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 10) {
                Text("或手动点选组合")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    modifierToggle("⌃", isOn: $controller.manualControl)
                    modifierToggle("⌥", isOn: $controller.manualOption)
                    modifierToggle("⇧", isOn: $controller.manualShift)
                    modifierToggle("⌘", isOn: $controller.manualCommand)
                    modifierToggle("🌐", isOn: $controller.manualFunction)

                    Picker("主键", selection: $controller.manualKeyCode) {
                        ForEach(ShortcutKeyCatalog.categories, id: \.self) { category in
                            Section(category) {
                                ForEach(ShortcutKeyCatalog.itemsByCategory[category] ?? []) { item in
                                    Text(item.label).tag(item.keyCode)
                                }
                            }
                        }
                    }
                    .labelsHidden()
                    .frame(width: 110)

                    Spacer(minLength: 0)

                    Button("使用 \(controller.manualShortcut.displayText)") {
                        controller.commitManualShortcut()
                    }
                    .controlSize(.regular)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack {
                Spacer()
                Button("取消") {
                    controller.stopMonitoring()
                    onCancel()
                }
            }
        }
        .padding(20)
        .frame(width: 440)
        .onAppear {
            controller.startMonitoring(onRecorded: onRecorded, onCancel: onCancel)
        }
        .onDisappear {
            controller.stopMonitoring()
        }
    }

    private func modifierToggle(_ symbol: String, isOn: Binding<Bool>) -> some View {
        Button {
            isOn.wrappedValue.toggle()
        } label: {
            Text(symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(isOn.wrappedValue ? Color.accentColor : Color.primary)
                .frame(width: 30, height: 26)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(isOn.wrappedValue ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.06))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(
                            isOn.wrappedValue ? Color.accentColor.opacity(0.75) : Color.primary.opacity(0.10),
                            lineWidth: 1
                        )
                )
        }
        .buttonStyle(.plain)
    }
}
