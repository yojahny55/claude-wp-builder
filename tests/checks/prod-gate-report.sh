#!/usr/bin/env bash
# bin/prod-gate.sh --report: after an audit nobody could say what the production host had
# received. The gate kept a lock, a time stamp and a blocked flag, so a client whose firewall
# reported the audit got no count of commands, of refusals, or of the time spent pacing.
#
# The gate now logs each command it handles in <gate dir>/<host>.log and --report sums it.
# What must hold: the log never carries an argument (cookies, keys, tokens), a log that cannot
# be written changes nothing about the command, a command killed halfway is still counted, and
# the report never prints a zero it did not read. Fake commands and *.example.org hosts only.
set -euo pipefail
cd "$(dirname "$0")/../.."
. tests/lib/assert.sh
require_tool awk

gate="$PWD/bin/prod-gate.sh"
tmp="$(mktemp -d)"; trap 'chmod -R u+rwx "$tmp" 2>/dev/null || true; rm -rf "$tmp"' EXIT
printf '127.0.0.1 site.local.com\n203.0.113.9 a.example.org b.example.org\n' > "$tmp/hosts"
export WP_HOSTS_FILE="$tmp/hosts"
unset WP_AUDIT_GATE_DIR WP_AUDIT_GATE_HELD || true

has() { case "$1" in *"$2"*) ;; *) fail "$3 -- got: $1" ;; esac; }
hasnt() { case "$1" in *"$2"*) fail "$3 -- got: $1" ;; esac; }
code() { local rc=0; "$@" >/dev/null 2>&1 || rc=$?; printf '%s' "$rc"; }

# The scenario runs twice: with this machine's PATH, and with one that has no flock (macOS).
nf="$tmp/noflock"; mkdir "$nf"
for t in bash date awk sleep cat mkdir rm tr dirname env mv ls sed grep sort timeout ln readlink ps touch true chmod seq kill; do
  p="$(type -P "$t" || true)"; [ -z "$p" ] || ln -s "$p" "$nf/$t"
done
! PATH="$nf" type -P flock >/dev/null || fail "the flock-less PATH still has flock"

scenario() {
  local d="$tmp/$1" out rc pid i
  # Sent: the command's own output and exit code come back untouched.
  rc=0; out="$("$gate" --dir "$d" --delay 0 https://a.example.org/x -- bash -c 'echo body; exit 9' SECRET-ARG 2>"$tmp/err")" || rc=$?
  [ "$rc" = 9 ] && [ "$out" = body ] && [ ! -s "$tmp/err" ] || fail "$1: the log changed a command's result (exit $rc, out '$out', err '$(cat "$tmp/err")')"
  # Paced: the second command waits out --delay.
  "$gate" --dir "$d" --delay 2 https://a.example.org -- env TOKEN=SECRET-ENV true
  # Refused, busy (5).
  "$gate" --dir "$d" --delay 0 a.example.org -- sleep 4 & pid=$!
  for i in $(seq 50); do [ "$(grep -c 'started' "$d/a.example.org.log")" = 3 ] && break; sleep 0.1; done
  out="$("$gate" --dir "$d" --report a.example.org)"
  has "$out" "1 of them not finished" "$1: a running command is not reported as unfinished"
  [ "$(code "$gate" --dir "$d" --delay 0 --wait 1 a.example.org -- touch "$tmp/never")" = 5 ] || fail "$1: expected exit 5"
  wait "$pid"
  # Blocked by --mark-blocked, then refused (4).
  "$gate" --dir "$d" --mark-blocked a.example.org "HTTP 429 on /shop" 2>/dev/null
  [ "$(code "$gate" --dir "$d" a.example.org -- touch "$tmp/never")" = 4 ] || fail "$1: expected exit 4"
  [ "$(code "$gate" --dir "$d" a.example.org -- "COOKIE=SECRET-WORD" x)" = 4 ] || fail "$1: expected exit 4"
  [ ! -e "$tmp/never" ] || fail "$1: a refused command ran"
  # A second host has its own record.
  "$gate" --dir "$d" --delay 0 b.example.org -- true

  out="$("$gate" --dir "$d" --report https://a.example.org/any?x=1)" || fail "$1: --report exited non-zero"
  has "$out" "commands sent: 3" "$1: wrong count of sent commands"
  hasnt "$out" "not finished" "$1: finished commands are reported as unfinished"
  has "$out" "refused, host blocked: 2" "$1: wrong count of blocked refusals"
  has "$out" "refused, host busy: 1" "$1: wrong count of busy refusals"
  has "$out" "HTTP 429 on /shop" "$1: the block reason is missing"
  printf '%s\n' "$out" | grep -E 'BLOCKED since [0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z: HTTP 429' >/dev/null || fail "$1: the block time is missing"
  has "$out" "commands, not requests" "$1: the report does not say what it counts"
  hasnt "$out" "b.example.org" "$1: a report on one host shows another"
  # Seconds: pause close to the 2 s delay, run at least the 4 s sleep, lock wait at least 1 s.
  printf '%s\n' "$out" | awk '/seconds:/ { gsub(/[^0-9. ]/, ""); ok = ($1 >= 0.9 && $1 < 4 && $2 >= 0.9 && $2 < 3 && $3 >= 3.5 && $3 < 12) } END { exit !ok }' \
    || fail "$1: waited, paced and running seconds are wrong -- got: $out"
  # Both hosts without an argument.
  out="$("$gate" --dir "$d" --report)"
  has "$out" "a.example.org" "$1: the full report lost a host"
  has "$out" "b.example.org" "$1: the full report lost a host"
  # Program names, never arguments, environment or a mistyped first word.
  out="$(cat "$d"/*.log)"
  has "$out" "bash" "$1: the program name is not logged"
  has "$out" "marked" "$1: --mark-blocked is not logged"
  hasnt "$out" "SECRET" "$1: an argument reached the log"
  hasnt "$out" "429" "$1: the block reason reached the log"
}
if command -v flock >/dev/null 2>&1; then scenario flock; fi
( PATH="$nf"; scenario noflock ) || exit 1

# A command whose gate is killed was sent all the same: the count must include it.
d="$tmp/killed"
"$gate" --dir "$d" --delay 0 a.example.org -- sleep 3 >/dev/null 2>&1 & pid=$!
for _ in $(seq 50); do [ -s "$d/a.example.org.log" ] && break; sleep 0.1; done
kill -9 "$pid"; wait "$pid" 2>/dev/null || true
out="$("$gate" --dir "$d" --report)"
has "$out" "commands sent: 1" "a command whose gate was killed is not counted"
has "$out" "1 of them not finished" "a command whose gate was killed reads as finished"

# curl behind a wrapper is named; a word that is no program is not echoed.
d="$tmp/names"; mkdir "$tmp/bin"; printf '#!/bin/sh\nexit 0\n' > "$tmp/bin/curl"; chmod +x "$tmp/bin/curl"
PATH="$tmp/bin:$PATH" "$gate" --dir "$d" --delay 0 a.example.org -- env A=SECRET curl -H 'Cookie: SECRET' https://a.example.org/
[ "$(code "$gate" --dir "$d" --delay 0 a.example.org -- 'curl -H Cookie:SECRET https://h/SECRET')" = 127 ] || fail "expected 127"
awk -F'\t' '$2 == "sent" { print $NF }' "$d/a.example.org.log" | tr '\n' ' ' | grep -Fx 'curl unknown ' >/dev/null \
  || fail "wrong program names: $(cat "$d/a.example.org.log")"
hasnt "$(cat "$d/a.example.org.log")" "SECRET" "a secret reached the log"

# Missing directory: exit 1, and the report does not create it.
[ "$(code "$gate" --dir "$tmp/none" --report)" = 1 ] || fail "a missing gate dir did not exit 1"
[ ! -e "$tmp/none" ] || fail "--report created the gate dir"
# An empty one: exit 0, and it says so. The same for a host with nothing recorded.
mkdir "$tmp/empty"
out="$("$gate" --dir "$tmp/empty" --report)" || fail "an empty gate dir did not exit 0"
has "$out" "no commands recorded" "an empty gate dir is not reported as such"
out="$("$gate" --dir "$tmp/names" --report other.example.org)" || fail "an unknown host did not exit 0"
has "$out" "no commands recorded" "a host with no record is not reported as such"
[ "$(code "$gate" --dir "$tmp/names" --report a.example.org extra)" = 1 ] || fail "--report accepted a second argument"
[ "$(code "$gate" --dir "$tmp/names" --report '?')" = 1 ] || fail "--report accepted a URL with no host"
[ -z "$(ls -A "$tmp/empty")" ] || fail "--report wrote to the gate dir"

# A development host runs as before: no record.
"$gate" --dir "$tmp/local" http://site.local.com -- true
[ -z "$(ls -A "$tmp/local")" ] || fail "a local host left a record"

# A log that cannot be written: same output, same code, nothing on stderr, the command ran.
d="$tmp/ro"; mkdir -p "$d/a.example.org.log"
rc=0; out="$("$gate" --dir "$d" --delay 0 a.example.org -- bash -c 'echo body; exit 3' 2>"$tmp/err")" || rc=$?
[ "$rc" = 3 ] && [ "$out" = body ] && [ ! -s "$tmp/err" ] || fail "an unwritable log changed the run (exit $rc, out '$out', err '$(cat "$tmp/err")')"
# ... and the report does not turn the missing record into a zero.
rc=0; out="$("$gate" --dir "$d" --report 2>&1)" || rc=$?
[ "$rc" = 1 ] || fail "an unreadable log did not exit 1 (got $rc)"
has "$out" "cannot be read" "an unreadable log is not reported"
hasnt "$out" "commands sent: 0" "an unreadable log reads as zero commands"
rmdir "$d/a.example.org.log"
out="$("$gate" --dir "$d" --report)" || fail "a host with no log did not exit 0"
has "$out" "sent, but not recorded" "a paced host with no log reads as untouched"
# The same when the log exists without the command's row (a full disk creates it empty).
: > "$d/a.example.org.log"
out="$("$gate" --dir "$d" --report)" || fail "an empty log did not exit 0"
has "$out" "sent, but not recorded" "a paced host with an empty log reads as untouched"
"$gate" --dir "$d" --mark-blocked a.example.org "HTTP 429" 2>/dev/null
out="$("$gate" --dir "$d" --report)"
has "$out" "sent, but not recorded" "a paced host with no sent row reads as zero commands"
hasnt "$out" "commands sent: 0" "a paced host with no sent row reads as zero commands"

# The contract: /wp-audit runs it once and puts it in the report.
need_token commands/wp-audit.md 'prod-gate.sh --report' "/wp-audit no longer runs the gate report"
need_token commands/wp-audit.md 'add its figures to `notes`' "/wp-audit no longer puts the gate report in the deliverable"
need_token docs/known-ceilings.md 'prod-gate.sh --report` counts commands, not requests' "the ceiling of the gate report is not documented"

echo PASS
