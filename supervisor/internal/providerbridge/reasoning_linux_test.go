//go:build linux

package providerbridge

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"path/filepath"
	"strings"
	"testing"

	"tbound/supervisor/internal/audit"
	"tbound/supervisor/internal/broker/openrouter"
	"tbound/supervisor/internal/gate"
)

type reasoningRun struct {
	cfg     Config
	policy  gate.Policy
	doer    *rawDoer
	journal *audit.Journal
}

func (r reasoningRun) replay(route openrouter.Route) error {
	cfg := r.cfg
	cfg.Route = route
	_, err := ReplayTranscript(r.journal, RecoveryPins{Config: cfg, Model: ApprovedModel, Policy: r.policy}, &replayVerifierFixture{})
	return err
}

// runReasoningConversation journals a two-turn tool conversation: turn 1 streams reasoning and a read call, turn 2
// (after the result) answers in text.
func runReasoningConversation(t *testing.T, route openrouter.Route) reasoningRun {
	t.Helper()
	cfg := recoveryTestConfig()
	cfg.Route = route
	journal := openRecoveryTestJournal(t, filepath.Join(t.TempDir(), "reasoning-provider.audit"))
	doer := &rawDoer{bodies: [][]byte{
		sseChunks("resp-1", openrouter.ApprovedModel, "tool_calls", readCallDeltas(openrouter.ApprovedModel)[0]...),
		sseChunks("resp-2", openrouter.ApprovedModel, "stop", map[string]any{"role": "assistant", "content": "done"}),
	}}
	conversation, err := newWithDoer(cfg, ApprovedModel, doer, journal)
	if err != nil {
		t.Fatal(err)
	}
	if err := conversation.AdmitPrompt("task-d50", "Read it."); err != nil {
		t.Fatal(err)
	}
	policy := recoveryTestPolicy(t, true)
	turn, err := conversation.NextTurn(context.Background())
	if err != nil || turn.ToolCall == nil {
		t.Fatalf("turn 1 = %+v, %v", turn, err)
	}
	proposal := proposalFor(turn)
	matched, err := conversation.Correlate(context.Background(), proposal)
	if err != nil || !matched.Accepted {
		t.Fatalf("correlate: %+v %v", matched, err)
	}
	decision := gate.Evaluate(proposal, matched, policy)
	if err := conversation.RecordDecision(context.Background(), proposal, decision); err != nil {
		t.Fatal(err)
	}
	executor, err := NewExecutor(conversation, &fixtureExecutor{outputs: []json.RawMessage{
		readOutputFor("README.md", "g0", recoveryTestTree("tree-0"), "contents"),
	}})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := executor.Execute(context.Background(), proposal, decision); err != nil {
		t.Fatal(err)
	}
	if _, err := conversation.NextTurn(context.Background()); err != nil {
		t.Fatal(err)
	}
	return reasoningRun{cfg: cfg, policy: policy, doer: doer, journal: journal}
}

func TestReplayRebuildsReasoningPassbackByteForByte(t *testing.T) {
	route := openrouter.EngineeringRoute().WithReasoning(true)
	run := runReasoningConversation(t, route)
	if len(run.doer.requests) != 2 || !bytes.Contains(run.doer.requests[1], []byte(`"reasoning_content":"think-1a think-1b"`)) {
		t.Fatalf("turn 2 request lacks turn 1 reasoning: %s", run.doer.requests[1])
	}
	if err := run.replay(route); err != nil {
		t.Fatalf("replay of a reasoning journal: %v", err)
	}
	// The mark is a pin: the same journal does not replay under the default route's bytes.
	if err := run.replay(openrouter.Route{}); err == nil {
		t.Fatal("a reasoning journal replayed under the unmarked route")
	}
}

func TestReplayOfAnUnmarkedJournalKeepsTheDefaultBytes(t *testing.T) {
	run := runReasoningConversation(t, openrouter.Route{})
	if bytes.Contains(run.doer.requests[1], []byte("reasoning")) || !bytes.Contains(run.doer.requests[1], []byte(`"thinking":{"type":"disabled"}`)) {
		t.Fatalf("default request: %s", run.doer.requests[1])
	}
	if err := run.replay(openrouter.Route{}); err != nil {
		t.Fatalf("replay of a default journal: %v", err)
	}
	if err := run.replay(openrouter.EngineeringRoute().WithReasoning(true)); err == nil {
		t.Fatal("a default journal replayed under the reasoning route")
	}
}

func TestReplayPredecessorContextKeepsReasoningForTheSuccessorRequest(t *testing.T) {
	route := openrouter.EngineeringRoute().WithReasoning(true)
	run := runReasoningConversation(t, route)
	pins := RecoveryPins{Config: run.cfg, Model: ApprovedModel, Policy: run.policy}
	boundary := testBoundary("d50", "no_diff")
	predecessor, _, err := ReplayPredecessorContext(run.journal, pins, &replayVerifierFixture{}, boundary)
	if err != nil {
		t.Fatal(err)
	}
	cfg := successorConfig(predecessor)
	cfg.Route = route
	doer := &rawDoer{bodies: [][]byte{sseChunks("resp-s", openrouter.ApprovedModel, "stop", map[string]any{"role": "assistant", "content": "ok"})}}
	successor, err := newWithDoer(cfg, ApprovedModel, doer, openRecoveryTestJournal(t, filepath.Join(t.TempDir(), "s.audit")))
	if err != nil {
		t.Fatal(err)
	}
	if err := successor.AdmitPrompt("task-s", "next"); err != nil {
		t.Fatal(err)
	}
	if _, err := successor.NextTurn(context.Background()); err != nil {
		t.Fatal(err)
	}
	if !bytes.Contains(doer.requests[0], []byte(`"reasoning_content":"think-1a think-1b"`)) {
		t.Fatalf("successor request lost the predecessor reasoning: %s", doer.requests[0])
	}
	// An unmarked predecessor keeps the digest the code computed before reasoning existed.
	plain := runReasoningConversation(t, openrouter.Route{})
	plainContext, _, err := ReplayPredecessorContext(plain.journal, RecoveryPins{Config: plain.cfg, Model: ApprovedModel, Policy: plain.policy},
		&replayVerifierFixture{}, boundary)
	if err != nil {
		t.Fatal(err)
	}
	s := plainContext.sealed
	if s.digest != legacyImportedDigest(s.receiptDigest, s.messages, s.reservedResponseIDs, s.reservedToolCallIDs) {
		t.Fatal("unmarked predecessor digest changed")
	}
}

// A reply whose escaped history cannot fit the next request is recorded as UNKNOWN, and replay stops on that
// record like on any other unresolved UNKNOWN exchange, not on a history it cannot rebuild.
func TestReplayAgreesWithAnOverflowingReasoningExchangeRecordedAsUnknown(t *testing.T) {
	route := openrouter.EngineeringRoute().WithReasoning(true)
	cfg := recoveryTestConfig()
	cfg.Route = route
	journal := openRecoveryTestJournal(t, filepath.Join(t.TempDir(), "overflow-provider.audit"))
	body := escapedHistoryOverflowStream(openrouter.ApprovedModel)
	body = append(body, sseChunks("resp-1", openrouter.ApprovedModel, "stop", map[string]any{"content": "answer"})...)
	conversation, err := newWithDoer(cfg, ApprovedModel, &rawDoer{bodies: [][]byte{body}}, journal)
	if err != nil {
		t.Fatal(err)
	}
	if err := conversation.AdmitPrompt("task-d50", "Read it."); err != nil {
		t.Fatal(err)
	}
	if _, err := conversation.NextTurn(context.Background()); err == nil {
		t.Fatal("an overflowing reply was accepted")
	}
	_, err = ReplayTranscript(journal, RecoveryPins{Config: cfg, Model: ApprovedModel, Policy: recoveryTestPolicy(t, true)}, &replayVerifierFixture{})
	if err == nil || !strings.Contains(err.Error(), "UNKNOWN provider exchange") {
		t.Fatalf("replay = %v, want the unresolved UNKNOWN exchange", err)
	}
}

// F37: on the research route a complete empty or reasoning-only reply with usage to a tools-enabled call ends the run
// like the D56 final stop turn. Nothing runs, the exchange is journaled complete, its host call and spend settle to
// the reply's usage, and replay and recovery accept the journal.
func TestEmptyReplyToAToolsEnabledCallIsAFinalStopTurn(t *testing.T) {
	for name, delta := range map[string]map[string]any{
		"empty":          {"role": "assistant"},
		"reasoning only": {"role": "assistant", "reasoning_content": "only thinking"},
	} {
		t.Run(name, func(t *testing.T) {
			run := newTypedCutRun(t, typedCutResearchRoute(t), typedCutCap, cutStream(spendTestModel, "stop", "", 9, delta))
			turn, err := run.c.NextTurn(context.Background())
			if err != nil || turn.ToolCall != nil || turn.AssistantText != "" || turn.FinishReason != "stop" {
				t.Fatalf("turn = %+v, %v; want a final stop turn with no text", turn, err)
			}
			if _, err := run.c.NextTurn(context.Background()); !errors.Is(err, ErrWrongState) {
				t.Fatalf("a turn after the final stop turn: %v", err)
			}
			record := typedCutLastRecord(t, run.journal)
			if record.Event.Kind != "provider_exchange" || len(run.hooks.completions) != 1 || run.hooks.completions[0].OutcomeDigest != record.Hash {
				t.Fatalf("journaled as %q, host-call completions %+v; want a complete exchange that settles its host call", record.Event.Kind, run.hooks.completions)
			}
			if got := strings.Join(run.spend.sequence(), ","); got != "reserve,settle:unit-1" || !strings.Contains(string(run.spend.usage), `"completion_tokens":9`) {
				t.Fatalf("spend %s with usage %s; want the unit settled to the reply's usage", got, run.spend.usage)
			}
			projection, err := ReplayTranscript(run.journal, run.pins(), &replayVerifierFixture{})
			if err != nil || projection.Disposition != DispositionAwaitingHostPrompt || projection.ExchangeCount != 1 || projection.HostCallOutcomeDigest != record.Hash {
				t.Fatalf("replay = %+v, %v", projection, err)
			}
		})
	}
}

// Replay accepts that stop turn only when the recorded stream proves it: a complete reply with usage and neither text
// nor a tool call. A forged stream under the mark, or the empty reply without its mark, is refused.
func TestReplayRefusesAnEmptyReplyStopTurnTheStreamDoesNotProve(t *testing.T) {
	model := spendTestModel
	thinking := map[string]any{"role": "assistant", "reasoning_content": "only thinking"}
	run := newTypedCutRun(t, typedCutResearchRoute(t), typedCutCap, cutStream(model, "stop", "", 9, thinking))
	if _, err := run.c.NextTurn(context.Background()); err != nil {
		t.Fatal(err)
	}
	trace, err := run.journal.Trace()
	if err != nil {
		t.Fatal(err)
	}
	unedited := make([]audit.Event, len(trace.Records))
	for i, record := range trace.Records {
		unedited[i] = record.Event
	}
	if _, err := ReplayTranscript(rechainRecoveryEvents(t, unedited), run.pins(), &replayVerifierFixture{}); err != nil {
		t.Fatalf("replay of the rechained, unedited stop turn: %v", err)
	}
	response := func(body []byte) func([]byte) []byte {
		return func(data []byte) []byte {
			var evidence exchangeEvidence
			if err := json.Unmarshal(data, &evidence); err != nil {
				t.Fatal(err)
			}
			evidence.Response = body
			edited, err := json.Marshal(evidence)
			if err != nil {
				t.Fatal(err)
			}
			return edited
		}
	}
	call := map[string]any{"tool_calls": []any{map[string]any{"index": 0, "id": "call-forged", "type": "function",
		"function": map[string]any{"name": "read", "arguments": `{"path":"README.md"}`}}}}
	complete := cutStream(model, "stop", "", 9, thinking)
	for name, forge := range map[string]func([]byte) []byte{
		"stream with text":            response(cutStream(model, "stop", "", 9, thinking, map[string]any{"content": "answer"})),
		"stream with a tool call":     response(cutStream(model, "tool_calls", "", 9, thinking, call)),
		"stream that is not complete": response(complete[:bytes.LastIndex(complete, []byte("data: [DONE]"))]),
		"stream without usage":        response(sseChunks("resp-cut", model, "stop", thinking)),
		"mark removed": func(data []byte) []byte {
			return bytes.Replace(data, []byte(`,"empty_reply_end":true`), nil, 1)
		},
	} {
		events := append([]audit.Event(nil), unedited...)
		for i := range events {
			if events[i].Kind == "provider_exchange" {
				events[i].Data = forge(events[i].Data)
			}
		}
		if _, err := ReplayTranscript(rechainRecoveryEvents(t, events), run.pins(), &replayVerifierFixture{}); !errors.Is(err, ErrTranscriptReplay) {
			t.Errorf("%s: replay = %v, want ErrTranscriptReplay", name, err)
		}
	}
}
