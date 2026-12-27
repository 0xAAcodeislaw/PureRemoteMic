import CoreGraphics
import Foundation
import IOKit.hidsystem

enum RemoteButton: String, CaseIterable, Codable, Identifiable {
    case power
    case up
    case left
    case ok
    case right
    case down
    case back
    case volumeUp = "volume_up"
    case home
    case volumeDown = "volume_down"
    case menu
    case tv

    var id: String { rawValue }

    var hidUsage: UInt16 {
        switch self {
        case .power: return 0x66
        case .up: return 0x52
        case .left: return 0x50
        case .ok: return 0x28
        case .right: return 0x4F
        case .down: return 0x51
        case .back: return 0xF1
        case .volumeUp: return 0x80
        case .home: return 0x4A
        case .volumeDown: return 0x81
        case .menu: return 0x65
        case .tv: return 0x35
        }
    }

    var displayName: String {
        switch self {
        case .power: return "电源键"
        case .up: return "上键"
        case .left: return "左键"
        case .ok: return "确定键"
        case .right: return "右键"
        case .down: return "下键"
        case .back: return "返回键"
        case .volumeUp: return "音量 +"
        case .home: return "主页键"
        case .volumeDown: return "音量 -"
        case .menu: return "菜单键"
        case .tv: return "TV 键"
        }
    }

    var systemImage: String {
        switch self {
        case .power: return "power"
        case .up: return "chevron.up"
        case .left: return "chevron.left"
        case .ok: return "circle.circle"
        case .right: return "chevron.right"
        case .down: return "chevron.down"
        case .back: return "arrow.uturn.backward"
        case .volumeUp: return "speaker.plus"
        case .home: return "house"
        case .volumeDown: return "speaker.minus"
        case .menu: return "line.3.horizontal"
        case .tv: return "tv"
        }
    }

    /// 遥控器原生发送的系统事件，用于 EventTap 精准拦截泄漏（尤其是 TV 键）。
    var nativeEvents: Set<RemoteNativeEvent> {
        switch self {
        case .ok: return [.keyboard(keyCode: 36)]
        case .tv: return [.keyboard(keyCode: 10), .keyboard(keyCode: 50)]
        case .home: return [.keyboard(keyCode: 115)]
        case .right: return [.keyboard(keyCode: 124)]
        case .left: return [.keyboard(keyCode: 123)]
        case .down: return [.keyboard(keyCode: 125)]
        case .up: return [.keyboard(keyCode: 126)]
        case .menu: return [.keyboard(keyCode: 110)]
        case .power: return [.keyboard(keyCode: 90)]
        case .volumeUp: return [.systemKey(type: 0)]
        case .volumeDown: return [.systemKey(type: 1)]
        case .back: return []
        }
    }

    static let usageMap: [UInt16: RemoteButton] = Dictionary(
        uniqueKeysWithValues: allCases.map { ($0.hidUsage, $0) }
    )

    static let leftColumn: [RemoteButton] = [.power, .up, .left, .back, .home, .menu]
    static let rightColumn: [RemoteButton] = [.right, .ok, .down, .volumeUp, .volumeDown, .tv]
}

enum RemoteNativeEvent: Hashable {
    case keyboard(keyCode: UInt16)
    case systemKey(type: Int32)
}

enum ButtonTrigger: String, CaseIterable, Codable, Identifiable {
    case singleClick
    case doubleClick
    case longPress

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .singleClick: return "单击"
        case .doubleClick: return "双击"
        case .longPress: return "长按"
        }
    }
}

enum VoiceKeyMode: String, Codable, CaseIterable, Identifiable {
    case function = "fn"
    case leftCommand = "left_command"
    case rightCommand = "right_command"
    case leftOption = "left_option"
    case rightOption = "right_option"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .function: return "Fn / 地球键"
        case .leftCommand: return "左 Command"
        case .rightCommand: return "右 Command"
        case .leftOption: return "左 Option"
        case .rightOption: return "右 Option"
        }
    }

    var keyCode: CGKeyCode {
        switch self {
        case .function: return 63
        case .leftCommand: return 55
        case .rightCommand: return 54
        case .leftOption: return 58
        case .rightOption: return 61
        }
    }

    var eventFlags: CGEventFlags {
        switch self {
        case .function:
            return .maskSecondaryFn
        case .leftCommand:
            return [.maskCommand, CGEventFlags(rawValue: UInt64(NX_DEVICELCMDKEYMASK))]
        case .rightCommand:
            return [.maskCommand, CGEventFlags(rawValue: UInt64(NX_DEVICERCMDKEYMASK))]
        case .leftOption:
            return [.maskAlternate, CGEventFlags(rawValue: UInt64(NX_DEVICELALTKEYMASK))]
        case .rightOption:
            return [.maskAlternate, CGEventFlags(rawValue: UInt64(NX_DEVICERALTKEYMASK))]
        }
    }
}

enum VoiceTriggerStyle: String, Codable, CaseIterable, Identifiable {
    case holdToTalk = "hold"
    case tapToToggle = "tap"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .holdToTalk: return "按住说话"
        case .tapToToggle: return "点按开关"
        }
    }
}

struct CustomShortcut: Codable, Equatable, Hashable {
    let keyCode: UInt16
    let modifiersRawValue: UInt64
    let displayText: String
}

struct AppLaunchTarget: Codable, Equatable, Hashable {
    let bundleIdentifier: String?
    let bundlePath: String
    let displayName: String

    static func fromAppURL(_ url: URL) -> AppLaunchTarget {
        let bundle = Bundle(url: url)
        let bundleID = bundle?.bundleIdentifier
        let rawDisplay = FileManager.default.displayName(atPath: url.path)
        let trimmedDisplay = rawDisplay.hasSuffix(".app")
            ? String(rawDisplay.dropLast(4))
            : rawDisplay
        let infoName = (bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String)
        let fallbackName = url.deletingPathExtension().lastPathComponent
        let finalName = [trimmedDisplay, infoName ?? "", fallbackName]
            .first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
            ?? fallbackName

        return AppLaunchTarget(
            bundleIdentifier: bundleID,
            bundlePath: url.path,
            displayName: finalName
        )
    }
}

enum ButtonActionCategory: String, CaseIterable, Identifiable {
    case common = "常用键"
    case media = "媒体与音量"
    case system = "系统与窗口"
    case editing = "编辑与浏览"

    var id: String { rawValue }

    var actions: [ButtonAction] {
        switch self {
        case .common:
            return [
                .escape, .returnKey, .commandReturn, .controlReturn, .shiftReturn,
                .deleteBackward, .space, .tab,
                .arrowUp, .arrowDown, .arrowLeft, .arrowRight, .contextMenu,
            ]
        case .media:
            return [
                .volumeUp, .volumeDown, .volumeMute,
                .playPause, .nextTrack, .previousTrack,
            ]
        case .system:
            return [
                .showDesktop, .switchApp, .missionControl,
                .minimizeWindow, .toggleFullScreen, .lockScreen, .screenshot,
            ]
        case .editing:
            return [
                .copy, .paste, .cut, .undo, .redo, .selectAll,
                .refresh, .newTab, .closeTab, .previousTab, .nextTab,
                .scrollUp, .scrollDown,
            ]
        }
    }
}

enum ButtonAction: Codable, Equatable, Hashable {
    case none
    // 常用键
    case escape
    case returnKey
    case commandReturn
    case controlReturn
    case shiftReturn
    case deleteBackward
    case space
    case tab
    case arrowUp
    case arrowDown
    case arrowLeft
    case arrowRight
    case contextMenu
    // 媒体与音量
    case volumeUp
    case volumeDown
    case volumeMute
    case playPause
    case nextTrack
    case previousTrack
    // 系统与窗口
    case showDesktop
    case switchApp
    case missionControl
    case minimizeWindow
    case toggleFullScreen
    case lockScreen
    case screenshot
    // 编辑与浏览
    case copy
    case paste
    case cut
    case undo
    case redo
    case selectAll
    case refresh
    case newTab
    case closeTab
    case previousTab
    case nextTab
    case scrollUp
    case scrollDown
    // 自定义快捷键
    case customShortcut(CustomShortcut)
    // 打开 / 切换指定 App
    case launchApp(AppLaunchTarget)

    var displayName: String {
        switch self {
        case .none: return "无动作"
        case .escape: return "Esc"
        case .returnKey: return "回车 (↩)"
        case .commandReturn: return "发送 (⌘↩)"
        case .controlReturn: return "发送 (⌃↩)"
        case .shiftReturn: return "换行 (⇧↩)"
        case .deleteBackward: return "退格"
        case .space: return "空格"
        case .tab: return "Tab"
        case .arrowUp: return "↑"
        case .arrowDown: return "↓"
        case .arrowLeft: return "←"
        case .arrowRight: return "→"
        case .contextMenu: return "上下文菜单"
        case .volumeUp: return "增大音量"
        case .volumeDown: return "减小音量"
        case .volumeMute: return "静音"
        case .playPause: return "播放 / 暂停"
        case .nextTrack: return "下一曲"
        case .previousTrack: return "上一曲"
        case .showDesktop: return "显示桌面"
        case .switchApp: return "切换 App"
        case .missionControl: return "调度中心"
        case .minimizeWindow: return "最小化窗口"
        case .toggleFullScreen: return "切换全屏"
        case .lockScreen: return "锁屏"
        case .screenshot: return "区域截图"
        case .copy: return "复制 (⌘C)"
        case .paste: return "粘贴 (⌘V)"
        case .cut: return "剪切 (⌘X)"
        case .undo: return "撤销 (⌘Z)"
        case .redo: return "重做 (⇧⌘Z)"
        case .selectAll: return "全选 (⌘A)"
        case .refresh: return "刷新 (⌘R)"
        case .newTab: return "新标签页 (⌘T)"
        case .closeTab: return "关闭标签页 (⌘W)"
        case .previousTab: return "上一标签页"
        case .nextTab: return "下一标签页"
        case .scrollUp: return "向上滚动"
        case .scrollDown: return "向下滚动"
        case .customShortcut(let shortcut): return shortcut.displayText
        case .launchApp(let target): return "打开 \(target.displayName)"
        }
    }

    var isRepeatable: Bool {
        switch self {
        case .arrowUp, .arrowDown, .arrowLeft, .arrowRight,
             .deleteBackward, .space, .tab,
             .volumeUp, .volumeDown,
             .scrollUp, .scrollDown:
            return true
        default:
            return false
        }
    }
}

struct ButtonConfig: Codable, Equatable {
    var singleClick: ButtonAction
    var doubleClick: ButtonAction
    var longPress: ButtonAction
    var repeatOnHold: Bool

    init(
        singleClick: ButtonAction = .none,
        doubleClick: ButtonAction = .none,
        longPress: ButtonAction = .none,
        repeatOnHold: Bool = false
    ) {
        self.singleClick = singleClick
        self.doubleClick = doubleClick
        self.longPress = longPress
        self.repeatOnHold = repeatOnHold
    }

    func action(for trigger: ButtonTrigger) -> ButtonAction {
        switch trigger {
        case .singleClick: return singleClick
        case .doubleClick: return doubleClick
        case .longPress: return longPress
        }
    }

    mutating func setAction(_ action: ButtonAction, for trigger: ButtonTrigger) {
        switch trigger {
        case .singleClick: singleClick = action
        case .doubleClick: doubleClick = action
        case .longPress: longPress = action
        }
    }
}

let defaultButtonConfigs: [RemoteButton: ButtonConfig] = [
    .power: ButtonConfig(singleClick: .escape),
    .up: ButtonConfig(singleClick: .arrowUp, repeatOnHold: true),
    .down: ButtonConfig(singleClick: .arrowDown, repeatOnHold: true),
    .left: ButtonConfig(singleClick: .arrowLeft, repeatOnHold: true),
    .right: ButtonConfig(singleClick: .arrowRight, repeatOnHold: true),
    .ok: ButtonConfig(singleClick: .returnKey),
    .back: ButtonConfig(singleClick: .deleteBackward, repeatOnHold: true),
    .home: ButtonConfig(singleClick: .showDesktop),
    .menu: ButtonConfig(singleClick: .contextMenu),
    .volumeUp: ButtonConfig(singleClick: .volumeUp, repeatOnHold: true),
    .volumeDown: ButtonConfig(singleClick: .volumeDown, repeatOnHold: true),
    .tv: ButtonConfig(singleClick: .switchApp),
]
