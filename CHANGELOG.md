# Changelog

## 1.2.3 — 2026-11-30

- Reuse an existing SSH control listener on 443 or create an isolated key-only listener when available; SSH 22 and `ssh.socket` stay untouched.
- Avoid the unbound `pairkey` cleanup error and treat a successful TCP connect as reachability, not proof of VLESS authentication.
- Scope Iran-side lane-key cleanup to the selected tunnel and support foreign-side full uninstall.
- Report transport readiness separately from real VLESS client success.
- Preserve the selected SSH control port when regenerating setup codes in a new process.
- Retry public WebSocket checks while HAProxy backends become healthy after lane startup.

## 1.2.2 — 2026-11-30

- Iran setup now asks only for foreign count and one public frontend port per foreign; the foreign selects its local Xray inbound port.
- New v3 setup codes carry an unset inbound, while existing v2 codes and tunnel state remain compatible.
- Occupied frontend ports are re-prompted; aborted setup does not activate an empty HAProxy configuration or report success.
- The first-run role menu displays the actual StarSpeed script version.

## 1.2.1 — 2026-11-30

- Fixed fresh-host role detection: choose Iran or Foreign before a tunnel setup menu appears.
- Prevented an Iran setup menu from launching foreign tunnel creation or overwriting existing foreign tunnel state.
- Kept recorded roles and active tunnels unchanged on update.

## 1.2.0 — 2026-11-29

- Added a foreign-server management menu with independent local tunnel IDs.
- Added scoped deletion and orphan cleanup without requiring the old Iran server.
- Cleaned partial local resources after failed new-tunnel setup.
- Added remote lane and public-transport checks to status; active systemd alone is no longer reported as ready.
- Added optional key-only SSH control on a free Iran port 443, with a dedicated authorized-keys file and `/run/sshd` recreation. SSH 22 and `ssh.socket` remain untouched.
- Forced newly enrolled lane keys to a read-only health command; reverse-port permissions remain lane-scoped.
- Preserved existing Iran setup and legacy tunnel state formats.
