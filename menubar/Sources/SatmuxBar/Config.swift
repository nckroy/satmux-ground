// Copyright 2026 Nicole Roy
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Written by `satmux-ground/bin/ground setup-mac`. Not secret: the PSK lives
/// in the login keychain (service "satmux-psk", account "psk").
struct Config: Codable {
    var host: String
    var port: Int
    var carriers: Int
    /// Absolute path to python3 (the app doesn't inherit your shell's PATH).
    var python: String
    /// Path to the satmux checkout (satmux.py, bin/satmux-macos).
    var satmuxDir: String

    static let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".config/satmux/config.json")

    static func load() throws -> Config {
        guard let data = try? Data(contentsOf: url) else {
            throw SatmuxError("No config at \(url.path). Run `bin/ground setup-mac` in satmux-ground.")
        }
        do { return try JSONDecoder().decode(Config.self, from: data) }
        catch { throw SatmuxError("Bad config at \(url.path): \(error.localizedDescription)") }
    }

    var clientScript: String { satmuxDir + "/satmux.py" }
    var macosScript: String { satmuxDir + "/bin/satmux-macos" }
}

struct SatmuxError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

enum Keychain {
    /// Reads the PSK through /usr/bin/security. `bin/ground setup-mac` creates the
    /// item with that tool, so reading it this way doesn't trigger a keychain
    /// access prompt.
    static func psk() throws -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        p.arguments = ["find-generic-password", "-s", "satmux-psk", "-a", "psk", "-w"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        try p.run()
        p.waitUntilExit()
        let psk = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard p.terminationStatus == 0, psk.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil else {
            throw SatmuxError("satmux PSK not found in keychain. Run `bin/ground setup-mac` in satmux-ground.")
        }
        return psk
    }
}
