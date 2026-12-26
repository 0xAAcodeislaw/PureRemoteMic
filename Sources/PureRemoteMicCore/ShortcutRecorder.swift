import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI

final class ShortcutRecorderController: ObservableObject {
    @Published var previewText = "请按下快捷键组合…（Esc 取消）"
    private var monitor: Any?

    func startMonitoring(onRecorded: @escaping (CustomShortcut) -> Void, onCancel: @escaping () -> Void) {
        stopMonitoring()
        previewText = "请按下快捷键组合…（Esc 取消）"
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 && event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty {
                self?.stopMonitoring()
                onCancel()
                return nil
            }
            let shortcut = Self.makeShortcut(from: event)
            self?.previewText = shortcut.displayText
            self?.stopMonitoring()
            onRecorded(shortcut)
            return nil
        }
    }

    func stopMonitoring() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }

    private static func makeShortcut(from event: NSEvent) -> CustomShortcut {
        let relevant: NSEvent.ModifierFlags = [.control, .option, .shift, .command]
        let flags = event.modifierFlags.intersection(relevant)

        var cgFlags: CGEventFlags = []
        var parts: [String] = []
        if flags.contains(.control) {
            cgFlags.insert(.maskControl)
            parts.append("⌃")
        }
        if flags.contains(.option) {
            cgFlags.insert(.maskAlternate)
            parts.append("⌥")
        }
        if flags.contains(.shift) {
            cgFlags.insert(.maskShift)
            parts.append("⇧")
        }
        if flags.contains(.command) {
            cgFlags.insert(.maskCommand)
            parts.append("⌘")
        }

        let keyName = readableKeyName(keyCode: event.keyCode, characters: event.charactersIgnoringModifiers)
        parts.append(keyName)
        return CustomShortcut(
            keyCode: event.keyCode,
            modifiersRawValue: cgFlags.rawValue,
            displayText: parts.joined()
        )
    }

    private static func readableKeyName(keyCode: UInt16, characters: String?) -> String {
        switch Int(keyCode) {
        case kVK_Return: return "↩"
        case kVK_Tab: return "⇥"
        case kVK_Space: return "空格"
        case kVK_Delete: return "⌫"
        case kVK_ForwardDelete: return "⌦"
        case kVK_Escape: return "Esc"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_F1: return "F1"
        case kVK_F2: return "F2"
        case kVK_F3: return "F3"
        case kVK_F4: return "F4"
        case kVK_F5: return "F5"
        case kVK_F6: return "F6"
        case kVK_F7: return "F7"
        case kVK_F8: return "F8"
        case kVK_F9: return "F9"
        case kVK_F10: return "F10"
        case kVK_F11: return "F11"
        case kVK_F12: return "F12"
        default:
            if let chars = characters?.uppercased(), !chars.isEmpty {
                return chars
            }
            return "Key(\(keyCode))"
        }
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

            Text(controller.previewText)
                .font(.system(.title3, design: .rounded).weight(.medium))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 20)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.06)))

            HStack {
                Button("取消") {
                    controller.stopMonitoring()
                    onCancel()
                }
                .keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 320)
        .onAppear {
            controller.startMonitoring(onRecorded: onRecorded, onCancel: onCancel)
        }
        .onDisappear {
            controller.stopMonitoring()
        }
    }
}
