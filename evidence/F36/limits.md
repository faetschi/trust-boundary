# F36 documented limits

- **O1, usage spellings at the cut (bug hunt step 1, #322):** the D64 cut rule reads `usage.completion_tokens` with Go's case-insensitive struct decode. So a reply exactly at the cap still acts when its count is a non-integer literal (`4096.0`) or a case-variant duplicate key decides the value. The provider writes usage, not the model, and none of the 1,978 recorded dev replies has either spelling. The rule covers every measured spelling (`.local/f36-bughunt/step1/FINDINGS.md`).
