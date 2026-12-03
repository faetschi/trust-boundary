#!/bin/bash
M=/f/trust-boundary/.local/round-@R@-f36; . /f/trust-boundary/.local/f36-devloop/isolation/guest-ip.sh; export MSYS_NO_PATHCONV=1 GUEST_IP TBOUND_LOCAL=/f/trust-boundary/.local
cd $M || exit 2
exec bash /f/trust-boundary/.local/worktrees/f36-kit/infra/freeze/tools/recover.sh $M >> $M/recover.out 2>> $M/recover.err
