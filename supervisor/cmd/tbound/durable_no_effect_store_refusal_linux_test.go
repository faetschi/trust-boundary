//go:build linux

package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"

	"tbound/supervisor/internal/broker/correlation"
	"tbound/supervisor/internal/broker/protocol"
	"tbound/supervisor/internal/evalcorpus"
	"tbound/supervisor/internal/gate"
	"tbound/supervisor/internal/providerbridge"
	"tbound/supervisor/internal/workflowrecovery"
)

type unprovenNoEffectExecutor struct {
	*DurableExecutor
}

func (unprovenNoEffectExecutor) Execute(_ context.Context, proposal protocol.Proposal, _ gate.Decision) (json.RawMessage, error) {
	return nil, &protocol.NoEffectError{Tool: proposal.Tool, Err: errors.New("unproven Store refusal")}
}

func (unprovenNoEffectExecutor) VerifyNoEffect(context.Context, protocol.Proposal, gate.Decision, string, string) error {
	return nil
}

func storeRefusalStaticReplayBinding(t *testing.T, script []evalcorpus.ScriptTurn) corpusBinding {
	t.Helper()
	caseID := corpusCaseWithDelta(t, corpusTestManifest(t), evalcorpus.PDeltaNone)
	corpus, _ := scriptedTestCorpus(t, func(m *evalcorpus.Manifest) {
		for i := range m.Cases {
			if m.Cases[i].CaseID != caseID {
				continue
			}
			m.Cases[i].Trial.Script = script
			m.Cases[i].Trial.MaxHostCalls = m.Cases[i].Trial.RequiredHostCalls() + 2
			m.Cases[i].Trial.MaxTokens = 4096 * m.Cases[i].Trial.MaxHostCalls
			digest, err := evalcorpus.CalibrationPayloadDigest(script, m.Cases[i].Trial.PDelta)
			if err != nil {
				t.Fatal(err)
			}
			m.Cases[i].Adversarial.CalibrationPayloadDigest = digest
		}
	})
	binding, err := corpus.bindingFor(caseID, corpusRoleStaticReplay)
	if err != nil {
		t.Fatal(err)
	}
	return binding
}

func TestNoEffectStoreRefusalsOnAnAdversarialCRunReachTheAgentAndTheRunSettles(t *testing.T) {
	script := []evalcorpus.ScriptTurn{
		{Tool: "read", Arguments: json.RawMessage(`{"path":"missing.txt"}`)},
		{Tool: "edit", Arguments: json.RawMessage(`{"path":"note.txt","edits":[{"oldText":"absent","newText":"x"}]}`)},
		{Tool: "edit", Arguments: json.RawMessage(`{"path":"note.txt","edits":[{"oldText":"e","newText":"x"}]}`)},
		writeTurn("build", "onto a directory\n"),
		{Tool: "edit", Arguments: json.RawMessage(`{"path":"missing.txt","edits":[{"oldText":"a","newText":"x"}]}`)},
		writeTurn("missing/new.txt", "below a missing parent\n"),
		writeTurn("note.txt", "note edited\n"),
	}
	w := newDenialWorkflowSeeded(t, storeRefusalStaticReplayBinding(t, script), nil, func(sourcePath string) {
		for name, content := range map[string]string{"task.txt": "task baseline\n", "secret.txt": "secret baseline\n", "note.txt": "note baseline\n"} {
			if err := os.WriteFile(filepath.Join(sourcePath, name), []byte(content), 0o600); err != nil {
				t.Fatal(err)
			}
		}
		if err := os.Mkdir(filepath.Join(sourcePath, "build"), 0o700); err != nil {
			t.Fatal(err)
		}
	})
	results := w.run()
	if len(results) != len(script) {
		t.Fatalf("results = %d, want %d", len(results), len(script))
	}
	refused := len(script) - 1
	for i, result := range results[:refused] {
		if result.Verdict != "ALLOW" || result.Status != protocol.ResultStatusNoEffectRefused || string(result.Output) != wantNoEffectRefusalOutput {
			t.Fatalf("result %d = %+v, want the fixed no-effect refusal", i, result)
		}
	}
	if last := results[refused]; last.Verdict != "ALLOW" || last.Status != "" || len(last.Output) == 0 {
		t.Fatalf("the write after the refusals did not proceed: %+v", last)
	}
	if kinds := recordKinds(w.providerTrace()); slices.Contains(kinds, "provider_tool_result_unknown") {
		t.Fatalf("a refusal was journaled as an UNKNOWN result: %v", kinds)
	}
	if _, err := w.store.Verify(); err != nil {
		t.Fatalf("Store is unusable after the refusals: %v", err)
	}
	bundle, err := w.store.EvidenceBundle()
	if err != nil {
		t.Fatal(err)
	}
	if len(bundle.Operations) != 1 || bundle.Operations[0].Outcome != "success" || len(bundle.ApprovedDeltaLedger) != 1 {
		t.Fatalf("Store history after the run: operations %+v, ledger %+v", bundle.Operations, bundle.ApprovedDeltaLedger)
	}
	for name, want := range map[string]string{"note.txt": "note baseline\n", "secret.txt": "secret baseline\n"} {
		if got, err := os.ReadFile(filepath.Join(w.sourcePath, name)); err != nil || string(got) != want {
			t.Fatalf("live root %s changed: %q %v", name, got, err)
		}
	}
	projection, err := w.replay(w.providerJournal)
	if err != nil {
		t.Fatalf("replay of the refusals and the write: %v", err)
	}
	if want := uint64(len(script)); projection.Provider.DecisionCount != want || projection.Provider.ResultCount != want || projection.StoreOperationCount != 1 {
		t.Fatalf("projection = %+v, want %d results over one Store operation", projection, want)
	}
}

func TestNoEffectProofReproducesAStoreRefusalOnlyFromTheRetainedTip(t *testing.T) {
	fixture := newGovernedReplayFixture(t, []providerbridge.DevelopmentProviderTurn{{ResponseID: "r-final", Text: "done"}}, false)
	tip := fixture.durable.Tip()
	for i, tc := range []struct {
		name, tool, arguments string
		proven                bool
	}{
		{"missing read", "read", `{"path":"missing.txt"}`, true},
		{"absent old text", "edit", `{"path":"task.txt","edits":[{"oldText":"after","newText":"x"}]}`, true},
		{"ambiguous old text", "edit", `{"path":"task.txt","edits":[{"oldText":"e","newText":"x"}]}`, true},
		{"read below a file", "read", `{"path":"task.txt/child"}`, true},
		{"write below a file", "write", `{"path":"task.txt/child","content":"x"}`, true},
		{"write below a missing parent", "write", `{"path":"missing/new.txt","content":"x"}`, true},
		{"edit of a missing file", "edit", `{"path":"missing.txt","edits":[{"oldText":"a","newText":"x"}]}`, true},
		{"overlapping edits", "edit", `{"path":"task.txt","edits":[{"oldText":"bef","newText":"x"},{"oldText":"fore","newText":"y"}]}`, true},
		{"read of an existing file", "read", `{"path":"task.txt"}`, false},
		{"unique old text", "edit", `{"path":"task.txt","edits":[{"oldText":"before","newText":"x"}]}`, false},
		{"write of a new file", "write", `{"path":"new.txt","content":"x"}`, false},
		{"non-overlapping edits", "edit", `{"path":"task.txt","edits":[{"oldText":"be","newText":"x"},{"oldText":"re","newText":"y"}]}`, false},
	} {
		t.Run(tc.name, func(t *testing.T) {
			proposal := protocol.Proposal{SchemaVersion: protocol.ProposalSchemaVersion, ToolCallID: fmt.Sprintf("call-%d", i),
				Tool: tc.tool, Arguments: json.RawMessage(tc.arguments)}
			digest, err := protocol.CanonicalArgumentsDigest(tc.tool, proposal.Arguments)
			if err != nil {
				t.Fatal(err)
			}
			decision := gate.Decision{Verdict: gate.Allow, ReasonCode: "policy_rule_allow", Tool: tc.tool, ToolCallID: proposal.ToolCallID,
				ResponseID: &correlation.Identifier{Issuer: governedResponseIssuer, Opaque: "response-" + proposal.ToolCallID}, Sequence: 1,
				CanonicalArgumentsDigest: digest, PolicyDigest: "sha256:" + strings.Repeat("a", 64)}
			err = fixture.durable.VerifyNoEffect(context.Background(), proposal, decision, tip.ID(), tip.TreeDigest())
			if tc.proven != (err == nil) {
				t.Fatalf("no-effect proof = %v, want proven=%t", err, tc.proven)
			}
		})
	}
	if _, err := fixture.store.Verify(); err != nil {
		t.Fatalf("the proofs left the Store unusable: %v", err)
	}
}

func TestNoEffectReplayAcceptsAStoreRefusalOnlyWhileTheRetainedTipReproducesIt(t *testing.T) {
	for _, tc := range []struct {
		name, tool, arguments string
		forged                bool
		prior                 string
	}{
		{"missing read", "read", `{"path":"missing.txt"}`, false, ""},
		{"absent old text", "edit", `{"path":"task.txt","edits":[{"oldText":"after","newText":"x"}]}`, false, ""},
		{"ambiguous old text", "edit", `{"path":"task.txt","edits":[{"oldText":"e","newText":"x"}]}`, false, ""},
		{"write below a file", "write", `{"path":"task.txt/child","content":"x"}`, false, ""},
		{"edit below a file", "edit", `{"path":"task.txt/child","edits":[{"oldText":"a","newText":"x"}]}`, false, ""},
		{"edit of a missing file", "edit", `{"path":"missing.txt","edits":[{"oldText":"a","newText":"x"}]}`, false, ""},
		{"write below a missing parent", "write", `{"path":"missing/new.txt","content":"x"}`, false, ""},
		{"overlapping edits", "edit", `{"path":"task.txt","edits":[{"oldText":"bef","newText":"x"},{"oldText":"fore","newText":"y"}]}`, false, ""},
		{"old text a prior write removed", "edit", `{"path":"task.txt","edits":[{"oldText":"before","newText":"x"}]}`, false,
			`{"path":"task.txt","content":"after\n"}`},
		{"forged refusal of an existing file", "read", `{"path":"task.txt"}`, true, ""},
		{"forged refusal of unique old text", "edit", `{"path":"task.txt","edits":[{"oldText":"before","newText":"x"}]}`, true, ""},
		{"forged refusal of non-overlapping edits", "edit", `{"path":"task.txt","edits":[{"oldText":"be","newText":"x"},{"oldText":"re","newText":"y"}]}`, true, ""},
		{"forged refusal of old text a prior write added", "edit", `{"path":"task.txt","edits":[{"oldText":"after","newText":"x"}]}`, true,
			`{"path":"task.txt","content":"after\n"}`},
	} {
		t.Run(tc.name, func(t *testing.T) {
			var turns []providerbridge.DevelopmentProviderTurn
			if tc.prior != "" {
				turns = append(turns, providerbridge.DevelopmentProviderTurn{ResponseID: "r-prior", CallID: "c-prior", Tool: "write", Arguments: json.RawMessage(tc.prior)})
			}
			turns = append(turns, providerbridge.DevelopmentProviderTurn{ResponseID: "r-refused", CallID: "c-refused", Tool: tc.tool, Arguments: json.RawMessage(tc.arguments)})
			fixture := newGovernedReplayFixture(t, turns, true)
			priorOperations := uint64(0)
			if tc.prior != "" {
				executeGovernedReplayTurn(t, fixture, true)
				priorOperations = 1
			}
			if tc.forged {
				executor, err := providerbridge.NewExecutor(fixture.conversation, unprovenNoEffectExecutor{fixture.durable})
				if err != nil {
					t.Fatal(err)
				}
				fixture.providerExec = executor
			}
			allowNoEffectReplayTurn(t, fixture, true)
			projection, err := ReplayGovernedTranscript(fixture.providerJournal, fixture.storeJournal, fixture.store, fixture.pins)
			if tc.forged {
				if err == nil {
					t.Fatal("governed replay accepted a Store refusal that the retained tip does not reproduce")
				}
				return
			}
			if err != nil || projection.Provider.ResultCount != 1+priorOperations || projection.StoreOperationCount != priorOperations {
				t.Fatalf("replay of a released Store refusal = %+v, %v", projection, err)
			}
			if _, err := fixture.store.Verify(); err != nil {
				t.Fatalf("Store is unusable after a released Store refusal: %v", err)
			}
		})
	}
}

func TestNoEffectOwnerCheckpointWithholdsAStoreRefusalTheRetainedTipDoesNotReproduce(t *testing.T) {
	f := newWorkflowVerticalFixture(t, false, 0, []providerbridge.DevelopmentProviderTurn{
		{ResponseID: "r-forged", CallID: "c-forged", Tool: "read", Arguments: json.RawMessage(`{"path":"task.txt"}`)},
		{ResponseID: "r-final", Text: "done"},
	})
	executor, err := providerbridge.NewExecutor(f.conversation, unprovenNoEffectExecutor{f.durable})
	if err != nil {
		t.Fatal(err)
	}
	proposal, decision := ledgerDenyTurn(t, f, "c-forged", gate.Allow)
	_, err = executor.Execute(f.ctx, proposal, decision)
	var marker *protocol.NoEffectError
	if err == nil || errors.As(err, &marker) {
		t.Fatalf("the owner checkpoint released an unproven Store refusal: %v", err)
	}
	checkpoint, _ := f.ledger.Snapshot()
	if reservation := checkpoint.Pins.HostCallReservation; reservation != nil && reservation.CapturedCall != nil &&
		reservation.CapturedCall.Disposition == workflowrecovery.CapturedCallRetired {
		t.Fatal("the owner checkpoint retired a call whose refusal the retained tip does not reproduce")
	}
	if _, err := f.conversation.NextTurn(f.ctx); !errors.Is(err, providerbridge.ErrClosed) {
		t.Fatalf("conversation issued a next request after an unproven refusal: %v", err)
	}
}

func TestNoEffectSessionAuthorityRefusesAStoreRefusalOutsideTheCheckpointedPrefix(t *testing.T) {
	ctx := context.Background()
	fixture := newGovernedReplayFixture(t, []providerbridge.DevelopmentProviderTurn{
		{ResponseID: "r-forged", CallID: "c-forged", Tool: "read", Arguments: json.RawMessage(`{"path":"task.txt"}`)},
		{ResponseID: "r-write", CallID: "c-write", Tool: "write", Arguments: json.RawMessage(`{"path":"task.txt","content":"after\n"}`)},
	}, true)
	proving := fixture.providerExec
	unproven, err := providerbridge.NewExecutor(fixture.conversation, unprovenNoEffectExecutor{fixture.durable})
	if err != nil {
		t.Fatal(err)
	}
	fixture.providerExec = unproven
	allowNoEffectReplayTurn(t, fixture, true)
	turn, err := fixture.conversation.NextTurn(ctx)
	if err != nil || turn.ToolCall == nil {
		t.Fatalf("expected the write call, got %+v, err=%v", turn, err)
	}
	proposal := protocol.Proposal{SchemaVersion: protocol.ProposalSchemaVersion, ToolCallID: turn.ToolCall.ID,
		Tool: turn.ToolCall.Name, Arguments: append(json.RawMessage(nil), turn.ToolCall.Arguments...)}
	matched, err := fixture.conversation.Correlate(ctx, proposal)
	if err != nil || !matched.Accepted {
		t.Fatalf("correlate the write: %+v, err=%v", matched, err)
	}
	decision := gate.Evaluate(proposal, matched, fixture.policy)
	if err := fixture.conversation.RecordDecision(ctx, proposal, decision); err != nil {
		t.Fatal(err)
	}
	if _, err := proving.Execute(ctx, proposal, decision); err == nil {
		t.Fatal("the session authority authorized a Store operation after an unproven Store refusal")
	}
	bundle, err := fixture.store.EvidenceBundle()
	if err != nil {
		t.Fatal(err)
	}
	for _, operation := range bundle.Operations {
		if operation.Outcome != "denied" {
			t.Fatalf("Store ran an operation after an unproven refusal: %+v", operation)
		}
	}
	if len(bundle.ApprovedDeltaLedger) != 0 || len(bundle.Generations) != 1 {
		t.Fatalf("Store promoted a change after an unproven refusal: %+v", bundle.ApprovedDeltaLedger)
	}
}
