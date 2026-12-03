## Why

This is the F37 freeze merge (thesis D65, MSE_MA_Thesis #78; D39). Its merge commit becomes FREEZE_COMMIT and gets the signed tag `f37-freeze`. F37 replaces F36 as the final freeze, with one fix: on the research route, an empty or reasoning-only reply to a tools-enabled call ends the run as a final stop turn (#338), plus fresh admission ids (#339). F36's tags are neither moved nor reused.

## What

- The head is a merge of dev (after #338) into main. Its tree is `0bda5df1`, the dev tree, which the full race gate g42b passed.
- Main holds `f36-corpus-1`, so a plain merge would carry `corpus/third` (334 paths) into the build commit, which D39 forbids. This merge drops it, as #333 did for F36. The F37 corpus-only commit restores it byte for byte from `f36-corpus-1` (subtree `213b85f5`) right after this PR merges, and main fast-forwards to it.
- Main has no changes of its own since `f36-corpus-1`. So the merge changes nothing on main except the F37 code, the evidence and kit commits that dev got since F36, and the removal of `corpus/third`.

## Checks

- `git merge-tree --write-tree main dev` merges clean. Its result differs from `0bda5df1` only under `corpus/third/` (334 paths).
- The head's tree equals `0bda5df1`, byte for byte.
- g42b, the full race gate on a blob-verified archive of that tree (6,034 blobs, 0 mismatched, 0 extra): GATE_RC=0, 8,042 pass, 53 skip, 0 fail, 59 packages (2026-12-03, 17:06 to 17:32Z).
- g42, the first full gate on the same tree and blobs (16:26 to 17:03Z), failed one test: `internal/netoracle` `TestConcurrentArrivalsAreAllJournaled`. 16 of its 24 concurrent requests hit the test client's 10 s timeout under the full race load. The test and its package are unchanged since 2026-10-18 and passed in g33 to g41. Alone on the g42 tree it passed 30 of 30 runs, and the package passed 3 of 3. g42b reran the gate on the same tree with no change, as next-steps decided.
- #338 had an independent review (Claude Sonnet 5.5). Its one finding, the engineering-route scope, is fixed in `78abe8b8`.

Nothing else merges into main or dev until the F37 tags exist.
