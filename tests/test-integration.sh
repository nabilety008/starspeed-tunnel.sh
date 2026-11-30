#!/usr/bin/env bash
# End-to-end menu flows against a fully fake /etc, systemd, haproxy and ssh.
#
# Covered: Iran setup, idempotent re-run, adding Foreign #2 without disturbing
# #1, foreign-side setup, authorize-key, status, repair, removing one foreign,
# uninstall, and rollback when 'haproxy -c' fails.
#
# shellcheck disable=SC1091  # lib.sh is located at runtime via BASH_SOURCE
# shellcheck disable=SC2012  # sandbox paths are known-safe, ls is fine here
# shellcheck source=tests/lib.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

sandbox_new integration

# Path names are rebound by every sandbox_new call, so re-export the ones the
# assertions below refer to.
FRAG1=$HAPROXY_DIR/foreign-1.cfg
FRAG2=$HAPROXY_DIR/foreign-2.cfg
UNIT1=$SD/starspeed-tunnel-f1-lane1.service
AUTH=$SSH_DIR/authorized_keys

# ---------------------------------------------------------------------------
t_start "Iran setup creates managed HAProxy config"
out=$(run_menu "$(iran_answers 1 45438)")
assert_file "$HC" "haproxy.cfg created"
assert_file "$FRAG1" "Foreign #1 fragment created"
assert_no_file "$FRAG2" "no Foreign #2 fragment yet"
assert_contains "$(cat "$HC")" "frontend starspeed-tunnel_f1" "fragment content inlined into the top-level config"
assert_no_grep "$HC" '^[[:space:]]*include[[:space:]]' "no include lines (haproxy has no include keyword)"
assert_contains "$(cat "$HC")" "starspeed-tunnel managed includes" "managed block is delimited"
assert_contains "$out" "haproxy -c passed validation" "complete candidate validated before activation"

t_start "fragment has one frontend, one backend and four distinct lanes"
frag=$(cat "$FRAG1")
assert_contains "$frag" "bind 0.0.0.0:45438" "frontend binds the agreed port"
assert_eq "$(grep -c '^frontend ' <<<"$frag")" "1" "exactly one frontend"
assert_eq "$(grep -c '^backend ' <<<"$frag")" "1" "exactly one lane backend"
assert_eq "$(grep -c '^    server ' <<<"$frag")" "4" "four lane servers"
lanes=$(grep -o '127\.0\.0\.1:[0-9]*' <<<"$frag" | sort -u)
assert_eq "$(wc -l <<<"$lanes")" "4" "all four lane targets are distinct"
assert_contains "$frag" "check inter 2s" "lane health checking enabled"
assert_eq "$(grep -c '^    mode tcp$' <<<"$frag")" "2" "frontend and backend explicitly force TCP mode"
assert_contains "$frag" "timeout client 1h" "frontend uses a long-lived client timeout"
assert_contains "$frag" "timeout server 1h" "backend uses a long-lived server timeout"

t_start "no traffic generation, shaping or fake-speed features"
combined=$(cat "$FRAG1" "$HC")
# Matched as whole HAProxy/keyword tokens so ordinary words such as
# "tcplog" or "check" in a comment cannot cause a false positive.
assert_no_grep_text "$combined" '\b(iperf|iperf3|upload|shaping|traffic[- ]?shap)' \
  "no traffic generation in the generated config"
assert_no_grep_text "$combined" '(^|[[:space:]])(tc|qdisc|ifb)[[:space:]]' \
  "no traffic shaping rules in the generated config"
assert_no_grep_text "$combined" '^[[:space:]]*rate[[:space:]]' \
  "no rate limiting in the generated config"
assert_no_grep_text "$combined" '(^|[[:space:]])delay[[:space:]]' \
  "no artificial delay in the generated config"

t_start "Iran enables haproxy at boot"
assert_eq "$("$SST_SYSTEMCTL" is-enabled haproxy)" "enabled" "haproxy enabled at boot"

t_start "Iran setup prints a usable setup code for the foreign"
code=$(grep -oE '[A-Za-z0-9+/=]{20,}' <<<"$out" | tail -1)
if [[ -n $code ]]; then
  t_ok "a setup code was printed for the foreign"
else
  t_fail "a setup code was printed for the foreign"
fi

# ---------------------------------------------------------------------------
t_start "re-running Iran setup is idempotent"
before_hc=$(cat "$HC"); before_frag=$(cat "$FRAG1")
run_menu "$(iran_rerun 1)" >/dev/null
assert_eq "$(cat "$HC")" "$before_hc" "haproxy.cfg byte-identical on re-run"
assert_eq "$(cat "$FRAG1")" "$before_frag" "fragment byte-identical on re-run"
assert_no_grep "$HC" '^[[:space:]]*include[[:space:]]' "still no include lines after the re-run"
assert_eq "$(grep -c 'managed includes' "$HC")" "2" "exactly one begin/end marker pair"

t_start "re-run does not consume a fresh port allocation"
assert_eq "$(lanes_of 1)" "46101 46102 46103 46104 " "stored lanes are preserved verbatim"

t_start "setup preserves unrelated HAProxy configuration"
mkdir -p "$HAPROXY_DIR/conf.d"
printf 'frontend operator_owned\n    bind :9999\n' >"$HAPROXY_DIR/conf.d/operator.cfg"
# HAProxy has no include keyword at all, so the operator-owned line is an
# ordinary comment: valid wherever the managed block puts it, and it must
# survive every rebuild untouched.
OPERATOR_LINE='# operator-owned line appended to haproxy.cfg'
printf '%s\n' "$OPERATOR_LINE" >>"$HC"
run_menu "$(iran_rerun 1)" >/dev/null
assert_file "$HAPROXY_DIR/conf.d/operator.cfg" "operator config file untouched"
assert_contains "$(cat "$HC")" "$OPERATOR_LINE" "operator's own line survived"

# ---------------------------------------------------------------------------
t_start "adding Foreign #2 leaves Foreign #1 byte-identical"
before1=$(cat "$FRAG1")
# Foreign #1 already exists, so the installer asks only for the new foreign.
run_menu "$(iran_answers 2 45439)" >/dev/null
assert_file "$FRAG2" "Foreign #2 fragment created"
assert_contains "$(cat "$FRAG2")" "bind 0.0.0.0:45439" "#2 frontend uses the second port"
assert_contains "$(cat "$HC")" "bind 0.0.0.0:45439" "top-level config now carries both foreigns"
assert_eq "$(cat "$FRAG1")" "$before1" "Foreign #1 fragment unchanged"

t_start "the two foreigns share no ports at all"
p1=$(grep -o '[0-9]\{4,5\}' <<<"$(cat "$FRAG1")" | sort -u)
p2=$(grep -o '[0-9]\{4,5\}' <<<"$(cat "$FRAG2")" | sort -u)
assert_eq "$(comm -12 <(printf '%s\n' "$p1") <(printf '%s\n' "$p2") | wc -l)" "0" \
  "no port number appears in both fragments"
assert_ne "$(front_of 1)" "$(front_of 2)" "state records different frontends"
assert_ne "$(lanes_of 1)" "$(lanes_of 2)" "state records different lane blocks"
for i in 1 2; do
  assert_file "$STATE/foreign-$i.env" "state file for foreign #$i exists"
done

# ---------------------------------------------------------------------------
t_start "foreign-side setup writes hardened, independent lane units"
# The foreign host is a different machine, so it gets its own sandbox. It only
# knows the Iran address, its foreign number, its Xray port and the setup code.
CODE1=$(run_sst --setup-code 1 | tr -d '\r\n')
sandbox_new foreignhost
FRAG1=$HAPROXY_DIR/foreign-1.cfg
FRAG2=$HAPROXY_DIR/foreign-2.cfg
UNIT1=$SD/starspeed-tunnel-f1-lane1.service
AUTH=$SSH_DIR/authorized_keys

# The existing Xray inbound must appear to be listening, otherwise the installer
# correctly refuses to proceed.
listen_on "45438"

# The v3 setup code leaves the Xray destination to the foreign server.
out=$(run_menu "$(printf '2\n198.51.100.10\n%s\n45438\n' "$CODE1")")
unit=$(cat "$UNIT1")
assert_contains "$out" "Transport Ready" "provisioning reports transport health without claiming VLESS authentication"
assert_contains "$(cat "$FAKE_SSH_LOG")" "enroll" "foreign setup automatically enrolls its lane key"
assert_contains "$(cat "$FAKE_SSH_LOG")" "StrictHostKeyChecking=yes" "pairing keeps strict host-key checking"
assert_contains "$(cat "$FAKE_SSH_LOG")" "health" "restricted pairing performs Iran-side health verification"
assert_contains "$unit" "root@198.51.100.10" "unit targets the Iran host"
assert_contains "$unit" "-R 127.0.0.1:46101:127.0.0.1:45438" "lane 1 forwards to the Xray inbound"
assert_contains "$unit" "WantedBy=multi-user.target" "unit starts at boot"
assert_contains "$unit" "Restart=always" "unit restarts on failure"
assert_contains "$unit" "RestartSec=" "restart has a backoff"
assert_contains "$unit" "BatchMode=yes" "unit can never prompt for a password"
assert_contains "$unit" "ExitOnForwardFailure=yes" "unit fails fast when a forward breaks"
assert_contains "$unit" "ServerAliveInterval=" "unit keeps the tunnel alive"
assert_contains "$unit" "ServerAliveCountMax=" "unit gives up after repeated loss"
assert_contains "$unit" "TCPKeepAlive=yes" "unit enables TCP keepalive"
assert_contains "$unit" "UserKnownHostsFile=" "unit pins a dedicated known_hosts"
assert_not_contains "$unit" "StrictHostKeyChecking=no" "host key checking is never disabled"
assert_not_contains "$unit" 'StrictHostKeyChecking=accept-new' "host key checking is never weakened"

t_start "each of the four lanes is a separate unit with its own forward"
for n in 1 2 3 4; do
  assert_file "$SD/starspeed-tunnel-f1-lane$n.service" "lane $n unit exists"
done
assert_eq "$(grep -l 'ExecStart' "$SD"/starspeed-tunnel-f1-lane*.service | wc -l)" "4" "all four units carry ExecStart"
assert_contains "$(cat "$SD/starspeed-tunnel-f1-lane4.service")" "-R 127.0.0.1:46104:127.0.0.1:45438" \
  "lane 4 forwards to its own port"

t_start "foreign setup enables the units and pins the Iran host key"
for n in 1 2 3 4; do
  assert_eq "$("$SST_SYSTEMCTL" is-active "starspeed-tunnel-f1-lane$n.service")" "active" \
    "lane $n is running"
  assert_eq "$("$SST_SYSTEMCTL" is-enabled "starspeed-tunnel-f1-lane$n.service")" "enabled" \
    "lane $n starts at boot"
done
assert_file "$SSH_DIR/starspeed-tunnel_iran1" "known_hosts written for the Iran host"
assert_not_contains "$(cat "$AUTH" 2>/dev/null)" "PRIVATE" "no private key material in authorized_keys"

t_start "foreign state records the Iran endpoint it must dial"
assert_contains "$(cat "$STATE/foreign-1.env")" "IRAN_IP=198.51.100.10" "Iran address persisted"
assert_contains "$(cat "$STATE/foreign-1.env")" "LANE4=46104" "all four lanes persisted"
assert_file "$SSH_DIR/starspeed-tunnel_f1" "SSH private key generated"
assert_file "$SSH_DIR/starspeed-tunnel_f1.pub" "SSH public key generated"
assert_contains "$(cat "$SSH_DIR/starspeed-tunnel_iran1")" "ssh-ed25519" "host key pinned from keyscan"

t_start "foreign role is recorded"
assert_eq "$(grep -c '^foreign' "$STATE/role" 2>/dev/null)" "1" "role file marks this host as foreign"

t_start "foreign setup is idempotent and reuses a healthy keypair"
before_unit=$(cat "$UNIT1")
# Code-first: paste the code, confirm the overwrite, give the Iran IP, apply.
out2=$(run_menu "$(printf '2\n198.51.100.10\n%s\n45438\n' "$CODE1")")
assert_eq "$(cat "$UNIT1")" "$before_unit" "re-running produces an identical unit"
assert_contains "$out2" "reusing existing" "existing keypair is reused, not regenerated"

t_start "idempotent retry leaves the foreign unit unchanged"
out=$(run_menu "$(printf '2\n198.51.100.10\n%s\n45438\n' "$CODE1")")
assert_contains "$out" "retrying idempotently" "matching state is retried without extra prompts"
assert_eq "$(cat "$UNIT1")" "$before_unit" "idempotent retry preserves the unit"

t_start "foreign setup refuses to continue when the host key cannot be scanned"
rm -f "$SSH_DIR/starspeed-tunnel_iran1"
out=$(FAKE_KEYSCAN_FAIL=1 run_menu "$(printf '2\n198.51.100.10\n%s\n45438\n' "$CODE1")")
assert_contains "$out" "host identity" "installer explains the host identity failure"
assert_no_file "$SSH_DIR/starspeed-tunnel_iran1" "no empty known_hosts left behind"

t_start "a malformed setup code is rejected without touching state"
before_state=$(cat "$STATE/foreign-1.env")
out=$(run_menu "$(printf '2\n198.51.100.10\nnot-a-real-setup-code\n')")
assert_contains "$out" "invalid or unreadable" "malformed code is refused"
assert_eq "$(cat "$STATE/foreign-1.env")" "$before_state" "no state rewritten on a bad code"

# ---------------------------------------------------------------------------
# Back to the Iran host for the remaining menu entries. Restore the Iran
# configuration this host had before switching sandboxes.
sandbox_new iran
FRAG1=$HAPROXY_DIR/foreign-1.cfg
FRAG2=$HAPROXY_DIR/foreign-2.cfg
UNIT1=$SD/starspeed-tunnel-f1-lane1.service
AUTH=$SSH_DIR/authorized_keys

# Recreate the operator-owned config so uninstall can prove it keeps it.
OPERATOR_LINE='# operator-owned line appended to haproxy.cfg'
mkdir -p "$HAPROXY_DIR/conf.d"
printf 'frontend operator_owned\n    bind :9999\n' >"$HAPROXY_DIR/conf.d/operator.cfg"

t_start "Iran is reconfigured with both foreigns"
run_menu "$(iran_answers 2 45438 45439)" >/dev/null

t_start "a legacy include-based managed block migrates to inlined sections"
# Recreate exactly what an older install left behind: a managed block holding
# include directives, which HAProxy 3.2 rejects in every section.
{
  printf 'global\n    log /dev/log local0\n    maxconn 10000\n\n'
  printf 'defaults\n    log global\n    mode tcp\n    option tcplog\n'
  printf '    timeout connect 5s\n    timeout client 2m\n    timeout server 2m\n\n'
  printf '%s\n' '# >>> starspeed-tunnel managed includes >>>'
  printf 'include %s\n' "$FRAG1"
  printf 'include %s\n' "$FRAG2"
  printf '%s\n' '# <<< starspeed-tunnel managed includes <<<'
} >"$HC"
out=$(run_menu "$(printf '5\ny\nn\nn\n')")
assert_contains "$out" "does not validate" "the legacy config is detected as invalid"
assert_contains "$out" "haproxy -c passed validation" "the migrated config validates before activation"
assert_no_grep "$HC" '^[[:space:]]*include[[:space:]]' "legacy include lines are gone"
assert_contains "$(cat "$HC")" "bind 0.0.0.0:45438" "foreign #1 frontend inlined"
assert_contains "$(cat "$HC")" "bind 0.0.0.0:45439" "foreign #2 frontend inlined"
assert_eq "$(grep -c 'managed includes' "$HC")" "2" "exactly one begin/end marker pair after migration"
assert_file "$FRAG1" "fragment files kept for repair/status tooling"
assert_file "$FRAG2" "fragment files kept for repair/status tooling"

t_start "authorizing a foreign public key via menu 3 is idempotent"
mkdir -p "$SSH_DIR"
printf 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAITESTKEYONE test-1\n' >"$AUTH"
run_menu "$(printf '3\nssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAITESTKEYONE test-1\nq\n')" >/dev/null
assert_contains "$(cat "$AUTH")" "AAAAC3NzaC1lZDI1NTE5AAAAITESTKEYONE" "existing key retained"
run_menu "$(printf '3\nssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAITESTKEYONE test-1\nq\n')" >/dev/null
assert_eq "$(grep -c 'AAAAC3NzaC1lZDI1NTE5AAAAITESTKEYONE' "$AUTH")" "1" "key not duplicated on re-authorize"

t_start "malformed public keys are rejected"
before=$(cat "$AUTH")
run_menu "$(printf '3\nnot-a-key\nq\n')" >/dev/null
assert_eq "$(cat "$AUTH")" "$before" "no garbage appended to authorized_keys"

t_start "authorize key aborts on exhausted input instead of looping"
out=$(run_menu "$(printf '3\n')")
assert_contains "$out" "no input available" "exhausted key paste does not hang"

t_start "authorized_keys is never writable as a group or world"
probe="$SSH_DIR/probe"; : >"$probe"; chmod 600 "$probe" 2>/dev/null
if [[ $(stat -c '%a' "$probe" 2>/dev/null) == 600 ]]; then
  assert_eq "$(stat -c '%a' "$AUTH")" "600" "authorized_keys is 0600"
else
  echo "  SKIP authorized_keys mode (filesystem does not enforce permissions)"
fi
rm -f "$probe"

t_start "Iran still has both foreigns configured"
assert_file "$FRAG1" "Foreign #1 fragment present"
assert_file "$FRAG2" "Foreign #2 fragment present"
assert_no_grep "$HC" '^[[:space:]]*include[[:space:]]' "no include lines in the live config"
assert_contains "$(cat "$HC")" "bind 0.0.0.0:45438" "foreign #1 frontend in the live config"
assert_contains "$(cat "$HC")" "bind 0.0.0.0:45439" "foreign #2 frontend in the live config"

# ---------------------------------------------------------------------------
t_start "status reports lanes without leaking secrets"
out=$(run_sst --status)
assert_contains "$out" "45438" "status shows foreign #1 frontend port"
assert_contains "$out" "45439" "status shows foreign #2 frontend port"
assert_not_contains "$out" "BEGIN OPENSSH PRIVATE KEY" "status never prints private key material"
assert_not_contains "$out" "PRIVATE KEY-----" "status contains no private key block"

t_start "setup code round trips the exact Iran allocation"
code=$(run_sst --setup-code 1 | tr -d '\r\n')
assert_ne "$code" "" "setup code emitted"
decoded=$(printf '%s' "$code" | base64 -d 2>/dev/null || printf '%s' "$code" | openssl base64 -d -A 2>/dev/null)
assert_contains "$decoded" "FRONTEND=$(front_of 1)" "code carries the exact frontend"
assert_contains "$decoded" "STARPEED-TUNNEL-SETUP v3" "new setup code has the separate-inbound format"
assert_contains "$decoded" "INBOUND=0" "Iran does not select the foreign Xray port"
assert_contains "$decoded" "LANE4=$(lane_of 1 4)" "code carries the exact lane 4"
assert_not_contains "$decoded" "PRIVATE" "code carries no key material"

t_start "each foreign gets a distinct setup code"
code2=$(run_sst --setup-code 2 | tr -d '\r\n')
assert_ne "$code" "$code2" "codes differ per foreign"
dec2=$(printf '%s' "$code2" | base64 -d 2>/dev/null)
assert_contains "$dec2" "FOREIGN=2" "code for #2 declares index 2"

# ---------------------------------------------------------------------------
t_start "repair rebuilds a deleted fragment from saved state"
rm -f "$FRAG2"
# Repair asks: rebuild? then (per foreign) restart HAProxy for a frontend that is
# not listening. Accept the rebuild, decline the pointless restarts.
run_menu "$(printf '5\ny\nn\nn\n')" >/dev/null
assert_file "$FRAG2" "repair regenerated the missing fragment"
assert_file "$FRAG1" "repair kept Foreign #1"
assert_contains "$(cat "$FRAG2")" "bind 0.0.0.0:45439" "regenerated fragment kept the right frontend"
assert_contains "$(cat "$HC")" "bind 0.0.0.0:45439" "rebuilt config carries the restored fragment"

t_start "repair is safe to run twice"
f1=$(cat "$FRAG1"); f2=$(cat "$FRAG2")
run_menu "5" >/dev/null
assert_eq "$(cat "$FRAG1")" "$f1" "second repair left Foreign #1 alone"
assert_eq "$(cat "$FRAG2")" "$f2" "second repair left Foreign #2 alone"

# ---------------------------------------------------------------------------
t_start "an invalid HAProxy configuration is never replaced blindly"
frag_before=$(cat "$FRAG2")
# Poison the live config itself and remove every backup: repair must report the
# failure and, when the rebuild is declined, change nothing at all.
printf '    # FAILVALIDATE\n' >>"$HC"
hc_before=$(cat "$HC")   # poisoned state - must remain byte-identical
rm -f -- "$BACKUP"/*
out=$(run_menu "$(printf '5\nn\nn\nn\n')")
assert_contains "$out" "does not validate" "repair reports the broken live config"
assert_eq "$(cat "$HC")" "$hc_before" "live config untouched when the rebuild is declined"
assert_eq "$(cat "$FRAG2")" "$frag_before" "fragment untouched when the rebuild is declined"

t_start "repair recovers once the live configuration is fixed"
grep -v 'FAILVALIDATE' "$HC" >"$HC.tmp" && mv "$HC.tmp" "$HC"
rm -f "$FRAG2"
out=$(run_menu "$(printf '5\ny\nn\nn\n')")
assert_not_contains "$out" "does not validate" "the fixed configuration validates"
assert_file "$FRAG2" "repair regenerated the missing fragment"
assert_eq "$(cat "$FRAG2")" "$frag_before" "regenerated fragment matches the original"
assert_contains "$(cat "$HC")" "bind 0.0.0.0:45439" "live config carries both foreigns again"

t_start "a backup exists whenever the config was rewritten"
assert_ne "$(ls -1 "$BACKUP" 2>/dev/null | wc -l)" "0" "at least one backup was written"

# The operator's own line is appended only now, so earlier assertions that
# inspect the managed block see exactly the two inlined foreigns.
printf '%s\n' "$OPERATOR_LINE" >>"$HC"
assert_contains "$(cat "$HC")" "$OPERATOR_LINE" "operator line coexists with the managed block"

# ---------------------------------------------------------------------------
# Removal runs on the Iran host; the Foreign lane units live on the foreign
# server, so only Iran-side state is checked here.
t_start "removing Foreign #2 keeps Foreign #1 fully intact"
one_before=$(cat "$FRAG1")
run_menu "$(printf '6\n2\ny\n')" >/dev/null
assert_no_file "$FRAG2" "Foreign #2 fragment removed"
assert_no_file "$STATE/foreign-2.env" "Foreign #2 state removed"
assert_eq "$(cat "$FRAG1")" "$one_before" "Foreign #1 fragment untouched"
assert_contains "$(cat "$HC")" "bind 0.0.0.0:45438" "Foreign #1 still inlined"
assert_not_contains "$(cat "$HC")" "bind 0.0.0.0:45439" "Foreign #2 frontend removed from the live config"

t_start "removal requires confirmation"
run_menu "$(printf '6\n1\nn\n')" >/dev/null
assert_file "$FRAG1" "declined removal changed nothing"
assert_file "$STATE/foreign-1.env" "declined removal kept the state file"

t_start "removing Foreign #1 after #2 is gone leaves a valid config"
run_menu "$(printf '6\n1\ny\n')" >/dev/null
assert_no_file "$FRAG1" "Foreign #1 fragment removed"
assert_no_file "$STATE/foreign-1.env" "Foreign #1 state removed"
assert_contains "$(cat "$HC")" "managed includes" "managed block still well-formed with no foreigns"

t_start "a removed foreign can be added again cleanly"
run_menu "$(iran_answers 2 45438 45439)" >/dev/null  # fresh host: both prompted
assert_file "$FRAG1" "Foreign #1 recreated"
assert_file "$FRAG2" "Foreign #2 recreated"
assert_eq "$(front_of 1)" "45438" "Foreign #1 kept its original frontend"
assert_ne "$(front_of 1)" "$(front_of 2)" "frontends are still distinct"

t_start "Setup Iran works in the same menu session as Uninstall"
# Regression for the missing-state-directory crash: uninstall rmdir's the state
# directory, and a single process must still be able to run Setup Iran right
# afterwards (the crash only happens within one menu session).
# Answers: 9 + three confirms (uninstall, backups, ssh keypair), then the
# Iran setup answers, then the trailing menu exit.
out=$(run_menu "$(printf '9\ny\nn\nn\n%s' "$(iran_answers 1 45438)")")
assert_file "$STATE/foreign-1.env" "state re-created after uninstall in the same session"
assert_file "$STATE/role" "role re-created after uninstall in the same session"
assert_file "$HC" "haproxy config still present after the re-setup"
assert_contains "$(cat "$HC")" "bind 0.0.0.0:45438" "frontend re-inlined after the re-setup"
assert_no_grep "$HC" '^[[:space:]]*include[[:space:]]' "no include lines after the re-setup"
assert_contains "$out" "haproxy -c passed validation" "rebuilt config validated before activation"

# ---------------------------------------------------------------------------
t_start "uninstall is declined safely"
cfg_before=$(cat "$HC")
run_menu "$(printf '9\nn\n')" >/dev/null
assert_contains "$(run_menu "$(printf '9\nn\n')")" "nothing changed" "declining is honoured"
assert_eq "$(cat "$HC")" "$cfg_before" "declined uninstall changed nothing"
assert_file "$FRAG1" "declined uninstall kept the fragment"

t_start "uninstall removes only starspeed-managed files"
# Menu 9, confirm, then decline removing backups.
run_menu "$(printf '9\ny\nn\n')" >/dev/null
assert_no_file "$FRAG1" "#1 fragment removed"
assert_no_file "$FRAG2" "#2 fragment removed"
assert_no_file "$UNIT1" "lane unit removed"
assert_file "$HAPROXY_DIR/conf.d/operator.cfg" "operator config file preserved"
if [[ -f $HC ]]; then
  assert_not_contains "$(cat "$HC")" "starspeed-tunnel managed includes" "managed block stripped"
  assert_contains "$(cat "$HC")" "$OPERATOR_LINE" "operator config still intact"
fi

t_start "uninstall never touches Xray or 3x-ui state"
assert_no_file "$SD/xray.service" "no xray unit created"
assert_no_file "$SD/x-ui.service" "no 3x-ui unit created"
assert_no_file "$SANDBOX/etc/xray" "no xray state created"
assert_no_file "$SANDBOX/etc/3x-ui" "no 3x-ui state created"

# ---------------------------------------------------------------------------
# v1.1.0: language, help, settings and input hardening
# ---------------------------------------------------------------------------
sandbox_new iran

t_start "CLI source contains no Persian/Arabic-script text"
if grep -Eq '[؀-ۿ]' "$SCRIPT"; then t_fail 'CLI source is English-only'; else t_ok 'CLI source is English-only'; fi

t_start "the menu is shown in English by default"
out=$(SST_LANG=en run_menu '0')
assert_contains "$out" "StarSpeed Tunnel" "English title shown"
assert_contains "$out" "Setup Iran Server" "English menu entry shown"
assert_contains "$out" "Uninstall" "English uninstall entry shown"

t_start "SST_LANG=fa still renders the English-only menu"
out=$(SST_LANG=fa run_menu '0')
assert_contains "$out" "StarSpeed Tunnel" "English title shown"
assert_contains "$out" "Setup Iran Server" "English menu entry shown"
if grep -Eq '[؀-ۿ]' <<<"$out"; then t_fail 'no Persian/Arabic script in CLI output'; else t_ok 'no Persian/Arabic script in CLI output'; fi

t_start "an invalid menu selection is reported and changes nothing"
out=$(run_menu '99\n0')
assert_contains "$out" "Invalid selection: 99" "invalid selection is named"
assert_no_file "$STATE/role" "no state written for an invalid selection"

t_start "help is available from the menu without touching state"
out=$(run_menu "$(printf '7\n0')")
assert_contains "$out" "Help & Documentation" "help screen is reachable"
assert_contains "$out" "Setup code" "help explains the setup code"
assert_no_file "$STATE/role" "viewing help writes no state"

t_start "the Settings menu keeps English when Persian is selected"
out=$(run_menu "$(printf '8\n2\n0')")
assert_contains "$out" "Persian CLI is no longer supported; using English." "compatibility notice shown"
assert_eq "$(cat "$BASE/lang" 2>/dev/null)" "en" "English persisted to disk"
if grep -Eq '[؀-ۿ]' <<<"$out"; then t_fail 'settings output is English-only'; else t_ok 'settings output is English-only'; fi

t_start "--lang fa is accepted with an English notice"
out=$(run_sst --lang fa)
assert_contains "$out" "Persian CLI is no longer supported; using English." "--lang fa compatibility notice shown"
assert_eq "$(cat "$BASE/lang")" "en" "--lang fa persists English"
out=$(run_menu '0')
assert_contains "$out" "StarSpeed Tunnel" "next run remains English"
if grep -Eq '[؀-ۿ]' <<<"$out"; then t_fail 'persisted menu is English-only'; else t_ok 'persisted menu is English-only'; fi

t_start "an occupied frontend port is re-prompted without an empty HAProxy reload"
listen_on 45438
out=$(run_menu "$(printf '1\n1\n45438\n')")
assert_contains "$out" "already in use by another process" "bound port is refused"
assert_no_file "$STATE/foreign-1.env" "no state written after an aborted port selection"
assert_no_file "$HC" "HAProxy was not reloaded with an empty setup"
assert_not_contains "$out" "is configured" "aborted setup has no success message"
out=$(run_menu "$(printf '1\n1\n45438\n45439\ny\n0')")
assert_contains "$out" "choose another public frontend port" "occupied port asks again"
assert_contains "$(cat "$STATE/foreign-1.env")" "FRONTEND=45439" "free replacement port is saved"
listen_on ''

t_start "a failed HAProxy start rolls back a fresh Iran setup"
sandbox_new failed_haproxy
out=$(FAKE_SYSTEMD_FAIL_ON_START=haproxy run_menu "$(iran_answers 1 45438)")
assert_no_file "$STATE/foreign-1.env" "new tunnel state is removed after restart failure"
assert_no_file "$HC" "new HAProxy configuration is removed after restart failure"
assert_not_contains "$out" "Iran is configured" "failed setup does not report success"

printf 'TESTSUMMARY:pass=%d fail=%d\n' "$PASS" "$FAIL"
summary >/dev/null
sandbox_destroy
exit "$FAIL"
