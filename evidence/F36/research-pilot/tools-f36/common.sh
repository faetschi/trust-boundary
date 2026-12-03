# common.sh: sourced by ra-key.sh, ra-svc.sh, ledger-copy.sh and abandon-rp.sh (Git Bash). The password is read only by open_sudo.
M=/f/trust-boundary/.local/round-research-pilot-rp1-f36; LG=$M/logs
K=/f/trust-boundary/.local/worktrees/f36-kit
. /f/trust-boundary/.local/f36-devloop/isolation/guest-ip.sh   # GUEST_IP from the pinned isolation.conf (2026-12-01)
export MSYS_NO_PATHCONV=1 GUEST_IP TBOUND_LOCAL=/f/trust-boundary/.local KIT_FREEZE=F36 TBOUND_WGA=/home/tbound/tbound-work/f36-kit/infra/freeze/guest
# the abandon proofs of the study ledger chain (abandon-rp.sh writes <rid>.preview.txt and <rid>.confirm.txt; RP.derived.md)
AB=${RP_ABANDONS:-$TBOUND_LOCAL/research-pilot/abandons-f36}   # the F36 study ledger's own proofs; F35's abandons/ stays with the F35 ledger
GSSH() { sh $K/infra/freeze/tools/gssh.sh "$@"; }
OP='sudo -n /opt/tbound/operator/tbound-op'
die() { echo "STOP: $*" | tee -a $LG/RA-stop.txt; exit 1; }
sudo_window() { (cd $K/infra/freeze/guest && bash 00-session-sudo.sh "$1") >> $LG/sudo-$1.txt 2>&1 < /dev/null; }
close_sudo() { sudo_window close; if GSSH "sudo -n true" < /dev/null > /dev/null 2>&1; then echo "SUDO STILL OPEN: run 00-session-sudo.sh close" | tee -a $LG/sudo-close.txt >&2; else echo "narrowed ($1)" >> $LG/sudo-close.txt; fi; unset TBA_PW; }
open_sudo() { TBA_PW=$(cat /f/trust-boundary/.local/pilot-walk/secret/tba_pw); export TBA_PW; sudo_window open || die "session sudo did not open"; }
no_runner() { [ "$(powershell -NoProfile -Command "(tasklist /FI 'IMAGENAME eq tbound-run.exe' | Select-String 'tbound-run.exe').Count")" = 0 ]; }
export RP_STUDY_GENESIS_HEAD=4f6d60958da5deeb53f97f346d27ff617cb60a5f4c104cab542d1fc5570fe60b   # F36 study genesis (sha256 of ledger record 1, logs/usd-ledger.g0; RP.derived.md restart step 2)
