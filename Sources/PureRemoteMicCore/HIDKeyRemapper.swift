import Darwin
import Foundation
import IOKit.hid
import IOKit.hidsystem

struct HIDUsageMapping: Equatable, Codable {
    static let sourceKey = "HIDKeyboardModifierMappingSrc"
    static let destinationKey = "HIDKeyboardModifierMappingDst"

    let source: UInt64
    let destination: UInt64

    init(source: UInt64, destination: UInt64) {
        self.source = source
        self.destination = destination
    }

    init?(property: [String: NSNumber]) {
        guard let src = property[Self.sourceKey],
              let dst = property[Self.destinationKey]
        else { return nil }
        self.source = src.uint64Value
        self.destination = dst.uint64Value
    }

    var property: [String: NSNumber] {
        [
            Self.sourceKey: NSNumber(value: source),
            Self.destinationKey: NSNumber(value: destination),
        ]
    }
}

struct HIDMappingService {
    let registryID: UInt64?
    let readMappings: () -> [HIDUsageMapping]
    let setMappings: ([HIDUsageMapping]) -> Bool
}

enum HIDKeyRemappingPolicy {
    static let vendorID = 0x2717
    static let productID = 0x32B8

    /// 小米 RC001/RC003 语音键：F5 (page 7, usage 0x3E)
    static let voiceSource: UInt64 = 0x0000_0007_0000_003E
    /// Apple Fn / Globe (page 0xFF, usage 3)
    static let fnDestination: UInt64 = 0x0000_00FF_0000_0003
    /// 小米电源键 (page 7, usage 0x66) -> F20 (0x6F) 用于关闭自定义映射时防止误休眠
    static let powerSource: UInt64 = 0x0000_0007_0000_0066
    static let safeF20Destination: UInt64 = 0x0000_0007_0000_006F

    /// 重要：TV 键 (0x35) 是标点源键，绝不能写入内核 UserKeyMapping，
    /// 否则部分 macOS 版本会静默丢弃整张表。TV 键改由 CGEventTap 拦截。
    static let neutralizedOrdinarySources: [UInt64] = [
        0x28, 0x4A, 0x4F, 0x50, 0x51, 0x52, 0x65, 0x66, 0x80, 0x81,
    ].map { UInt64(7) << 32 | $0 }

    static let allManagedSources: Set<UInt64> = {
        var set = Set(neutralizedOrdinarySources)
        set.insert(voiceSource)
        set.insert(powerSource)
        return set
    }()

    static func desiredMappings(
        existing: [HIDUsageMapping],
        customMappingEnabled: Bool,
        useHardwareFn: Bool
    ) -> [HIDUsageMapping] {
        var result = existing.filter { !allManagedSources.contains($0.source) }

        // 语音键
        let voiceDest: UInt64 = useHardwareFn ? fnDestination : 0
        result.append(HIDUsageMapping(source: voiceSource, destination: voiceDest))

        if customMappingEnabled {
            // 普通键中和，避免系统原生动作与自定义动作重复触发
            for source in neutralizedOrdinarySources {
                result.append(HIDUsageMapping(source: source, destination: 0))
            }
        } else {
            // 即使关闭自定义映射，也防止电源键误让 Mac 休眠
            result.append(HIDUsageMapping(source: powerSource, destination: safeF20Destination))
        }
        return result
    }
}

final class HIDKeyRemapper {
    private static let mappingProperty = "UserKeyMapping" as CFString
    private static let recoveryKey = "pureremotemic.hid-recovery.v1"

    private struct RecoveryState: Codable {
        let bootSession: String
        var originals: [UInt64: [HIDUsageMapping]]
    }

    private let serviceProvider: () -> [HIDMappingService]
    private let defaults: UserDefaults
    private let bootSession: String?
    private var originals: [UInt64: [HIDUsageMapping]] = [:]

    init(
        serviceProvider: @escaping () -> [HIDMappingService] = HIDKeyRemapper.systemServices,
        defaults: UserDefaults = .standard,
        bootSession: String? = HIDKeyRemapper.systemBootSession()
    ) {
        self.serviceProvider = serviceProvider
        self.defaults = defaults
        self.bootSession = bootSession
        loadRecoveryIfSameBoot()
    }

    @discardableResult
    func apply(customMappingEnabled: Bool, useHardwareFn: Bool) -> Bool {
        let services = serviceProvider()
        guard !services.isEmpty else { return false }

        let voiceDest: UInt64 = useHardwareFn ? HIDKeyRemappingPolicy.fnDestination : 0
        let voiceOnlyTable = [HIDUsageMapping(source: HIDKeyRemappingPolicy.voiceSource, destination: voiceDest)]

        var anyApplied = false
        for service in services {
            let current = service.readMappings()
            if let regID = service.registryID, originals[regID] == nil {
                originals[regID] = current.filter { HIDKeyRemappingPolicy.allManagedSources.contains($0.source) }
                persistRecovery()
            }
            let desired = HIDKeyRemappingPolicy.desiredMappings(
                existing: current,
                customMappingEnabled: customMappingEnabled,
                useHardwareFn: useHardwareFn
            )
            // 对齐上游 2026-12-04 & 2026-12-25 修复：
            // 1. 必须先写入只含语音键的单条表，再写合并表（合并失败时保留单条语音表），防止整表丢弃导致语音键失效；
            // 2. 不做回读一致短路：每次调用都强制写入，确保内核内存投递表真正重建。
            let voiceWriteOK = service.setMappings(voiceOnlyTable)
            let mergedWriteOK = service.setMappings(desired)
            if !mergedWriteOK && voiceWriteOK {
                _ = service.setMappings(voiceOnlyTable)
            }
            if mergedWriteOK || voiceWriteOK {
                anyApplied = true
            }
        }
        return anyApplied
    }

    func restoreAll() {
        let services = serviceProvider()
        for service in services {
            let current = service.readMappings()
            var restored = current.filter { !HIDKeyRemappingPolicy.allManagedSources.contains($0.source) }
            if let regID = service.registryID, let savedOriginals = originals[regID] {
                restored.append(contentsOf: savedOriginals)
            }
            _ = service.setMappings(restored)
        }
        originals.removeAll()
        defaults.removeObject(forKey: Self.recoveryKey)
    }

    private func loadRecoveryIfSameBoot() {
        guard let bootSession,
              let data = defaults.data(forKey: Self.recoveryKey),
              let state = try? JSONDecoder().decode(RecoveryState.self, from: data),
              state.bootSession == bootSession
        else { return }
        originals = state.originals
    }

    private func persistRecovery() {
        guard let bootSession else { return }
        let state = RecoveryState(bootSession: bootSession, originals: originals)
        if let data = try? JSONEncoder().encode(state) {
            defaults.set(data, forKey: Self.recoveryKey)
        }
    }

    static func systemServices() -> [HIDMappingService] {
        let client = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault)
        guard let services = IOHIDEventSystemClientCopyServices(client) as? [IOHIDServiceClient] else {
            return []
        }
        return services.filter { service in
            let vendor = (IOHIDServiceClientCopyProperty(service, kIOHIDVendorIDKey as CFString) as? NSNumber)?.intValue
            let product = (IOHIDServiceClientCopyProperty(service, kIOHIDProductIDKey as CFString) as? NSNumber)?.intValue
            return vendor == HIDKeyRemappingPolicy.vendorID && product == HIDKeyRemappingPolicy.productID
        }.map { service in
            let regID = (IOHIDServiceClientGetRegistryID(service) as? NSNumber)?.uint64Value
            return HIDMappingService(
                registryID: regID,
                readMappings: {
                    let props = IOHIDServiceClientCopyProperty(service, mappingProperty) as? [[String: NSNumber]] ?? []
                    return props.compactMap(HIDUsageMapping.init(property:))
                },
                setMappings: { mappings in
                    // 持有 client 引用防止提前释放
                    _ = client
                    return IOHIDServiceClientSetProperty(
                        service,
                        mappingProperty,
                        mappings.map(\.property) as CFArray
                    )
                }
            )
        }
    }

    static func systemBootSession() -> String? {
        var size = 0
        guard sysctlbyname("kern.bootsessionuuid", nil, &size, nil, 0) == 0, size > 1 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname("kern.bootsessionuuid", &buffer, &size, nil, 0) == 0 else { return nil }
        return String(cString: buffer)
    }
}
