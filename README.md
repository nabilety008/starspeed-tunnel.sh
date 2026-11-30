English | [فارسی](README.fa.md)

# StarSpeed Tunnel

Safe, interactive multi-lane reverse-SSH tunneling through an Iran server for
existing Xray/3x-ui inbounds. The tool manages HAProxy, SSH lanes and systemd
units; it does not modify Xray/3x-ui.

## Key features

- Four independent reverse-SSH lanes per foreign server.
- HAProxy round-robin balancing and lane failover.
- One fixed foreign server can manage independent tunnels to successive Iran servers.
- Validation and timestamped backups before HAProxy changes.
- Idempotent setup, scoped repair, full foreign-side removal and orphan cleanup.
- Zero-password, short-lived and single-use setup-code pairing.
- Automatic cryptographic SSH host-key verification.
- Automatic key authorization, lane startup and bounded readiness checks.
- English-only CLI for consistent SSH terminal rendering.

## Quick Install / Run

### Install & Run (curl — Recommended)

```bash
curl -fsSL https://raw.githubusercontent.com/nabilety008/starspeed-tunnel.sh/main/install.sh | sudo bash
```

### Install & Run (wget — Alternative)

```bash
wget -qO- https://raw.githubusercontent.com/nabilety008/starspeed-tunnel.sh/main/install.sh | sudo bash
```

### Run Only (Already Installed)

```bash
sudo /usr/local/sbin/starspeed-tunnel
```

The installer validates the complete download and atomically installs it at
`/usr/local/sbin/starspeed-tunnel`. Reinstallation updates only the executable;
configuration under `/etc/starspeed-tunnel` is preserved.
To update, rerun either Install & Run command above; active services and
configuration are not replaced by the installer.

## Supported operating systems

- Ubuntu 22.04 LTS
- Ubuntu 24.04 LTS
- Ubuntu 26.04 LTS

Required components are Bash, systemd, OpenSSH and HAProxy. Missing runtime
packages can be installed through APT. The tool does not alter UFW, nftables or
iptables rules.

## How it works

```text
Client -> Iran public frontend -> HAProxy -> 4 reverse-SSH lanes
       -> Foreign server -> existing Xray inbound
```

Each Iran server owns its public frontend and lane allocation. The fixed
foreign server assigns an independent local tunnel ID to each Iran endpoint;
that ID owns its state, pinned host key, lane key and four systemd units.

## Configuration guide

1. On a new Iran server run the normal installer/command, choose
   `1) Iran server`, then `1) Setup Iran Server`. Enter only the number of
   foreign servers and one public tunnel port for each, then copy each setup code.
   Internal lane ports are allocated automatically and are never user inputs.
2. On the fixed foreign server choose `2) Foreign server` on first run, then
   `1) Create New Tunnel` and enter the Iran IP/hostname, one-time setup code,
   and this server's existing Xray inbound port. The code expires after ten
   minutes and is bound to the Iran slot, public/lane ports and SSH identity. Local IDs
   are allocated separately, so a later Iran server can reuse Iran slot 1.
3. The tool verifies the SSH host key, enrolls a dedicated lane key through a
   forced command with no shell access, starts only that tunnel's lanes, and verifies the reverse listeners, HAProxy,
   frontend and TCP path automatically. WebSocket is also probed when detected.
4. Use `3) Delete Tunnel Completely` to remove one foreign-side tunnel even if
   its old Iran server is gone. This removes its units, processes, state, key
   and host pin, but cannot remove files on an inaccessible Iran server.
   Use `6) Cleanup Orphaned Services` for leftover local resources.

SSH control and four lane ports are managed automatically. Occupied public
ports are re-prompted. Existing v2 setup codes with an embedded Xray port
remain accepted; new v3 codes leave that choice to the foreign server.
New Iran setups prefer an available SSH control listener on 443 (or create a
separate key-only one); SSH 22 and `ssh.socket` are not reconfigured.
The Xray inbound must already exist and be listening. The setup code contains
a short-lived pairing credential: keep it private and obtain a fresh code if
it expires. The panel subscription must point to the **Iran public frontend**,
not the foreign Xray inbound port; this tool does not edit 3x-ui subscriptions.

## Advanced usage

| Foreign menu | Action |
| --- | --- |
| `1` | Create New Tunnel |
| `2` | List All Tunnels |
| `3` | Delete Tunnel Completely (foreign side, no Iran access required) |
| `4` | Tunnel Status (remote listeners and transport, not just systemd) |
| `5` | Repair Tunnel |
| `6` | Cleanup Orphaned Services |
| `7` | Exit |
| `8` | Uninstall StarSpeed Tunnel on this foreign host |

The installer runs the same script on both sides. A fresh host asks for its
Iran/Foreign role before showing a role-specific menu; choosing a role alone
does not change configuration. Existing role state still selects its menu.
`--iran-menu` remains available for an Iran host needing the legacy menu.
If SSH 22 is unreachable from abroad, the new setup code automatically uses
443 when SSH control is available there. `SST_IRAN_SSH_PORT=443` remains an
explicit override. A newly created listener uses a dedicated authorized-keys
file and an `ExecStartPre` for `/run/sshd`; `ssh.socket` and SSH 22 are not
changed. An external provider firewall may still need to allow control 443.

Useful options:

```bash
sudo /usr/local/sbin/starspeed-tunnel --status
sudo /usr/local/sbin/starspeed-tunnel --setup-code 1
sudo /usr/local/sbin/starspeed-tunnel --role
sudo /usr/local/sbin/starspeed-tunnel --help
sudo env SST_IRAN_SSH_PORT=443 /usr/local/sbin/starspeed-tunnel --iran-menu
```

The CLI is English-only. `--lang en` works normally; `--lang fa` remains
accepted for backward compatibility, prints an English notice and opens the
English menu.

Managed files are stored under `/etc/starspeed-tunnel`; lane units are named
`starspeed-tunnel-f<N>-lane<M>.service`. Foreign SSH material is stored in
`/root/.ssh/starspeed-tunnel_*`. Xray/3x-ui configuration remains read-only.
Internal lane details are hidden from normal status output; run
`sudo env SST_ADVANCED_STATUS=1 /usr/local/sbin/starspeed-tunnel --status` only
for advanced diagnostics.
Pairing codes are credentials: transfer them privately, use them promptly and
generate a fresh code after expiration. A code can enroll only one lane key for
its assigned node; retries with that same key are idempotent.

## Troubleshooting

1. Run menu option `4) Tunnel Status`. `TRANSPORT READY` verifies remote
   listeners and the public path, **not** VLESS authentication. Use an
   authorized client for a real end-to-end VPN test.
2. Validate HAProxy if its service or frontend is down:

   ```bash
   sudo haproxy -c -f /etc/haproxy/haproxy.cfg
   ```

3. Use menu option `5) Repair Tunnel` to rebuild scoped units
   from saved state, or restore a known-good backup.

Common causes:

- `nothing is listening on 127.0.0.1:<port>`: the foreign Xray inbound is not
  listening; StarSpeed does not create or alter it.
- `Lane N: DOWN`: inspect the corresponding foreign systemd lane service.
- `Iran SSH port 22 is unreachable`: if 443 is free on Iran, configure the
  dedicated 443 control listener there and generate a new setup code.
- `Missing privilege separation directory: /run/sshd`: update to v1.2.0;
  its dedicated control unit recreates this directory before every start.
- `host key not pinned`: verify the displayed SHA256 fingerprint out of band;
  unknown or changed keys are never accepted automatically.
- `automatic SSH authorization failed`: load an existing Iran administrative
  key into `ssh-agent`, run once with `SST_ADMIN_IDENTITY=/secure/key/path`, or
  use the one-time password prompt. The credential is never stored.

Tests run in disposable sandboxes:

```bash
bash tests/run-tests.sh
bash tests/syntax-check.sh
```

## License

MIT — see [LICENSE](LICENSE).
