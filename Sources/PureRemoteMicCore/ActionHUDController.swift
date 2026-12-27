import AppKit
import Combine
import SwiftUI

struct ActionHUDPayload: Equatable {
    let symbolName: String
    let title: String
    let subtitle: String?
}

enum ActionHUDFormatter {
    static func payload(
        for button: RemoteButton,
        trigger: ButtonTrigger,
        action: ButtonAction
    ) -> ActionHUDPayload? {
        guard action != .none else { return nil }

        let symbol: String
        switch action {
        case .launchApp:
            symbol = "app.badge"
        case .customShortcut:
            symbol = "keyboard"
        default:
            symbol = button.systemImage
        }

        let subtitle: String
        if trigger == .singleClick {
            subtitle = button.displayName
        } else {
            subtitle = "\(button.displayName) · \(trigger.displayName)"
        }

        return ActionHUDPayload(
            symbolName: symbol,
            title: action.displayName,
            subtitle: subtitle
        )
    }
}

@MainActor
private final class ActionHUDModel: ObservableObject {
    @Published var symbolName = ""
    @Published var title = ""
    @Published var subtitle: String?
}

private final class ActionHUDPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 220, height: 52),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        level = .statusBar
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
    }
}

private struct ActionHUDView: View {
    @ObservedObject var model: ActionHUDModel

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: model.symbolName)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 22)

            VStack(alignment: .leading, spacing: 1) {
                Text(model.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                if let subtitle = model.subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(
            Capsule()
                .fill(.ultraThinMaterial)
                .overlay(
                    Capsule()
                        .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.8)
                )
        )
        .fixedSize()
    }
}

@MainActor
final class ActionHUDController {
    private let hudModel = ActionHUDModel()
    private var panel: ActionHUDPanel?
    private var hostingView: NSHostingView<ActionHUDView>?
    private var hideWorkItem: DispatchWorkItem?
    private var generation: UInt64 = 0

    func show(_ payload: ActionHUDPayload, duration: TimeInterval = 0.85) {
        let (panel, hostingView) = ensurePanel()

        hudModel.symbolName = payload.symbolName
        hudModel.title = payload.title
        hudModel.subtitle = payload.subtitle

        hostingView.layoutSubtreeIfNeeded()
        let size = hostingView.fittingSize
        let width = max(120, ceil(size.width))
        let height = max(44, ceil(size.height))

        let screen = Self.targetScreen()
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let originX = floor(visible.midX - width / 2)
        let originY = floor(visible.minY + 72)

        panel.setFrame(NSRect(x: originX, y: originY, width: width, height: height), display: true)

        hideWorkItem?.cancel()
        generation &+= 1
        let currentGeneration = generation

        panel.alphaValue = 1
        panel.orderFrontRegardless()

        let workItem = DispatchWorkItem { [weak self] in
            guard let self, self.generation == currentGeneration, let panel = self.panel else { return }
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.22
                panel.animator().alphaValue = 0
            }, completionHandler: { [weak self] in
                Task { @MainActor in
                    guard let self, self.generation == currentGeneration else { return }
                    self.panel?.orderOut(nil)
                }
            })
        }
        hideWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: workItem)
    }

    func hideImmediately() {
        hideWorkItem?.cancel()
        hideWorkItem = nil
        generation &+= 1
        panel?.orderOut(nil)
    }

    private func ensurePanel() -> (ActionHUDPanel, NSHostingView<ActionHUDView>) {
        if let panel, let hostingView {
            return (panel, hostingView)
        }
        let newPanel = ActionHUDPanel()
        let newHosting = NSHostingView(rootView: ActionHUDView(model: hudModel))
        newPanel.contentView = newHosting
        panel = newPanel
        hostingView = newHosting
        return (newPanel, newHosting)
    }

    private static func targetScreen() -> NSScreen? {
        let mouseLocation = NSEvent.mouseLocation
        return NSScreen.screens.first(where: { NSMouseInRect(mouseLocation, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
    }
}
