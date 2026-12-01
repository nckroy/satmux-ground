# satmux-ground

Infrastructure and tooling for running [satmux](https://github.com/Th0rgal/satmux) on inflight Wi-Fi:

- **Ground VM** (OpenTofu, AWS): the server side of satmux, on a small always-on EC2 instance
  with a static IP.
- **[Satmux.app](menubar/README.md)** (macOS): a menu bar switch that starts the local satmux
  client and routes the Mac through it.
- **`bin/ground`**: a command-line helper for the VM and the local client.

Deployments target a single AWS account, set in `aws_account_id`. The provider's
`allowed_account_ids` refuses to touch any other account.

## Repository layout

| Path | What |
|---|---|
| `versions.tf` | OpenTofu and provider pins, AWS provider (account guard, default tags) |
| `variables.tf` | Region, instance type, port, allowed CIDRs, pinned satmux commit + checksum |
| `main.tf` | Network, security group, PSK, IAM, instance, Elastic IP |
| `outputs.tf` | Instance ID, region, IP, port, PSK (sensitive) |
| `templates/user-data.sh.tftpl` | First-boot setup: swap, satmux, BBR, PSK fetch, systemd units, weekly patching |
| `bin/ground` | Helper for VM control, the local client, and Mac setup |
| `menubar/` | Satmux.app source. See [menubar/README.md](menubar/README.md) |
| `personal.auto.tfvars.example` | Template for your account ID and profile (copy to the gitignored `personal.auto.tfvars`) |
| `.opentofu-version`, `.terraform.lock.hcl` | Tool version pin and provider lock file |
| `LICENSE`, `NOTICE` | Apache License 2.0, copyright notice |

## Prerequisites

- [OpenTofu](https://opentofu.org) 1.12.5 (`.opentofu-version`). Not Terraform.
- AWS CLI v2 with credentials for the target account (e.g. an SSO profile)
- Optional: the [Session Manager plugin](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager-working-with-install-plugin.html), for `bin/ground shell` / `logs`
- A local checkout of [satmux](https://github.com/Th0rgal/satmux) next to this repo
  (`../satmux`), or set `SATMUX_DIR`

## Ground VM

### What it builds

| Piece | Choice | Why |
|---|---|---|
| Instance | `t4g.micro` (1 GiB), Amazon Linux 2023 arm64, 8 GiB gp3 (encrypted), 1 GiB swap file | A `t4g.nano` (512 MiB) was OOM-killed by a single `dnf` run. Python 3.9 ships in the AMI, so nothing extra is installed. |
| Network | Default VPC, Elastic IP (static IPv4), SG opens only TCP `8444` | The address stays the same across reboots and rebuilds. No NAT charges and no SSH port. |
| Access | SSM Session Manager (`AmazonSSMManagedInstanceCore`) | Shell access with no key pair and no port 22. |
| PSK | `random_id` (32 bytes), stored as SSM `SecureString` `/satmux/psk` | The VM fetches it on every boot. The role can read only that parameter. |
| satmux | `satmux.py` from a pinned commit, `sha256`-verified at boot | The VM runs exactly the code that was reviewed. |
| Service | systemd, `DynamicUser`, sandboxed, `IPAddressDeny=169.254.169.254`, `OOMScoreAdjust=-800` | Someone holding the PSK can use the relay, but can't get role credentials from IMDS through it. satmux is the last process the OOM killer picks. |
| Kernel | BBR + `fq`, 4 MiB socket buffer ceilings | What satmux expects on the ground side. |
| Patching | systemd timer: `dnf --releasever=latest upgrade`, then reboot, every Monday 02:00 America/Denver | Unattended updates. A missed window is skipped, not caught up at boot. |

### Cost (us-east-2, on-demand)

| | Running 24/7 | Stopped |
|---|---|---|
| t4g.micro | ~$6.13/mo | $0 |
| Elastic IP | ~$3.65/mo | ~$3.65/mo (billed while stopped too) |
| 8 GiB gp3 | ~$0.64/mo | ~$0.64/mo |

The VM is meant to **run all the time**, about $10.40 a month, so the Monday patch window always
runs. Stopping it (`bin/ground down`) cuts the cost to about $4.30 a month, but it also skips
patching for as long as it's stopped.

### Deploy

```bash
cp personal.auto.tfvars.example personal.auto.tfvars   # set aws_account_id (+ aws_profile)
aws sso login --profile <your-profile>                  # or however you get credentials
tofu init
tofu plan
tofu apply
bin/ground check              # satmux answering on <ip>:8444
```

### Weekly patching

Every Monday at 02:00 Mountain Time (America/Denver, so it follows daylight saving), the VM runs
`dnf --releasever=latest upgrade` and reboots. On Amazon Linux 2023, a plain `dnf upgrade` stays on
the AMI's release and installs almost nothing, which is why `--releasever=latest` is needed. If
you're in the air at that time, the relay drops for about a minute. The client reconnects its
carriers by itself, at most 5 seconds apart. Connections that were open at the time will break.

To run the patch job now: `bin/ground shell`, then `sudo systemctl start satmux-patch.service`.

## On a flight

**With the app** (recommended): click the menu bar icon → **Turn satmux On**. See
[menubar/README.md](menubar/README.md) for setup.

**From a terminal**. Neither way needs AWS credentials on board:

```bash
bin/ground client &           # local satmux client, 12 carriers, IP + PSK from tofu state
../satmux/bin/satmux-macos on "$(bin/ground ip)"
../satmux/bin/satmux-bench    # optional
```

After landing:

```bash
../satmux/bin/satmux-macos off
kill %1                       # or Ctrl-C the client
```

## `bin/ground`

| Command | What |
|---|---|
| `status` | Instance ID, state, type, IP |
| `ip` | The static IP |
| `check` | Checks that satmux answers on the port (the server sends a 32-byte nonce) |
| `client` | Runs the local satmux client in the foreground (`CARRIERS=n` to override 12) |
| `setup-mac` | Writes `~/.config/satmux/config.json` and stores the PSK in the login keychain, for Satmux.app |
| `psk FILE` | Writes the PSK to `FILE` (mode 600) |
| `up` / `down` | Starts / stops the VM (`up` waits until satmux answers) |
| `shell` / `logs` | SSM shell / `journalctl -f` for satmux (needs the Session Manager plugin) |

`client`, `ip`, `psk` and `setup-mac` read only local OpenTofu state. The other commands call AWS.

## Changes

### Choosing a region

Put the VM near where your flight's satellite traffic lands on fiber. On the raw cabin
Wi-Fi, run `curl ipinfo.io` and check the egress country and ASN.

- US flights: `us-east-1`, `us-east-2`, or `us-west-2`
- Inmarsat GX / SITA (`AS206433`, Amsterdam): `eu-west-1` or `eu-central-1`
- APAC: `ap-southeast-1` or `ap-northeast-1`

`tofu apply -var region=…` *moves* the VM: it destroys the old one and creates a new one. An
Elastic IP belongs to one region and has `prevent_destroy` set, so a region move fails until you
remove that guard. After the move you get a new static IP, so rerun `bin/ground setup-mac`. To run
one VM per region at the same time, use a workspace per region. The IAM role and SSM parameter
names are global or fixed, so you'd first need to add a region suffix to `local.name`.

### Upgrading satmux

Set `satmux_commit` and `satmux_sha256` (`curl -sL <raw url> | shasum -a 256`) and apply. The VM
is replaced because its user data changed. The Elastic IP and PSK stay the same.

### Rotating the PSK

```bash
tofu apply -replace=random_id.psk
bin/ground shell              # then: sudo systemctl restart satmux-psk satmux
bin/ground setup-mac          # update the keychain copy for Satmux.app
```

### Rebuilding the VM

`tofu apply -replace=aws_instance.satmux` rebuilds the VM on the latest AL2023 AMI. New AMIs are
otherwise ignored (`lifecycle.ignore_changes = [ami]`). The VM keeps no state, so a rebuild is
safe. The Elastic IP moves to the new instance.

**Any edit to `templates/user-data.sh.tftpl` replaces the VM**, even a comment, because
`user_data_replace_on_change = true`. That's why the file has no license header.

## Troubleshooting

| Symptom | Check |
|---|---|
| `bin/ground check` fails | `bin/ground status`: is it `running`? Then `bin/ground logs`. |
| No SSM access | `aws ec2 get-console-output --instance-id <id> --latest`: the serial console works without the agent. |
| Boot problems | `/var/log/satmux-bootstrap.log` on the VM |
| Patch job | `journalctl -u satmux-patch` on the VM. `systemctl list-timers satmux-patch.timer` shows the next run. |
| OOM kills | `dmesg \| grep -i oom`. The swap file and `OOMScoreAdjust` are there because `dnf` exhausted 512 MiB once. |

## Security notes

- OpenTofu state is local and gitignored. **It contains the PSK. Don't commit it.**
- `personal.auto.tfvars` (account ID, profile) is gitignored too.
- The satmux port is open to `0.0.0.0/0`, because cabin egress IPs change from flight to flight.
  Every carrier must pass an HMAC challenge with the PSK, and connections that fail are dropped.
  Narrow the range with `allowed_cidrs` if you can.
- Anyone holding the PSK has an open TCP relay from the VM's IP. The relay can't reach the
  instance metadata service, so it can't get the role's credentials. The role can only read
  `/satmux/psk` and register with SSM.
- The VM has no SSH. Shell access goes through SSM, and so is logged in CloudTrail.

## License

Copyright 2026 Nicole Roy

Licensed under the Apache License, Version 2.0 (the "License"); you may not use these files except
in compliance with the License. You may obtain a copy of the License in [LICENSE](LICENSE) or at
<https://www.apache.org/licenses/LICENSE-2.0>.

Unless required by applicable law or agreed to in writing, software distributed under the License
is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or
implied. See the License for the specific language governing permissions and limitations under the
License.

satmux itself is not part of this repository. It's a separate project with its own license (MIT).
See [NOTICE](NOTICE).
