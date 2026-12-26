import Foundation
import IOKit.hid

// MARK: - 报告解析与去重

enum RemoteHIDReportParser {
    static func usages(reportID: UInt32, data: Data) -> Set<UInt16>? {
        guard reportID == 1 else { return nil }
        var bytes = Array(data)
        if bytes.count == 7, bytes.first == UInt8(reportID) {
            bytes.removeFirst()
        }
        guard !bytes.isEmpty, bytes.count.isMultiple(of: 2) else { return nil }

        var result = Set<UInt16>()
        for index in stride(from: 0, to: bytes.count, by: 2) {
            let usage = UInt16(bytes[index]) | (UInt16(bytes[index + 1]) << 8)
            if usage != 0 {
                result.insert(usage)
            }
        }
        return result
    }
}

struct HIDReportDeduplicationKey: Equatable {
    let devicePointer: UInt
    let reportID: UInt32
    let data: Data
}

/// macOS 27 可能同时投递 manager 与 device 两条输入报告回调；
/// 在 50 ms 窗口内按 (devicePointer, reportID, data) 去重，确保物理按键只触发一次。
struct HIDReportDeduplicationCache {
    struct Entry {
        let key: HIDReportDeduplicationKey
        let timestampNanoseconds: UInt64
    }

    static let duplicateWindowNanoseconds: UInt64 = 50_000_000
    private static let retentionNanoseconds: UInt64 = 250_000_000
    private static let maxEntries = 12

    private(set) var entries: [Entry] = []

    mutating func shouldDrop(
        key: HIDReportDeduplicationKey,
        timestampNanoseconds: UInt64
    ) -> Bool {
        entries.removeAll { Self.distance($0.timestampNanoseconds, timestampNanoseconds) > Self.retentionNanoseconds }
        if entries.contains(where: {
            $0.key == key && Self.distance($0.timestampNanoseconds, timestampNanoseconds) <= Self.duplicateWindowNanoseconds
        }) {
            return true
        }
        entries.append(Entry(key: key, timestampNanoseconds: timestampNanoseconds))
        if entries.count > Self.maxEntries {
            entries.removeFirst(entries.count - Self.maxEntries)
        }
        return false
    }

    private static func distance(_ a: UInt64, _ b: UInt64) -> UInt64 {
        a >= b ? a - b : b - a
    }
}

enum HIDReportClock {
    private static let timebase: mach_timebase_info_data_t = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return info
    }()

    static func uptimeNanoseconds(fromMachTime ticks: UInt64) -> UInt64 {
        let numer = UInt64(timebase.numer)
        let denom = UInt64(timebase.denom == 0 ? 1 : timebase.denom)
        guard numer != denom else { return ticks }
        let scaled = Double(ticks) * Double(numer) / Double(denom)
        guard scaled.isFinite, scaled > 0 else { return 0 }
        guard scaled < Double(UInt64.max) else { return UInt64.max }
        return UInt64(scaled)
    }
}

// MARK: - 手势状态机

enum ButtonGesturePhase: Equatable {
    case press
    case release
}

struct ButtonGestureRecognizer {
    enum Command: Equatable {
        case scheduleDoubleClickTimeout(RemoteButton)
        case cancelDoubleClickTimeout(RemoteButton)
        case scheduleLongPressTimeout(RemoteButton)
        case cancelLongPressTimeout(RemoteButton)
        case trigger(RemoteButton, ButtonTrigger)
    }

    private struct State {
        var isPressed = true
        var isSecondPress = false
        var waitingForSecondPress = false
        var longPressTriggered = false
        let recognizesDoubleClick: Bool
        let recognizesLongPress: Bool
    }

    private var states: [RemoteButton: State] = [:]

    mutating func handle(
        _ phase: ButtonGesturePhase,
        button: RemoteButton,
        recognizesDoubleClick: Bool,
        recognizesLongPress: Bool
    ) -> [Command] {
        switch phase {
        case .press:
            if var state = states[button] {
                guard state.waitingForSecondPress else { return [] }
                state.isPressed = true
                state.isSecondPress = true
                state.waitingForSecondPress = false
                states[button] = state
                var commands: [Command] = [.cancelDoubleClickTimeout(button)]
                if state.recognizesLongPress {
                    commands.append(.scheduleLongPressTimeout(button))
                }
                return commands
            }
            states[button] = State(
                recognizesDoubleClick: recognizesDoubleClick,
                recognizesLongPress: recognizesLongPress
            )
            return recognizesLongPress ? [.scheduleLongPressTimeout(button)] : []

        case .release:
            guard var state = states[button], state.isPressed else { return [] }
            state.isPressed = false
            var commands: [Command] = []
            if state.recognizesLongPress {
                commands.append(.cancelLongPressTimeout(button))
            }
            if state.longPressTriggered {
                states.removeValue(forKey: button)
                return commands
            }
            if state.isSecondPress {
                states.removeValue(forKey: button)
                commands.append(.trigger(button, .doubleClick))
                return commands
            }
            if state.recognizesDoubleClick {
                state.waitingForSecondPress = true
                states[button] = state
                commands.append(.scheduleDoubleClickTimeout(button))
                return commands
            }
            states.removeValue(forKey: button)
            commands.append(.trigger(button, .singleClick))
            return commands
        }
    }

    mutating func doubleClickTimedOut(_ button: RemoteButton) -> [Command] {
        guard let state = states[button], state.waitingForSecondPress, !state.isPressed else {
            return []
        }
        states.removeValue(forKey: button)
        return [.trigger(button, .singleClick)]
    }

    mutating func longPressTimedOut(_ button: RemoteButton) -> [Command] {
        guard var state = states[button], state.isPressed, state.recognizesLongPress else {
            return []
        }
        state.longPressTriggered = true
        states[button] = state
        return [.trigger(button, .longPress)]
    }

    mutating func reset() {
        states.removeAll()
    }
}

// MARK: - IOKit HID 监听器

private final class HIDDeviceContext {
    unowned let listener: HIDRemoteListener
    let device: IOHIDDevice
    let buffer: UnsafeMutablePointer<UInt8>
    let bufferLength: Int

    init(listener: HIDRemoteListener, device: IOHIDDevice) {
        self.listener = listener
        self.device = device
        let maxSize = (IOHIDDeviceGetProperty(device, kIOHIDMaxInputReportSizeKey as CFString) as? NSNumber)?.intValue ?? 512
        self.bufferLength = max(64, maxSize)
        self.buffer = .allocate(capacity: self.bufferLength)
    }

    deinit {
        buffer.deallocate()
    }
}

private func managerDeviceMatched(
    context: UnsafeMutableRawPointer?,
    result: IOReturn,
    sender: UnsafeMutableRawPointer?,
    device: IOHIDDevice
) {
    guard let context, result == kIOReturnSuccess else { return }
    let listener = Unmanaged<HIDRemoteListener>.fromOpaque(context).takeUnretainedValue()
    listener.handleDeviceMatched(device)
}

private func managerDeviceRemoved(
    context: UnsafeMutableRawPointer?,
    result: IOReturn,
    sender: UnsafeMutableRawPointer?,
    device: IOHIDDevice
) {
    guard let context else { return }
    let listener = Unmanaged<HIDRemoteListener>.fromOpaque(context).takeUnretainedValue()
    listener.handleDeviceRemoved(device)
}

private func managerInputReport(
    context: UnsafeMutableRawPointer?,
    result: IOReturn,
    sender: UnsafeMutableRawPointer?,
    type: IOHIDReportType,
    reportID: UInt32,
    report: UnsafeMutablePointer<UInt8>,
    reportLength: CFIndex,
    timeStamp: UInt64
) {
    guard let context, let sender, result == kIOReturnSuccess, reportLength > 0 else { return }
    let listener = Unmanaged<HIDRemoteListener>.fromOpaque(context).takeUnretainedValue()
    let device = Unmanaged<IOHIDDevice>.fromOpaque(sender).takeUnretainedValue()
    let data = Data(bytes: report, count: reportLength)
    listener.handleRawReport(
        devicePointer: UInt(bitPattern: Unmanaged.passUnretained(device).toOpaque()),
        reportID: reportID,
        data: data,
        timestampNanoseconds: HIDReportClock.uptimeNanoseconds(fromMachTime: timeStamp)
    )
}

private func deviceInputReport(
    context: UnsafeMutableRawPointer?,
    result: IOReturn,
    sender: UnsafeMutableRawPointer?,
    type: IOHIDReportType,
    reportID: UInt32,
    report: UnsafeMutablePointer<UInt8>,
    reportLength: CFIndex,
    timeStamp: UInt64
) {
    guard let context, result == kIOReturnSuccess, reportLength > 0 else { return }
    let deviceCtx = Unmanaged<HIDDeviceContext>.fromOpaque(context).takeUnretainedValue()
    let data = Data(bytes: report, count: reportLength)
    deviceCtx.listener.handleRawReport(
        devicePointer: UInt(bitPattern: Unmanaged.passUnretained(deviceCtx.device).toOpaque()),
        reportID: reportID,
        data: data,
        timestampNanoseconds: HIDReportClock.uptimeNanoseconds(fromMachTime: timeStamp)
    )
}

final class HIDRemoteListener {
    static var isInputMonitoringGranted: Bool {
        IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
    }

    @discardableResult
    static func requestInputMonitoringAccess() -> Bool {
        IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
    }

    var onActiveButtonsChanged: ((Set<RemoteButton>) -> Void)?
    var onActionTriggered: ((RemoteButton, ButtonTrigger, ButtonAction) -> Void)?
    var onStatusChanged: ((String) -> Void)?
    var onNativeEventPrearm: ((Set<RemoteNativeEvent>) -> Void)?
    /// 在调用 IOHIDDeviceOpen 之前同步触发，确保内核 UserKeyMapping 先于设备接管写入（上游 2026-12-04）。
    var onBeforeDeviceOpen: (() -> Void)?

    private var configProvider: () -> (enabled: Bool, configs: [RemoteButton: ButtonConfig])

    private var workerThread: Thread?
    private var workerRunLoop: CFRunLoop?
    private var manager: IOHIDManager?
    private var deviceContexts: [UInt: HIDDeviceContext] = [:]
    private var isRunning = false
    private var hasLoggedFirstReport = false

    // 以下状态仅在 main 队列访问
    private var dedupCache = HIDReportDeduplicationCache()
    private var activeButtons = Set<RemoteButton>()
    private var gestureRecognizer = ButtonGestureRecognizer()
    private var doubleClickTimers: [RemoteButton: DispatchWorkItem] = [:]
    private var longPressTimers: [RemoteButton: DispatchWorkItem] = [:]
    private var repeatTimers: [RemoteButton: DispatchSourceTimer] = [:]

    private let doubleClickDelay: TimeInterval
    private let longPressDelay: TimeInterval
    private let repeatInitialDelay: TimeInterval
    private let repeatInterval: TimeInterval

    init(
        doubleClickDelay: TimeInterval = 0.26,
        longPressDelay: TimeInterval = 0.45,
        repeatInitialDelay: TimeInterval = 0.38,
        repeatInterval: TimeInterval = 0.095,
        configProvider: @escaping () -> (enabled: Bool, configs: [RemoteButton: ButtonConfig])
    ) {
        self.doubleClickDelay = doubleClickDelay
        self.longPressDelay = longPressDelay
        self.repeatInitialDelay = repeatInitialDelay
        self.repeatInterval = repeatInterval
        self.configProvider = configProvider
    }

    /// 供端到端模拟测试直接注入真实 7 字节 RC003 HID 报文，走完整 prearm → dedup → 手势/连发 → 回调链路。
    func simulateHIDReport(
        devicePointer: UInt = 0xCAFE,
        reportID: UInt32 = 1,
        usages: [UInt16],
        timestampNanoseconds: UInt64
    ) {
        var bytes: [UInt8] = [UInt8(reportID)]
        for usage in usages.prefix(3) {
            bytes.append(UInt8(usage & 0xFF))
            bytes.append(UInt8((usage >> 8) & 0xFF))
        }
        while bytes.count < 7 {
            bytes.append(0)
        }
        simulateRawHIDPacket(
            devicePointer: devicePointer,
            reportID: reportID,
            data: Data(bytes),
            timestampNanoseconds: timestampNanoseconds
        )
    }

    func simulateRawHIDPacket(
        devicePointer: UInt = 0xCAFE,
        reportID: UInt32 = 1,
        data: Data,
        timestampNanoseconds: UInt64
    ) {
        handleRawReport(
            devicePointer: devicePointer,
            reportID: reportID,
            data: data,
            timestampNanoseconds: timestampNanoseconds
        )
    }

    deinit {
        stop()
    }

    func start() {
        stop()
        guard Self.isInputMonitoringGranted else {
            onStatusChanged?("缺少「输入监控」权限")
            return
        }
        isRunning = true
        let thread = Thread { [weak self] in
            self?.runHIDLoop()
        }
        thread.name = "com.pureremotemic.hid"
        thread.qualityOfService = .userInteractive
        workerThread = thread
        thread.start()
        onStatusChanged?("等待遥控器按键…")
    }

    func stop() {
        isRunning = false
        if let loop = workerRunLoop {
            CFRunLoopPerformBlock(loop, CFRunLoopMode.commonModes.rawValue) { [weak self] in
                self?.teardownHIDOnWorkerThread()
                CFRunLoopStop(loop)
            }
            CFRunLoopWakeUp(loop)
        }
        workerThread = nil
        workerRunLoop = nil

        DispatchQueue.main.async { [weak self] in
            self?.resetMainState()
        }
    }

    private func runHIDLoop() {
        guard let loop = CFRunLoopGetCurrent() else { return }
        workerRunLoop = loop

        let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        manager = mgr

        let match: [String: Any] = [
            kIOHIDVendorIDKey as String: HIDKeyRemappingPolicy.vendorID,
            kIOHIDProductIDKey as String: HIDKeyRemappingPolicy.productID,
        ]
        IOHIDManagerSetDeviceMatching(mgr, match as CFDictionary)

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(mgr, managerDeviceMatched, selfPtr)
        IOHIDManagerRegisterDeviceRemovalCallback(mgr, managerDeviceRemoved, selfPtr)
        IOHIDManagerRegisterInputReportWithTimeStampCallback(
            mgr,
            managerInputReport,
            selfPtr
        )

        IOHIDManagerScheduleWithRunLoop(mgr, loop, CFRunLoopMode.commonModes.rawValue)
        let openResult = IOHIDManagerOpen(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
        RuntimeLogger.log("HID manager_open result=\(openResult)")

        DispatchQueue.main.async { [weak self] in
            if openResult == kIOReturnSuccess {
                self?.onStatusChanged?("HID 监听已就绪")
            } else {
                self?.onStatusChanged?("HID 打开失败 (\(openResult))")
            }
        }

        if openResult == kIOReturnSuccess {
            CFRunLoopRun()
        }
        teardownHIDOnWorkerThread()
    }

    fileprivate func handleDeviceMatched(_ device: IOHIDDevice) {
        guard let loop = workerRunLoop else { return }
        let ptrKey = UInt(bitPattern: Unmanaged.passUnretained(device).toOpaque())
        guard deviceContexts[ptrKey] == nil else { return }

        // 对齐上游 2026-12-04：在 IOHIDDeviceOpen 之前先写入原生按键映射。
        onBeforeDeviceOpen?()

        // macOS 27 在写入 UserKeyMapping 后可能停止投递 manager 回调，
        // 必须先打开设备（优先独占，失败则回退监听），才能稳定收到设备级报告回调。
        let seizeResult = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeSeizeDevice))
        let isSeized = (seizeResult == kIOReturnSuccess)
        let openResult: IOReturn = isSeized
            ? seizeResult
            : IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
        RuntimeLogger.log("HID device_open seize=\(seizeResult) final=\(openResult) seized=\(isSeized)")

        let ctx = HIDDeviceContext(listener: self, device: device)
        deviceContexts[ptrKey] = ctx
        if openResult == kIOReturnSuccess {
            IOHIDDeviceRegisterInputReportWithTimeStampCallback(
                device,
                ctx.buffer,
                ctx.bufferLength,
                deviceInputReport,
                Unmanaged.passUnretained(ctx).toOpaque()
            )
            IOHIDDeviceScheduleWithRunLoop(device, loop, CFRunLoopMode.commonModes.rawValue)
        }

        let statusText: String
        if isSeized {
            statusText = "遥控器 HID 已连接（独占）"
        } else if openResult == kIOReturnSuccess {
            statusText = "遥控器 HID 已连接（监听）"
        } else {
            statusText = "遥控器 HID 打开失败 (\(openResult))"
        }

        DispatchQueue.main.async { [weak self] in
            self?.onStatusChanged?(statusText)
        }
    }

    fileprivate func handleDeviceRemoved(_ device: IOHIDDevice) {
        let ptrKey = UInt(bitPattern: Unmanaged.passUnretained(device).toOpaque())
        if let ctx = deviceContexts.removeValue(forKey: ptrKey) {
            IOHIDDeviceRegisterInputReportWithTimeStampCallback(
                device,
                ctx.buffer,
                ctx.bufferLength,
                nil,
                Unmanaged.passUnretained(ctx).toOpaque()
            )
            if let loop = workerRunLoop {
                IOHIDDeviceUnscheduleFromRunLoop(device, loop, CFRunLoopMode.commonModes.rawValue)
            }
            IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
        }
        DispatchQueue.main.async { [weak self] in
            self?.resetMainState()
        }
    }

    private func teardownHIDOnWorkerThread() {
        for (_, ctx) in deviceContexts {
            IOHIDDeviceRegisterInputReportWithTimeStampCallback(
                ctx.device,
                ctx.buffer,
                ctx.bufferLength,
                nil,
                Unmanaged.passUnretained(ctx).toOpaque()
            )
            if let loop = workerRunLoop {
                IOHIDDeviceUnscheduleFromRunLoop(ctx.device, loop, CFRunLoopMode.commonModes.rawValue)
            }
        }
        deviceContexts.removeAll()

        if let mgr = manager {
            if let loop = workerRunLoop {
                IOHIDManagerUnscheduleFromRunLoop(mgr, loop, CFRunLoopMode.commonModes.rawValue)
            }
            IOHIDManagerClose(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
            manager = nil
        }
    }

    fileprivate func handleRawReport(
        devicePointer: UInt,
        reportID: UInt32,
        data: Data,
        timestampNanoseconds: UInt64
    ) {
        guard let usages = RemoteHIDReportParser.usages(reportID: reportID, data: data) else {
            return
        }
        // 在报告线程提前登记需要抑制的原生事件（尤其是 TV 键），避免竞态漏键
        let pressedButtons = Set(usages.compactMap { RemoteButton.usageMap[$0] })
        // 报告到达仅在首次时记录，验证 macOS 27 设备/管理器回调确实有投递
        if !hasLoggedFirstReport {
            hasLoggedFirstReport = true
            RuntimeLogger.log("HID first_report reportID=\(reportID) bytes=\(data.count) buttons=\(pressedButtons.count)")
        }
        let nativeEvents = pressedButtons.reduce(into: Set<RemoteNativeEvent>()) { result, button in
            result.formUnion(button.nativeEvents)
        }
        if !nativeEvents.isEmpty {
            onNativeEventPrearm?(nativeEvents)
        }

        let key = HIDReportDeduplicationKey(
            devicePointer: devicePointer,
            reportID: reportID,
            data: data
        )
        DispatchQueue.main.async { [weak self] in
            self?.processReportOnMain(key: key, timestampNanoseconds: timestampNanoseconds, pressedButtons: pressedButtons)
        }
    }

    private func processReportOnMain(
        key: HIDReportDeduplicationKey,
        timestampNanoseconds: UInt64,
        pressedButtons: Set<RemoteButton>
    ) {
        guard !dedupCache.shouldDrop(key: key, timestampNanoseconds: timestampNanoseconds) else {
            return
        }

        let newlyPressed = pressedButtons.subtracting(activeButtons)
        let newlyReleased = activeButtons.subtracting(pressedButtons)
        activeButtons = pressedButtons
        onActiveButtonsChanged?(activeButtons)

        let snapshot = configProvider()
        guard snapshot.enabled else { return }

        for button in newlyPressed {
            let config = snapshot.configs[button] ?? defaultButtonConfigs[button] ?? ButtonConfig()
            let hasDouble = config.doubleClick != .none
            let hasLong = config.longPress != .none

            if !hasDouble && !hasLong && config.repeatOnHold && config.singleClick.isRepeatable {
                // 立即执行一次，并启动按住连发定时器
                onActionTriggered?(button, .singleClick, config.singleClick)
                startRepeatTimer(for: button, action: config.singleClick)
            } else {
                let commands = gestureRecognizer.handle(
                    .press,
                    button: button,
                    recognizesDoubleClick: hasDouble,
                    recognizesLongPress: hasLong
                )
                executeGestureCommands(commands, configs: snapshot.configs)
            }
        }

        for button in newlyReleased {
            stopRepeatTimer(for: button)
            let commands = gestureRecognizer.handle(
                .release,
                button: button,
                recognizesDoubleClick: false,
                recognizesLongPress: false
            )
            executeGestureCommands(commands, configs: snapshot.configs)
        }
    }

    private func executeGestureCommands(
        _ commands: [ButtonGestureRecognizer.Command],
        configs: [RemoteButton: ButtonConfig]
    ) {
        for command in commands {
            switch command {
            case .scheduleDoubleClickTimeout(let button):
                doubleClickTimers[button]?.cancel()
                let item = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    let cmds = self.gestureRecognizer.doubleClickTimedOut(button)
                    let currentConfigs = self.configProvider().configs
                    self.executeGestureCommands(cmds, configs: currentConfigs)
                }
                doubleClickTimers[button] = item
                DispatchQueue.main.asyncAfter(deadline: .now() + self.doubleClickDelay, execute: item)

            case .cancelDoubleClickTimeout(let button):
                doubleClickTimers[button]?.cancel()
                doubleClickTimers.removeValue(forKey: button)

            case .scheduleLongPressTimeout(let button):
                longPressTimers[button]?.cancel()
                let item = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    let cmds = self.gestureRecognizer.longPressTimedOut(button)
                    let currentConfigs = self.configProvider().configs
                    self.executeGestureCommands(cmds, configs: currentConfigs)
                }
                longPressTimers[button] = item
                DispatchQueue.main.asyncAfter(deadline: .now() + self.longPressDelay, execute: item)

            case .cancelLongPressTimeout(let button):
                longPressTimers[button]?.cancel()
                longPressTimers.removeValue(forKey: button)

            case .trigger(let button, let trigger):
                let config = configs[button] ?? defaultButtonConfigs[button] ?? ButtonConfig()
                let action = config.action(for: trigger)
                if action != .none {
                    onActionTriggered?(button, trigger, action)
                }
            }
        }
    }

    private func startRepeatTimer(for button: RemoteButton, action: ButtonAction) {
        stopRepeatTimer(for: button)
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + self.repeatInitialDelay, repeating: self.repeatInterval)
        timer.setEventHandler { [weak self] in
            guard let self, self.activeButtons.contains(button) else {
                self?.stopRepeatTimer(for: button)
                return
            }
            self.onActionTriggered?(button, .singleClick, action)
        }
        repeatTimers[button] = timer
        timer.resume()
    }

    private func stopRepeatTimer(for button: RemoteButton) {
        repeatTimers[button]?.cancel()
        repeatTimers.removeValue(forKey: button)
    }

    private func resetMainState() {
        doubleClickTimers.values.forEach { $0.cancel() }
        doubleClickTimers.removeAll()
        longPressTimers.values.forEach { $0.cancel() }
        longPressTimers.removeAll()
        repeatTimers.values.forEach { $0.cancel() }
        repeatTimers.removeAll()
        gestureRecognizer.reset()
        activeButtons.removeAll()
        onActiveButtonsChanged?([])
    }
}
