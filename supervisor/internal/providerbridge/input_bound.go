package providerbridge

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"math"

	"tbound/supervisor/internal/broker"
	"tbound/supervisor/internal/broker/openrouter"
)

const InputBoundEndEvent = "provider_input_bound_end"

var ErrInputOverBound = errors.New("research request body plus the framing reserve exceeds the frozen max_input_tokens bound")

type InputBound struct {
	MaxInputTokens       uint64 `json:"max_input_tokens"`
	FramingReserveTokens uint64 `json:"framing_reserve_tokens"`
}

func (b InputBound) Exceeds(bodyBytes uint64) bool {
	return b.FramingReserveTokens >= b.MaxInputTokens || bodyBytes > b.MaxInputTokens-b.FramingReserveTokens
}

type InputBoundEndEvidence struct {
	WorkflowID     string `json:"workflow_id"`
	ConversationID string `json:"conversation_id"`
	Turn           uint64 `json:"turn"`
	RequestDigest  string `json:"request_digest"`
	BodyBytes      uint64 `json:"body_bytes"`
	InputBound
	CompletionLimit uint64 `json:"completion_limit"`
	ToolsDisabled   bool   `json:"tools_disabled,omitempty"`
}

func (c *Conversation) inputBoundEndLocked(ctx context.Context, request broker.RequestRecord, completionLimit uint64) (Turn, error) {
	if c.turns == math.MaxUint64 || c.sequence == math.MaxUint64 {
		return Turn{}, c.failLocked(errors.New("provider turn sequence exhausted"))
	}
	encoded, err := json.Marshal(InputBoundEndEvidence{WorkflowID: c.cfg.WorkflowID, ConversationID: c.cfg.ConversationID, Turn: c.turns + 1,
		RequestDigest: broker.DigestRequestRecord(request), BodyBytes: uint64(len(request.Body())), InputBound: c.cfg.InputBound,
		CompletionLimit: completionLimit, ToolsDisabled: request.ToolsDisabled()})
	if err != nil {
		return Turn{}, c.failLocked(errors.Join(ErrInputOverBound, err))
	}
	record, err := c.appendLocked(InputBoundEndEvent, "input-bound-end", encoded)
	if err != nil {
		return Turn{}, c.failLocked(errors.Join(ErrInputOverBound, fmt.Errorf("journal the typed provider end: %w", err)))
	}
	c.turns++
	c.sequence++
	c.state = stateNeedsPrompt
	if c.cfg.AdvanceProgress != nil {
		if err := c.cfg.AdvanceProgress(ctx); err != nil {
			return Turn{}, c.failLocked(errors.Join(ErrInputOverBound, err))
		}
	}
	return Turn{SchemaVersion: bridgeSchemaVersion, ResponseID: fmt.Sprintf("tbound-input-bound-end-%d", c.turns), Model: projectedModel(c.route, c.model),
		Created: 0, Generation: c.generation, Sequence: c.sequence, FinishReason: "stop",
		JournalSeq: record.Sequence, JournalHash: record.Hash}, nil
}

func verifyInputBoundEnd(end InputBoundEndEvidence, cfg Config, route openrouter.Route, history []openrouter.Message) error {
	request, err := rebuiltRequest(cfg.ProfileID, cfg.ConversationID, route, history, end.CompletionLimit, end.ToolsDisabled)
	if err != nil {
		return err
	}
	if cfg.InputBound == (InputBound{}) || end.InputBound != cfg.InputBound || end.BodyBytes != uint64(len(request.Body)) ||
		end.RequestDigest != requestEvidenceDigest(request) || !cfg.InputBound.Exceeds(uint64(len(request.Body))) {
		return errors.New("the typed provider end does not match a rebuilt request over the profile's max_input_tokens")
	}
	return nil
}
