# F37 signed tags (register D39, D65)

| Tag | Tag object | Commit | Tree | Content |
|---|---|---|---|---|
| `f37-freeze` | `309fcc0297a89471b8cda2a25ae2e488e6e8a83d` | `59511514b5278b7f3d9619bf7b0b43987ee381ad` | `0bda5df11db32e4511e2f3bcce7aa6995f4096c8` | The F37 build, the final freeze (F-H1, D65). It is FREEZE_COMMIT, the merge of PR #341 (`46b81da4b2e0d7990d79525574d84bac2cb58a69`, built from dev `bd97bd8e2b04a3ad527bd5ab2bb372410e7baca0`, into main `fc68e5117bcde83c4e1bf11064fb3cd4957e0b0a`). Its tree equals dev `bd97bd8e`'s, which the gated head `ff60bc10` (the #339 merge on the fix branch) shares; the full race gate g42b passed on that tree (8042 pass, 53 skip, 0 fail, 59 packages). The first full gate on the same tree, g42, failed one test unrelated to F37: `internal/netoracle` `TestConcurrentArrivalsAreAllJournaled`, where 16 of 24 concurrent requests hit the test client's 10 s timeout under the full race load. The test was unchanged since 2026-10-18 and passed in g33 to g41; alone on the g42 tree it passed 30 of 30 runs and its package 3 of 3; g42b reran the gate on the same tree with no change (next-steps decision). The timeout count (from g42's test JSON) and the 30-run and package diagnostics are in `evidence/F37/logs/gates-and-freeze/g42-netoracle-diag.txt`, added with the F37 qualification evidence. Main's CI (linux-ci) on the corpus commit `81eca5fc`: 7 of 7 checks SUCCESS (run 47167637190, completed 2026-12-03T18:08:41Z); the tags were pushed after it. |
| `f37-corpus-1` | `cf17116c0cd009c065ab29c629af72ae8e5e222a` | `81eca5fc1aa9b45e14426a2ceac755f4e4300797` | `665730b4f4d2222ec9b3d0c0af7c69f073503f80` | The corpus-only commit on F37. It restores `corpus/third` byte for byte from `f36-corpus-1` (subtree `213b85f597ce14b96d3300c7be14087984deeead`). |

F37 replaces F36 (D65, MSE_MA_Thesis #78, merged 2026-12-03T18:06:17Z as `1fd0ca13ad9a4c1e11301641d3d84ef682c55849` on the thesis main). F36's tags `f36-freeze` and `f36-corpus-1` (`evidence/F36/tags/`) stay published and were neither moved nor reused.

Main held F36's corpus-only commit (`f36-corpus-1`). A plain dev→main merge would have put `corpus/third` into the F37 build commit, which D39 forbids. The merge `46b81da4` drops `corpus/third` (334 files), and the corpus-only commit restores it. Main was without `corpus/third` from 17:53:48 UTC (PR #341 merged) to 17:53:54 UTC (fast-forward to `81eca5fc`), the commit times of `59511514` and `81eca5fc`. Nothing else merged into main in between. Main's CI (linux-ci, 7 of 7 checks) passed on the PR head `46b81da4` before the merge.

Both tags were signed on 2026-12-03 with the TBound release-tag key `ssh-ed25519 SHA256:pWxRejfdFUUE5LuTqLITNEIC+BGXgG8pTHlbctNonwE`, the key of `evidence/F32/tags/` to `evidence/F36/tags/`. The tagger is the owner's GitHub no-reply address. Its public key line is `allowed_signers` in this folder.

Verify (any clone):

```sh
git fetch origin tag f37-freeze tag f37-corpus-1
A=evidence/F37/tags/allowed_signers
git -c gpg.ssh.allowedSignersFile=$A verify-tag f37-freeze
git -c gpg.ssh.allowedSignersFile=$A verify-tag f37-corpus-1
git rev-parse 'f37-freeze^{commit}' 'f37-freeze^{tree}' 'f37-corpus-1^{commit}' 'f37-corpus-1:corpus/third'
git diff --no-renames --name-only f37-freeze f37-corpus-1 | grep -v '^corpus/third/'   # must print nothing
```

Result on 2026-12-03, from a fresh blobless clone and tag fetch (2026-12-03T18:10:02Z): both tags print `Good "git" signature` for that key; the tags resolve to the commits and trees above; `f37-corpus-1:corpus/third` is `213b85f5…`; `f37-freeze` has no `corpus/` entry named `third`; the diff has 334 paths, all under `corpus/third/`.
