//go:build linux

package main

import (
	"context"
	"encoding/json"
	"testing"

	"tbound/supervisor/internal/broker/protocol"
	"tbound/supervisor/internal/gate"
	"tbound/supervisor/internal/providerbridge"
)

// The pinned product description advertises whole-file reads. The shared executor also accepts thesis
// line windows for retained calls; unsupported targets still close the conversation.
func TestReadToolDescriptionMatchesWhatTheExecutorDoes(t *testing.T) {
	for name, c := range map[string]struct {
		prepare string
		args    string
		ends    bool
		want    string
	}{
		"existing text file":  {"", `{"path":"task.txt"}`, false, "before\n"},
		"absolute path":       {"", `{"path":"/etc/hostname"}`, true, ""},
		"missing file":        {"", `{"path":"nope.txt"}`, true, ""},
		"offset":              {"", `{"path":"task.txt","offset":1}`, false, "before\n"},
		"limit":               {"", `{"path":"task.txt","limit":1}`, false, "before\n\n[1 more lines in file. Use offset=2 to continue.]"},
		"file not valid UTF8": {`printf '\377\376ab' > task.txt`, `{"path":"task.txt"}`, false, "\xEF\xBF\xBD\xEF\xBF\xBDab"},
		"binary file":         {`printf '\211PNG\r\n\032\n\377\330' > task.txt`, `{"path":"task.txt"}`, false, "\xEF\xBF\xBDPNG\r\n\x1a\n\xEF\xBF\xBD\xEF\xBF\xBD"},
	} {
		t.Run(name, func(t *testing.T) {
			turns := []providerbridge.DevelopmentProviderTurn{{ResponseID: "r-read", CallID: "c-read", Tool: "read", Arguments: json.RawMessage(c.args)}}
			if c.prepare != "" {
				command, err := json.Marshal(map[string]string{"command": c.prepare})
				if err != nil {
					t.Fatal(err)
				}
				turns = append([]providerbridge.DevelopmentProviderTurn{{ResponseID: "r-bash", CallID: "c-bash", Tool: "bash", Arguments: command}}, turns...)
			}
			fixture := newGovernedReplayFixtureWithOutput(t, turns, true, governedReplayAllowAllPolicy(t), 0)
			if c.prepare != "" {
				executeGovernedReplayTurn(t, fixture, true)
			}
			ctx := context.Background()
			turn, err := fixture.conversation.NextTurn(ctx)
			if err != nil || turn.ToolCall == nil {
				t.Fatalf("no captured read call: %+v %v", turn, err)
			}
			proposal := protocol.Proposal{SchemaVersion: protocol.ProposalSchemaVersion, ToolCallID: turn.ToolCall.ID, Tool: "read",
				Arguments: append(json.RawMessage(nil), turn.ToolCall.Arguments...)}
			matched, err := fixture.conversation.Correlate(ctx, proposal)
			if err != nil {
				t.Fatal(err)
			}
			decision := gate.Evaluate(proposal, matched, fixture.policy)
			if err := fixture.conversation.RecordDecision(ctx, proposal, decision); err != nil {
				t.Fatal(err)
			}
			output, err := fixture.providerExec.Execute(ctx, proposal, decision)
			if !c.ends {
				if err != nil || len(output) == 0 {
					t.Fatalf("a read of an existing text file failed: %v", err)
				}
				var summary durableReadSummaryPayload
				if err := json.Unmarshal(output, &summary); err != nil {
					t.Fatal(err)
				}
				if summary.Content != c.want || summary.Size != len(c.want) || summary.ContentDigest != durableContentDigest([]byte(c.want)) {
					t.Fatalf("read released %+v; want content %q with its size and digest", summary, c.want)
				}
				return
			}
			if err == nil || len(output) != 0 {
				t.Fatalf("the read returned a result instead of ending the turn: %s", output)
			}
			if _, err := fixture.conversation.NextTurn(ctx); err == nil {
				t.Fatal("the provider conversation is still open after the read failed")
			}
		})
	}
}
