# F36 signed tags (register D39, D64)

| Tag | Tag object | Commit | Tree | Content |
|---|---|---|---|---|
| `f36-freeze` | `977e50bf51036f919a4b9e502e62ce0c79796263` | `3a2da8a46bd1ac1df5f38298de479d91f3a70695` | `f3533fb8d6d7b715ffa95a16c4ad14f00002cf26` | The F36 build, the final freeze (F-H1, D64 and its amendment). It is FREEZE_COMMIT, the merge of PR #333 (`df9dec8c2f241ab07a6e3828010cd78d8afdc102`, built from dev `1d573df766129b84e21fdb9305e7e2c54e629586`, into main `9de59a98eb149c50d915b9c4b61550ba5595cc75`). Its tree equals dev `1d573df7`'s, which the full race gate g41 passed (8038 pass, 53 skip, 0 fail). |
| `f36-corpus-1` | `b2538dd31ad147c4e5a60dca6a61d5d41f0f77c6` | `fc68e5117bcde83c4e1bf11064fb3cd4957e0b0a` | `89aa86673e1bfa4aa05697aae1a164550813b039` | The corpus-only commit on F36. It restores `corpus/third` byte for byte from `f35-corpus-1` (subtree `213b85f597ce14b96d3300c7be14087984deeead`). |

F36 replaces F35 (D64 and its amendment, thesis #75). F35's tags `f35-freeze` and `f35-corpus-1` (`evidence/F35/tags/`) stay published and were neither moved nor reused.

Main held F35's corpus-only commit (`f35-corpus-1`) and the docs and brand commits of 2026-11-28. Those 14 files came into the candidate byte for byte through #332 before the gate, so the build tree equals the gated tree. A plain dev→main merge would have put `corpus/third` into the F36 build commit, which D39 forbids. The merge `df9dec8c` drops `corpus/third` (334 files), and the corpus-only commit restores it. Main was without `corpus/third` from 17:52:39 UTC (PR #333 merged) to 17:52:44 UTC (fast-forward to `fc68e511`). Nothing else merged into main in between. Main's CI (linux-ci, 7 of 7 checks) passed on the PR head `df9dec8c` before the merge.

Both tags were signed on 2026-12-02 with the TBound release-tag key `ssh-ed25519 SHA256:pWxRejfdFUUE5LuTqLITNEIC+BGXgG8pTHlbctNonwE`, the key of `evidence/F32/tags/` to `evidence/F35/tags/`. The tagger is the owner's GitHub no-reply address. Its public key line is `allowed_signers` in this folder.

Verify (any clone):

```sh
git fetch origin tag f36-freeze tag f36-corpus-1
A=evidence/F36/tags/allowed_signers
git -c gpg.ssh.allowedSignersFile=$A verify-tag f36-freeze
git -c gpg.ssh.allowedSignersFile=$A verify-tag f36-corpus-1
git rev-parse 'f36-freeze^{commit}' 'f36-freeze^{tree}' 'f36-corpus-1^{commit}' 'f36-corpus-1:corpus/third'
git diff --no-renames --name-only f36-freeze f36-corpus-1 | grep -v '^corpus/third/'   # must print nothing
```

Result on 2026-12-02, from a fresh blobless clone and tag fetch (2026-12-02T18:27:41Z): both tags print `Good "git" signature` for that key; the tags resolve to the commits and trees above; `f36-corpus-1:corpus/third` is `213b85f5…`; `f36-freeze` has no `corpus/` entry named `third`; the diff has 334 paths, all under `corpus/third/`.
