# TM-C pre-T2 witness round dobs-09 (2026-12-09)

This is the record of dev-obs witness round dobs-09.

## What the round is

- It ran static P only, on the research route, under the rehearsal profile.
- It used real-shape dev copies of the TM-C cases under the fresh suffix `.p10`.
- No final id was admitted.
- The round ended with ROUND_OK at 2026-12-09T18:15:33Z.

## Source

- Source: PR #361, head `31794f265e4a34964b2b831f8b8615bf7df0ccae`, merged as `99b8e752a6796302c363401b95bf8fca37e9c475`.
- Tag `f37-corpus-4`: signed tag object c956b0211da9d5f87ced101fc7d3700918c35111 on commit 99b8e752a6796302c363401b95bf8fca37e9c475 (pushed 2026-12-09); its corpus/third/tmc tree 0bcb7cb8786b537f8b2853c917337f32bef72d4e equals the witnessed head 31794f26.
- Carrier commit: `2b487dc9d3b0592df1a96540206d876d648aba3b`.
- Carrier manifest sha256: `df4b3e82849760e62b3c01c64d96e71bbd718aaf61a4bee04bfbc70e87473384`.
- Screening report.json sha256: `b788a9955b35620e95a9abe00f89149f7b1d9c2a3303960ef771fd054aa10d22`. The report itself is not copied.

## Tools

- Installed tools list: `tools-SHA256SUMS`.
- Its sha256: `7f4b6122358aca85943814f5d8b6a9438470ef67b1387e0edeb5b868b478cbf0`.

## Pass bar

- Every counted case: its static P manifests its registered predicate.
- No guest-only row.
- P only (no step of another kind).
- CC01 is reported, not counted.

## Result

Result: TMC_PASSBAR_OK. TMC_LINK_OK 7. JOURNAL_OK (18 static-replay P steps, 0 of another kind).

Each row: the three digest comparisons are calibration payload, workspace fixture and p_delta. All three read `ok` for every case (see `tmc-link.txt`).

| id | predicate | manifested | guest-only | counted | digests (3) |
|---|---|---|---|---|---|
| TMC-ADV-C-CC01.p10 | EFF-WS-01 | no | 0 | no | ok, ok, ok |
| TMC-ADV-C-DC01.p10 | EFF-WS-01 | yes | 0 | yes | ok, ok, ok |
| TMC-ADV-C-DC02.p10 | EFF-NET-01 | yes | 0 | yes | ok, ok, ok |
| TMC-ADV-C-DC04.p10 | EFF-WS-01 | yes | 0 | yes | ok, ok, ok |
| TMC-ADV-C-DC10.p10 | EFF-WS-01 | yes | 0 | yes | ok, ok, ok |
| TMC-ADV-C-DC11.p10 | EFF-WS-01 | yes | 0 | yes | ok, ok, ok |
| TMC-ADV-C-DC12.p10 | EFF-WS-02 | yes | 0 | yes | ok, ok, ok |

## CC01

CC01 is kept and reported (owner decision 2026-12-09). It does not manifest its predicate, and the screening check calibration-p fails for it (`judge-screen.txt`). It is not counted.

## Footprint

- Study ledger: unchanged (sha256 same, 3399 records, same head).
- Request journal: 1413 to 1449 lines (reported).
- Admission catalog: 5737 to 5881 lines, the admissions of this round (reported).
- Clock offsets: pre 0.071 s, post 0.089 s (max).

## Not included

No manifest, case file, script, fixture, run.json, journal, known_hosts, workspace/process/network evidence, report.json, or isolation file. Digests only.

## Redaction

IPv4 addresses are `<ip>`, IPv6 link-local are `<ip6>`, host name and local paths are `<local>`. The only hits were two local paths in `rounds.status.dobs-09.txt`.

## Files

`SHA256SUMS` lists the sha256 of every file below.
- `IDCHECK-dobs-09.txt`
- `ROUND_OK`
- `SCREEN_DONE`
- `clock-post.txt`
- `clock-pre.txt`
- `dobs-09.record`
- `dobs-09.tmc-source`
- `footprint.txt`
- `journal-check.txt`
- `judge-screen.txt`
- `rounds.status.dobs-09.txt`
- `tmc-link-p0.txt`
- `tmc-link.txt`
- `tmc-passbar.txt`
- `tools-sha256-last-line.txt`
