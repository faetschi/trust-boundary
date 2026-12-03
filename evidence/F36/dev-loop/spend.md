# F36 dev loop: real spend, kept off the guest

A dev-base restore rewinds the dev ledger, so this file is the running total. Loop cap: US$3.00 (3,000,000 µUSD), counted as settled plus held (uncertain units at their worst-case booking).
`iter-restore.ps1` and `ra-setup-dev.sh` refuse to start an iteration when TOTAL_MICRO_USD + 1,300,000 > 3,000,000. Only `iter1/tools/spend_add.py` changes the total.

TOTAL_MICRO_USD=800212

| iteration | ledger copy | settled µUSD | held µUSD | iteration total µUSD | running total µUSD |
|---|---|---|---|---|---|
| 1 | usd-ledger.iter1-final (head 816f09b97b2348e8) | 0 | 0 | 0 | 0 |
| 2 | usd-ledger.c16 (head 2287dab6ec23a103) | 24826 | 0 | 24826 | 24826 |
| 3 | usd-ledger.r6 (head aa0667fa9ae5c2ad) since usd-ledger.pre-switch (head 2287dab6ec23a103, 465 records) | 57177 | 0 | 57177 | 82003 |
| 4 | usd-ledger.r8 (head ec159348e0626396) since usd-ledger.pre-switch (head aa0667fa9ae5c2ad, 1035 records) | 64587 | 0 | 64587 | 146590 |
| 5 | usd-ledger.r7 (head ce8b70960a0ab015) | 56549 | 0 | 56549 | 203139 |
| 6 | usd-ledger.r7 (head df6da15573b0e502) since usd-ledger.pre-switch (head ce8b70960a0ab015, 585 records) | 67629 | 0 | 67629 | 270768 |
| 7 | usd-ledger.r13 (head 0d379481bcb998f9) since usd-ledger.pre-switch (head df6da15573b0e502, 1187 records) | 24004 | 0 | 24004 | 294772 |
| 8 | usd-ledger.r13 (head 58e7045563c23a7d) since usd-ledger.pre-switch (head 0d379481bcb998f9, 1641 records) | 57227 | 0 | 57227 | 351999 |
| 9 | usd-ledger.stop-r6 (head 84b1ad05afdafa38) since usd-ledger.pre-switch (head 58e7045563c23a7d, 2209 records) | 9000 | 44237 | 53237 | 405236 |
| 10 | usd-ledger.r13 (head e25acd090f489380) | 47149 | 0 | 47149 | 452385 |
| 11 | usd-ledger.r14 (head 6fa514532fb2b366) since usd-ledger.pre-switch (head e25acd090f489380, 587 records) | 70691 | 0 | 70691 | 523076 |
| 12 | usd-ledger.r13 (head c1d9cc21859e949c) since usd-ledger.pre-switch (head 6fa514532fb2b366, 1225 records) | 25396 | 132711 | 158107 | 681183 |
| 13 | usd-ledger.r13 (head 917eaa28d9ee709c) since usd-ledger.pre-switch (head c1d9cc21859e949c, 1691 records) | 58124 | 0 | 58124 | 739307 |
| 14 | usd-ledger.r13 (head 104f57e4ac02c357) since usd-ledger.pre-switch (head 917eaa28d9ee709c, 2263 records) | 60905 | 0 | 60905 | 800212 |
| 15 | none: F3605 chain 1 stopped at 31 (rp model variance) before RA-4, so no dev ledger existed; no stub check ran | 0 | 0 | 0 | 800212 |
| 16 | none: no dev ledger on the guest (no-effect stub check; 34's research-before/after: ledger absent) | 0 | 0 | 0 | 800212 |
