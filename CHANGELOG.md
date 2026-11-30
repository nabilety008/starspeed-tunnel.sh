# Changelog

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
