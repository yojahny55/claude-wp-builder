#!/usr/bin/env bash
# Serialize and pace every request an audit sends to a production host, across all the
# audit agents running in parallel, without changing what any of them measures.
#
# Why this exists: production servers sit behind fail2ban, CrowdSec and ModSecurity. An
# audit dispatched seven agents in parallel against one production host. Each was allowed
# 4 requests in flight, so up to 28 ran at once, plus Lighthouse and Playwright loads, while
# the security agent probed readme.html, ?author=1 and /wp-json/wp/v2/users in a burst.
# Leaky-bucket scenarios (CrowdSec http-probing and http-crawl, fail2ban rate jails) count
# requests per window, so the burst filled them, not the paths themselves. The host banned
# the auditing machine's IP within five minutes, every live check of the run was lost, and
# one agent's retries lengthened the ban.
#
# The gate changes the pace, never the measurement. The wrapped command (curl, lighthouse,
# a Playwright run, link-sweep) is the same command the agent would have run, against the
# same URL, with the same headers and user agent.
#   - One wrapped command at a time per host, across every agent (flock on a per-host lock).
#   - At least --delay seconds (default 2) between the end of one command and the start of
#     the next. Pass a longer delay (10) for reconnaissance-shaped paths: readme, license,
#     ?author=, the users REST route, xmlrpc, login, backups.
#   - Once any command saw a block, the host is marked blocked, and every later call exits
#     4 without sending anything. A retry against a ban extends the ban. The command's own
#     exit code is checked for curl's refused or reset codes (7, 35, 52, 56), and two curl
#     timeouts (28) in a row also count: a firewall bouncer that DROPs packets shows up as a
#     timeout, not a refusal. Anything else the caller recognises (HTTP 429, a 403 with a
#     WAF signature, ERR_CONNECTION_REFUSED in a browser, link-sweep exit 4) it reports
#     with --mark-blocked.
#   - A call waits at most --wait seconds (default 300) for another agent's command to
#     finish, then exits 5 without sending anything. Call it again later; a wait is not a
#     retry, since nothing was sent.
#   - A development host is not gated: a local site runs exactly as it did before, unless
#     the caller passes --prod (the manifest's `environments` marks that host as role prod).
#   - The wrapped command inherits WP_AUDIT_GATE_HELD=<host>. A script that must never reach
#     a production host ungated (bin/audit-suite.sh) re-runs itself through the gate when the
#     variable does not name its host, and proceeds without a second lock when it does.
#   - Each command it handles leaves a record in <state-dir>/<host>.log, which --report sums:
#     what the audit sent to the host, what was refused, and the time spent waiting and pacing.
#
# Usage:
#   prod-gate.sh [--dir <state-dir>] [--delay <s>] [--wait <s>] [--prod] <url-or-host> -- <command> [args...]
#   prod-gate.sh [--dir <state-dir>] --mark-blocked <url-or-host> "<reason>"
#   prod-gate.sh [--dir <state-dir>] --status <url-or-host>
#   prod-gate.sh [--dir <state-dir>] --report [<url-or-host>]
#   prod-gate.sh [--site-root <dir>] [--prod-host <url-or-host>] --check-url <url>
# State dir: --dir, else $WP_AUDIT_GATE_DIR, else ${TMPDIR:-/tmp}/wp-audit-gate. All the
# agents of one run must share it; /wp-audit passes it in every dispatch prompt.
#
# --report sends nothing and writes nothing. Without a host it covers every host of the state
# dir, over the whole life of that dir. It counts commands, not requests: one link-sweep or one
# Playwright run is one command and many requests, which the gate cannot see. The log is
# tab-separated: UTC time, result, lock wait, pause, run (seconds), exit code, program.
#   started                       written just before the command runs, so that a command whose
#                                 gate is killed (a tool timeout) is still counted as sent
#   sent                          the same command returned: its run time and exit code
#   refused-blocked, refused-busy nothing was sent (exit 4, exit 5)
#   marked                        --mark-blocked was called
# It holds the program's name and never an argument, since those carry cookies, keys and
# tokens. A record that cannot be written changes nothing: not the command, its output, nor
# the exit code. A development host leaves no record.
#
# --check-url sends nothing. It answers one question, "may this URL be requested bare?", and is
# the guard for any request that is not wrapped: `prod-gate.sh --check-url "$url" && curl "$url"`.
# The production host is the manifest's `environments` entry with role prod (read from
# <site-root>/.wp-create.json, default the current directory; WP_CREATE_JSON overrides the
# file), else `audit.last_answers.production_url`, plus every host in --prod-host or in
# WP_AUDIT_PROD_HOST (comma separated). `www.` is ignored. Exit 0 for any other host and for a
# development host; exit 0 for the production host only inside a gated command (the gate sets
# WP_AUDIT_GATE_HELD to that host); otherwise exit 6, with the command to use on stderr.
# When no source names any production host (no node, no manifest, no prod environment or
# production_url, no --prod-host, no WP_AUDIT_PROD_HOST) the guard cannot tell, and says so with
# exit 1 rather than passing every URL; --allow-unknown accepts that case with exit 0.
#
# Exit: the wrapped command's own exit code, or
#   1 also = --check-url found no production host to compare with (see --allow-unknown)
#   6 = --check-url only: the URL is the production host and the call is not inside the gate
#   4 = the host is marked blocked; nothing was sent (stderr says why)
#   5 = another command held the host longer than --wait; nothing was sent
#   1 also = --report found no state dir, or a log it cannot read (the other hosts are printed)
#   1 = usage error, or the lock cannot be created in the state dir (stderr: cannot create lock)
# Where flock is missing (macOS) the lock is a symlink to the holder's pid, with a
# race-safe takeover of a dead holder's lock (see below).
# The gate's 4 and 5 share the number space of the wrapped command: a wrapped command that
# itself exits 4 or 5 (link-sweep's 4 is a block signal; a script of the caller's may use
# either) is indistinguishable from the gate's own 4 or 5. Read stderr: the gate always
# prints "BLOCKED:" or "busy for more than" before its 4 or 5, and sends nothing then.
set -uo pipefail

dir="${WP_AUDIT_GATE_DIR:-${TMPDIR:-/tmp}/wp-audit-gate}" delay=2 wait_max=300 mode=run force_prod=0
allow_unknown=0 site_root=. prod_hosts="${WP_AUDIT_PROD_HOST:-}"
need() { [ $# -ge 2 ] && [ -n "$2" ] || { echo "$1 needs a value" >&2; exit 1; }; }
while [ $# -gt 0 ]; do
  case "$1" in
    --dir) need "$@"; dir="$2"; shift 2 ;;
    --delay) need "$@"; delay="$2"; shift 2 ;;
    --wait) need "$@"; wait_max="$2"; shift 2 ;;
    --prod) force_prod=1; shift ;;
    --mark-blocked) mode=mark; shift ;;
    --status) mode=status; shift ;;
    --report) mode=report; shift ;;
    --check-url) mode=check; shift ;;
    --allow-unknown) allow_unknown=1; shift ;;
    --site-root) need "$@"; site_root="$2"; shift 2 ;;
    --prod-host) need "$@"; prod_hosts="${prod_hosts:+$prod_hosts,}$2"; shift 2 ;;
    *) break ;;
  esac
done
# BSD date has no %N and prints a literal N; fall back to whole seconds there.
now() { local t; t="$(date +%s.%N 2>/dev/null)"; case "$t" in ''|*N*) date +%s ;; *) printf '%s\n' "$t" ;; esac; }

# --check-url: no lock, no state, nothing sent.
if [ "$mode" = check ]; then
  url="${1:-}"
  [ -n "$url" ] || { echo "usage: prod-gate.sh [--site-root d] [--prod-host h] --check-url <url>" >&2; exit 1; }
  # shellcheck source=lib/host-key.sh
  . "$(dirname "$0")/lib/host-key.sh"
  # shellcheck source=lib/local-host.sh
  . "$(dirname "$0")/lib/local-host.sh"
  url_host="$(host_key "$url")"
  [ -n "$url_host" ] || { echo "cannot read a host from: $url" >&2; exit 1; }
  url_host="${url_host#www.}"
  if host_is_local "$url_host"; then echo "ok: $url_host is a development host"; exit 0; fi
  manifest="${WP_CREATE_JSON:-$site_root/.wp-create.json}"
  manifest_hosts=""
  if [ -f "$manifest" ] && command -v node >/dev/null 2>&1; then
    manifest_hosts="$(node - "$manifest" <<'NODE'
const [file] = process.argv.slice(2);
let m;
try { m = JSON.parse(require('fs').readFileSync(file, 'utf8')); } catch (e) { console.error(`prod-gate: WARNING: ${file} is unreadable (${e.message}); the production host was not read from it`); process.exit(0); }
const env = m.environments;
const entries = Array.isArray(env) ? env : Object.entries(env || {}).map(([name, v]) => (typeof v === 'object' && v ? { name, ...v } : { name, url: v }));
const hostOf = (v) => { try { return new URL(/^[a-z]+:\/\//i.test(v) ? v : `https://${v}`).hostname.toLowerCase().replace(/^www\./, ''); } catch { return ''; } };
const hosts = entries.filter((e) => e && /^prod(uction)?$/i.test(String(e.role || ''))).flatMap((e) => [e.url, e.host, e.domain]);
hosts.push(m.audit && m.audit.last_answers && m.audit.last_answers.production_url);
console.log(hosts.filter(Boolean).map((v) => hostOf(String(v))).filter(Boolean).join(','));
NODE
)"
  fi
  if [ -z "$manifest_hosts" ] && [ -z "$prod_hosts" ] && [ "$allow_unknown" -ne 1 ]; then
    why="no manifest at $manifest"
    [ ! -f "$manifest" ] || why="$manifest names no production environment or production_url"
    command -v node >/dev/null 2>&1 || why="node is not installed, so the manifest was not read"
    echo "prod-gate: no production host known ($why; no --prod-host, no WP_AUDIT_PROD_HOST). Cannot tell whether $url_host is production. Pass --prod-host <host>, or --allow-unknown to accept." >&2
    exit 1
  fi
  held="$(host_key "${WP_AUDIT_GATE_HELD:-}")"; held="${held#www.}"
  oldifs="$IFS"; IFS=','
  for entry in $manifest_hosts $prod_hosts; do
    IFS="$oldifs"
    [ -n "$entry" ] || continue
    ph="$(host_key "$entry")"; ph="${ph#www.}"
    if [ "$ph" = "$url_host" ]; then
      if [ "$held" = "$url_host" ]; then echo "ok: $url_host is the production host and this call is inside the gate"; exit 0; fi
      echo "UNGATED: $url_host is the production host. Do not request it directly (curl https://$url_host/... is forbidden); run it through the gate: WP_AUDIT_GATE_DIR=<gate dir> prod-gate.sh [--delay 10] $url_host -- <command>. Nothing was sent." >&2
      exit 6
    fi
  done
  IFS="$oldifs"
  echo "ok: $url_host is not the production host the manifest or WP_AUDIT_PROD_HOST names"
  exit 0
fi

# --report: no lock, nothing sent, and the state dir is not created.
if [ "$mode" = report ]; then
  [ $# -le 1 ] || { echo "usage: prod-gate.sh [--dir d] --report [<url-or-host>]" >&2; exit 1; }
  [ -d "$dir" ] && [ -r "$dir" ] && [ -x "$dir" ] || { echo "prod-gate: no readable gate dir at $dir" >&2; exit 1; }
  if [ $# -eq 1 ]; then
    # shellcheck source=lib/host-key.sh
    . "$(dirname "$0")/lib/host-key.sh"
    keys="$(host_key "$1")"
    [ -n "$keys" ] || { echo "cannot read a host from: $1" >&2; exit 1; }
    keys="$(printf '%s' "$keys" | tr -c 'a-z0-9.-' '_')"
  else
    # A host with a stamp and no log was sent to, so it is listed too.
    keys="$(for f in "$dir"/*.log "$dir"/*.blocked "$dir"/*.last; do
      [ -e "$f" ] || continue
      f="${f##*/}"; printf '%s\n' "${f%.*}"
    done | sort -u)"
  fi
  echo "Production gate report"
  [ -n "$keys" ] || echo "no commands recorded"
  report_rc=0
  # A key holds only a-z, 0-9, dot, dash and underscore, so it splits safely.
  for key in $keys; do
    printf '\n%s\n' "$key"
    log="$dir/$key.log"
    # The stamp proves that a command ran, so a log with no `started` row lost it: say so, not 0.
    stamped=0; [ ! -e "$dir/$key.last" ] || stamped=1
    if [ -f "$log" ] && [ -r "$log" ]; then
      LC_ALL=C awk -F'\t' -v stamped="$stamped" '
        $2 ~ /^(started|sent|refused-blocked|refused-busy|marked)$/ {
          n[$2]++; lock += $3; pause += $4; run += $5
          if (first == "") first = $1
          last = $1
        }
        END {
          lost = stamped && !n["started"]
          if (first == "") { print (lost ? "  commands were sent, but not recorded" : "  no commands recorded"); exit }
          printf "  from %s to %s\n", first, last
          if (lost) printf "  commands were sent, but not recorded"
          else printf "  commands sent: %d", n["started"]
          if (n["started"] > n["sent"]) printf " (%d of them not finished: still running, or its gate was killed)", n["started"] - n["sent"]
          printf "\n  refused, host blocked: %d\n  refused, host busy: %d\n", n["refused-blocked"], n["refused-busy"]
          printf "  seconds: waiting for the lock %.1f, pacing %.1f, running %.1f\n", lock, pause, run
        }' "$log" || report_rc=1
    elif [ -e "$log" ]; then
      echo "  its log cannot be read: $log"; report_rc=1
    elif [ "$stamped" -eq 1 ]; then
      echo "  commands were sent, but not recorded"
    else
      echo "  no commands recorded"
    fi
    if [ -f "$dir/$key.blocked" ]; then
      since="" reason=""
      read -r since reason < "$dir/$key.blocked"
      printf '  BLOCKED since %s: %s\n' "$since" "$reason"
    fi
  done
  printf '\nThese are commands, not requests: one link sweep or browser run sends many.\n'
  exit "$report_rc"
fi

target="${1:-}"
[ -n "$target" ] || { echo "usage: prod-gate.sh [--dir d] [--delay s] <host> -- <command...>" >&2; exit 1; }
shift
case "$delay" in ''|*[!0-9.]*|*.*.*|.) echo "--delay must be a number" >&2; exit 1 ;; esac
case "$wait_max" in ''|*[!0-9]*) echo "--wait must be an integer" >&2; exit 1 ;; esac

# One key per server: drop scheme, path, query, fragment, userinfo and port, so that
# `https://h?author=1`, `https://h:443/x` and `h` share one lock and one blocked flag.
# shellcheck source=lib/host-key.sh
. "$(dirname "$0")/lib/host-key.sh"
host="$(host_key "$target")"
[ -n "$host" ] || { echo "cannot read a host from: $target" >&2; exit 1; }
# shellcheck source=lib/local-host.sh
. "$(dirname "$0")/lib/local-host.sh"
local_host=0
host_is_local "$host" && local_host=1

[ "$force_prod" -eq 1 ] && local_host=0
mkdir -p "$dir" || { echo "cannot create $dir" >&2; exit 1; }
key="$(printf '%s' "$host" | tr -c 'a-z0-9.-' '_')"
blocked="$dir/$key.blocked" stamp="$dir/$key.last" lock="$dir/$key.lock" log="$dir/$key.log"
# Write the blocked flag whole: --mark-blocked runs without the lock, so a reader must never
# see a truncated file. mv within one directory is atomic.
set_blocked() { printf '%s %s\n' "$(date -u +%FT%TZ)" "$1" > "$blocked.$$" && mv -f "$blocked.$$" "$blocked"; }

# record <result> <lock-wait> <pause> <run> <exit> <program>: one line for --report. Appended in
# one short write, so agents that log at once do not mix lines. Its failure is silent on purpose.
record() {
  { printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$(date -u +%FT%TZ)" "$@" >> "$log"; } 2>/dev/null || true
}
# elapsed <from> <to>: seconds, never negative (the clock may step back).
elapsed() { LC_ALL=C awk -v a="$1" -v b="$2" 'BEGIN { d = b - a; printf "%.3f\n", (d > 0 ? d : 0) }'; }

case "$mode" in
  status)
    if [ -f "$blocked" ]; then echo "BLOCKED: $(cat "$blocked")"; exit 4; fi
    echo "open"; exit 0 ;;
  mark)
    reason="${1:-blocked}"
    set_blocked "$reason"
    [ "$local_host" -eq 1 ] || record marked - - - - -
    echo "marked $host blocked: $reason" >&2; exit 0 ;;
esac

[ "${1:-}" = "--" ] && shift
[ $# -gt 0 ] || { echo "usage: prod-gate.sh [--dir d] [--delay s] <host> -- <command...>" >&2; exit 1; }

# A development host keeps its old behaviour: no lock, no delay.
if [ "$local_host" -eq 1 ]; then exec "$@"; fi

# The command is curl when it is the program run, directly or through any nesting of
# `timeout`/`env`; an argument that merely ends in /curl (a URL, a path) does not count.
# Those two are the only wrappers the audit's callers use. Any other wrapper (nice, nohup)
# or an env option this loop does not know hides curl: its block signals are then missed,
# so callers send curl bare or through timeout/env.
is_curl=0 i=1
while [ "$i" -le $# ]; do
  case "${!i}" in
    timeout|gtimeout|*/timeout|*/gtimeout)
      i=$((i + 1))
      while [ "$i" -le $# ]; do
        case "${!i}" in
          -s|-k|--signal|--kill-after) i=$((i + 2)) ;;  # options that take a separate value
          -*) i=$((i + 1)) ;;
          *) break ;;
        esac
      done
      i=$((i + 1)) ;;  # the duration
    env|*/env)
      i=$((i + 1))
      while [ "$i" -le $# ]; do
        case "${!i}" in
          -u|-C|-S|--unset|--chdir|--split-string) i=$((i + 2)) ;;  # options that take a separate value
          -*|*=*) i=$((i + 1)) ;;
          *) break ;;
        esac
      done ;;
    curl|*/curl) is_curl=1; break ;;
    *) break ;;
  esac
done
# The name for the log. Only a word that resolves to a program is copied: a whole command passed
# as one string, or a VAR=value typed as the command, may hold a secret.
program=unknown
if [ "$is_curl" -eq 1 ]; then program=curl
elif command -v -- "$1" >/dev/null 2>&1; then program="$(printf '%s' "${1##*/}" | tr '[:cntrl:]' '_')"
fi

# Serialize with flock where it exists. macOS ships none (and its mv has no -T), so there the
# lock is a symlink, `$lock.l` -> owner pid: `ln -s` creates it atomically with the pid already
# in it, so no moment exists with a lock and no owner. A dead owner (`ps -p` fails; unlike
# `kill -0` it does not fail on EPERM for another user's process) is cleared under a second
# mutex, the symlink `$lock.takeover`: inside it the owner is read AGAIN and the lock is removed
# only if it is still that same dead pid, so a waiter holding a stale read can never remove a
# lock somebody else took meanwhile. A takeover mutex is a symlink to its holder's pid and is cleared only when that pid is dead. Limit:
# a reused pid reads as alive, so the gate then waits and exits 5 (safe side, nothing sent).
# Second limit: reading a dead takeover pid and removing it are two steps, so two waiters that
# both find dead takeover holders in the same instant can, in theory, each believe it holds the
# mutex, and then one of them can remove a live lock another waiter took in between. Both
# need dead takeover holders in the same instant; the gate accepts it as it accepts pid reuse.
t_ask="$(now)" paused=0
if command -v flock >/dev/null 2>&1; then
  exec 9>"$lock"
  if ! flock -w "$wait_max" 9; then
    record refused-busy "$(elapsed "$t_ask" "$(now)")" - - 5 "$program"
    echo "prod-gate: $host busy for more than ${wait_max}s (another agent's command). Nothing sent; call again later." >&2
    exit 5
  fi
else
  lockl="$lock.l" take="$lock.takeover" waited=0
  until ln -s "$$" "$lockl" 2>/dev/null; do
    # `ln -s` also fails for reasons other than "held": a name past NAME_MAX, a plain file in
    # the way, a read-only state dir. Without a symlink there is no holder to wait for, and
    # waiting would spin: retry once (the holder may just have left), then give up.
    if [ ! -L "$lockl" ]; then
      ln -s "$$" "$lockl" 2>/dev/null && break
      [ -L "$lockl" ] || { echo "prod-gate: cannot create lock $lockl" >&2; exit 1; }
    fi
    owner="$(readlink "$lockl" 2>/dev/null || true)"
    if [ -n "$owner" ] && ! ps -p "$owner" >/dev/null 2>&1; then
      if ln -s "$$" "$take" 2>/dev/null; then
        [ "$(readlink "$lockl" 2>/dev/null || true)" = "$owner" ] && rm -f "$lockl"
        [ "$(readlink "$take" 2>/dev/null || true)" = "$$" ] && rm -f "$take"
        # Retry at once only if the dead lock is really gone; one that could not be removed
        # (sticky dir, another user's file) is waited out like a live one, never spun on.
        [ "$(readlink "$lockl" 2>/dev/null || true)" = "$owner" ] || continue
      else
        # The takeover mutex is a symlink to its holder's pid too; one whose holder is dead
        # is cleared (re-reading the pid first), never one cleared by age.
        t="$(readlink "$take" 2>/dev/null || true)"
        if [ -n "$t" ] && ! ps -p "$t" >/dev/null 2>&1 && [ "$(readlink "$take" 2>/dev/null || true)" = "$t" ]; then
          rm -f "$take"
          [ "$(readlink "$take" 2>/dev/null || true)" = "$t" ] || continue
        fi
      fi
    fi
    if [ "$waited" -ge "$wait_max" ]; then
      record refused-busy "$(elapsed "$t_ask" "$(now)")" - - 5 "$program"
      echo "prod-gate: $host busy for more than ${wait_max}s (another agent's command). Nothing sent; call again later." >&2
      exit 5
    fi
    sleep 1; waited=$((waited + 1))
  done
  # Release only a lock that is still ours.
  trap '[ "$(readlink "$lockl" 2>/dev/null || true)" = "$$" ] && rm -f "$lockl"; true' EXIT
fi
lock_wait="$(elapsed "$t_ask" "$(now)")"
if [ -f "$blocked" ]; then
  record refused-blocked "$lock_wait" - - 4 "$program"
  echo "BLOCKED: $host -- $(cat "$blocked"). Nothing sent; report this check UNMEASURED." >&2
  exit 4
fi
if [ -f "$stamp" ]; then
  last="$(cat "$stamp" 2>/dev/null || echo 0)"
  # Fixed-point: awk's default %.6g prints 5e-05, which some sleep builds reject, and a
  # failed sleep would send the command unpaced.
  wait_s="$(awk -v l="$last" -v d="$delay" -v n="$(now)" 'BEGIN { w = l + d - n; printf "%.6f\n", (w > 0 ? w : 0) }')"
  # An interrupted sleep would send the command early, so a failed sleep sends nothing.
  sleep "$wait_s" || { echo "prod-gate: pacing sleep interrupted. Nothing sent; call again." >&2; exit 1; }
  paused="$wait_s"
  # --mark-blocked does not take the lock, so a ban recorded during the sleep must stop this send.
  if [ -f "$blocked" ]; then
    record refused-blocked "$lock_wait" "$paused" - 4 "$program"
    echo "BLOCKED: $host -- $(cat "$blocked"). Nothing sent; report this check UNMEASURED." >&2
    exit 4
  fi
fi
record started "$lock_wait" "$paused" - - "$program"
t_run="$(now)"
# The child must not inherit fd 9: a process it leaves behind (a browser, `cmd &`) would
# otherwise hold the host's lock after the command returns.
WP_AUDIT_GATE_HELD="$host" "$@" 9>&-
rc=$?
now > "$stamp"
record sent - - "$(elapsed "$t_run" "$(now)")" "$rc" "$program"
if [ "$is_curl" -eq 1 ]; then
  timeouts="$dir/$key.timeouts"
  case "$rc" in
    7|35|52|56)
      set_blocked "connection refused or reset (curl $rc) -- possible IP ban"
      echo "prod-gate: $host marked blocked (curl $rc). No further requests will be sent." >&2 ;;
    28)
      n=$(( $(cat "$timeouts" 2>/dev/null || echo 0) + 1 )); printf '%s\n' "$n" > "$timeouts.$$" && mv -f "$timeouts.$$" "$timeouts"
      if [ "$n" -ge 2 ]; then
        set_blocked "two curl timeouts in a row -- possible DROP ban"
        echo "prod-gate: $host marked blocked (two timeouts in a row). No further requests will be sent." >&2
      fi ;;
    *) rm -f "$timeouts" ;;
  esac
else
  # Two timeouts count only when consecutive; any other command in between breaks the run.
  rm -f "$dir/$key.timeouts"
fi
exit "$rc"
