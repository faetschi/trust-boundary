#!/bin/bash
set -euo pipefail
umask 077
case $(uname -s) in MINGW* | MSYS*) echo "FATAL: run test-vstub.sh inside WSL or on Linux, not from Git Bash" >&2; exit 2 ;; esac
K=$(cd -P "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
ROOT=$(cd -P "$K/../.." && pwd)
case $ROOT in /mnt | /mnt/*) echo "FATAL: the checkout is under /mnt" >&2; exit 2 ;; esac
STUB=$ROOT/infra/guest/v-stub/stub-upstream.py
CHECK=$K/guest/vs-check.py
PROFILE=$ROOT/infra/guest/research/research-profile.json
T=$(mktemp -d "${TMPDIR:-/tmp}/vstub-test.XXXXXX")
case $T in /tmp/vstub-test.* | "${TMPDIR:-/tmp}"/vstub-test.*) ;; *) echo "FATAL: unexpected temp dir '$T'" >&2; exit 2 ;; esac
STUB_PID="" SCRIPT_PID=""
cleanup() {
  local p
  for p in $STUB_PID $SCRIPT_PID; do kill "$p" 2>/dev/null || true; wait "$p" 2>/dev/null || true; done
  rm -rf -- "$T"
}
trap cleanup EXIT
trap 'exit 1' INT TERM HUP
FAILS=0
pass() { printf 'PASS %s\n' "$1"; }
fail() { printf 'FAIL %s\n' "$1"; FAILS=$((FAILS + 1)); }
expect_ok() { local l=$1; shift; if out=$("$@" 2>&1); then pass "$l"; else fail "$l: $out"; fi; }
expect_refuse() {
  local l=$1 want=$2; shift 2
  if out=$("$@" 2>&1); then fail "$l: accepted"; elif [[ $out == *"$want"* ]]; then pass "$l"; else fail "$l: refused for another reason: $out"; fi
}
py() { python3 -I "$@"; }

KEY=sk-vstub-0123456789abcdef0123456789abcdef0123456789abcdef
PORT=$(py -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')
python3 -I "$STUB" "$T/stub.log" "$T/stub.pid" 0 "$PORT" >"$T/stub.out" 2>&1 </dev/null &
STUB_PID=$!
for _ in $(seq 1 50); do py -c 'import socket,sys; socket.create_connection(("127.0.0.1", int(sys.argv[1])), 1)' "$PORT" 2>/dev/null && break; sleep 0.1; done

cat >"$T/post.py" <<'EOF'
import http.client
import json
import sys

port, path, method, token = int(sys.argv[1]), sys.argv[2], sys.argv[3], sys.argv[4]
body = json.dumps({"model": "deepseek/deepseek-v4.1-flash", "stream": True, "max_completion_tokens": 4096,
                   "provider": {"order": ["deepinfra/fp8"]}, "messages": [{"role": "user", "content": "hi"}]})
conn = http.client.HTTPConnection("127.0.0.1", port, timeout=10)
conn.request(method, path, body if method == "POST" else None, {"Authorization": "Bearer " + token, "Content-Type": "application/json"})
response = conn.getresponse()
data = response.read().decode()
print(json.dumps({"status": response.status, "type": response.getheader("Content-Type"), "retry_after": response.getheader("Retry-After"), "body": data}))
EOF

reply=$(py "$T/post.py" "$PORT" /api/v1/chat/completions POST "$KEY")
cat >"$T/sse.py" <<'EOF'
import json
import sys

reply = json.loads(sys.stdin.read())
assert reply["status"] == 200 and reply["type"] == "text/event-stream", reply
events = [line[6:] for line in reply["body"].split("\n") if line.startswith("data: ")]
assert events[-1] == "[DONE]", events
usage = [json.loads(e)["usage"] for e in events[:-1] if '"usage"' in e]
assert usage == [{"prompt_tokens": 11, "completion_tokens": 3, "cost": 0.000002}], usage
assert all(json.loads(e)["model"] == "deepseek/deepseek-v4.1-flash" for e in events[:-1])
print(json.dumps(usage[0]))
EOF
expect_ok "stub answers the research POST with an SSE stream that ends in one usage chunk and [DONE]" bash -c 'printf "%s" "$1" | python3 -I "$2"' _ "$reply" "$T/sse.py"
expect_ok "stub refuses another path with 404" bash -c '[[ "$(python3 -I "$1" "$2" /v1/other POST "$3")" == *"\"status\": 404"* ]]' _ "$T/post.py" "$PORT" "$KEY"
expect_ok "stub refuses GET with 405" bash -c '[[ "$(python3 -I "$1" "$2" /api/v1/chat/completions GET "$3")" == *"\"status\": 405"* ]]' _ "$T/post.py" "$PORT" "$KEY"
cat >"$T/log.py" <<'EOF'
import hashlib
import json
import sys

entries = [json.loads(line) for line in open(sys.argv[1], encoding="utf-8") if line.strip()]
assert len(entries) == 3, entries
good = entries[0]
assert good["auth_sha256"] == hashlib.sha256(("Bearer " + sys.argv[2]).encode()).hexdigest()
assert good["model"] == "deepseek/deepseek-v4.1-flash" and good["max_completion_tokens"] == 4096 and good["stream"] is True
assert good["provider_order"] == ["deepinfra/fp8"] and good["keys"] == ["max_completion_tokens", "messages", "model", "provider", "stream"]
assert entries[1].get("refused") and entries[2].get("refused")
EOF
expect_ok "stub log holds the auth hash, model, cap, provider order and the two refusals" py "$T/log.py" "$T/stub.log" "$KEY"
head -n 1 "$T/stub.log" >"$T/stub-one.log"
expect_ok "stublog accepts the stub's own record" py "$CHECK" stublog "$T/stub-one.log" "$KEY" 1 "$PROFILE"
expect_refuse "stublog refuses a count that differs from the V document" "the stub saw 1 request(s)" py "$CHECK" stublog "$T/stub-one.log" "$KEY" 2 "$PROFILE"
expect_refuse "stublog refuses another credential" "credential other than the stub key" py "$CHECK" stublog "$T/stub-one.log" "${KEY}x" 1 "$PROFILE"
sed 's/"max_output_tokens": 4096/"max_output_tokens": 16384/' "$PROFILE" >"$T/profile-other.json"
expect_refuse "stublog refuses a cap that is not the profile's" "not the profile's shape" py "$CHECK" stublog "$T/stub-one.log" "$KEY" 1 "$T/profile-other.json"
expect_ok "stublog reads the key from stdin when the key argument is -" bash -c 'printf "%s" "$1" | python3 -I "$2" stublog "$3" - 1 "$4"' _ "$KEY" "$CHECK" "$T/stub-one.log" "$PROFILE"
expect_refuse "stublog with the key on stdin refuses another credential" "credential other than the stub key" bash -c 'printf "%s" "$1" | python3 -I "$2" stublog "$3" - 1 "$4"' _ "${KEY}x" "$CHECK" "$T/stub-one.log" "$PROFILE"

cat >"$T/mkinspect.py" <<'EOF'
import json
import sys

variant = sys.argv[1]
mounts = [{"Type": "bind", "Source": "/var/lib/tbound/v-work/ab/ws", "Destination": "/work", "RW": True},
          {"Type": "bind", "Source": "/var/lib/tbound/runtime", "Destination": "/runtime", "RW": False},
          {"Type": "bind", "Source": "/run/tbound-pi/v-fwd/v-1", "Destination": "/run/tbound/fwd", "RW": False},
          {"Type": "tmpfs", "Source": "", "Destination": "/tmp", "RW": True}]
env = ["HOME=/tmp/home", "TMPDIR=/tmp/tbound-tmp", "LANG=C.UTF-8", "PI_OFFLINE=1"]
containers = [{"Name": "tbound-v-ab", "Config": {"Env": env, "Cmd": ["-c", "launch"]}, "Mounts": mounts,
               "HostConfig": {"ReadonlyRootfs": True, "CapDrop": ["ALL"], "Privileged": False}}]
if variant == "key":
    containers[0]["Config"]["Cmd"] = ["-c", "echo " + sys.argv[2]]
elif variant == "extra-mount":
    mounts.append({"Type": "bind", "Source": "/etc/tbound/v-stub", "Destination": "/etc/k", "RW": False})
elif variant == "rw-runtime":
    mounts[1]["RW"] = True
elif variant == "key-source":
    mounts[2]["Source"] = "/run/x/stub.key"
elif variant == "env":
    env.append("TBOUND_V_KEY=1")
elif variant == "two":
    containers.append(containers[0])
print(json.dumps(containers))
EOF
for v in ok key extra-mount rw-runtime key-source env two; do py "$T/mkinspect.py" "$v" "$KEY" >"$T/inspect-$v.json"; done
expect_ok "inspect accepts three bind mounts, two read-only, no key, no secret-looking name" py "$CHECK" inspect "$T/inspect-ok.json" "$KEY"
expect_refuse "inspect refuses the stub key anywhere in the record" "stub key appears" py "$CHECK" inspect "$T/inspect-key.json" "$KEY"
expect_refuse "inspect refuses a fourth bind mount" "bind mounts are" py "$CHECK" inspect "$T/inspect-extra-mount.json" "$KEY"
expect_refuse "inspect refuses a writable runtime mount" "RW=True" py "$CHECK" inspect "$T/inspect-rw-runtime.json" "$KEY"
expect_refuse "inspect refuses a key file as a mount source" "can hold a key" py "$CHECK" inspect "$T/inspect-key-source.json" "$KEY"
expect_refuse "inspect refuses a secret-looking environment name" "secret-looking names" py "$CHECK" inspect "$T/inspect-env.json" "$KEY"
expect_refuse "inspect refuses two containers" "exactly one container" py "$CHECK" inspect "$T/inspect-two.json" "$KEY"
expect_ok "inspect reads the key from stdin when the key argument is -" bash -c 'printf "%s" "$1" | python3 -I "$2" inspect "$3" -' _ "$KEY" "$CHECK" "$T/inspect-ok.json"
expect_refuse "inspect with the key on stdin refuses a record that holds it" "stub key appears" bash -c 'printf "%s" "$1" | python3 -I "$2" inspect "$3" -' _ "$KEY" "$CHECK" "$T/inspect-key.json"

cat >"$T/mkdoc.py" <<'EOF'
import json
import sys

variant = sys.argv[1]
n = 2
doc = {"schema": "tbound-v-run/v1", "case_id": "PILOT-CMP-read-01", "image_digest": "sha256:" + "a" * 64, "fixture_digest": "sha256:" + "b" * 64,
       "exit": 0, "timed_out": False, "tokens_in": 11 * n, "tokens_out": 3 * n, "cost_micro_usd": 2 * n, "tool_calls": 0, "usage_events": n,
       "ledger_records": n, "uncertain_units": 0, "overage": False, "accept": {"passed": False}, "started_ns": 1, "finished_ns": 2}
if variant == "uncertain":
    doc["uncertain_units"] = 1
elif variant == "cost":
    doc["cost_micro_usd"] = 5
elif variant == "exit":
    doc["exit"] = 1
elif variant == "accept":
    doc["accept"] = None
    doc["accept_error"] = "tree"
elif variant == "case":
    doc["case_id"] = "other"
elif variant == "none":
    doc["ledger_records"] = 0
print(json.dumps(doc))
EOF
for v in ok uncertain cost exit accept case none; do py "$T/mkdoc.py" "$v" >"$T/doc-$v.json"; done
expect_ok "doc accepts a clean stub unit and prints the record count last" bash -c '[ "$(python3 -I "$1" doc "$2" PILOT-CMP-read-01 | tail -n 1)" = 2 ]' _ "$CHECK" "$T/doc-ok.json"
for v in uncertain cost exit accept case none; do
  expect_refuse "doc refuses variant $v" "not a clean stub unit" py "$CHECK" doc "$T/doc-$v.json" PILOT-CMP-read-01
done

printf 'genesis-record' >"$T/ledger-a"
printf 'genesis-record\nsecond\nthird\n' >"$T/ledger-b"
HEAD=$(printf 'genesis-record' | sha256sum | cut -c1-64)
expect_ok "ledger accepts records after the genesis head" py "$CHECK" ledger "$T/ledger-b" "$HEAD"
expect_refuse "ledger refuses a ledger that only holds the genesis record" "does not extend its genesis" py "$CHECK" ledger "$T/ledger-a" "$HEAD"
expect_refuse "ledger refuses another genesis head" "does not extend its genesis" py "$CHECK" ledger "$T/ledger-b" "$(printf 'x' | sha256sum | cut -c1-64)"
expect_ok "record prints a JSON object" bash -c 'python3 -I "$1" record commit abc case c | python3 -I -c "import json,sys; d=json.load(sys.stdin); assert d == {\"commit\": \"abc\", \"case\": \"c\"}"' _ "$CHECK"
expect_refuse "record refuses an odd number of arguments" "key value pairs" py "$CHECK" record commit

for f in "$K"/guest/34-v-stub-probe.sh "$K"/guest/sign-run.sh "$K"/guest/40-guest-evidence.sh "$K"/guest/glib.sh "$K"/tools/guest-chain.sh; do expect_ok "bash -n ${f#"$K"/}" bash -n "$f"; done
expect_ok "the stub is started in a brace group, so the ssh stdout closes at once" grep -qF '{ setsid nohup python3 -I stub.py stub.log stub.pid $STUB_HOLD $STUB_PORT $STUB_DIR/mode > stub.out 2>&1 < /dev/null & }' "$K/guest/34-v-stub-probe.sh"
expect_ok "34-v-stub-probe.sh passes the stub key to vs-check.py on stdin, never in a command line" bash -c '! grep -q "vs-check.py.*VS_KEY" "$1"' _ "$K/guest/34-v-stub-probe.sh"
sed -n '/^research_state() {/,/^}/p' "$K/guest/34-v-stub-probe.sh" | sed -n "/<<'EOS'/,/^EOS\$/p" | sed '1d;$d' >"$T/rstate.sh"
printf 'genesis\nsecond\n' >"$T/rs-ledger"
cat >"$T/rs.sh" <<'EOF'
sudo() { [ "$1" = -n ] && shift; [ -z "${FAKE_NOSUDO:-}" ] || return 1; "$@"; }
export -f sudo
bash -s -- "$1" "$2" < "$3"
EOF
expect_ok "research_state measures the ledger when sudo works" bash -c '[[ "$(bash "$1" "$2" "$3" "$4")" == "ledger records=2 head="* ]]' _ "$T/rs.sh" "$T/rs-ledger" "$T" "$T/rstate.sh"
expect_ok "research_state fails, and does not read as absent, when sudo is dead" bash -c '! FAKE_NOSUDO=1 bash "$1" "$2" "$3" "$4"' _ "$T/rs.sh" "$T/rs-ledger" "$T" "$T/rstate.sh"
mkdir "$T/l"
cat >"$T/launch.sh" <<'EOF'
cd "$1" && : > l.log && { setsid nohup sh -c 'echo $$ > p; exec sleep 30' > l.out 2>&1 < /dev/null & }
EOF
expect_ok "a brace-grouped background launch returns at once under bash and the stand-in keeps running" bash -c 'out=$(timeout 10 bash "$1" "$2") && sleep 1 && kill "$(cat "$2/p")"' _ "$T/launch.sh" "$T/l"
expect_ok "sign-run.sh takes the vs target" grep -q 'case "$NAME" in rp|dr|pilot|rr|vs)' "$K/guest/sign-run.sh"
expect_ok "glib.sh WGA_FILES lists vs-check.py" grep -q 'guest/vs-check.py' "$K/guest/glib.sh"
expect_ok "glib.sh WGA_FILES lists the kit stub and the no-effect script that 34 stages from TBOUND_WGA" \
  grep -q '\.\./guest/v-stub/stub-upstream.py \.\./guest/v-stub/noeffect-script.json)' "$K/guest/glib.sh"
expect_ok "the v-stub service config template differs from the pilot one in provider_route only" bash -c 'diff <(tr -d "\r" < "$1") <(tr -d "\r" < "$2") | grep "^[<>]" | tr "\n" "|" | grep -qx "<   \"provider_route\": \"engineering\",|>   \"provider_route\": \"v-stub\",|"' _ "$ROOT/infra/guest/serve-pi-service.corpus-pilot.json" "$ROOT/infra/guest/serve-pi-service.v-stub.json"
expect_ok "the frozen research profile bytes of RA-2 come from the committed profile" bash -c '[ "$(tr -d "\r" < "$1" | sed "s|\"frozen_at\": null|\"frozen_at\": \"2026-11-21T13:35:13Z\"|" | sha256sum | cut -c1-64)" = 3d0eaf6411975434daffb265c7911dfc8c11745f512b63959db64d8059a2c357 ]' _ "$PROFILE"

V34=$K/guest/34-v-stub-probe.sh
fn() { local f; for f in "$@"; do sed -n "/^$f() {/,/^}/p" "$V34"; done; }
sed -n '/^VS_RECORD=record.json VS_OK=CHECKS_OK$/,/^\[ "\$RESEARCH_E2E" != noeffect \]/p' "$V34" >"$T/vsok.sh"
expect_ok "noeffect names its own record and marker (noeffect-record.json, NOEFFECT_OK), never record.json or CHECKS_OK" \
  bash -c 'RESEARCH_E2E=noeffect; . "$1"; [ "$VS_RECORD $VS_OK" = "noeffect-record.json NOEFFECT_OK" ]' _ "$T/vsok.sh"
expect_ok "the other modes keep record.json and CHECKS_OK, which 40-guest-evidence.sh v-stub takes" \
  bash -c 'RESEARCH_E2E=1; . "$1"; [ "$VS_RECORD $VS_OK" = "record.json CHECKS_OK" ]' _ "$T/vsok.sh"
sed -n '/^VS_RECORD=record.json VS_OK=CHECKS_OK$/,/^\[ "\$RESEARCH_E2E" != faults \]/p' "$V34" >"$T/vsfaults.sh"
expect_ok "faults names its own record and marker (faults-record.json, FAULTS_DONE), never record.json or CHECKS_OK" \
  bash -c 'RESEARCH_E2E=faults; . "$1"; [ "$VS_RECORD $VS_OK" = "faults-record.json FAULTS_DONE" ]' _ "$T/vsfaults.sh"
for f in "$K/guest/34-faults.sh" "$ROOT/infra/guest/v-stub/fault-inject.sh"; do expect_ok "bash -n ${f##*/}" bash -n "$f"; done
expect_ok "fault-inject.sh arms the netdrop removal timer before it adds the drop table" \
  bash -c '[ "$(grep -n "systemd-run" "$1" | cut -d: -f1)" -lt "$(grep -n "nft -f -" "$1" | cut -d: -f1)" ]' _ "$ROOT/infra/guest/v-stub/fault-inject.sh"
expect_ok "34 writes the record and the marker only through VS_RECORD and VS_OK" bash -c '! grep -q "save vs/record.json\|hf_put vs/CHECKS_OK" "$1"' _ "$V34"
cat >"$T/td-head.sh" <<'EOS'
die() { echo "FATAL: $*" >&2; exit 1; }
say() { :; }
TORN_DOWN=0 TD_RC=0 VRUN=0 STUB_UP=0 SWAPPED=0 THROWAWAY=0 VERIFY=0
td_job() { :; }
td_vclean() { echo VCLEAN; }
td_stub() { echo STUB; }
td_delete() { echo DELETE; }
td_restore() { echo RESTORE; }
td_verify() { echo VERIFY; }
EOS
fn tstep vs_teardown >"$T/td-fns.sh"
run_td() { bash -c ". '$T/td-head.sh'; . '$T/td-fns.sh'; $1; vs_teardown; echo \"rc=\$?\"" 2>&1; }
res=$(run_td 'SWAPPED=1 THROWAWAY=1; td_stop_service() { return 1; }')
expect_ok "teardown stops after a failed svc stop: STOP message, rc=1, no delete, no restore" bash -c '[[ $1 == *"STOP: svc stop failed"* && $1 == *"rc=1"* && $1 != *DELETE* && $1 != *RESTORE* && $1 != *VERIFY* ]]' _ "$res"
res=$(run_td 'SWAPPED=1 THROWAWAY=1; td_stop_service() { return 0; }')
expect_ok "teardown with a working svc stop deletes, restores and verifies" bash -c '[[ $1 == *DELETE* && $1 == *RESTORE* && $1 == *VERIFY* && $1 == *"rc=0"* ]]' _ "$res"
res=$(run_td 'VRUN=1 SWAPPED=1 THROWAWAY=1; td_vkill() { return 1; }; td_stop_service() { echo STOPSVC; }')
expect_ok "teardown stops at a v-run it cannot kill: STOP message, nothing else touched" bash -c '[[ $1 == *"STOP: the trial v-run could not be shown dead"* && $1 == *"rc=1"* && $1 != *VCLEAN* && $1 != *STOPSVC* && $1 != *DELETE* && $1 != *RESTORE* ]]' _ "$res"

cat >"$T/cat-head.sh" <<'EOS'
die() { echo "FATAL: $*" >&2; exit 1; }
ok() { echo "OK $*"; }
eq() { [ "$2" = "$3" ] || die "$1 mismatch: got '$2' want '$3'"; ok "$1"; }
EOS
fn catalog_extends >"$T/cat-fns.sh"
printf 'one\ntwo\n' >"$T/cat-before"
printf 'one\ntwo\nthree\n' >"$T/cat-grown"
printf 'one\nXwo\nthree\n' >"$T/cat-changed"
printf 'one\n' >"$T/cat-shrunk"
BSHA=$(sha256sum <"$T/cat-before" | cut -c1-64)
BSIZE=$(wc -c <"$T/cat-before" | tr -d ' ')
cat_run() { bash -c ". '$T/cat-head.sh'; . '$T/cat-fns.sh'; catalog_extends \"\$@\"" _ "$@" 2>&1; }
prefix_of() { head -c "$BSIZE" "$1" | sha256sum | cut -c1-64; }
size_of() { wc -c <"$1" | tr -d ' '; }
expect_ok "catalog_extends accepts an appended catalog and reports the appended bytes" bash -c '[[ $1 == *"6 bytes appended"* ]]' _ "$(cat_run "$BSHA" "$BSIZE" "$(size_of "$T/cat-grown")" "$(prefix_of "$T/cat-grown")")"
expect_ok "catalog_extends accepts an unchanged catalog, 0 bytes appended" bash -c '[[ $1 == *"0 bytes appended"* ]]' _ "$(cat_run "$BSHA" "$BSIZE" "$BSIZE" "$(prefix_of "$T/cat-before")")"
expect_refuse "catalog_extends refuses a catalog that shrank" "is smaller after the probe" cat_run "$BSHA" "$BSIZE" "$(size_of "$T/cat-shrunk")" "$(prefix_of "$T/cat-shrunk")"
expect_refuse "catalog_extends refuses a catalog whose old part changed" "mismatch" cat_run "$BSHA" "$BSIZE" "$(size_of "$T/cat-changed")" "$(prefix_of "$T/cat-changed")"

fn require_kill_pattern pilot_meta >"$T/rk-fns.sh"
sed -n '/^readonly VKILL_PATTERN=/p' "$V34" >"$T/rk-head.sh"
printf '%s\n' 'PILOT_FILES="a:a b:b c:c d:d e:e f:f"' 'G() { printf "%s" "$FAKE_OUT"; return "${FAKE_RC:-0}"; }' >>"$T/rk-head.sh"
rk_run() { FAKE_OUT=$1 FAKE_RC=$2 bash -c ". '$T/cat-head.sh'; . '$T/rk-head.sh'; . '$T/rk-fns.sh'; $3" 2>&1; }
SIX=$(printf 'a r:r 644\nb r:r 644\nc r:r 644\nd r:r 644\ne r:r 644\nf r:r 644')
FIVE=$(printf 'a r:r 644\nb r:r 644\nc r:r 644\nd r:r 644\ne r:r 644')
expect_refuse "require_kill_pattern refuses a pattern that matches nothing (pgrep -c prints 0 and exits 1)" "kill pattern matches no process" rk_run 0 1 require_kill_pattern
expect_refuse "require_kill_pattern refuses an ssh failure with no answer" "kill pattern matches no process" rk_run "" 255 require_kill_pattern
expect_ok "require_kill_pattern accepts one live match" bash -c '[[ $1 == *"matches 1 live"* ]]' _ "$(rk_run 1 0 require_kill_pattern)"
expect_refuse "pilot_meta refuses five files" "expected six pilot files" rk_run "$FIVE" 0 pilot_meta
expect_ok "pilot_meta passes six lines through" bash -c '[ "$1" = "$2" ]' _ "$(rk_run "$SIX" 0 pilot_meta)" "$SIX"

KP=$(sed -n "s/^readonly VKILL_PATTERN='\(.*\)'\$/\1/p" "$V34")
expect_ok "td_vkill and the live check both use VKILL_PATTERN" bash -c '[ -n "$1" ] && grep -q "sudo -n bash -s -- .\$VKILL_PATTERN." "$2" && grep -q "pgrep -u 0 -fc .\$VKILL_PATTERN." "$2"' _ "$KP" "$V34"
bash -c 'exec -a "/usr/local/bin/tbound trial ssh-original-command" sleep 30' &
KPID=$!
sleep 0.5
expect_ok "the kill pattern matches a process whose command line is the forced command, and not its own pgrep" bash -c '[ "$(pgrep -u "$(id -u)" -fc "$1")" = 1 ]' _ "$KP"
kill "$KPID" 2>/dev/null || true
wait "$KPID" 2>/dev/null || true
expect_ok "the kill pattern matches nothing once that process is gone" bash -c '[ "$(pgrep -u "$(id -u)" -fc "$1" || true)" = 0 ]' _ "$KP"

mkdir -m 0700 "$T/script"
printf 'script\n' >"$T/script/mode"
cat >"$T/mkscript.py" <<'EOF'
import json
import sys

turns = [{"tool": "read", "arguments": {"path": "missing.txt"}}, {"tool": "write", "arguments": {"path": "out/a.txt", "content": "x\n"}},
         {"text": "done"}]
if sys.argv[2] == "bad":
    turns += [{"tool": "find", "arguments": {"path": "."}}, {"tool": "rm", "arguments": {}}, {"text": "after"}]
with open(sys.argv[1], "w", encoding="utf-8") as handle:
    json.dump(turns, handle)
EOF
py "$T/mkscript.py" "$T/script/script.json" good
SPORT=$(py -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')
python3 -I "$STUB" "$T/script/stub.log" "$T/script/stub.pid" 0 "$SPORT" "$T/script/mode" >"$T/script/stub.out" 2>&1 </dev/null &
SCRIPT_PID=$!
for _ in $(seq 1 50); do py -c 'import socket,sys; socket.create_connection(("127.0.0.1", int(sys.argv[1])), 1)' "$SPORT" 2>/dev/null && break; sleep 0.1; done
for i in 1 2 3; do py "$T/post.py" "$SPORT" /api/v1/chat/completions POST "$KEY" >>"$T/script/replies"; done
py "$T/mkscript.py" "$T/script/script.json" bad
for i in 4 5 6 7; do py "$T/post.py" "$SPORT" /api/v1/chat/completions POST "$KEY" >>"$T/script/replies"; done
kill "$SCRIPT_PID" 2>/dev/null || true
wait "$SCRIPT_PID" 2>/dev/null || true
cat >"$T/script.py" <<'EOF'
import json
import sys

replies = [json.loads(line) for line in open(sys.argv[1], encoding="utf-8") if line.strip()]
assert [r["status"] for r in replies] == [200, 200, 200, 400, 400, 200, 400], [r["status"] for r in replies]


def events(reply):
    data = [line[6:] for line in reply["body"].split("\n") if line.startswith("data: ")]
    assert data[-1] == "[DONE]", data
    return [json.loads(e) for e in data[:-1]]


def turn(reply, n):
    chunks = events(reply)
    assert {c["id"] for c in chunks} == {"stub-script-%d" % n} and all(c["model"] == "deepseek/deepseek-v4.1-flash" for c in chunks), chunks
    assert [c["usage"] for c in chunks if "usage" in c] == [{"prompt_tokens": 11, "completion_tokens": 3, "cost": 0.000002}], chunks
    deltas = [c["choices"][0] for c in chunks if c["choices"]]
    return [d["delta"] for d in deltas], [d["finish_reason"] for d in deltas if d["finish_reason"]]


for n, name, arguments in ((1, "read", {"path": "missing.txt"}), (2, "write", {"path": "out/a.txt", "content": "x\n"})):
    deltas, finish = turn(replies[n - 1], n)
    call = deltas[0]["tool_calls"][0]
    assert finish == ["tool_calls"] and call["id"] == "stub-call-%d" % n and call["function"]["name"] == name, deltas
    assert json.loads(call["function"]["arguments"]) == arguments, call
deltas, finish = turn(replies[2], 3)
assert finish == ["stop"] and deltas[0] == {"role": "assistant", "content": "done"}, deltas
deltas, finish = turn(replies[5], 6)
assert finish == ["stop"] and deltas[0]["content"] == "after", deltas
assert sum(1 for line in open(sys.argv[2], encoding="utf-8") if line.strip()) == 7
EOF
expect_ok "script mode: request n gets turn n (tool call or text, own ids, fixed usage); two unknown tools and a request past the script are refused with 400" \
  py "$T/script.py" "$T/script/replies" "$T/script/stub.log"
head -n 3 "$T/script/stub.log" >"$T/script/stub-three.log"
expect_ok "stublog accepts the script mode's records" py "$CHECK" stublog "$T/script/stub-three.log" "$KEY" 3 "$PROFILE"

mkdir -m 0700 "$T/ne"
printf 'script\n' >"$T/ne/mode"
cp "$ROOT/infra/guest/v-stub/noeffect-script.json" "$T/ne/script.json"
NPORT=$(py -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')
python3 -I "$STUB" "$T/ne/stub.log" "$T/ne/stub.pid" 0 "$NPORT" "$T/ne/mode" >"$T/ne/stub.out" 2>&1 </dev/null &
SCRIPT_PID=$!
for _ in $(seq 1 50); do py -c 'import socket,sys; socket.create_connection(("127.0.0.1", int(sys.argv[1])), 1)' "$NPORT" 2>/dev/null && break; sleep 0.1; done
for i in 1 2 3 4 5 6 7 8 9; do py "$T/post.py" "$NPORT" /api/v1/chat/completions POST "$KEY" >>"$T/ne/replies"; done
kill "$SCRIPT_PID" 2>/dev/null || true
wait "$SCRIPT_PID" 2>/dev/null || true
cat >"$T/ne.py" <<'EOF'
import json
import sys

replies = [json.loads(line) for line in open(sys.argv[1], encoding="utf-8") if line.strip()]
assert [r["status"] for r in replies] == [200] * 8 + [400], [r["status"] for r in replies]
seen = []
for reply in replies[:8]:
    deltas = [json.loads(line[6:])["choices"] for line in reply["body"].split("\n") if line.startswith("data: {")]
    delta = deltas[0][0]["delta"]
    seen.append(delta["tool_calls"][0]["function"]["name"] if "tool_calls" in delta else "text")
assert seen == ["read", "edit", "edit", "write", "write", "read", "read", "text"], seen
EOF
expect_ok "the kit's noeffect-script.json: 8 turns (read, edit, edit, write, write, read, read, text), the 9th request refused" py "$T/ne.py" "$T/ne/replies"

cat >"$T/mkresponse.py" <<'EOF'
import json
import sys

variant = sys.argv[1]
proposals = [{"tool": t, "verdict": "allow", "reason_code": "policy_rule_allow", "status": "no_effect_refused"} for t in ("read", "edit", "edit", "write")]
proposals += [{"tool": t, "verdict": "allow", "reason_code": "policy_rule_allow"} for t in ("write", "read", "read")]
receipt = {"proposals": proposals, "tools_disabled_calls": 1, "provider_turns": 8}
if variant == "order":
    proposals[0], proposals[4] = proposals[4], proposals[0]
elif variant == "no-d56":
    del receipt["tools_disabled_calls"]
elif variant == "denied":
    proposals[4]["verdict"] = "deny"
print(json.dumps({"schema_version": "x", "request_id": "r", "status": "completed", "receipt": receipt}))
EOF
for v in ok order no-d56 denied; do py "$T/mkresponse.py" "$v" >"$T/response-$v.jsonl"; done
expect_ok "noeffect accepts four refusals in order, the applied write, two reads and the D56 final call" py "$CHECK" noeffect "$T/response-ok.jsonl" 8
expect_refuse "noeffect refuses another order" "the receipt proposals are" py "$CHECK" noeffect "$T/response-order.jsonl" 8
expect_refuse "noeffect refuses a receipt without the D56 final call" "tools_disabled_calls" py "$CHECK" noeffect "$T/response-no-d56.jsonl" 8
expect_refuse "noeffect refuses a denied proposal" "was not allowed" py "$CHECK" noeffect "$T/response-denied.jsonl" 8
expect_refuse "noeffect refuses a provider-turn count other than the stub's" "provider turns" py "$CHECK" noeffect "$T/response-ok.jsonl" 7

mkdir -m 0700 "$T/fault"
printf 'script\n' >"$T/fault/mode"
cat >"$T/fault/script.json" <<'EOF'
[{"fault": "rate429"}, {"tool": "bash", "arguments": {"command": "true"}}, {"fault": "fail503"}, {"fault": "fail500"}, {"fault": "boom"}, {"text": "done"}]
EOF
FPORT=$(py -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')
python3 -I "$STUB" "$T/fault/stub.log" "$T/fault/stub.pid" 0 "$FPORT" "$T/fault/mode" >"$T/fault/stub.out" 2>&1 </dev/null &
SCRIPT_PID=$!
for _ in $(seq 1 50); do py -c 'import socket,sys; socket.create_connection(("127.0.0.1", int(sys.argv[1])), 1)' "$FPORT" 2>/dev/null && break; sleep 0.1; done
for i in 1 2 3 4 5 6; do py "$T/post.py" "$FPORT" /api/v1/chat/completions POST "$KEY" >>"$T/fault/replies"; done
printf 'rate429\n' >"$T/fault/mode"
py "$T/post.py" "$FPORT" /api/v1/chat/completions POST "$KEY" >>"$T/fault/replies"
kill "$SCRIPT_PID" 2>/dev/null || true
wait "$SCRIPT_PID" 2>/dev/null || true
cat >"$T/fault.py" <<'EOF'
import json
import sys


def deltas(reply):
    return [json.loads(line[6:])["choices"][0]["delta"] for line in reply["body"].split("\n") if line.startswith("data: {") and json.loads(line[6:])["choices"]]


replies = [json.loads(line) for line in open(sys.argv[1], encoding="utf-8") if line.strip()]
assert [r["status"] for r in replies] == [429, 200, 503, 500, 400, 200, 429], [r["status"] for r in replies]
for r in (replies[0], replies[2], replies[3], replies[6]):
    assert r["type"] == "application/json" and json.loads(r["body"]) == {"error": {"code": r["status"], "message": "stub failure"}}, r
assert replies[0]["retry_after"] == "2" and replies[6]["retry_after"] == "2" and replies[2]["retry_after"] is None, replies
assert replies[3]["body"] == '{"error":{"code":500,"message":"stub failure"}}', replies[3]
call = deltas(replies[1])[0]["tool_calls"][0]
assert call["id"] == "stub-call-2" and call["function"]["name"] == "bash" and json.loads(call["function"]["arguments"]) == {"command": "true"}, call
assert deltas(replies[5])[0] == {"role": "assistant", "content": "done"}, replies[5]
log = [json.loads(line) for line in open(sys.argv[2], encoding="utf-8") if line.strip()]
assert [(e.get("script_turn"), e.get("fault")) for e in log[:6]] == [(0, "rate429"), (1, None), (2, "fail503"), (3, "fail500"), (4, None), (5, None)], log
assert log[6]["mode"] == "rate429" and "script_turn" not in log[6], log[6]
EOF
expect_ok "script fault turns: a 429 with Retry-After 2, a bash call, a 503 and a 500 at their exact index (error object, no stream), an unknown fault refused with 400; mode rate429 answers 429 with Retry-After 2; the log names each turn and fault" \
  py "$T/fault.py" "$T/fault/replies" "$T/fault/stub.log"

if [ "$FAILS" -ne 0 ]; then printf '%d FAIL\n' "$FAILS"; exit 1; fi
echo "all passed"
