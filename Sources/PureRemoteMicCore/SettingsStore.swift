import AppKit
import Foundation

public enum AppAppearance: String, Codable, CaseIterable, Identifiable {
    case system
    case light
    case dark

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }

    public var systemImage: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max"
        case .dark: return "moon"
        }
    }

    public var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}

struct AppSettings: Codable, Equatable {
    static let currentVersion = 2
    static let defaultGainPercent: Double = 400
    static let maxGainPercent: Double = 800

    var settingsVersion: Int = AppSettings.currentVersion
    var customMappingEnabled: Bool = true
    var selectedOutputDeviceUID: String = ""
    var outputGainPercent: Double = AppSettings.defaultGainPercent
    var autoSwitchDefaultInput: Bool = true
    var fallbackInputDeviceUID: String? = nil
    var appearance: AppAppearance = .system
    var showActionHUD: Bool = true
    var voiceKeyMode: VoiceKeyMode = .function
    var voiceTriggerStyle: VoiceTriggerStyle = .holdToTalk
    var lastPeripheralUUID: String? = nil
    var buttonConfigs: [RemoteButton: ButtonConfig] = defaultButtonConfigs

    static let defaults = AppSettings()

    init(
        settingsVersion: Int = AppSettings.currentVersion,
        customMappingEnabled: Bool = true,
        selectedOutputDeviceUID: String = "",
        outputGainPercent: Double = AppSettings.defaultGainPercent,
        autoSwitchDefaultInput: Bool = true,
        fallbackInputDeviceUID: String? = nil,
        appearance: AppAppearance = .system,
        showActionHUD: Bool = true,
        voiceKeyMode: VoiceKeyMode = .function,
        voiceTriggerStyle: VoiceTriggerStyle = .holdToTalk,
        lastPeripheralUUID: String? = nil,
        buttonConfigs: [RemoteButton: ButtonConfig] = defaultButtonConfigs
    ) {
        self.settingsVersion = settingsVersion
        self.customMappingEnabled = customMappingEnabled
        self.selectedOutputDeviceUID = selectedOutputDeviceUID
        self.outputGainPercent = outputGainPercent
        self.autoSwitchDefaultInput = autoSwitchDefaultInput
        self.fallbackInputDeviceUID = fallbackInputDeviceUID
        self.appearance = appearance
        self.showActionHUD = showActionHUD
        self.voiceKeyMode = voiceKeyMode
        self.voiceTriggerStyle = voiceTriggerStyle
        self.lastPeripheralUUID = lastPeripheralUUID
        self.buttonConfigs = buttonConfigs
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedVersion = try container.decodeIfPresent(Int.self, forKey: .settingsVersion) ?? 1
        self.settingsVersion = decodedVersion
        self.customMappingEnabled = try container.decodeIfPresent(Bool.self, forKey: .customMappingEnabled) ?? true
        self.selectedOutputDeviceUID = try container.decodeIfPresent(String.self, forKey: .selectedOutputDeviceUID) ?? ""
        self.outputGainPercent = try container.decodeIfPresent(Double.self, forKey: .outputGainPercent) ?? AppSettings.defaultGainPercent
        self.autoSwitchDefaultInput = try container.decodeIfPresent(Bool.self, forKey: .autoSwitchDefaultInput) ?? true
        self.fallbackInputDeviceUID = try container.decodeIfPresent(String.self, forKey: .fallbackInputDeviceUID)
        self.appearance = try container.decodeIfPresent(AppAppearance.self, forKey: .appearance) ?? .system
        self.showActionHUD = try container.decodeIfPresent(Bool.self, forKey: .showActionHUD) ?? true
        self.voiceKeyMode = try container.decodeIfPresent(VoiceKeyMode.self, forKey: .voiceKeyMode) ?? .function
        self.voiceTriggerStyle = try container.decodeIfPresent(VoiceTriggerStyle.self, forKey: .voiceTriggerStyle) ?? .holdToTalk
        self.lastPeripheralUUID = try container.decodeIfPresent(String.self, forKey: .lastPeripheralUUID)
        self.buttonConfigs = try container.decodeIfPresent([RemoteButton: ButtonConfig].self, forKey: .buttonConfigs) ?? defaultButtonConfigs
    }

    func config(for button: RemoteButton) -> ButtonConfig {
        buttonConfigs[button] ?? defaultButtonConfigs[button] ?? ButtonConfig()
    }

    mutating func setConfig(_ config: ButtonConfig, for button: RemoteButton) {
        buttonConfigs[button] = config
    }
}

struct SettingsBackupEnvelope: Codable, Equatable {
    static let currentSchemaVersion = 1

    let schemaVersion: Int
    let appVersion: String
    let exportedAt: Date
    let settings: AppSettings
}

enum SettingsBackupError: LocalizedError, Equatable {
    case invalidFormat

    var errorDescription: String? {
        switch self {
        case .invalidFormat:
            return "所选文件不是有效的 PureRemoteMic 配置文件（JSON 格式不匹配）。"
        }
    }
}

final class SettingsStore {
    static let storageKey = "pureremotemic.settings.v1"

    private let defaults: UserDefaults
    private let key: String

    init(defaults: UserDefaults = .standard, key: String = SettingsStore.storageKey) {
        self.defaults = defaults
        self.key = key
    }

    func load() -> AppSettings {
        guard let data = defaults.data(forKey: key),
              let decoded = try? JSONDecoder().decode(AppSettings.self, from: data)
        else {
            return .defaults
        }
        let (settings, needsSave) = Self.normalize(decoded)
        if needsSave {
            save(settings)
        }
        return settings
    }

    func save(_ settings: AppSettings) {
        guard let data = try? JSONEncoder().encode(settings) else { return }
        defaults.set(data, forKey: key)
    }

    func resetToDefaults() -> AppSettings {
        let fresh = AppSettings.defaults
        save(fresh)
        return fresh
    }

    func encodeBackup(
        settings: AppSettings,
        appVersion: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0",
        exportedAt: Date = Date()
    ) throws -> Data {
        var sanitized = settings
        // 剥离本机设备标识，避免跨机分享/备份时带出隐私 UUID
        sanitized.lastPeripheralUUID = nil
        sanitized.fallbackInputDeviceUID = nil

        let envelope = SettingsBackupEnvelope(
            schemaVersion: SettingsBackupEnvelope.currentSchemaVersion,
            appVersion: appVersion,
            exportedAt: exportedAt,
            settings: sanitized
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(envelope)
    }

    func decodeBackup(data: Data, preserving currentSettings: AppSettings) throws -> AppSettings {
        let envelopeDecoder = JSONDecoder()
        envelopeDecoder.dateDecodingStrategy = .iso8601

        let decodedSettings: AppSettings
        if let envelope = try? envelopeDecoder.decode(SettingsBackupEnvelope.self, from: data) {
            decodedSettings = envelope.settings
        } else if let raw = try? JSONDecoder().decode(AppSettings.self, from: data) {
            decodedSettings = raw
        } else {
            throw SettingsBackupError.invalidFormat
        }

        var (normalized, _) = Self.normalize(decodedSettings)
        // 保留当前 Mac 的蓝牙记忆与音频回退设备
        normalized.lastPeripheralUUID = currentSettings.lastPeripheralUUID
        normalized.fallbackInputDeviceUID = currentSettings.fallbackInputDeviceUID
        return normalized
    }

    private static func normalize(_ decoded: AppSettings) -> (AppSettings, Bool) {
        var settings = decoded
        var needsSave = false

        // 从旧版 v1 配置迁移：旧版默认 100% 音量对小米遥控器偏小，自动提升到推荐 400%
        if settings.settingsVersion < AppSettings.currentVersion {
            if settings.outputGainPercent == 100 {
                settings.outputGainPercent = AppSettings.defaultGainPercent
            }
            settings.settingsVersion = AppSettings.currentVersion
            needsSave = true
        }

        // 补齐新增按键的默认配置，保持升级兼容
        for button in RemoteButton.allCases where settings.buttonConfigs[button] == nil {
            settings.buttonConfigs[button] = defaultButtonConfigs[button] ?? ButtonConfig()
            needsSave = true
        }
        let clampedGain = min(AppSettings.maxGainPercent, max(0, settings.outputGainPercent))
        if clampedGain != settings.outputGainPercent {
            settings.outputGainPercent = clampedGain
            needsSave = true
        }

        return (settings, needsSave)
    }
}
