import Foundation

struct AppSettings: Codable, Equatable {
    var customMappingEnabled: Bool = true
    var selectedOutputDeviceUID: String = ""
    var outputGainPercent: Double = 100
    var voiceKeyMode: VoiceKeyMode = .function
    var voiceTriggerStyle: VoiceTriggerStyle = .holdToTalk
    var lastPeripheralUUID: String? = nil
    var buttonConfigs: [RemoteButton: ButtonConfig] = defaultButtonConfigs

    static let defaults = AppSettings()

    func config(for button: RemoteButton) -> ButtonConfig {
        buttonConfigs[button] ?? defaultButtonConfigs[button] ?? ButtonConfig()
    }

    mutating func setConfig(_ config: ButtonConfig, for button: RemoteButton) {
        buttonConfigs[button] = config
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
        var settings = decoded
        // 补齐新增按键的默认配置，保持升级兼容
        for button in RemoteButton.allCases where settings.buttonConfigs[button] == nil {
            settings.buttonConfigs[button] = defaultButtonConfigs[button] ?? ButtonConfig()
        }
        settings.outputGainPercent = min(500, max(0, settings.outputGainPercent))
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
}
