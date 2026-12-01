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
        final class State: @unchecked Sendable {
            let lock = NSLock()
            var stdoutData = Data()
            var stderrData = Data()
            var lineBuffer = Data()
            var finished = false
            var matchedEarly = false
            var continuation: CheckedContinuation<ProcessResult, Error>?
            var timeoutTimer: DispatchSourceTimer?
            var process: Process?
            var stdoutPipe: Pipe?
            var stderrPipe: Pipe?
            var stdinPipe: Pipe?

            func finish(with result: Result<ProcessResult, Error>) {
                lock.lock()
                guard !finished else {
                    lock.unlock()
                    return
                }
                finished = true
                let cont = continuation
                continuation = nil
                let timer = timeoutTimer
                timeoutTimer = nil
                let outHandle = stdoutPipe?.fileHandleForReading
                let errHandle = stderrPipe?.fileHandleForReading
                let inHandle = stdinPipe?.fileHandleForWriting
                let proc = process
                lock.unlock()

                timer?.cancel()
                outHandle?.readabilityHandler = nil
                errHandle?.readabilityHandler = nil
                try? inHandle?.close()
                if let proc, proc.isRunning {
                    proc.terminate()
                }
                cont?.resume(with: result)
            }
        }

        let state = State()

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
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
                process.environment = env

                let stdoutPipe = Pipe()
                let stderrPipe = Pipe()
                process.standardOutput = stdoutPipe
                process.standardError = stderrPipe

                let stdinPipe: Pipe? = stdinData != nil ? Pipe() : nil
                if let stdinPipe {
                    process.standardInput = stdinPipe
                }

                state.lock.lock()
                state.continuation = continuation
                state.process = process
                state.stdoutPipe = stdoutPipe
                state.stderrPipe = stderrPipe
                state.stdinPipe = stdinPipe
                state.lock.unlock()

                stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
                    let chunk = handle.availableData
                    if chunk.isEmpty {
                        handle.readabilityHandler = nil
                        return
                    }
                    var shouldStopEarly = false
                    var capturedOut = Data()
                    var capturedErr = Data()

                    state.lock.lock()
                    state.stdoutData.append(chunk)
                    if let matcher = stopAfterReadingLineMatching {
                        state.lineBuffer.append(chunk)
                        while let nlIndex = state.lineBuffer.firstIndex(of: 0x0A) {
                            let lineData = state.lineBuffer.subdata(in: state.lineBuffer.startIndex..<nlIndex)
                            state.lineBuffer.removeSubrange(state.lineBuffer.startIndex...nlIndex)
                            if let line = String(data: lineData, encoding: .utf8), matcher(line) {
                                state.matchedEarly = true
                                shouldStopEarly = true
                                capturedOut = state.stdoutData
                                capturedErr = state.stderrData
                                break
                            }
                        }
                    }
                    state.lock.unlock()

                    if shouldStopEarly {
                        state.finish(with: .success(ProcessResult(exitCode: 0, stdout: capturedOut, stderr: capturedErr)))
                    }
                }

                stderrPipe.fileHandleForReading.readabilityHandler = { handle in
                    let chunk = handle.availableData
                    if chunk.isEmpty {
                        handle.readabilityHandler = nil
                        return
                    }
                    state.lock.lock()
                    state.stderrData.append(chunk)
                    state.lock.unlock()
                }

                process.terminationHandler = { proc in
                    stdoutPipe.fileHandleForReading.readabilityHandler = nil
                    stderrPipe.fileHandleForReading.readabilityHandler = nil

                    let remainingOut = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                    let remainingErr = stderrPipe.fileHandleForReading.readDataToEndOfFile()

                    state.lock.lock()
                    if !remainingOut.isEmpty {
                        state.stdoutData.append(remainingOut)
                    }
                    if !remainingErr.isEmpty {
                        state.stderrData.append(remainingErr)
                    }
                    let out = state.stdoutData
                    let err = state.stderrData
                    let alreadyFinished = state.finished
                    state.lock.unlock()

                    guard !alreadyFinished else { return }
                    state.finish(with: .success(ProcessResult(exitCode: proc.terminationStatus, stdout: out, stderr: err)))
                }

                let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
                timer.schedule(deadline: .now() + timeoutSeconds)
                timer.setEventHandler {
                    state.finish(with: .failure(ProcessRunnerError.timedOut(seconds: timeoutSeconds)))
                }
                state.lock.lock()
                state.timeoutTimer = timer
                state.lock.unlock()
                timer.resume()

                do {
                    try process.run()
                } catch {
                    state.finish(with: .failure(ProcessRunnerError.launchFailed(error.localizedDescription)))
                    return
                }

                if let stdinData, let stdinPipe {
                    let writeHandle = stdinPipe.fileHandleForWriting
                    DispatchQueue.global(qos: .utility).async {
                        do {
                            try writeHandle.write(contentsOf: stdinData)
                            if stopAfterReadingLineMatching == nil {
                                try writeHandle.close()
                            }
                        } catch {
                            // Ignore write errors if process already terminated
                        }
                    }
                }
            }
        } onCancel: {
            state.finish(with: .failure(CancellationError()))
        }
    }
}
