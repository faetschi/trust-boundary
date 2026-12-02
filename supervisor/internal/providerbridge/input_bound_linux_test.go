//go:build linux

package providerbridge

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"path/filepath"
	"strings"
	"testing"

	"tbound/supervisor/internal/audit"
)

const (
	inputBoundLimit   = 131072
	inputBoundReserve = 1024
)

func newInputBoundRun(t *testing.T, bodies ...[]byte) (*typedCutRun, *rawDoer) {
	t.Helper()
	route := typedCutResearchRoute(t)
	cfg := recoveryTestConfig()
	cfg.Route = route
	cfg.InputBound = InputBound{MaxInputTokens: inputBoundLimit, FramingReserveTokens: inputBoundReserve}
	run := &typedCutRun{cfg: cfg, spend: &spendRecorder{}, hooks: &retryHooks{}, model: route.Resolved().Model, policy: recoveryTestPolicy(t, true)}
	run.cfg.Spend = run.spend
	run.hooks.apply(&run.cfg)
	run.cfg.SelectCompletionTokenLimit = func(context.Context) (uint64, error) { return typedCutCap, nil }
	run.journal = openRecoveryTestJournal(t, filepath.Join(t.TempDir(), "input-bound.audit"))
	doer := &rawDoer{bodies: bodies}
	c, err := newWithDoer(run.cfg, run.model, doer, run.journal)
	if err != nil {
		t.Fatal(err)
	}
	if err := c.AdmitPrompt("task-bound", "host task"); err != nil {
		t.Fatal(err)
	}
	run.c = c
	return run, doer
}

func inputBoundCallStream(id, call, tool, arguments string) []byte {
	stream := sseChunks(id, spendTestModel, "tool_calls", map[string]any{"tool_calls": []any{map[string]any{"index": 0, "id": call, "type": "function",
		"function": map[string]any{"name": tool, "arguments": arguments}}}})
	usage, _ := json.Marshal(map[string]any{"id": id, "model": spendTestModel, "created": 1, "object": "chat.completion.chunk",
		"choices": []any{}, "usage": map[string]any{"prompt_tokens": 11, "completion_tokens": 3, "cost": 0.000002}})
	return bytes.Replace(stream, []byte("data: [DONE]"), append([]byte("data: "+string(usage)+"\n\n"), []byte("data: [DONE]")...), 1)
}

func inputBoundReads(first int, count int) ([][]byte, []json.RawMessage) {
	var bodies [][]byte
	var outputs []json.RawMessage
	for i := first; i < first+count; i++ {
		path := fmt.Sprintf("notes-%d.txt", i)
		bodies = append(bodies, inputBoundCallStream(fmt.Sprintf("resp-read-%d", i), fmt.Sprintf("call-read-%d", i), "read", `{"path":"`+path+`"}`))
		outputs = append(outputs, readOutputFor(path, "g0", recoveryTestTree("tree-0"), strings.Repeat("a", 45000)))
	}
	return bodies, outputs
}

type inputBoundEndRecord struct {
	WorkflowID      string `json:"workflow_id"`
	ConversationID  string `json:"conversation_id"`
	Turn            uint64 `json:"turn"`
	RequestDigest   string `json:"request_digest"`
	BodyBytes       uint64 `json:"body_bytes"`
	MaxInputTokens  uint64 `json:"max_input_tokens"`
	FramingReserve  uint64 `json:"framing_reserve_tokens"`
	CompletionLimit uint64 `json:"completion_limit"`
}

func (r *typedCutRun) reachInputBound(t *testing.T, doer *rawDoer, outputs ...json.RawMessage) inputBoundEndRecord {
	t.Helper()
	r.driveCalls(t, outputs...)
	turn, err := r.c.NextTurn(context.Background())
	if err != nil || turn.ToolCall != nil || turn.FinishReason != "stop" || turn.AssistantText != "" || turn.ResponseID == "" {
		t.Fatalf("the turn at the input bound = %+v, %v; want a final stop turn with no content", turn, err)
	}
	reserves := 0
	for _, event := range r.spend.sequence() {
		if event == "reserve" {
			reserves++
		}
	}
	if len(doer.requests) != len(outputs) || len(r.hooks.reservations) != len(outputs) || reserves != len(outputs) {
		t.Fatalf("at the bound: %d requests sent, %d host calls and %d spend units reserved; want %d of each, none for the end",
			len(doer.requests), len(r.hooks.reservations), reserves, len(outputs))
	}
	record := typedCutLastRecord(t, r.journal)
	var end inputBoundEndRecord
	if record.Event.Kind != "provider_input_bound_end" || json.Unmarshal(record.Event.Data, &end) != nil {
		t.Fatalf("the end was journaled as %q: %s", record.Event.Kind, record.Event.Data)
	}
	if end.WorkflowID != r.cfg.WorkflowID || end.ConversationID != r.cfg.ConversationID || end.Turn != uint64(len(outputs)+1) ||
		len(end.RequestDigest) != 64 || end.MaxInputTokens != inputBoundLimit || end.FramingReserve != inputBoundReserve ||
		end.BodyBytes+inputBoundReserve <= inputBoundLimit || end.CompletionLimit != typedCutCap {
		t.Fatalf("input-bound end record = %+v", end)
	}
	if last := doer.requests[len(doer.requests)-1]; len(last)+inputBoundReserve > inputBoundLimit {
		t.Fatalf("the last request sent was %d bytes, over the bound", len(last))
	}
	if _, err := r.c.NextTurn(context.Background()); !errors.Is(err, ErrWrongState) {
		t.Fatalf("a turn after the input-bound end: %v", err)
	}
	return end
}

func TestInputBoundAfterReadsEndsTheRunTypedWithNothingReservedOrSent(t *testing.T) {
	bodies, outputs := inputBoundReads(1, 3)
	run, doer := newInputBoundRun(t, bodies...)
	run.reachInputBound(t, doer, outputs...)
	projection, err := ReplayTranscript(run.journal, run.pins(), &replayVerifierFixture{})
	if err != nil || projection.ProviderSequence != 4 || projection.ExchangeCount != 3 || projection.ResultCount != 3 ||
		projection.Disposition != DispositionAwaitingHostPrompt {
		t.Fatalf("replay of the input-bound end: %+v, %v", projection, err)
	}
}

func TestAnEffectBeforeTheInputBoundStaysInTheEvidence(t *testing.T) {
	bodies, outputs := inputBoundReads(1, 3)
	bodies = append([][]byte{inputBoundCallStream("resp-bash", "call-bash", "bash", `{"command":"touch x"}`)}, bodies...)
	outputs = append([]json.RawMessage{mutationOutput("bash", "g1", recoveryTestTree("tree-1"), "transition-000001", 1, "effect-1", &commandSummary{
		ExitCode: 0, ExitObserved: true, CommandContainmentStatus: "not-established", CommandRunnerProfile: "fixture-runner"})}, outputs...)
	for i := 1; i < len(outputs); i++ {
		outputs[i] = readOutputFor(fmt.Sprintf("notes-%d.txt", i), "g1", recoveryTestTree("tree-1"), strings.Repeat("a", 45000))
	}
	run, doer := newInputBoundRun(t, bodies...)
	run.reachInputBound(t, doer, outputs...)
	verifier := &replayVerifierFixture{}
	projection, err := ReplayTranscript(run.journal, run.pins(), verifier)
	if err != nil || projection.ResultCount != 4 || projection.ProviderGenerationID != "g1" || projection.Disposition != DispositionAwaitingHostPrompt {
		t.Fatalf("replay of an effect before the input bound: %+v, %v", projection, err)
	}
	if len(verifier.results) == 0 || verifier.results[0].Result.Tool != "bash" || !bytes.Contains(verifier.results[0].Result.Output, []byte("transition-000001")) {
		t.Fatalf("the effect before the bound is not in the replayed evidence: %+v", verifier.results)
	}
}

func TestReplayRefusesAnInputBoundEndWhoseRebuiltBodyFits(t *testing.T) {
	bodies, outputs := inputBoundReads(1, 3)
	run, doer := newInputBoundRun(t, bodies...)
	end := run.reachInputBound(t, doer, outputs...)
	for name, bound := range map[string]InputBound{
		"a larger profile bound":    {MaxInputTokens: end.BodyBytes + inputBoundReserve, FramingReserveTokens: inputBoundReserve},
		"a smaller framing reserve": {MaxInputTokens: inputBoundLimit, FramingReserveTokens: inputBoundLimit - end.BodyBytes},
		"no profile bound":          {},
	} {
		pins := run.pins()
		pins.Config.InputBound = bound
		if _, err := ReplayTranscript(run.journal, pins, &replayVerifierFixture{}); !errors.Is(err, ErrTranscriptReplay) {
			t.Errorf("%s: replay accepted an input-bound end whose rebuilt body fits: %v", name, err)
		}
	}
	trace, err := run.journal.Trace()
	if err != nil {
		t.Fatal(err)
	}
	for name, forge := range map[string]func(*inputBoundEndRecord){
		"body length":    func(r *inputBoundEndRecord) { r.BodyBytes = inputBoundLimit - inputBoundReserve },
		"request digest": func(r *inputBoundEndRecord) { r.RequestDigest = strings.Repeat("0", 64) },
		"recorded limit": func(r *inputBoundEndRecord) { r.MaxInputTokens = 1 << 20 },
		"completion cap": func(r *inputBoundEndRecord) { r.CompletionLimit = typedCutCap / 2 },
		"turn":           func(r *inputBoundEndRecord) { r.Turn++ },
	} {
		events := make([]audit.Event, len(trace.Records))
		for i, record := range trace.Records {
			events[i] = record.Event
		}
		var forged map[string]any
		last := &events[len(events)-1]
		if err := json.Unmarshal(last.Data, &forged); err != nil {
			t.Fatal(err)
		}
		record := end
		forge(&record)
		forged["body_bytes"], forged["request_digest"], forged["max_input_tokens"] = record.BodyBytes, record.RequestDigest, record.MaxInputTokens
		forged["completion_limit"], forged["turn"] = record.CompletionLimit, record.Turn
		data, err := json.Marshal(forged)
		if err != nil {
			t.Fatal(err)
		}
		last.Data = data
		if _, err := ReplayTranscript(rechainRecoveryEvents(t, events), run.pins(), &replayVerifierFixture{}); !errors.Is(err, ErrTranscriptReplay) {
			t.Errorf("forged %s: replay accepted the input-bound end: %v", name, err)
		}
	}
}
