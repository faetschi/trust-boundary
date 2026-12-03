#!/bin/bash
# ra-setup.sh: runbook "Research route after Z1" (infra/guest/PROVISIONING-SIGNING.md at 62fa4d6a) RA-0, RA-1, RA-2, RA-4 to RA-10 on F36,
# in ONE session sudo window that a trap always closes. RA-3 (the key) and RA-11 (start) are a later window. Stops at the first failed check.
# The password is read from the file inside this process only and never printed. Logs: $M/logs/RA-*.txt.
set -u -o pipefail
case "$-" in *x*) echo "refusing xtrace"; exit 1;; esac
M=/f/trust-boundary/.local/round-research-pilot-rp1-f36; LG=$M/logs
K=/f/trust-boundary/.local/worktrees/f36-kit
. /f/trust-boundary/.local/f36-devloop/isolation/guest-ip.sh   # GUEST_IP from the pinned isolation.conf (2026-12-01)
export MSYS_NO_PATHCONV=1 GUEST_IP TBOUND_LOCAL=/f/trust-boundary/.local KIT_FREEZE=F36 TBOUND_WGA=/home/tbound/tbound-work/f36-kit/infra/freeze/guest
GSSH() { sh $K/infra/freeze/tools/gssh.sh "$@"; }
WSL() { wsl.exe -d tbound-dev --cd / --exec "$@"; }
HF=/home/tbound/tbh/f36; RR=$HF/rr; OP='sudo -n /opt/tbound/operator/tbound-op'
SVC='sudo -n setpriv --reuid 995 --regid 986 --clear-groups --bounding-set=-all --inh-caps=-all --ambient-caps=-all --no-new-privs --'
SCR=/var/tmp/tbound-rr
WENV='export KIT_FREEZE=F36; K=/home/tbound/tbound-work/f36-kit; . $K/infra/freeze/lib.sh; . $TBOUND_WORK/env.sh; . $W/session-env.sh; RR=$HF/rr; WGA=$K/infra/freeze/guest'
die() { echo "STOP: $*" | tee -a $LG/RA-stop.txt; exit 1; }
[ "$(git -C "$(cygpath -m $K)" rev-parse HEAD)" = 62fa4d6a81935ff5bf33d146fd7f1a9c552ec1a0 ] || die "kit not 62fa4d6a"
[ ! -e $LG/RA-0-status.txt ] || die "RA logs exist: this script runs once"
sudo_window() { (cd $K/infra/freeze/guest && bash 00-session-sudo.sh "$1") >> $LG/RA-sudo-$1.txt 2>&1 < /dev/null; }

# RA-0 [READ-ONLY, then tbound-op] preconditions, stop
GSSH "$OP status pilot" < /dev/null > $LG/RA-0-status.txt 2>&1
grep -q "installed config matches state of: pilot" $LG/RA-0-status.txt || die "RA-0 installed config is not pilot"
cfg=$(grep -o 'cfg sha256:[0-9a-f]*' $LG/RA-0-status.txt | head -1 | cut -d' ' -f2)
[ "$cfg" = "sha256:$(WSL sha256sum $HF/pilot/serve-pi-service.json | cut -c1-64)" ] || die "RA-0 installed cfg $cfg != \$HF/pilot/serve-pi-service.json"
GSSH "$OP svc stop" < /dev/null > $LG/RA-0-stop.txt 2>&1
GSSH 'systemctl is-active tbound-pi.service tbound-pi.socket' < /dev/null >> $LG/RA-0-stop.txt 2>&1
[ "$(tail -2 $LG/RA-0-stop.txt | tr '\n' ' ')" = "inactive inactive " ] || die "RA-0 service or socket still active"

# RA-1 open session sudo (password from the file, only in this process), check the provider dir and that no ledger exists
TBA_PW=$(cat /f/trust-boundary/.local/pilot-walk/secret/tba_pw); export TBA_PW
trap 'sudo_window close; echo "closed rc=$?" >> $LG/RA-sudo-close.txt; GSSH "sudo -n true" < /dev/null > /dev/null 2>&1 && echo "SUDO STILL OPEN" >> $LG/RA-sudo-close.txt || echo narrowed >> $LG/RA-sudo-close.txt; unset TBA_PW' EXIT
sudo_window open || die "RA-1 session sudo did not open (see RA-sudo-open.txt)"
GSSH 'sudo -n ls -l /etc/tbound/provider; sudo -n test -e /var/lib/tbound/sessions/usd-ledger && echo LEDGER-EXISTS; true' < /dev/null > $LG/RA-1-check.txt 2>&1
grep -q LEDGER-EXISTS $LG/RA-1-check.txt && die "RA-1 a research ledger exists"
grep -Eq 'openrouter.key|research-' $LG/RA-1-check.txt && die "RA-1 research files already present"
grep -q 'opencode-go.key' $LG/RA-1-check.txt || die "RA-1 unexpected provider dir"

# RA-2 frozen profile (3d0eaf64, F32 research round) and the F36 ledger configuration (kit file, cap 9866649, D64 item 5) into a NEW $RR
WSL bash -c "$WENV"'
set -e; [ ! -e $RR ]; mkdir -m 0700 $RR
FROZEN=$H/f32/rr/research-profile.json
echo "3d0eaf6411975434daffb265c7911dfc8c11745f512b63959db64d8059a2c357  $FROZEN" | sha256sum -c
cp $FROZEN $RR/research-profile.json; cp $K/infra/freeze/freezes/F36-research-ledger.json $RR/research-ledger.json
grep -q "\"cap_micro_usd\": 9866649," $RR/research-ledger.json
sha256sum $RR/research-profile.json $RR/research-ledger.json | tee $RR/SHA256' > $LG/RA-2-owner.txt 2>&1 || die "RA-2 WSL part (see RA-2-owner.txt)"
for f in research-profile.json research-ledger.json; do WSL cat $RR/$f | GSSH "sudo -n install -o root -g root -m 0644 /dev/stdin /etc/tbound/provider/$f" || die "RA-2 install $f"; done
GSSH 'sudo -n sha256sum /etc/tbound/provider/research-profile.json /etc/tbound/provider/research-ledger.json' < /dev/null > $LG/RA-2-guest.txt 2>&1
diff <(cut -c1-64 $LG/RA-2-guest.txt) <(grep -o '^[0-9a-f]\{64\}' $LG/RA-2-owner.txt) > /dev/null || die "RA-2 guest digests differ"

# RA-4 ledger genesis as the service uid (no key needed), checkpoint 1; undoable until the first reserved request
GSSH "cd / && $SVC /usr/local/bin/tbound-profile research-ledger-genesis" < /dev/null 2> $LG/RA-4-genesis.err | WSL tee $RR/genesis.json > $LG/genesis.json
[ -s $LG/genesis.json ] && [ ! -s $LG/RA-4-genesis.err ] || die "RA-4 genesis (see RA-4-genesis.err)"
py -3 -I -c "import json,sys; g=json.load(open(sys.argv[1])); assert g['records']==1 and g['cap_micro_usd']==9866649 and g['ledger_id']=='tbound-h1-research', g" "$(cygpath -m $LG/genesis.json)" || die "RA-4 genesis values"
WSL python3 -I -c 'import json,sys; g=json.load(open(sys.argv[1])); open(sys.argv[2],"x").write(json.dumps({"records":g["records"],"head_sha256":g["head_sha256"]})+"\n")' $RR/genesis.json $RR/checkpoint-1.json || die "RA-4 checkpoint file"
WSL cat $RR/checkpoint-1.json > $LG/checkpoint-1.json
WSL cat $RR/checkpoint-1.json | GSSH 'sudo -n install -o root -g root -m 0644 /dev/stdin /etc/tbound/provider/research-ledger-checkpoint.json' || die "RA-4 install checkpoint"
GSSH 'sudo -n cat /etc/tbound/provider/research-ledger-checkpoint.json' < /dev/null | cmp - $LG/checkpoint-1.json || die "RA-4 checkpoint read-back differs"

# RA-5 research service config: provider_route research + allow_pilot_on_research (pilot profile), nothing else
WSL bash -c "$WENV"'
set -e; sed "s|^  \"provider_route\": \"engineering\",\$|  \"provider_route\": \"research\",\n  \"allow_pilot_on_research\": true,|" $HF/pilot/serve-pi-service.json > $RR/serve-pi-service.json
diff $HF/pilot/serve-pi-service.json $RR/serve-pi-service.json || true
grep -c "\"workflow_max_host_calls\": 17," $RR/serve-pi-service.json
sha256sum $RR/serve-pi-service.json' > $LG/RA-5.txt 2>&1
grep -q '^< *"provider_route": "engineering",' $LG/RA-5.txt && grep -q '^> *"provider_route": "research",' $LG/RA-5.txt && grep -q '^> *"allow_pilot_on_research": true,' $LG/RA-5.txt || die "RA-5 diff"
[ "$(grep -c '^[<>]' $LG/RA-5.txt)" = 3 ] || die "RA-5 diff has other lines"
grep -qx 1 $LG/RA-5.txt || die "RA-5 workflow_max_host_calls is not 17"
WSL cat $RR/serve-pi-service.json | GSSH 'sudo -n install -o root -g root -m 0644 /dev/stdin /etc/tbound/serve-pi-service.json' || die "RA-5 install"
[ "$(GSSH 'sha256sum /etc/tbound/serve-pi-service.json' < /dev/null | cut -c1-64)" = "$(WSL sha256sum $RR/serve-pi-service.json | cut -c1-64)" ] || die "RA-5 installed config differs"

# RA-6 measure the registration (R2-1, R2-2 with SCR, R2-3), fetch, reg-measure checks + the RW calibration comparison
GSSH "sudo -n sh -c 'test ! -e $SCR' && sudo -n install -d -o root -g root -m 0700 $SCR" < /dev/null > $LG/RA-6.txt 2>&1 || die "RA-6 scratch"
GSSH "sudo -n sh -c 'set -e; C=/sys/fs/cgroup/system.slice/tbound-pi.service; test ! -e \$C; mkdir \$C; echo \"+cpu +memory +pids\" > \$C/cgroup.subtree_control; chown 995:986 \$C \$C/cgroup.procs \$C/cgroup.threads \$C/cgroup.subtree_control; cat \$C/cgroup.type \$C/cgroup.subtree_control; wc -c < \$C/cgroup.procs'" < /dev/null >> $LG/RA-6.txt 2>&1 || die "RA-6 R2-1"
GSSH "sudo -n /usr/local/bin/tbound-profile managed-root-measure --root /var/lib/tbound/live/root --service-name tbound-pi --service-group tbound-pi --service-unit /etc/systemd/system/tbound-pi.service --mount-unit /etc/systemd/system/var-lib-tbound-live.mount --runner /usr/local/bin/tbound --service-cgroup /system.slice/tbound-pi.service --allowed-client-uids 994 --allowed-client-primary-gid 985 --out $SCR/managed-live-root.unsigned.json" < /dev/null >> $LG/RA-6.txt 2>&1; m=$?
GSSH 'sudo -n rmdir /sys/fs/cgroup/system.slice/tbound-pi.service' < /dev/null >> $LG/RA-6.txt 2>&1 || die "RA-6 R2-3 rmdir"
[ $m = 0 ] || die "RA-6 R2-2 measure rc $m"
GSSH "sudo -n cat $SCR/managed-live-root.unsigned.json" < /dev/null | WSL tee $RR/managed-live-root.unsigned.json > /dev/null
GSSH 'cd /etc && sha256sum passwd group nsswitch.conf' < /dev/null | WSL tee $RR/account-files.sha256 > /dev/null
WSL bash -c "$WENV"'
CAL_RW_DIGEST=$(cat $HF/CAL_RW_DIGEST); echo "CAL_RW_DIGEST=$CAL_RW_DIGEST"
J() { python3 -I $WGA/jget.py $RR/managed-live-root.unsigned.json "$1"; }
[ -n "$CAL_RW_DIGEST" ] && [ "$(J managed_root_xattr_calibration_digest)" = "$CAL_RW_DIGEST" ] &&
[ "$(J runner_digest)" = "$(cat $HF/TBOUND_DIGEST)" ] && [ "$(J service_uid)" = 995 ] && [ "$(J service_gid)" = 986 ] &&
[ "$(J service_config_digest)" = "sha256:$(sha256sum < $RR/serve-pi-service.json | cut -c1-64)" ] &&
[ "$(J passwd_digest) $(J group_digest) $(J nsswitch_digest)" = "$(awk "{print \"sha256:\" \$1}" $RR/account-files.sha256 | paste -sd " ")" ] && echo REG-OK || echo STOP' >> $LG/RA-6.txt 2>&1
tail -1 $LG/RA-6.txt | grep -qx REG-OK || die "RA-6 registration checks"

# RA-7 S3 into $RR; RA-8 install the registration and verify
WSL bash -c "$WENV"'; bash $WGA/sign-run.sh rr s3 $RR/managed-live-root.unsigned.json' > $LG/RA-7.txt 2>&1 || die "RA-7 s3 (see RA-7.txt)"
for f in managed-live-root.json managed-live-root.ed25519; do WSL cat $RR/$f | GSSH "sudo -n install -o root -g root -m 0644 /dev/stdin /etc/tbound/$f" || die "RA-8 install $f"; done
GSSH 'tbound-profile managed-root-verify --registration /etc/tbound/managed-live-root.json --sig /etc/tbound/managed-live-root.ed25519 --pub /etc/tbound/pi-host-profile.pub' < /dev/null > $LG/RA-8.txt 2>&1 || die "RA-8 verify"

# RA-9 S4 with the research route; RA-10 install profile and template, R5-4 verify (TD == ContainmentProfileDigest)
WSL bash -c "$WENV"'; bash $WGA/sign-run.sh rr s4' > $LG/RA-9.txt 2>&1 || die "RA-9 s4 (see RA-9.txt)"
WSL cat $RR/pi-host-profile.signed.json | GSSH 'sudo -n install -o root -g root -m 0644 /dev/stdin /etc/tbound/pi-host-profile.json' || die "RA-10 profile"
WSL cat $RR/pi-host-profile.ed25519 | GSSH 'sudo -n install -o root -g root -m 0644 /dev/stdin /etc/tbound/pi-host-profile.ed25519' || die "RA-10 sig"
WSL cat $RR/d09-cell.json | GSSH 'sudo -n install -o root -g root -m 0644 /dev/stdin /etc/tbound/d09-cell.json' || die "RA-10 template"
GSSH 'tbound-profile verify --profile /etc/tbound/pi-host-profile.json --sig /etc/tbound/pi-host-profile.ed25519 --pub /etc/tbound/pi-host-profile.pub; tbound-profile template-digest --template /etc/tbound/d09-cell.json' < /dev/null > $LG/RA-10.txt 2>&1 || die "RA-10 verify"
td=$(WSL cat $RR/TD); grep -q "${td#sha256:}" $LG/RA-10.txt || die "RA-10 TD $td not in the verify output"
WSL cat $RR/PROFILE_DIGEST > $LG/RR-PROFILE_DIGEST; echo "$td" > $LG/RR-TD
echo "RA-0..RA-10 (no RA-3) OK: PROFILE_DIGEST $(cat $LG/RR-PROFILE_DIGEST) TD $td" | tee $LG/RA-setup-done.txt
