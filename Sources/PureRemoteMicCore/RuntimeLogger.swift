import Foundation

/// 极简本地诊断日志（仅记录状态跃迁，不记录任何按键内容、录音或隐私数据）。
enum RuntimeLogger {
    private static let queue = DispatchQueue(label: "com.pureremotemic.logger")
    private static let maxBytes: UInt64 = 256 * 1024

    static let logFileURL: URL = {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/PureRemoteMic", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("runtime.log")
    }()

    static func log(_ message: String) {
        let timestamp = Self.formatter.string(from: Date())
        let line = "[\(timestamp)] \(message)\n"
        queue.async {
            guard let data = line.data(using: .utf8) else { return }
            let fm = FileManager.default
            if let attrs = try? fm.attributesOfItem(atPath: logFileURL.path),
               let size = attrs[.size] as? UInt64,
               size > maxBytes
            {
                try? data.write(to: logFileURL, options: .atomic)
                return
            }
            if fm.fileExists(atPath: logFileURL.path),
               let handle = try? FileHandle(forWritingTo: logFileURL)
            {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
            } else {
                try? data.write(to: logFileURL, options: .atomic)
            }
        }
    }

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return f
    }()
}
