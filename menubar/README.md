<p align="center">
  <img src="assets/AppIcon.png" width="160" alt="Satmux app icon: an airplane with a satellite above it">
</p>

<h1 align="center">Satmux</h1>

<p align="center">A macOS menu bar switch for the local side of <a href="https://github.com/Th0rgal/satmux">satmux</a>.</p>

---

Satmux puts a plane-and-satellite icon in the menu bar. One click starts the satmux client and
routes the Mac through it: system proxies, `git`, `gh`, and the `launchctl` environment. Another
click puts everything back. It works with the ground VM that this repo deploys (see the
[top-level README](../README.md)).

## Requirements

- macOS 14 (Sonoma) or later, on Apple silicon or Intel
- Swift 6 toolchain (Xcode or the Command Line Tools), to build
- A checkout of [satmux](https://github.com/Th0rgal/satmux). By default it's expected at
  `../../satmux` relative to this folder, i.e. next to `satmux-ground`.
- `python3` 3.9 or later
- The ground VM deployed (`tofu apply` in the repo root), with this repo's OpenTofu state on your Mac

## Install

Satmux needs a deployed ground VM and this repo's OpenTofu state on your Mac, so run setup first.
From the repo root:

```bash
bin/ground setup-mac          # writes the config and stores the PSK in your login keychain
```

Then either install a release, or build it yourself.

### From a release

Download `Satmux-<version>.zip` from the
[Releases page](https://github.com/nckroy/satmux-ground/releases), check it, and install:

```bash
shasum -a 256 -c Satmux-1.0.0.zip.sha256
ditto -x -k Satmux-1.0.0.zip ~/Applications
open ~/Applications/Satmux.app
```

Release builds are universal (Apple silicon and Intel) and **ad-hoc signed, not notarized**. The
first time you open one, macOS blocks it. Go to **System Settings → Privacy & Security**, click
**Open Anyway** next to the Satmux message, and confirm. If you've verified the checksum, you can
instead remove the quarantine flag: `xattr -dr com.apple.quarantine ~/Applications/Satmux.app`.

### From source

```bash
menubar/build.sh install      # builds, signs (ad-hoc), installs to ~/Applications, launches
```

`setup-mac` is a one-time step. Rerun it if the PSK is rotated, the VM moves to a new IP, or the
satmux checkout or Python moves. Set `SATMUX_DIR`, `PYTHON` or `CARRIERS` to override the defaults.

If the icon doesn't appear, macOS may have hidden it in the menu bar overflow (`•••`). Drag it out,
or allow it under **System Settings → Menu Bar**.

## Using it

| Icon | State |
|---|---|
| Dimmed, no signal arcs | Off, connecting, turning off, or error |
| Full, with signal arcs | On: client connected, Mac routed through satmux |

Menu:

- **Status line**: e.g. `On · 12/12 carriers · 203.0.113.10`, `Connecting… (0 carriers)`, or the error.
- **Turn satmux On / Off**: the main toggle. While it's connecting, the same item reads **Cancel**.
- **Open Log**: opens `~/Library/Logs/Satmux/satmux.log`.
- **Reset Proxy Settings**: runs `satmux-macos off` no matter what state the app is in. Use it if
  the proxies were left on, for example after a force-quit. The menu shows a warning when the
  Wi-Fi SOCKS proxy points at `127.0.0.1` but no satmux client is running.
- **Open at Login**: registers the app as a login item.
- **Quit Satmux** (⌘Q): turns satmux off first if it's on.

### On a flight

1. Connect to the cabin Wi-Fi and get through its captive portal.
2. Pause Tailscale or any other UDP VPN.
3. Click the icon, then **Turn satmux On**. Over a geostationary link, expect a few seconds before
   the first carrier connects.
4. After landing: **Turn satmux Off**.

## How it works

```text
Turn On:   read config + PSK ─▶ start `python3 satmux.py client` ─▶ wait for "Ready!" + ≥1 carrier
           ─▶ `satmux-macos on <host>` ─▶ On
Turn Off:  `satmux-macos off` ─▶ SIGTERM the client (SIGKILL after 3 s) ─▶ Off
Client dies while On:  `satmux-macos off` immediately ─▶ Error (state shown in the menu)
No carrier within 60 s:  stop the client ─▶ Error
```

- **Config**: `~/.config/satmux/config.json`. It isn't secret:

  ```json
  {
    "host": "203.0.113.10",
    "port": 8444,
    "carriers": 12,
    "python": "/opt/homebrew/bin/python3",
    "satmuxDir": "/Users/you/Documents/git/satmux"
  }
  ```

- **PSK**: a generic password in the login keychain (service `satmux-psk`, account `psk`).
  `setup-mac` creates it by feeding `security -i` on stdin, so the key never appears in a process
  list. The app reads it with `/usr/bin/security`, the same tool that created it, so macOS doesn't
  prompt for keychain access. The PSK reaches the client only through its environment.
- **Routing**: the app doesn't change any settings itself. It runs satmux's own `bin/satmux-macos`,
  which sets:
  - the Wi-Fi SOCKS and HTTP(S) proxies (`networksetup`)
  - `http.proxy` in `~/.gitconfig`
  - `gh`'s `http_unix_socket`
  - the `launchctl` `HTTP(S)_PROXY` / `ALL_PROXY` / `NO_PROXY` variables
- **Carrier count**: the app counts the client's ESTABLISHED TCP connections to the ground VM
  (`lsof`) once a second. The client logs carriers coming up but not going down, so its log alone
  can't give a live count.
- **PATH**: GUI apps don't inherit your shell's `PATH`. Child processes get
  `/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin`, and the Python path comes from
  the config.

## Files

| Path | What |
|---|---|
| `~/Applications/Satmux.app` | The installed app |
| `~/.config/satmux/config.json` | Host, port, carriers, python path, satmux checkout |
| Login keychain → `satmux-psk` | The PSK |
| `~/Library/Logs/Satmux/satmux.log` | App events, client output, `satmux-macos` output |

## Troubleshooting

| Symptom | Fix |
|---|---|
| `No config at …` | Run `bin/ground setup-mac`. |
| `satmux PSK not found in keychain` | Run `bin/ground setup-mac`. |
| `No carrier connected within 60 s` | Check that you're through the captive portal. Then check that the ground VM is up (`bin/ground check` on a normal network), and that the cabin network allows TCP 8444. |
| `Client exited (code 1)` | Open the log. A common cause: something else is already listening on 1080/8080/8081, such as a satmux client started in a terminal. |
| Internet broken after a crash or force-quit | Use **Reset Proxy Settings**, or run `../satmux/bin/satmux-macos off`. |
| `satmux-macos on failed` | Open the log. The Wi-Fi network service must be named `Wi-Fi`. |
| Icon missing | Look in the `•••` overflow, or **System Settings → Menu Bar**. |

## Development

```bash
swift build -c release                                       # build the binary only
./build.sh                                                   # build build/Satmux.app (universal)
./build.sh release                                           # + dist/Satmux-<version>.zip and .sha256
.build/release/SatmuxBar --selftest                          # real on → off cycle, headless
SATMUX_SELFTEST_KILL=1 .build/release/SatmuxBar --selftest   # kills the client while on; proxies must reset
.build/release/SatmuxBar --render-status out.png 16 on       # preview the menu bar glyph (scale 16)
.build/release/SatmuxBar --render-icon out.png 1024          # render the app icon
```

Both selftests change the Mac's proxy settings for a few seconds, and restore them at the end.

- **Icon**: the menu bar glyph and the app icon are drawn in code (`Sources/SatmuxBar/Icon.swift`).
  The plane is the SF Symbol `airplane`; the satellite and signal arcs are paths. To update the
  logo above after changing the drawing, run
  `.build/release/SatmuxBar --render-icon assets/AppIcon.png 512`.
- **Releasing**: bump `CFBundleShortVersionString` in `Info.plist`, then run `./build.sh release`.
  Tag `app-v<version>`, then attach the zip and `.sha256` to a GitHub release.
- **Signing**: `build.sh` assembles and signs the bundle in a temp directory, then copies it to
  `build/`. The repo lives in iCloud-synced `~/Documents`, and the sync layer adds Finder
  attributes to bundles there, which makes `codesign` fail.

| Source | Role |
|---|---|
| `Sources/SatmuxBar/main.swift` | App entry, status item and menu, build/test flags |
| `Sources/SatmuxBar/Satmux.swift` | Client process, state machine, routing on/off, crash handling |
| `Sources/SatmuxBar/Config.swift` | Config file and keychain access |
| `Sources/SatmuxBar/Icon.swift` | Menu bar glyph and app icon drawing |
| `Info.plist` | Bundle metadata: `net.nicoleroy.satmux-bar`, version, `LSUIElement` (no Dock icon) |
| `build.sh` | Bundle, icon set, ad-hoc signing, install |

## Uninstall

```bash
osascript -e 'quit app "Satmux"'
rm -rf ~/Applications/Satmux.app ~/.config/satmux ~/Library/Logs/Satmux
security delete-generic-password -s satmux-psk -a psk
```

If you turned on **Open at Login**, turn it off before deleting the app, or remove the app under
**System Settings → General → Login Items**.

## License

Copyright 2026 Nicole Roy. Licensed under the [Apache License, Version 2.0](../LICENSE).

satmux itself is a separate project with its own license (MIT), and isn't included here.
