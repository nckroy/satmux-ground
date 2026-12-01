// Copyright 2026 Nicole Roy
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Owns the local satmux client process and the macOS proxy routing.
///
/// Turning on:  start client → wait for its listeners + ≥1 carrier → `satmux-macos on`.
/// Turning off: `satmux-macos off` → stop client.
/// If the client dies while routing is on, routing is turned off right away,
/// so the Mac isn't left pointing its proxies at a dead port.
@MainActor
final class Satmux {
    enum State: Equatable {
        case off, starting, on, stopping
        case failed(String)
    }

    private(set) var state: State = .off { didSet { onChange?() } }
    private(set) var carriers = 0 { didSet { if carriers != oldValue { onChange?() } } }
    private(set) var config: Config?
    var onChange: (() -> Void)?

    private var client: Process?
    private var listenersReady = false
    private var routingOn = false
    private var lastClientLine = ""
    private var pollTimer: Timer?
    private var startedAt = Date()
    private var lineBuffer = Data()

    static let connectTimeout: TimeInterval = 60
    nonisolated static let logURL: URL = {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Satmux")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("satmux.log")
    }()

    /// PATH for child processes: a GUI app doesn't get your shell's PATH, and
    /// satmux-macos needs networksetup, git, launchctl and (optionally) gh.
    nonisolated private static let childEnv: [String: String] = {
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        return env
    }()

    var isActive: Bool { client != nil }

    // MARK: - Public

    func toggle() {
        switch state {
        case .off, .failed: start()
        case .starting, .on: stop()
        case .stopping: break
        }
    }

    func start() {
        guard client == nil else { return }
        do {
            let cfg = try Config.load()
            let psk = try Keychain.psk()
            config = cfg
            for path in [cfg.python, cfg.clientScript, cfg.macosScript] where !FileManager.default.fileExists(atPath: path) {
                throw SatmuxError("Missing \(path). Rerun `bin/ground setup-mac`.")
            }
            try launchClient(cfg, psk: psk)
        } catch {
            log("start failed: \(error.localizedDescription)")
            state = .failed(error.localizedDescription)
        }
    }

    func stop(then done: (() -> Void)? = nil) {
        guard client != nil || routingOn else { state = .off; done?(); return }
        state = .stopping
        pollTimer?.invalidate()
        let proc = client
        let wasRouting = routingOn
        let cfg = config
        Task.detached {
            if wasRouting, let cfg { _ = Self.runMacos(cfg, "off") }
            if let proc, proc.isRunning {
                proc.terminate()
                for _ in 0..<30 where proc.isRunning { try? await Task.sleep(nanoseconds: 100_000_000) }
                if proc.isRunning { kill(proc.processIdentifier, SIGKILL) }
            }
            await MainActor.run {
                self.routingOn = false
                self.client = nil
                self.carriers = 0
                self.state = .off
                self.log("satmux off")
                done?()
            }
        }
    }

    /// Runs `satmux-macos off` regardless of state. Use it to clean up after a crash.
    func resetProxies() {
        guard let cfg = config ?? (try? Config.load()) else { return }
        Task.detached {
            let ok = Self.runMacos(cfg, "off")
            await MainActor.run { self.log("manual proxy reset: \(ok ? "ok" : "FAILED")") }
        }
    }

    /// True if the Wi-Fi SOCKS proxy points at 127.0.0.1 but no client of ours is
    /// running. That's what's left over if the app was force-quit.
    func proxiesLookStale() -> Bool {
        guard client == nil else { return false }
        let out = Self.capture("/usr/sbin/networksetup", ["-getsocksfirewallproxy", "Wi-Fi"])
        return out.contains("Enabled: Yes") && out.contains("Server: 127.0.0.1")
    }

    // MARK: - Client process

    private func launchClient(_ cfg: Config, psk: String) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: cfg.python)
        p.arguments = ["-u", cfg.clientScript, "client",
                       "--host", cfg.host, "--port", String(cfg.port), "--carriers", String(cfg.carriers)]
        var env = Self.childEnv
        env["SATMUX_PSK"] = psk
        p.environment = env
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        pipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let data = h.availableData
            guard !data.isEmpty else { h.readabilityHandler = nil; return }
            Task { @MainActor in self?.ingest(data) }
        }
        p.terminationHandler = { [weak self] proc in
            let code = proc.terminationStatus
            Task { @MainActor in self?.clientExited(proc, code: code) }
        }

        listenersReady = false
        routingOn = false
        lastClientLine = ""
        carriers = 0
        startedAt = Date()
        log("starting client → \(cfg.host):\(cfg.port) (\(cfg.carriers) carriers)")
        try p.run()
        client = p
        state = .starting

        pollTimer?.invalidate()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.poll() }
        }
    }

    private func ingest(_ data: Data) {
        lineBuffer.append(data)
        while let nl = lineBuffer.firstIndex(of: 0x0A) {
            let line = String(decoding: lineBuffer[lineBuffer.startIndex..<nl], as: UTF8.self)
            lineBuffer.removeSubrange(lineBuffer.startIndex...nl)
            guard !line.isEmpty else { continue }
            lastClientLine = line
            log(line)
            if line.contains("Ready!") { listenersReady = true }
        }
    }

    private func poll() {
        guard let proc = client, proc.isRunning, let cfg = config else { return }
        let pid = proc.processIdentifier
        let host = cfg.host, port = cfg.port
        Task.detached {
            let n = Self.establishedCarriers(pid: pid, host: host, port: port)
            await MainActor.run { self.pollResult(n) }
        }
    }

    private func pollResult(_ n: Int) {
        carriers = n
        guard state == .starting, let cfg = config else { return }
        if listenersReady && n >= 1 && !routingOn {
            routingOn = true // set before the async call, so the next poll doesn't fire a second one
            Task.detached {
                let ok = Self.runMacos(cfg, "on", cfg.host)
                await MainActor.run {
                    guard self.state == .starting else { return }
                    if ok {
                        self.state = .on
                        self.log("satmux on")
                    } else {
                        self.fail("satmux-macos on failed (see log)")
                    }
                }
            }
        } else if Date().timeIntervalSince(startedAt) > Self.connectTimeout {
            fail("No carrier connected within \(Int(Self.connectTimeout)) s. Is the cabin Wi-Fi logged in?")
        }
    }

    private func clientExited(_ proc: Process, code: Int32) {
        guard proc === client else { return }
        log("client exited (\(code))")
        if state == .stopping || state == .off { return }
        client = nil
        // A Python traceback ends with the exception line, which is the useful bit.
        // Otherwise the last line is just routine output, so don't quote it.
        let looksLikeError = lastClientLine.contains("Error") || lastClientLine.contains("Exception")
        fail("Client exited (code \(code))" + (looksLikeError ? ": \(lastClientLine)" : ". See log."))
    }

    private func fail(_ message: String) {
        log("FAILED: \(message)")
        let wasRouting = routingOn
        let cfg = config
        let proc = client
        pollTimer?.invalidate()
        routingOn = false
        client = nil
        carriers = 0
        state = .failed(message)
        Task.detached {
            if wasRouting, let cfg { _ = Self.runMacos(cfg, "off") }
            if let proc, proc.isRunning { proc.terminate() }
        }
    }

    // MARK: - Helpers (nonisolated: they block, so call them off the main actor)

    nonisolated private static func runMacos(_ cfg: Config, _ args: String...) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = [cfg.macosScript] + args
        p.environment = childEnv
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        do { try p.run() } catch { appendLog("satmux-macos \(args.joined(separator: " ")): \(error)"); return false }
        let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        appendLog("satmux-macos \(args.joined(separator: " ")) → \(p.terminationStatus)\n\(out)")
        return p.terminationStatus == 0
    }

    /// Counts the client's ESTABLISHED TCP connections to the ground VM.
    nonisolated private static func establishedCarriers(pid: Int32, host: String, port: Int) -> Int {
        let out = capture("/usr/sbin/lsof", ["-nP", "-a", "-p", String(pid), "-iTCP@\(host):\(port)", "-sTCP:ESTABLISHED", "-Fn"])
        return out.split(separator: "\n").filter { $0.hasPrefix("n") }.count
    }

    nonisolated static func capture(_ exe: String, _ args: [String]) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    private func log(_ s: String) { Self.appendLog(s) }

    nonisolated static func appendLog(_ s: String) {
        let stamp = ISO8601DateFormatter().string(from: Date())
        let line = Data(("\(stamp) \(s)\n").utf8)
        if let h = try? FileHandle(forWritingTo: logURL) {
            h.seekToEndOfFile(); h.write(line); try? h.close()
        } else {
            try? line.write(to: logURL)
        }
    }
}
