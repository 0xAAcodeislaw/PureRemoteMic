import SwiftUI

/// 矢量绘制的小米蓝牙遥控器 2 Pro 示意图，支持实时显示按下的物理按键与收音状态。
struct RemoteVisualView: View {
    let activeButtons: Set<RemoteButton>
    let isVoiceStreaming: Bool
    let selectedButton: RemoteButton?
    let onSelectButton: (RemoteButton) -> Void

    var body: some View {
        ZStack {
            // 金属拉丝机身
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(white: 0.84),
                            Color(white: 0.72),
                            Color(white: 0.64),
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.45), lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.28), radius: 14, y: 8)

            VStack(spacing: 14) {
                // 顶部：电源 + 语音
                HStack(spacing: 24) {
                    roundIconButton(button: .power, symbol: "power", size: 28)
                    voiceButton
                }
                .padding(.top, 20)

                // 方向圆盘 + OK
                dpadCluster

                // 下方双列圆键
                HStack(spacing: 14) {
                    VStack(spacing: 10) {
                        roundIconButton(button: .back, symbol: "chevron.left", size: 32, dark: true)
                        roundIconButton(button: .home, symbol: "house", size: 32, dark: true)
                        roundIconButton(button: .menu, symbol: "line.3.horizontal", size: 32, dark: true)
                    }
                    VStack(spacing: 10) {
                        volumePill
                        roundIconButton(button: .tv, label: "TV", size: 32, dark: true)
                    }
                }

                Spacer(minLength: 10)
            }
            .padding(.horizontal, 12)
        }
        .frame(width: 118, height: 392)
    }

    private var voiceButton: some View {
        let active = isVoiceStreaming
        return ZStack {
            Circle()
                .fill(active ? Color.accentColor : Color(white: 0.82))
                .frame(width: 28, height: 28)
                .shadow(color: active ? Color.accentColor.opacity(0.6) : .black.opacity(0.22), radius: active ? 6 : 2, y: 1)
            Image(systemName: active ? "mic.fill" : "mic")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(active ? .white : Color(white: 0.22))
        }
    }

    private var dpadCluster: some View {
        ZStack {
            Circle()
                .fill(Color(white: 0.16))
                .frame(width: 90, height: 90)
                .shadow(color: .black.opacity(0.32), radius: 4, y: 2)

            // 方向热点
            VStack(spacing: 0) {
                dpadArrow(.up, symbol: "chevron.up")
                Spacer()
                dpadArrow(.down, symbol: "chevron.down")
            }
            .frame(height: 82)

            HStack(spacing: 0) {
                dpadArrow(.left, symbol: "chevron.left")
                Spacer()
                dpadArrow(.right, symbol: "chevron.right")
            }
            .frame(width: 82)

            // 中心确定键
            Button {
                onSelectButton(.ok)
            } label: {
                Circle()
                    .fill(buttonFill(.ok, defaultColor: Color(white: 0.23)))
                    .frame(width: 38, height: 38)
                    .overlay(
                        Circle().strokeBorder(highlightStroke(.ok), lineWidth: isHighlighted(.ok) ? 2 : 0.7)
                    )
            }
            .buttonStyle(.plain)
        }
        .frame(width: 90, height: 90)
    }

    private func dpadArrow(_ button: RemoteButton, symbol: String) -> some View {
        Button {
            onSelectButton(button)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(isHighlighted(button) ? Color.accentColor : Color.white.opacity(0.45))
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var volumePill: some View {
        VStack(spacing: 0) {
            Button {
                onSelectButton(.volumeUp)
            } label: {
                Text("+")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(isHighlighted(.volumeUp) ? Color.accentColor : .white.opacity(0.88))
                    .frame(width: 32, height: 37)
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(activeButtons.contains(.volumeUp) ? Color.accentColor.opacity(0.28) : Color.clear)
                    )
            }
            .buttonStyle(.plain)

            Button {
                onSelectButton(.volumeDown)
            } label: {
                Text("−")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(isHighlighted(.volumeDown) ? Color.accentColor : .white.opacity(0.88))
                    .frame(width: 32, height: 37)
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(activeButtons.contains(.volumeDown) ? Color.accentColor.opacity(0.28) : Color.clear)
                    )
            }
            .buttonStyle(.plain)
        }
        .background(
            Capsule()
                .fill(Color(white: 0.16))
        )
        .overlay(
            Capsule()
                .strokeBorder(
                    (isHighlighted(.volumeUp) || isHighlighted(.volumeDown)) ? Color.accentColor : Color.white.opacity(0.12),
                    lineWidth: (isHighlighted(.volumeUp) || isHighlighted(.volumeDown)) ? 1.5 : 0.6
                )
        )
        .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
    }

    private func roundIconButton(
        button: RemoteButton,
        symbol: String? = nil,
        label: String? = nil,
        size: CGFloat,
        dark: Bool = false
    ) -> some View {
        let baseColor = dark ? Color(white: 0.16) : Color(white: 0.82)
        let fgColor = isHighlighted(button) ? Color.white : (dark ? Color.white.opacity(0.88) : Color(white: 0.22))
        return Button {
            onSelectButton(button)
        } label: {
            ZStack {
                Circle()
                    .fill(buttonFill(button, defaultColor: baseColor))
                    .frame(width: size, height: size)
                    .overlay(
                        Circle().strokeBorder(highlightStroke(button), lineWidth: isHighlighted(button) ? 1.8 : 0.6)
                    )
                    .shadow(color: .black.opacity(0.22), radius: 2, y: 1)

                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: dark ? 12 : 11, weight: .semibold))
                        .foregroundStyle(fgColor)
                } else if let label {
                    Text(label)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(fgColor)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func isHighlighted(_ button: RemoteButton) -> Bool {
        activeButtons.contains(button) || selectedButton == button
    }

    private func buttonFill(_ button: RemoteButton, defaultColor: Color) -> Color {
        if activeButtons.contains(button) {
            return .accentColor
        }
        return defaultColor
    }

    private func highlightStroke(_ button: RemoteButton) -> Color {
        isHighlighted(button) ? Color.accentColor : Color.white.opacity(0.18)
    }
}
