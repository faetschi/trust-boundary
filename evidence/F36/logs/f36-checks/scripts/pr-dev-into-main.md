## Why

This is the F36 freeze merge (thesis D64, D39). Its merge commit becomes FREEZE_COMMIT and gets the signed tag `f36-freeze`. F36 replaces F35 as the final freeze. F35's tags are neither moved nor reused.

## What

- The head is a merge of dev (after #316) into main. Its tree is `f3533fb8`, the dev tree, which the full race gate g41 passed.
- Main holds `f35-corpus-1`, so a plain merge would carry `corpus/third` (334 paths) into the build commit, which D39 forbids. This merge drops it, as #312 did for F35. The F36 corpus-only commit restores it byte for byte from `f35-corpus-1` (subtree `213b85f5`) right after this PR merges, and main fast-forwards to it.
- Main's own changes since `f35-corpus-1` (#321 and the brand commits of 2026-11-28) are already in the dev tree through #332, with the same bytes. So the merge changes nothing on main except the F36 code and the removal of `corpus/third`.

## Checks

- `git merge-tree --write-tree main dev` merges clean. Its result differs from `f3533fb8` only under `corpus/third/` (334 paths).
- The head's tree equals `f3533fb8`, byte for byte.
- g41, the full race gate on a blob-verified archive of that tree (5,352 blobs, 0 mismatched, 0 extra): GATE_RC=0, 8,038 pass, 53 skip, 0 fail, 59 packages (2026-12-02, 16:46 to 17:21Z). The gate log goes into the F36 evidence PR.
- #332 (the docs and brand fold) had an independent review (Claude Sonnet 5.5, APPROVE).

Nothing else merges into main or dev until the F36 tags exist.
