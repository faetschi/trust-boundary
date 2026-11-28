//go:build linux

package main

import (
	"encoding/json"
	"errors"
	"os"
	"strconv"
	"strings"
	"testing"

	"tbound/supervisor/internal/audit"
	"tbound/supervisor/internal/broker/protocol"
	"tbound/supervisor/internal/gate"
	"tbound/supervisor/internal/piruntime"
	"tbound/supervisor/internal/providerbridge"
	"tbound/supervisor/internal/trialfix"
	"tbound/supervisor/internal/workflowrecovery"
)

func inputBoundVerticalRoute(t *testing.T, maxInputTokens int) productionProviderRoute {
	t.Helper()
	paths := researchRoutePaths(t)
	profile := strings.Replace(researchRouteProfileJSON, `"max_input_tokens": 20000`, `"max_input_tokens": `+strconv.Itoa(maxInputTokens), 1)
	if err := os.WriteFile(paths.Profile, []byte(profile), 0o600); err != nil {
		t.Fatal(err)
	}
	researchRouteGenesis(t, paths)
	route, err := openProductionProviderRoute(piServiceConfig{ProviderRoute: piruntime.D09ManagedPiProviderRouteResearch, WorkflowMaxHostCalls: 5}, paths)
	if err != nil {
		t.Fatalf("research route refused: %v", err)
	}
	t.Cleanup(func() { _ = route.Close() })
	return route
}

func TestInputBoundEndThroughTheWorkflowLedgerAndGovernedReplay(t *testing.T) {
	turns := []providerbridge.DevelopmentProviderTurn{capRead(1), capRead(2), capRead(3)}
	f := prepareWorkflowVertical(t, workflowVerticalOptions{launchProof: true, maxHostCalls: 20, maxTokens: 20 * 1024,
		setup: &verticalFixtureSetup{seed: []trialfix.File{{Path: "task.txt", Content: []byte(strings.Repeat("a", 10000) + "\n")}},
			prompt: workflowVerticalPrompt}})
	f.authority.BindProviderRoute(inputBoundVerticalRoute(t, 20000))
	f.startConversation(t, func(config providerbridge.Config, journal *audit.Journal) (*providerbridge.Conversation, error) {
		return providerbridge.NewDevelopmentOfflineConversation(config, journal, turns)
	})
	executor, err := providerbridge.NewExecutor(f.conversation, f.durable)
	if err != nil {
		t.Fatal(err)
	}
	for index := 1; index <= 2; index++ {
		turn, err := f.conversation.NextTurn(f.ctx)
		if err != nil || turn.ToolCall == nil {
			t.Fatalf("read turn %d: turn=%+v err=%v", index, turn, err)
		}
		proposal := protocol.Proposal{SchemaVersion: protocol.ProposalSchemaVersion,
			ToolCallID: turn.ToolCall.ID, Tool: turn.ToolCall.Name, Arguments: turn.ToolCall.Arguments}
		matched, err := f.conversation.Correlate(f.ctx, proposal)
		if err != nil || !matched.Accepted {
			t.Fatalf("correlate read turn %d: %+v %v", index, matched, err)
		}
		decision := gate.Evaluate(proposal, matched, f.policy)
		if err := f.conversation.RecordDecision(f.ctx, proposal, decision); err != nil {
			t.Fatal(err)
		}
		if _, err := executor.Execute(f.ctx, proposal, decision); err != nil {
			t.Fatalf("execute read turn %d: %v", index, err)
		}
	}
	before, _ := f.ledger.Snapshot()
	turn, err := f.conversation.NextTurn(f.ctx)
	if err != nil || turn.ToolCall != nil || turn.FinishReason != "stop" || turn.AssistantText != "" {
		t.Fatalf("the turn at the input bound = %+v, %v; want a final stop turn with no content", turn, err)
	}
	checkpoint, _ := f.ledger.Snapshot()
	if checkpoint.Pins.ProviderDisposition != workflowrecovery.DispositionAwaitingHostPrompt ||
		checkpoint.Counters != before.Counters || checkpoint.Counters.HostCalls != 4 ||
		!sameTerminalHostCall(before.Pins.HostCallReservation, checkpoint.Pins.HostCallReservation) {
		t.Fatalf("checkpoint after the end: pins=%+v counters=%+v, before %+v", checkpoint.Pins, checkpoint.Counters, before.Counters)
	}
	trace, err := f.providerJournal.Trace()
	if err != nil {
		t.Fatal(err)
	}
	last, pin := trace.Records[len(trace.Records)-1], checkpoint.Pins.ProviderTranscripts[len(checkpoint.Pins.ProviderTranscripts)-1]
	if last.Event.Kind != "provider_input_bound_end" || pin.JournalCount != uint64(len(trace.Records)) || pin.JournalHead != last.Hash {
		t.Fatalf("last record %q; the ledger pins %d records up to %s, the journal holds %d up to %s",
			last.Event.Kind, pin.JournalCount, pin.JournalHead, len(trace.Records), last.Hash)
	}
	var receipt productionPiReceipt
	if err := applyProviderLineage(&receipt, trace, f.authority.currentProviderRoute()); err != nil {
		t.Fatal(err)
	}
	if encoded, _ := json.Marshal(receipt); !strings.Contains(string(encoded), `"input_bound_ends":1`) {
		t.Fatalf("receipt lineage %s, want one input-bound end", encoded)
	}
	if _, err := f.authority.resolveFromTrace(trace, "no-such-decision"); err == nil || !strings.Contains(err.Error(), "maps to 0 provider captures") {
		t.Fatalf("the session verifier did not walk the journal with the end: %v", err)
	}
	f.authority.BindProviderRoute(inputBoundVerticalRoute(t, 100000))
	if _, err := f.authority.resolveFromTrace(trace, "no-such-decision"); !errors.Is(err, ErrGovernedSessionEvidence) {
		t.Fatalf("the session verifier accepted an end whose body fits the bound: %v", err)
	}
}

func sameTerminalHostCall(a, b *workflowrecovery.HostCallReservationPin) bool {
	return a != nil && b != nil && a.Binding == b.Binding && a.Disposition == workflowrecovery.HostCallTerminal && b.Disposition == a.Disposition
}
