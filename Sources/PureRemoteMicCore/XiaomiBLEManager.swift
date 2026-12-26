import AppKit
import CoreBluetooth
import Foundation

enum BLEConnectionState: Equatable {
    case stopped
    case bluetoothUnavailable(String)
    case scanning
    case connecting
    case initializing
    case ready(deviceName: String, model: String?)
    case reconnecting

    var displayText: String {
        switch self {
        case .stopped: return "已停止"
        case .bluetoothUnavailable(let reason): return reason
        case .scanning: return "正在搜索遥控器…"
        case .connecting: return "正在连接…"
        case .initializing: return "正在初始化语音通道…"
        case .ready: return "已连接"
        case .reconnecting: return "正在重连…"
        }
    }

    var isReady: Bool {
        if case .ready = self { return true }
        return false
    }
}

protocol XiaomiBLEManagerDelegate: AnyObject {
    func bleManager(_ manager: XiaomiBLEManager, didChangeState state: BLEConnectionState)
    func bleManager(_ manager: XiaomiBLEManager, didUpdateBatteryLevel level: Int?)
    func bleManager(_ manager: XiaomiBLEManager, didRememberPeripheralUUID uuid: UUID)
    func bleManagerDidStartVoice(_ manager: XiaomiBLEManager)
    func bleManagerDidStopVoice(_ manager: XiaomiBLEManager)
    func bleManager(_ manager: XiaomiBLEManager, didDecodeSamples samples: [Int16], rmsLevel: Float)
}

final class XiaomiBLEManager: NSObject {
    weak var delegate: XiaomiBLEManagerDelegate?

    private let atvvServiceUUID = CBUUID(string: ATVVProtocol.serviceUUID)
    private let transmitUUID = CBUUID(string: ATVVProtocol.transmitUUID)
    private let audioUUID = CBUUID(string: ATVVProtocol.audioUUID)
    private let controlUUID = CBUUID(string: ATVVProtocol.controlUUID)
    private let batteryServiceUUID = CBUUID(string: ATVVProtocol.batteryServiceUUID)
    private let batteryLevelUUID = CBUUID(string: ATVVProtocol.batteryLevelUUID)
    private let deviceInfoServiceUUID = CBUUID(string: ATVVProtocol.deviceInfoServiceUUID)
    private let modelNumberUUID = CBUUID(string: ATVVProtocol.modelNumberUUID)

    private static let exactDeviceNames: Set<String> = [
        "小米蓝牙语音遥控器",
        "mi rc",
        "xiaomi bluetooth remote 2 pro",
    ]
    private static let reconnectDelays: [TimeInterval] = [1.0, 3.0, 5.0]
    private static let initializationTimeout: TimeInterval = 8.0
    private static let batteryPollInterval: TimeInterval = 5 * 60

    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var transmitChar: CBCharacteristic?
    private var audioChar: CBCharacteristic?
    private var controlChar: CBCharacteristic?
    private var batteryChar: CBCharacteristic?

    private var targetUUID: UUID?
    private var shouldRun = false
    private var isSuspended = false
    private var capabilitiesConfirmed = false
    private var isStreaming = false
    private var lastStopDate: Date?
    private var sessionID: UInt8 = 0
    private var remoteModel: String?
    private var capabilities = ATVVCapabilities(
        version: 0x0100,
        codecs: 0x02,
        interaction: 0x03,
        frameSize: 120,
        selectedCodec: 0x02,
        sampleRate: 16_000
    )

    private var decoder = IMAADPCMDecoder()
    private var accumulator = FrameAccumulator()
    private var pendingSync: (predictor: Int, stepIndex: Int)?

    private var initTimeoutWorkItem: DispatchWorkItem?
    private var reconnectWorkItem: DispatchWorkItem?
    private var audioWatchdogWorkItem: DispatchWorkItem?
    private var decodedFrameCount = 0
    private var batteryPollTimer: Timer?
    var simulatedWriteHandler: ((Data) -> Void)?
    var simulatedAudioWatchdogTimeout: TimeInterval = 2.5
    private var reconnectAttempt = 0
    private var workspaceObservers: [NSObjectProtocol] = []

    private(set) var state: BLEConnectionState = .stopped {
        didSet {
            guard oldValue != state else { return }
            delegate?.bleManager(self, didChangeState: state)
        }
    }

    init(rememberedPeripheralUUID: UUID? = nil) {
        self.targetUUID = rememberedPeripheralUUID
        super.init()
        registerWorkspaceNotifications()
    }

    deinit {
        stop()
        for observer in workspaceObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
    }

    func start() {
        shouldRun = true
        isSuspended = false
        if central == nil {
            central = CBCentralManager(delegate: self, queue: .main)
        } else {
            beginDiscoveryIfPoweredOn(immediate: true)
        }
    }

    func stop() {
        shouldRun = false
        cancelTimers()
        cleanupPeripheral(clearBattery: true)
        central?.stopScan()
        state = .stopped
    }

    func reconnect() {
        guard shouldRun else {
            start()
            return
        }
        reconnectAttempt = 0
        cancelTimers()
        cleanupPeripheral(clearBattery: true)
        central?.stopScan()
        state = .reconnecting
        scheduleReconnect(delay: 0.1)
    }

    func refreshBattery() {
        guard let peripheral, peripheral.state == .connected, let batteryChar else { return }
        peripheral.readValue(for: batteryChar)
    }

    func updateRememberedUUID(_ uuid: UUID?) {
        targetUUID = uuid
    }

    // MARK: - Discovery & Lifecycle

    private func registerWorkspaceNotifications() {
        let nc = NSWorkspace.shared.notificationCenter
        workspaceObservers.append(
            nc.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
                self?.handleSystemSleep()
            }
        )
        workspaceObservers.append(
            nc.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                self?.handleSystemWake()
            }
        )
    }

    private func handleSystemSleep() {
        guard shouldRun else { return }
        isSuspended = true
        cancelTimers()
        cleanupPeripheral(clearBattery: false)
        central?.stopScan()
    }

    private func handleSystemWake() {
        guard shouldRun else { return }
        isSuspended = false
        reconnectAttempt = 0
        state = .reconnecting
        scheduleReconnect(delay: 1.0)
    }

    private func beginDiscoveryIfPoweredOn(immediate: Bool = false) {
        guard shouldRun, !isSuspended, let central else { return }
        guard central.state == .poweredOn else {
            updateUnavailableState(for: central.state)
            return
        }

        if let existing = peripheral, existing.state == .connected, capabilitiesConfirmed {
            return
        }

        // 1. 优先尝试系统已连接的 ATVV 外设
        let connected = central.retrieveConnectedPeripherals(withServices: [atvvServiceUUID])
        if let matched = connected.first(where: { isCandidate(name: $0.name, hasATVVService: true) })
            ?? connected.first
        {
            connect(to: matched)
            return
        }

        // 2. 尝试上次记住的外设 UUID
        if let targetUUID,
           let remembered = central.retrievePeripherals(withIdentifiers: [targetUUID]).first
        {
            if isCandidate(name: remembered.name, hasATVVService: false) {
                connect(to: remembered)
                return
            }
        }

        // 3. 开始扫描
        state = immediate ? .scanning : .reconnecting
        central.scanForPeripherals(
            withServices: nil,
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: false]
        )
    }

    private func isCandidate(name: String?, hasATVVService: Bool) -> Bool {
        if hasATVVService { return true }
        guard let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty
        else { return false }
        return Self.exactDeviceNames.contains(trimmed.lowercased())
            || Self.exactDeviceNames.contains(trimmed)
    }

    private func connect(to target: CBPeripheral) {
        guard let central else { return }
        central.stopScan()
        cleanupPeripheral(clearBattery: false)

        peripheral = target
        target.delegate = self
        capabilitiesConfirmed = false
        remoteModel = nil
        decoder.lowNibbleFirst = false
        state = .connecting
        central.connect(target, options: nil)
        startInitializationTimeout()
    }

    private func startInitializationTimeout() {
        initTimeoutWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.shouldRun, !self.capabilitiesConfirmed else { return }
            self.targetUUID = nil
            self.cleanupPeripheral(clearBattery: true)
            self.state = .reconnecting
            self.scheduleNextReconnect()
        }
        initTimeoutWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.initializationTimeout, execute: item)
    }

    private func scheduleNextReconnect() {
        let index = min(reconnectAttempt, Self.reconnectDelays.count - 1)
        let delay = Self.reconnectDelays[index]
        reconnectAttempt += 1
        scheduleReconnect(delay: delay)
    }

    private func scheduleReconnect(delay: TimeInterval) {
        reconnectWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.beginDiscoveryIfPoweredOn(immediate: false)
        }
        reconnectWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func cancelTimers() {
        initTimeoutWorkItem?.cancel()
        initTimeoutWorkItem = nil
        reconnectWorkItem?.cancel()
        reconnectWorkItem = nil
        audioWatchdogWorkItem?.cancel()
        audioWatchdogWorkItem = nil
        batteryPollTimer?.invalidate()
        batteryPollTimer = nil
    }

    private func cleanupPeripheral(clearBattery: Bool) {
        if isStreaming {
            stopStreaming()
        }
        initTimeoutWorkItem?.cancel()
        initTimeoutWorkItem = nil
        batteryPollTimer?.invalidate()
        batteryPollTimer = nil

        if let current = peripheral {
            current.delegate = nil
            if current.state == .connected || current.state == .connecting {
                central?.cancelPeripheralConnection(current)
            }
        }
        peripheral = nil
        transmitChar = nil
        audioChar = nil
        controlChar = nil
        batteryChar = nil
        capabilitiesConfirmed = false
        accumulator.reset()
        pendingSync = nil
        if clearBattery {
            delegate?.bleManager(self, didUpdateBatteryLevel: nil)
        }
    }

    private func startBatteryPollingIfNeeded() {
        batteryPollTimer?.invalidate()
        guard let batteryChar else { return }
        if batteryChar.properties.contains(.notify) && batteryChar.isNotifying {
            return
        }
        batteryPollTimer = Timer.scheduledTimer(withTimeInterval: Self.batteryPollInterval, repeats: true) { [weak self] _ in
            self?.refreshBattery()
        }
    }

    private func updateUnavailableState(for cbState: CBManagerState) {
        switch cbState {
        case .poweredOff:
            state = .bluetoothUnavailable("蓝牙已关闭")
        case .unauthorized:
            state = .bluetoothUnavailable("未授权蓝牙权限")
        case .unsupported:
            state = .bluetoothUnavailable("当前设备不支持蓝牙")
        default:
            state = .bluetoothUnavailable("正在等待蓝牙就绪…")
        }
    }

    // MARK: - ATVV Protocol Handling

    private func sendCapabilitiesRequestIfReady() {
        guard let peripheral,
              let transmitChar,
              let audioChar, audioChar.isNotifying,
              let controlChar, controlChar.isNotifying,
              !capabilitiesConfirmed
        else { return }
        writeATVVCommand(ATVVProtocol.getCapabilitiesV10, on: peripheral, to: transmitChar)
    }

    private func writeATVVCommand(_ data: Data, on peripheral: CBPeripheral, to characteristic: CBCharacteristic) {
        let writeType: CBCharacteristicWriteType = characteristic.properties.contains(.writeWithoutResponse)
            ? .withoutResponse
            : .withResponse
        peripheral.writeValue(data, for: characteristic, type: writeType)
    }

    private func handleControl(_ data: Data) {
        let bytes = Array(data)
        guard let opcode = bytes.first else { return }

        switch opcode {
        case 0x0B:
            guard let parsed = ATVVCapabilities.parse(data) else { return }
            guard ATVVProtocol.supportsAudio(sampleRate: parsed.sampleRate) else {
                cleanupPeripheral(clearBattery: true)
                state = .reconnecting
                scheduleNextReconnect()
                return
            }
            capabilities = parsed
            capabilitiesConfirmed = true
            initTimeoutWorkItem?.cancel()
            initTimeoutWorkItem = nil
            reconnectAttempt = 0

            if let peripheral {
                targetUUID = peripheral.identifier
                delegate?.bleManager(self, didRememberPeripheralUUID: peripheral.identifier)
                let displayName = peripheral.name?.trimmingCharacters(in: .whitespacesAndNewlines)
                RuntimeLogger.log("BLE ready version=\(parsed.version) frame=\(parsed.frameSize) model=\(remoteModel ?? "unknown")")
                state = .ready(
                    deviceName: (displayName?.isEmpty == false ? displayName! : "小米蓝牙语音遥控器"),
                    model: remoteModel
                )
            }

        case 0x08:
            guard capabilitiesConfirmed else { return }
            let openCommand = ATVVProtocol.microphoneOpen(
                version: capabilities.version,
                codec: capabilities.selectedCodec
            )
            if let simulatedWriteHandler {
                simulatedWriteHandler(openCommand)
            } else if let peripheral, let transmitChar {
                writeATVVCommand(openCommand, on: peripheral, to: transmitChar)
            }

        case 0x04:
            guard capabilitiesConfirmed else { return }
            if bytes.count >= 3 {
                let codec = bytes[2]
                capabilities = ATVVCapabilities(
                    version: capabilities.version,
                    codecs: capabilities.codecs,
                    interaction: bytes[1],
                    frameSize: capabilities.frameSize,
                    selectedCodec: codec,
                    sampleRate: codec == 0x02 ? 16_000 : 8_000
                )
            }
            sessionID = bytes.count >= 4 ? bytes[3] : 0
            startStreaming(forceReset: true, reason: "control_0x04")

        case 0x00:
            stopStreaming(reason: "control_0x00")

        case 0x0A:
            guard bytes.count >= 7 else { return }
            let predictorBits = UInt16(bytes[4]) << 8 | UInt16(bytes[5])
            let predictor = Int(Int16(bitPattern: predictorBits))
            let stepIndex = Int(bytes[6])
            pendingSync = (predictor, stepIndex)
            accumulator.reset()

        default:
            break
        }
    }

    private func handleAudio(_ data: Data) {
        guard capabilitiesConfirmed else { return }
        if !isStreaming {
            if let lastStopDate, Date().timeIntervalSince(lastStopDate) < 0.3 {
                return
            }
            startStreaming(forceReset: false, reason: "implicit_audio")
        }
        resetAudioWatchdog()

        let frames = accumulator.append(data, frameSize: capabilities.frameSize)
        for frame in frames {
            if let sync = pendingSync {
                decoder.reset(predictor: sync.predictor, stepIndex: sync.stepIndex)
                pendingSync = nil
            }
            let decoded = decoder.decode(frame)
            let smoothed = PCMPostprocessor.smooth(decoded)
            let level = PCMPostprocessor.normalizedRMSLevel(smoothed)
            decodedFrameCount += 1
            delegate?.bleManager(self, didDecodeSamples: smoothed, rmsLevel: level)
        }
    }

    private func resetAudioWatchdog() {
        audioWatchdogWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.isStreaming else { return }
            self.stopStreaming(reason: "silence_watchdog")
        }
        audioWatchdogWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + simulatedAudioWatchdogTimeout, execute: item)
    }

    func simulateControlPacket(_ data: Data) {
        handleControl(data)
    }

    func simulateAudioPacket(_ data: Data) {
        handleAudio(data)
    }

    func simulateCapabilitiesAndReady(_ data: Data) {
        handleControl(data)
    }

    private func startStreaming(forceReset: Bool = false, reason: String = "unknown") {
        let alreadyStreaming = isStreaming
        if alreadyStreaming && !forceReset { return }
        isStreaming = true
        accumulator.reset()
        pendingSync = nil
        decoder.reset()
        decodedFrameCount = 0
        resetAudioWatchdog()
        RuntimeLogger.log("VOICE start reason=\(reason) reset=\(alreadyStreaming) session=\(sessionID)")
        if !alreadyStreaming {
            delegate?.bleManagerDidStartVoice(self)
        }
    }

    private func stopStreaming(reason: String = "cleanup") {
        audioWatchdogWorkItem?.cancel()
        audioWatchdogWorkItem = nil
        guard isStreaming else { return }
        isStreaming = false
        lastStopDate = Date()
        let count = decodedFrameCount
        decodedFrameCount = 0
        accumulator.reset()
        pendingSync = nil
        RuntimeLogger.log("VOICE stop reason=\(reason) frames=\(count) session=\(sessionID)")
        delegate?.bleManagerDidStopVoice(self)
    }
}

// MARK: - CBCentralManagerDelegate

extension XiaomiBLEManager: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard shouldRun else { return }
        if central.state == .poweredOn {
            beginDiscoveryIfPoweredOn(immediate: true)
        } else {
            cleanupPeripheral(clearBattery: true)
            updateUnavailableState(for: central.state)
        }
    }

    func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        guard shouldRun, !isSuspended, self.peripheral == nil else { return }
        let serviceUUIDs = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        let hasATVV = serviceUUIDs.contains(atvvServiceUUID)
        let advName = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        if isCandidate(name: peripheral.name ?? advName, hasATVVService: hasATVV) {
            connect(to: peripheral)
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard shouldRun, peripheral == self.peripheral else { return }
        state = .initializing
        peripheral.discoverServices([atvvServiceUUID, batteryServiceUUID, deviceInfoServiceUUID])
    }

    func centralManager(
        _ central: CBCentralManager,
        didFailToConnect peripheral: CBPeripheral,
        error: Error?
    ) {
        guard shouldRun, peripheral == self.peripheral else { return }
        cleanupPeripheral(clearBattery: true)
        state = .reconnecting
        scheduleNextReconnect()
    }

    func centralManager(
        _ central: CBCentralManager,
        didDisconnectPeripheral peripheral: CBPeripheral,
        error: Error?
    ) {
        guard shouldRun, peripheral == self.peripheral else { return }
        cleanupPeripheral(clearBattery: true)
        guard !isSuspended else { return }
        state = .reconnecting
        scheduleNextReconnect()
    }
}

// MARK: - CBPeripheralDelegate

extension XiaomiBLEManager: CBPeripheralDelegate {
    func peripheralDidUpdateName(_ peripheral: CBPeripheral) {
        guard peripheral == self.peripheral, capabilitiesConfirmed else { return }
        let displayName = peripheral.name?.trimmingCharacters(in: .whitespacesAndNewlines)
        state = .ready(
            deviceName: (displayName?.isEmpty == false ? displayName! : "小米蓝牙语音遥控器"),
            model: remoteModel
        )
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral == self.peripheral, error == nil, let services = peripheral.services else { return }
        for service in services {
            switch service.uuid {
            case atvvServiceUUID:
                peripheral.discoverCharacteristics([transmitUUID, audioUUID, controlUUID], for: service)
            case batteryServiceUUID:
                peripheral.discoverCharacteristics([batteryLevelUUID], for: service)
            case deviceInfoServiceUUID:
                peripheral.discoverCharacteristics([modelNumberUUID], for: service)
            default:
                break
            }
        }
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didDiscoverCharacteristicsFor service: CBService,
        error: Error?
    ) {
        guard peripheral == self.peripheral, error == nil, let chars = service.characteristics else { return }
        for char in chars {
            switch char.uuid {
            case transmitUUID:
                transmitChar = char
            case audioUUID:
                audioChar = char
                peripheral.setNotifyValue(true, for: char)
            case controlUUID:
                controlChar = char
                peripheral.setNotifyValue(true, for: char)
            case batteryLevelUUID:
                batteryChar = char
                if char.properties.contains(.read) {
                    peripheral.readValue(for: char)
                }
                if char.properties.contains(.notify) {
                    peripheral.setNotifyValue(true, for: char)
                }
                startBatteryPollingIfNeeded()
            case modelNumberUUID:
                if char.properties.contains(.read) {
                    peripheral.readValue(for: char)
                }
            default:
                break
            }
        }
        sendCapabilitiesRequestIfReady()
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateNotificationStateFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        guard peripheral == self.peripheral, error == nil else { return }
        if characteristic.uuid == batteryLevelUUID {
            startBatteryPollingIfNeeded()
            return
        }
        sendCapabilitiesRequestIfReady()
    }

    func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateValueFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        guard peripheral == self.peripheral, error == nil, let data = characteristic.value else { return }

        switch characteristic.uuid {
        case controlUUID:
            handleControl(data)
        case audioUUID:
            handleAudio(data)
        case batteryLevelUUID:
            let level = data.first.map { min(100, max(0, Int($0))) }
            delegate?.bleManager(self, didUpdateBatteryLevel: level)
        case modelNumberUUID:
            if let text = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty
            {
                remoteModel = text
                if text.uppercased().contains("ARN9") {
                    decoder.lowNibbleFirst = true
                }
                if capabilitiesConfirmed {
                    let displayName = peripheral.name?.trimmingCharacters(in: .whitespacesAndNewlines)
                    state = .ready(
                        deviceName: (displayName?.isEmpty == false ? displayName! : "小米蓝牙语音遥控器"),
                        model: remoteModel
                    )
                }
            }
        default:
            break
        }
    }
}
