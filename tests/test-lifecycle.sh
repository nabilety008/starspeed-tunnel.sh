#!/usr/bin/env bash
set -uo pipefail
# shellcheck source=tests/lib.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

t_start "fresh installation selects a role before setup"
sandbox_new role_choice
unset SST_LEGACY_MENU
out=$(run_menu '3')
assert_contains "$out" 'select this server role' "fresh host shows Iran/Foreign choice"
assert_contains "$out" 'StarSpeed Tunnel v1.2.3' "menu shows the script version"
assert_not_contains "$out" 'Ubuntu 24.04' "menu does not label the OS version as the script version"
assert_no_file "$STATE/role" "leaving role selection changes no state"
out=$(run_menu $'1\n2')
assert_contains "$out" 'Foreign tunnel creation runs on the foreign server' "Iran menu rejects foreign setup"
assert_no_file "$STATE/role" "role is not persisted before setup"
out=$(run_menu $'2\n7')
assert_contains "$out" 'foreign-server management' "foreign choice opens the correct menu"

# Both setup codes use Iran slot 1; the foreign must allocate independent IDs.
sandbox_new iran_a
unset SST_LEGACY_MENU
run_menu "$(printf '1\n%s' "$(iran_answers 1 8585)")" >/dev/null
assert_eq "$(cat "$STATE/role")" iran "Iran setup persists Iran role"
code_a=$(run_sst --setup-code 1 | tr -d '\r\n')
sandbox_new iran_b
run_menu "$(iran_answers 1 8586)" >/dev/null
code_b=$(run_sst --setup-code 1 | tr -d '\r\n')

sandbox_new foreign
unset SST_LEGACY_MENU
listen_on 45438
t_start "foreign menu creates two distinct tunnels from Iran slot 1"
run_menu "$(printf '2\n1\n198.51.100.10\n%s\n45438\n' "$code_a")" >/dev/null
assert_eq "$(cat "$STATE/role")" foreign "foreign setup persists Foreign role"
run_menu "$(printf '1\n198.51.100.11\n%s\n45438\n' "$code_b")" >/dev/null
assert_file "$STATE/foreign-1.env" "first tunnel has state #1"
assert_file "$STATE/foreign-2.env" "second tunnel has state #2"
assert_contains "$(cat "$STATE/foreign-2.env")" 'REMOTE_ID=1' "local ID is separate from Iran slot"
assert_file "$SD/starspeed-tunnel-f2-lane4.service" "second tunnel has independent units"

t_start "legacy Iran menu cannot overwrite an active foreign tunnel"
before=$(cat "$STATE/foreign-1.env")
out=$(run_menu '1' --iran-menu)
assert_contains "$out" 'would overwrite their state' "Iran setup is refused on an active foreign host"
assert_eq "$(cat "$STATE/foreign-1.env")" "$before" "existing foreign state is unchanged"

t_start "same Iran endpoint cannot reuse another tunnel's reverse lane ports"
conflict_output=$(run_menu "$(printf '1\n198.51.100.10\n%s\n45438\n' "$code_b")" 2>&1)
assert_contains "$conflict_output" "conflicts with another saved tunnel" "port collision rejected before provisioning"
assert_no_file "$STATE/foreign-3.env" "conflicting tunnel not registered"

t_start "deletion works with Iran unreachable and preserves the other tunnel"
before=$(cat "$STATE/foreign-2.env")
FAKE_SSH_FAIL=1 run_menu $'3\n1\ny' >/dev/null
assert_no_file "$STATE/foreign-1.env" "deleted tunnel state removed"
assert_no_file "$SD/starspeed-tunnel-f1-lane1.service" "deleted tunnel unit removed"
assert_no_file "$SSH_DIR/starspeed-tunnel_f1" "dedicated private key removed"
assert_no_file "$SSH_DIR/starspeed-tunnel_iran1" "dedicated host pin removed"
assert_eq "$(cat "$STATE/foreign-2.env")" "$before" "other tunnel state untouched"
assert_file "$SD/starspeed-tunnel-f2-lane1.service" "other tunnel unit untouched"

t_start "deletion frees the ID for a new Iran tunnel"
run_menu "$(printf '1\n198.51.100.10\n%s\n45438\n' "$code_a")" >/dev/null
assert_file "$STATE/foreign-1.env" "new tunnel reuses free local ID"
assert_file "$SD/starspeed-tunnel-f1-lane1.service" "new tunnel starts fresh lane units"

t_start "scoped foreign repair restores one missing lane without touching tunnel 2"
before=$(cat "$STATE/foreign-2.env")
"$SST_SYSTEMCTL" stop starspeed-tunnel-f1-lane1.service
rm -f "$SD/starspeed-tunnel-f1-lane1.service"
run_menu $'5\n1\ny\ny' >/dev/null
assert_file "$SD/starspeed-tunnel-f1-lane1.service" "missing lane unit recreated"
assert_eq "$(cat "$STATE/foreign-2.env")" "$before" "other tunnel state unchanged by repair"

t_start "orphan cleanup removes only untracked StarSpeed artifacts"
printf 'orphan\n' >"$SD/starspeed-tunnel-f3-lane1.service"
printf 'orphan\n' >"$SSH_DIR/starspeed-tunnel_f3"
printf 'broken\n' >"$STATE/foreign-4.env"
run_menu $'6\ny\ny' >/dev/null
assert_no_file "$SD/starspeed-tunnel-f3-lane1.service" "orphan unit removed"
assert_no_file "$SSH_DIR/starspeed-tunnel_f3" "orphan key removed"
assert_no_file "$STATE/foreign-4.env" "invalid orphan state removed"
assert_file "$STATE/foreign-1.env" "valid tunnel #1 preserved"
assert_file "$STATE/foreign-2.env" "valid tunnel #2 preserved"

t_start "in-memory orphan service without a unit file is found and stopped"
"$SST_SYSTEMCTL" start starspeed-tunnel-f4-lane1.service
if bash -c 'source "$1" --help >/dev/null; tunnel_id_available 4' _ "$SCRIPT" >/dev/null 2>&1; then
  t_fail "active orphan ID is not reusable"
else
  t_ok "active orphan ID is not reusable"
fi
run_menu $'6\ny' >/dev/null
if [[ $("$SST_SYSTEMCTL" is-active starspeed-tunnel-f4-lane1.service 2>/dev/null || true) == active ]]; then
  t_fail "in-memory orphan service stopped"
else
  t_ok "in-memory orphan service stopped"
fi

t_start "status detects remote failure despite active local units"
out=$(FAKE_SSH_HEALTH_FAIL=1 run_sst --status || true)
assert_contains "$out" "DEGRADED" "remote failure is not called ready"

t_start "repair reports remote transport failure instead of claiming success"
out=$(FAKE_SSH_HEALTH_FAIL=1 run_menu $'5\n1\nn')
assert_contains "$out" "still unhealthy" "foreign repair surfaces remote failure"

t_start "foreign uninstall removes all local tunnels without touching Xray"
run_menu $'8\ny' >/dev/null
assert_no_file "$STATE/foreign-1.env" "first foreign tunnel removed"
assert_no_file "$STATE/foreign-2.env" "second foreign tunnel removed"
assert_no_file "$SD/starspeed-tunnel-f1-lane1.service" "first lane unit removed"
assert_no_file "$SSH_DIR/starspeed-tunnel_f2" "second dedicated key removed"
assert_file "$SCRIPT" "project entrypoint is preserved in the test sandbox"

sandbox_new failed_create
unset SST_LEGACY_MENU
listen_on 45438
t_start "failed pairing cleans new local state, key and units"
out=$(FAKE_SSH_FAIL=1 run_menu "$(printf '2\n1\n198.51.100.10\n%s\n45438\n' "$code_a")")
assert_not_contains "$out" "unbound variable" "failed pairing never trips an unbound pairkey trap"
assert_no_file "$STATE/foreign-1.env" "failed setup state removed"
assert_no_file "$SSH_DIR/starspeed-tunnel_f1" "failed setup private key removed"
assert_no_file "$SD/starspeed-tunnel-f1-lane1.service" "failed setup unit removed"

t_start "partial lane startup failure also rolls back all local resources"
FAKE_SYSTEMD_FAIL_ON_START=starspeed-tunnel-f1-lane2.service run_menu "$(printf '2\n1\n198.51.100.10\n%s\n45438\n' "$code_a")" >/dev/null
assert_no_file "$STATE/foreign-1.env" "partial startup state removed"
assert_no_file "$SD/starspeed-tunnel-f1-lane1.service" "started sibling lane unit removed"
assert_no_file "$SSH_DIR/starspeed-tunnel_f1" "partial startup private key removed"

t_start "blocked SSH 22 reports safe 443 alternative without writing state"
out=$(FAKE_TCP_PROBE_FAIL_PORTS=22 run_menu "$(printf '2\n1\n198.51.100.10\n%s\n45438\n' "$code_a")")
assert_contains "$out" "port 443 is reachable" "443 advice is explicit"
assert_no_file "$STATE/foreign-1.env" "unreachable control port creates no state"

sandbox_new iran_443
printf '#!/bin/sh\nexit 0\n' >"$SANDBOX/sshd"
chmod +x "$SANDBOX/sshd"
t_start "dedicated SSH 443 unit preserves ssh.socket and creates /run/sshd"
unset SST_IRAN_SSH_PORT
picked=$(PATH="$SANDBOX:$PATH" bash -c 'source "$1" --help >/dev/null; select_iran_ssh_control_port; printf "%s" "$IRAN_SSH_PORT"' _ "$SCRIPT")
assert_eq "$picked" "443" "fresh Iran automatically selects an isolated SSH control port"
PATH="$SANDBOX:$PATH" SST_IRAN_SSH_PORT=443 bash -c 'source "$1" --help >/dev/null; ensure_iran_ssh_control' _ "$SCRIPT" >/dev/null
assert_file "$SD/starspeed-tunnel-sshd-443.service" "dedicated SSH unit created"
assert_contains "$(cat "$SD/starspeed-tunnel-sshd-443.service")" 'ExecStartPre=/usr/bin/install -d -m 0755 /run/sshd' "runtime directory recreated before every start"
assert_contains "$(cat "$SD/starspeed-tunnel-sshd-443.service")" "AuthorizedKeysFile=$BASE/ssh-control-authorized_keys" "443 accepts only scoped tunnel keys"
assert_no_file "$FAKE_SYSTEMD_STATE/ssh.socket.active" "original SSH socket not restarted"

t_start "443 pairing keys are not added to ordinary SSH 22 authorization"
PATH="$SANDBOX:$PATH" SST_IRAN_SSH_PORT=443 bash -c 'source "$1" --help >/dev/null; write_state 1 8585 45438 46101 46102 46103 46104; set_role iran; emit_setup_code 1 >/dev/null' _ "$SCRIPT"
assert_file "$BASE/ssh-control-authorized_keys" "dedicated 443 authorized-keys file exists"
assert_no_file "$SSH_DIR/authorized_keys" "ordinary SSH 22 keys are untouched"
code=$(PATH="$SANDBOX:$PATH" bash -c 'source "$1" --help >/dev/null; emit_setup_code 1' _ "$SCRIPT")
assert_contains "$(printf '%s' "$code" | base64 -d)" 'IRAN_SSH_PORT=443' "fresh setup code retains automatically selected SSH 443"

t_start "forced lane-health command checks actual listeners"
if PATH="$SANDBOX:$PATH" bash -c 'source "$1" --help >/dev/null; lane_health_handler 1' _ "$SCRIPT" >/dev/null 2>&1; then
  t_fail "missing reverse listeners are rejected"
else
  t_ok "missing reverse listeners are rejected"
fi
printf 'global\n    maxconn 100\ndefaults\n    mode tcp\n' >"$HC"
listen_on '8585,46101,46102,46103,46104'
if PATH="$SANDBOX:$PATH" bash -c 'source "$1" --help >/dev/null; lane_health_handler 1' _ "$SCRIPT" >/dev/null 2>&1; then
  t_ok "all actual listeners are accepted"
else
  t_fail "all actual listeners are accepted"
fi

summary
