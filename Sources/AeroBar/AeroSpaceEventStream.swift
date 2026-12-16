import Foundation

/// Keeps one `aerospace subscribe` child process running and reports the
/// focused workspace each time AeroSpace pushes an event (AeroSpace 0.21+).
///
/// If the command exits (AeroSpace quit, or an older AeroSpace without
/// `subscribe`), it is retried a few times and then left alone until the
/// next `start()`, so there is no endless retry loop.
final class AeroSpaceEventStream {
    private static let maxRetries = 5
    private static let retryDelay: DispatchTimeInterval = .seconds(2)

    private let queue = DispatchQueue(label: "com.anuchito.AeroBar.event-stream")
    private let executablePath: () -> String?
    private let onWorkspace: (String) -> Void
    private let onDisconnect: () -> Void

    // All state below is only touched on `queue`.
    private var process: Process?
    private var retriesLeft = 0
    private var stopped = false

    init(executablePath: @escaping () -> String?,
         onWorkspace: @escaping (String) -> Void,
         onDisconnect: @escaping () -> Void) {
        self.executablePath = executablePath
        self.onWorkspace = onWorkspace
        self.onDisconnect = onDisconnect
    }

    /// Connects if not already connected. Safe to call repeatedly.
    func start() {
        queue.async { [self] in
            stopped = false
            retriesLeft = Self.maxRetries
            if process == nil { launch() }
        }
    }

    func stop() {
        queue.sync {
            stopped = true
            process?.terminate()
        }
    }

    private func launch() {
        guard !stopped, process == nil, let path = executablePath() else { return }

        let child = Process()
        child.executableURL = URL(fileURLWithPath: path)
        child.arguments = ["subscribe", "focused-workspace-changed", "focused-monitor-changed"]
        child.standardInput = FileHandle.nullDevice
        child.standardError = FileHandle.nullDevice
        let pipe = Pipe()
        child.standardOutput = pipe

        do {
            try child.run()
        } catch {
            Log.client.error("Could not start aerospace subscribe: \(String(describing: error), privacy: .public)")
            try? pipe.fileHandleForReading.close()
            return
        }
        process = child

        let reader = Thread { [self] in
            read(from: pipe.fileHandleForReading)
            child.waitUntilExit()
            queue.async { [self] in didExit(status: child.terminationStatus) }
        }
        reader.name = "aerospace-subscribe-reader"
        reader.start()
    }

    /// Blocks until EOF, handing each complete JSON line to `handle`.
    private func read(from handle: FileHandle) {
        defer { try? handle.close() }
        var buffer = Data()
        var reachedEOF = false
        while !reachedEOF {
            autoreleasepool {
                let chunk = handle.availableData
                guard !chunk.isEmpty else {
                    reachedEOF = true
                    return
                }
                buffer.append(chunk)
                while let newline = buffer.firstIndex(of: UInt8(ascii: "\n")) {
                    handleLine(Data(buffer[buffer.startIndex..<newline]))
                    buffer = Data(buffer[buffer.index(after: newline)...])
                }
            }
        }
    }

    private func handleLine(_ line: Data) {
        guard let event = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let workspace = event["workspace"] as? String else { return }
        queue.async { [self] in retriesLeft = Self.maxRetries }
        onWorkspace(workspace)
    }

    private func didExit(status: Int32) {
        process = nil
        guard !stopped else { return }
        Log.client.info("aerospace subscribe exited with status \(status)")
        onDisconnect()
        guard retriesLeft > 0 else { return }
        retriesLeft -= 1
        queue.asyncAfter(deadline: .now() + Self.retryDelay) { [self] in launch() }
    }
}
