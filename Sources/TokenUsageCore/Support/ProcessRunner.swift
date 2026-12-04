import Darwin
import Foundation

public struct ProcessResult: Sendable, Equatable {
    public let exitCode: Int32
    public let stdout: Data
    public let stderr: Data

    public init(exitCode: Int32, stdout: Data, stderr: Data) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
    }
}

public enum ProcessRunnerError: Error, Sendable, Equatable, LocalizedError {
    case launchFailed(String)
    case timedOut(seconds: Double)
    case nonZeroExit(code: Int32, stderr: String)

    public var errorDescription: String? {
        switch self {
        case .launchFailed(let message):
            return "Failed to launch process: \(message)"
        case .timedOut(let seconds):
            return "Process timed out after \(seconds)s"
        case .nonZeroExit(let code, let stderr):
            let trimmed = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "Process exited with code \(code)" : "Process exited (\(code)): \(trimmed)"
        }
    }
}

public protocol ProcessRunner: Sendable {
    func run(
        executablePath: String,
        arguments: [String],
        stdinData: Data?,
        timeoutSeconds: Double,
        stopAfterReadingLineMatching: (@Sendable (String) -> Bool)?
    ) async throws -> ProcessResult

    func run(
        executablePath: String,
        arguments: [String],
        environmentOverrides: [String: String?],
        stdinData: Data?,
        timeoutSeconds: Double,
        stopAfterReadingLineMatching: (@Sendable (String) -> Bool)?
    ) async throws -> ProcessResult
}

public extension ProcessRunner {
    func run(
        executablePath: String,
        arguments: [String],
        environmentOverrides: [String: String?],
        stdinData: Data?,
        timeoutSeconds: Double,
        stopAfterReadingLineMatching: (@Sendable (String) -> Bool)?
    ) async throws -> ProcessResult {
        try await run(
            executablePath: executablePath,
            arguments: arguments,
            stdinData: stdinData,
            timeoutSeconds: timeoutSeconds,
            stopAfterReadingLineMatching: stopAfterReadingLineMatching
        )
    }
}

public struct SubprocessRunner: ProcessRunner {
    public init() {}

    public func run(
        executablePath: String,
        arguments: [String],
        stdinData: Data?,
        timeoutSeconds: Double,
        stopAfterReadingLineMatching: (@Sendable (String) -> Bool)?
    ) async throws -> ProcessResult {
        try await run(
            executablePath: executablePath,
            arguments: arguments,
            environmentOverrides: [:],
            stdinData: stdinData,
            timeoutSeconds: timeoutSeconds,
            stopAfterReadingLineMatching: stopAfterReadingLineMatching
        )
    }

    public func run(
        executablePath: String,
        arguments: [String],
        environmentOverrides: [String: String?],
        stdinData: Data?,
        timeoutSeconds: Double,
        stopAfterReadingLineMatching: (@Sendable (String) -> Bool)?
    ) async throws -> ProcessResult {
        if Task.isCancelled {
            throw CancellationError()
        }

        final class State: @unchecked Sendable {
            let lock = NSLock()
            var stdoutData = Data()
            var stderrData = Data()
            var lineBuffer = Data()
            var exitCode: Int32 = 0
            var finished = false
            var cancelledBeforeStart = false
            var continuation: CheckedContinuation<ProcessResult, Error>?
            var timeoutTimer: DispatchSourceTimer?
            var stdoutSource: DispatchSourceRead?
            var stderrSource: DispatchSourceRead?
            var process: Process?
            var stdinHandle: FileHandle?
            var stdinClosed = false

            func closeStdinLocked() {
                guard !stdinClosed, let handle = stdinHandle else { return }
                stdinClosed = true
                stdinHandle = nil
                try? handle.close()
            }

            func finish(with result: Result<ProcessResult, Error>) {
                lock.lock()
                if finished {
                    lock.unlock()
                    return
                }
                finished = true
                let cont = continuation
                continuation = nil
                if cont == nil {
                    cancelledBeforeStart = true
                }
                let timer = timeoutTimer
                timeoutTimer = nil
                let outSource = stdoutSource
                stdoutSource = nil
                let errSource = stderrSource
                stderrSource = nil
                let proc = process
                process = nil
                closeStdinLocked()
                lock.unlock()

                timer?.cancel()
                outSource?.cancel()
                errSource?.cancel()
                if let proc, proc.isRunning {
                    proc.terminate()
                }
                cont?.resume(with: result)
            }
        }

        let state = State()
        let ioQueue = DispatchQueue(label: "com.tokenusage.subprocess.io.\(UUID().uuidString)")

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                state.lock.lock()
                if state.finished || state.cancelledBeforeStart || Task.isCancelled {
                    state.finished = true
                    state.lock.unlock()
                    continuation.resume(throwing: CancellationError())
                    return
                }
                state.continuation = continuation
                state.lock.unlock()

                let process = Process()
                process.executableURL = URL(fileURLWithPath: executablePath)
                process.arguments = arguments

                // Ensure GUI app launches still have common Homebrew/local paths for child scripts
                var env = ProcessInfo.processInfo.environment
                let extraPaths = [
                    "\(FileManager.default.homeDirectoryForCurrentUser.path)/.local/bin",
                    "/opt/homebrew/bin",
                    "/usr/local/bin",
                    "/usr/bin",
                    "/bin"
                ]
                let existingPath = env["PATH"] ?? ""
                let combined = (extraPaths + existingPath.split(separator: ":").map(String.init))
                var seen = Set<String>()
                env["PATH"] = combined.filter { !$0.isEmpty && seen.insert($0).inserted }.joined(separator: ":")
                for (key, value) in environmentOverrides {
                    if let value {
                        env[key] = value
                    } else {
                        env.removeValue(forKey: key)
                    }
                }
                process.environment = env

                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe

                let stdinPipe: Pipe? = stdinData != nil ? Pipe() : nil
                if let stdinPipe {
                    process.standardInput = stdinPipe
                }

                let outReadHandle = stdoutPipe.fileHandleForReading
                let errReadHandle = stderrPipe.fileHandleForReading
                let outFD = outReadHandle.fileDescriptor
                let errFD = errReadHandle.fileDescriptor

                // Make read ends non-blocking so DispatchSourceRead drains cleanly without blocking
                _ = fcntl(outFD, F_SETFL, fcntl(outFD, F_GETFL) | O_NONBLOCK)
                _ = fcntl(errFD, F_SETFL, fcntl(errFD, F_GETFL) | O_NONBLOCK)

                let finishGroup = DispatchGroup()
                finishGroup.enter() // stdout EOF
                finishGroup.enter() // stderr EOF
                finishGroup.enter() // process exit

                var outGroupLeft = false
                var errGroupLeft = false

                let stdoutSource = DispatchSource.makeReadSource(fileDescriptor: outFD, queue: ioQueue)
                stdoutSource.setEventHandler {
                    var buf = [UInt8](repeating: 0, count: 16_384)
                    while true {
                        let n = Darwin.read(outFD, &buf, buf.count)
                        if n > 0 {
                            let chunk = Data(bytes: buf, count: n)
                            var matched = false
                            var capturedOut = Data()
                            var capturedErr = Data()

                            state.lock.lock()
                            if state.finished {
                                state.lock.unlock()
                                stdoutSource.cancel()
                                return
                            }
                            state.stdoutData.append(chunk)
                            if let matcher = stopAfterReadingLineMatching {
                                state.lineBuffer.append(chunk)
                                while let nlIndex = state.lineBuffer.firstIndex(of: 0x0A) {
                                    let lineData = state.lineBuffer.subdata(in: state.lineBuffer.startIndex..<nlIndex)
                                    state.lineBuffer.removeSubrange(state.lineBuffer.startIndex...nlIndex)
                                    if let line = String(data: lineData, encoding: .utf8), matcher(line) {
                                        matched = true
                                        capturedOut = state.stdoutData
                                        capturedErr = state.stderrData
                                        break
                                    }
                                }
                            }
                            state.lock.unlock()

                            if matched {
                                state.finish(with: .success(ProcessResult(exitCode: 0, stdout: capturedOut, stderr: capturedErr)))
                                return
                            }
                        } else if n == 0 {
                            stdoutSource.cancel()
                            return
                        } else {
                            if errno == EAGAIN || errno == EWOULDBLOCK {
                                return
                            }
                            stdoutSource.cancel()
                            return
                        }
                    }
                }
                stdoutSource.setCancelHandler {
                    try? outReadHandle.close()
                    if !outGroupLeft {
                        outGroupLeft = true
                        finishGroup.leave()
                    }
                }

                let stderrSource = DispatchSource.makeReadSource(fileDescriptor: errFD, queue: ioQueue)
                stderrSource.setEventHandler {
                    var buf = [UInt8](repeating: 0, count: 16_384)
                    while true {
                        let n = Darwin.read(errFD, &buf, buf.count)
                        if n > 0 {
                            let chunk = Data(bytes: buf, count: n)
                            state.lock.lock()
                            if state.finished {
                                state.lock.unlock()
                                stderrSource.cancel()
                                return
                            }
                            state.stderrData.append(chunk)
                            state.lock.unlock()
                        } else if n == 0 {
                            stderrSource.cancel()
                            return
                        } else {
                            if errno == EAGAIN || errno == EWOULDBLOCK {
                                return
                            }
                            stderrSource.cancel()
                            return
                        }
                    }
                }
                stderrSource.setCancelHandler {
                    try? errReadHandle.close()
                    if !errGroupLeft {
                        errGroupLeft = true
                        finishGroup.leave()
                    }
                }

                process.terminationHandler = { proc in
                    state.lock.lock()
                    state.exitCode = proc.terminationStatus
                    state.lock.unlock()
                    finishGroup.leave()
                }

                finishGroup.notify(queue: ioQueue) {
                    state.lock.lock()
                    let alreadyFinished = state.finished
                    let code = state.exitCode
                    let out = state.stdoutData
                    let err = state.stderrData
                    state.lock.unlock()
                    guard !alreadyFinished else { return }
                    state.finish(with: .success(ProcessResult(exitCode: code, stdout: out, stderr: err)))
                }

                let timer = DispatchSource.makeTimerSource(queue: ioQueue)
                timer.schedule(deadline: .now() + timeoutSeconds)
                timer.setEventHandler {
                    state.finish(with: .failure(ProcessRunnerError.timedOut(seconds: timeoutSeconds)))
                }

                state.lock.lock()
                if state.finished {
                    state.lock.unlock()
                    stdoutSource.cancel()
                    stderrSource.cancel()
                    timer.cancel()
                    finishGroup.leave()
                    return
                }
                state.process = process
                state.stdinHandle = stdinPipe?.fileHandleForWriting
                state.stdoutSource = stdoutSource
                state.stderrSource = stderrSource
                state.timeoutTimer = timer
                state.lock.unlock()

                stdoutSource.resume()
                stderrSource.resume()
                timer.resume()

                do {
                    try process.run()
                } catch {
                    finishGroup.leave() // terminationHandler won't fire on launch failure
                    state.finish(with: .failure(ProcessRunnerError.launchFailed(error.localizedDescription)))
                    return
                }

                // Close parent copies of child write FDs so read sources receive EOF cleanly when child exits
                try? stdoutPipe.fileHandleForWriting.close()
                try? stderrPipe.fileHandleForWriting.close()
                if let stdinPipe {
                    try? stdinPipe.fileHandleForReading.close()
                }

                if let stdinData {
                    ioQueue.async {
                        state.lock.lock()
                        let handle = state.stdinHandle
                        let closed = state.stdinClosed
                        let alreadyFinished = state.finished
                        state.lock.unlock()
                        guard !alreadyFinished, !closed, let handle else { return }
                        do {
                            try handle.write(contentsOf: stdinData)
                            if stopAfterReadingLineMatching == nil {
                                state.lock.lock()
                                state.closeStdinLocked()
                                state.lock.unlock()
                            }
                        } catch {
                            // Ignore EPIPE if process exited early
                        }
                    }
                }
            }
        } onCancel: {
            state.finish(with: .failure(CancellationError()))
        }
    }
}
