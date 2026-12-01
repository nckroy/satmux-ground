// Copyright 2026 Nicole Roy
// SPDX-License-Identifier: Apache-2.0

import AppKit
import ServiceManagement

// Hidden build-time helpers:
//   SatmuxBar --render-icon OUT.png PIXELS                (app icon, used by build.sh)
//   SatmuxBar --render-status OUT.png SCALE on|off        (preview of the menu bar glyph)
let args = CommandLine.arguments
if args.count >= 4, args[1] == "--render-icon" {
    try! Icon.appIconPNG(pixels: Int(args[3])!)!.write(to: URL(fileURLWithPath: args[2]))
    exit(0)
}
if args.count >= 5, args[1] == "--render-status" {
    let scale = CGFloat(Double(args[3])!)
    let px = NSSize(width: Icon.designSize.width * scale, height: Icon.designSize.height * scale)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(px.width), pixelsHigh: Int(px.height),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSColor.white.setFill(); NSRect(origin: .zero, size: px).fill()
    Icon.drawGlyph(in: NSRect(origin: .zero, size: px), color: .black, waves: args[4] == "on")
    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[2]))
    exit(0)
}

// SatmuxBar --selftest: runs the real on → off cycle headless and prints each
// state. It does change the Mac's proxy settings, and restores them at the end.
if args.count >= 2, args[1] == "--selftest" {
    MainActor.assumeIsolated {
        let s = Satmux()
        var sawOn = false
        s.onChange = {
            print("state: \(s.state)  carriers: \(s.carriers)")
            if s.state == .on && !sawOn {
                sawOn = true
                if ProcessInfo.processInfo.environment["SATMUX_SELFTEST_KILL"] == "1" {
                    // Simulate a crash: kill the client and expect the app to unroute.
                    _ = Satmux.capture("/usr/bin/pkill", ["-f", "satmux.py client"])
                    DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                        print("after crash: state=\(s.state) stale=\(s.proxiesLookStale()) \(Satmux.capture("/usr/sbin/networksetup", ["-getsocksfirewallproxy", "Wi-Fi"]).split(separator: "\n").first ?? "")")
                        exit(0)
                    }
                    return
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                    let out = Satmux.capture("/usr/bin/curl", ["-s", "--max-time", "10", "--socks5-hostname", "127.0.0.1:1080", "https://checkip.amazonaws.com"])
                    print("egress IP via client SOCKS 127.0.0.1:1080: \(out.trimmingCharacters(in: .whitespacesAndNewlines))")
                    print("networksetup: \(Satmux.capture("/usr/sbin/networksetup", ["-getsocksfirewallproxy", "Wi-Fi"]).split(separator: "\n").prefix(3).joined(separator: " | "))")
                    s.stop { print("stale after off: \(s.proxiesLookStale())"); exit(0) }
                }
            }
            if case .failed = s.state, ProcessInfo.processInfo.environment["SATMUX_SELFTEST_KILL"] != "1" { exit(1) }
        }
        s.start()
        DispatchQueue.main.asyncAfter(deadline: .now() + 90) { print("timeout"); exit(2) }
        RunLoop.main.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let satmux = Satmux()
    private var item: NSStatusItem!
    private let menu = NSMenu()

    func applicationDidFinishLaunching(_ note: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        menu.delegate = self
        item.menu = menu
        satmux.onChange = { [weak self] in self?.refresh() }
        refresh()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard satmux.isActive else { return .terminateNow }
        satmux.stop { NSApp.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }

    func menuNeedsUpdate(_ menu: NSMenu) { rebuildMenu() }

    private func refresh() {
        guard let button = item.button else { return }
        let up = satmux.state == .on
        button.image = Icon.statusImage(linkUp: up)
        // Dim the glyph unless the link is up. Starting/stopping stay dimmed, with waves off.
        button.appearsDisabled = !up
        button.toolTip = "satmux: " + statusText
        if menu.numberOfItems > 0 { rebuildMenu() }
    }

    private var statusText: String {
        let host = satmux.config?.host ?? ""
        switch satmux.state {
        case .off: return "Off"
        case .starting: return "Connecting to \(host)… (\(satmux.carriers) carriers)"
        case .on: return "On · \(satmux.carriers)/\(satmux.config?.carriers ?? 0) carriers · \(host)"
        case .stopping: return "Turning off…"
        case .failed(let msg): return "Error: \(msg)"
        }
    }

    private func rebuildMenu() {
        menu.removeAllItems()

        let status = NSMenuItem(title: statusText, action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)

        if satmux.proxiesLookStale() {
            let warn = NSMenuItem(title: "⚠︎ Proxies still point at satmux, but it isn't running", action: nil, keyEquivalent: "")
            warn.isEnabled = false
            menu.addItem(warn)
        }
        menu.addItem(.separator())

        let title: String
        switch satmux.state {
        case .off, .failed: title = "Turn satmux On"
        case .starting: title = "Cancel"
        case .on: title = "Turn satmux Off"
        case .stopping: title = "Turning off…"
        }
        let toggle = NSMenuItem(title: title, action: #selector(toggle), keyEquivalent: "")
        toggle.target = self
        toggle.isEnabled = satmux.state != .stopping
        menu.addItem(toggle)

        menu.addItem(.separator())
        addItem("Open Log", #selector(openLog))
        addItem("Reset Proxy Settings", #selector(resetProxies))
        let login = addItem("Open at Login", #selector(toggleLogin))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(.separator())
        addItem("Quit Satmux", #selector(quit), key: "q")
    }

    @discardableResult
    private func addItem(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let mi = NSMenuItem(title: title, action: action, keyEquivalent: key)
        mi.target = self
        menu.addItem(mi)
        return mi
    }

    @objc private func toggle() { satmux.toggle() }
    @objc private func openLog() { NSWorkspace.shared.open(Satmux.logURL) }
    @objc private func resetProxies() { satmux.resetProxies() }
    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch {
            Satmux.appendLog("login item: \(error.localizedDescription)")
            let alert = NSAlert(error: error)
            alert.runModal()
        }
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
