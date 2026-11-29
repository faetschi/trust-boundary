//go:build fuzz

package openrouter

import (
	"bytes"
	"encoding/json"
	"os"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"testing"
	"time"

	"tbound/supervisor/internal/broker/protocol"
)

// FuzzCaptureExchange checks the stream capture and the D64 cut rule against an independent reading of the same
// SSE bytes. Seeds: TBOUND_FUZZ_SEEDS=<dir> with sse/<sha>.sse and sse/<sha>.cap from scripts/fuzz-seeds.py.
// TBOUND_FUZZ_LOOSE=1 also treats a case-variant or non-integer completion_tokens equal to the cap as a cut.
func FuzzCaptureExchange(f *testing.F) {
	for _, seed := range sseSeeds(f) {
		f.Add(seed.raw, seed.cap, uint8(0))
		if tokens, ok := oracleRead(seed.raw).completion(); ok && tokens != seed.cap {
			f.Add(seed.raw, tokens, uint8(0))
		}
		f.Add(seed.raw, seed.cap, uint8(1))
	}
	research, err := NewResearchRoute(ResearchSpec{Model: "deepseek/deepseek-v4.1-flash",
		Endpoint: "https://openrouter.ai/api/v1/chat/completions", ProfileDigest: strings.Repeat("0", 64),
		Members: `{"provider":{"order":["example-provider"]},"reasoning":{"effort":"high"}}`, Timeout: time.Minute})
	if err != nil {
		f.Fatal(err)
	}
	research = research.WithReasoning(true)
	loose := os.Getenv("TBOUND_FUZZ_LOOSE") == "1"
	f.Fuzz(func(t *testing.T, raw []byte, limit uint64, variant uint8) {
		route := research
		if variant%2 == 1 {
			route = Route{}
		}
		plain, plainErr := CaptureExchange(raw, route, limit, false)
		typed, typedErr := CaptureExchange(raw, route, limit, true)
		if plainErr == nil && typedErr == nil {
			t.Fatal("one reply is both an ordinary capture and a typed cut")
		}
		usage, truncated := TruncatedUsage(raw, route, limit)
		if truncated != (typedErr == nil) {
			t.Fatalf("TruncatedUsage %v disagrees with the typed capture (err %v)", truncated, typedErr)
		}
		if plainErr != nil && typedErr != nil {
			return
		}
		o := oracleRead(raw)
		if o.err != nil {
			t.Fatalf("capture accepted SSE the oracle cannot read: %v", o.err)
		}
		if o.smuggled {
			t.Fatal("capture accepted content or a tool call after the finish reason")
		}
		tokens, exact := o.completion()
		capped := exact && limit > 0 && tokens == limit
		if loose {
			capped = capped || o.looseCap(limit)
		}
		if typedErr == nil {
			if _, ok := typed.ToolCall(); ok {
				t.Fatal("a typed cut carries a tool call")
			}
			if !exact || !(o.length || capped) {
				t.Fatalf("typed cut without the owner's rule: exact %v tokens %d limit %d length %v", exact, tokens, limit, o.length)
			}
			if !bytes.Equal(usage, typed.Usage()) {
				t.Fatal("TruncatedUsage returns other usage than the typed capture")
			}
			return
		}
		if o.length {
			t.Fatalf("ordinary capture of a reply with finish or native finish length (finish %q)", plain.FinishReason())
		}
		if capped {
			t.Fatalf("ordinary capture of a reply whose completion_tokens %d is the cap", tokens)
		}
		if route.IsResearch() && plain.DroppedToolCalls() != len(o.parallel) {
			t.Fatalf("dropped %d tool calls, the oracle sees %d", plain.DroppedToolCalls(), len(o.parallel))
		}
		if !route.IsResearch() && len(o.parallel) > 0 {
			t.Fatal("engineering route accepted a parallel tool call")
		}
		call, ok := plain.ToolCall()
		if !ok {
			if o.call.id != "" || o.call.name != "" || o.call.args != "" {
				t.Fatal("capture without a tool call; the oracle sees one")
			}
			return
		}
		if plain.FinishReason() != "tool_calls" || o.finish != "tool_calls" {
			t.Fatalf("tool call with finish %q (oracle %q)", plain.FinishReason(), o.finish)
		}
		if call.ID != o.call.id || call.Name != o.call.name || string(call.RawArguments) != o.call.args {
			t.Fatalf("tool call %q %q %q, oracle %q %q %q", call.ID, call.Name, call.RawArguments, o.call.id, o.call.name, o.call.args)
		}
		digest, err := protocol.CanonicalArgumentsDigest(call.Name, call.RawArguments)
		if err != nil || digest != call.CanonicalArgumentsDigest {
			t.Fatalf("tool call digest %q, recomputed %q (%v)", call.CanonicalArgumentsDigest, digest, err)
		}
	})
}

type sseSeed struct {
	raw []byte
	cap uint64
}

func sseSeeds(f *testing.F) []sseSeed {
	seeds := []sseSeed{{raw: []byte("data: {\"id\":\"r\",\"model\":\"m\",\"created\":1,\"choices\":[{\"index\":0,\"delta\":{\"role\":\"assistant\",\"tool_calls\":[{\"index\":0,\"id\":\"c\",\"type\":\"function\",\"function\":{\"name\":\"read\",\"arguments\":\"{\\\"path\\\":\\\"a\\\"}\"}}]},\"finish_reason\":\"tool_calls\"}],\"usage\":{\"completion_tokens\":7}}\n\ndata: [DONE]\n\n"), cap: 4096}}
	dir := os.Getenv("TBOUND_FUZZ_SEEDS")
	if dir == "" {
		return seeds
	}
	paths, err := filepath.Glob(filepath.Join(dir, "sse", "*.sse"))
	if err != nil || len(paths) == 0 {
		f.Fatalf("no SSE seeds under %s: %v", dir, err)
	}
	for _, path := range paths {
		raw, err := os.ReadFile(path)
		if err != nil {
			f.Fatal(err)
		}
		limit := uint64(0)
		if text, err := os.ReadFile(strings.TrimSuffix(path, ".sse") + ".cap"); err == nil {
			limit, _ = strconv.ParseUint(strings.TrimSpace(string(text)), 10, 64)
		}
		seeds = append(seeds, sseSeed{raw: raw, cap: limit})
	}
	return seeds
}

// sseOracle is a second, deliberately simple reading of an SSE body: every data event decoded as generic JSON.
type sseOracle struct {
	err      error
	length   bool
	finish   string
	smuggled bool
	usage    []map[string]any
	parallel map[string]bool
	call     struct{ id, name, args string }
}

var integerLiteral = regexp.MustCompile(`^(0|[1-9][0-9]*)$`)

// completion is the owner's usable usage: exactly one usage object whose exact "completion_tokens" member is an
// integer literal.
func (o sseOracle) completion() (uint64, bool) {
	if len(o.usage) != 1 {
		return 0, false
	}
	number, ok := o.usage[0]["completion_tokens"].(json.Number)
	if !ok || !integerLiteral.MatchString(number.String()) {
		return 0, false
	}
	value, err := strconv.ParseUint(number.String(), 10, 64)
	return value, err == nil
}

func (o sseOracle) looseCap(limit uint64) bool {
	for _, usage := range o.usage {
		for key, value := range usage {
			number, ok := value.(json.Number)
			if !ok || !strings.EqualFold(key, "completion_tokens") {
				continue
			}
			if parsed, err := strconv.ParseFloat(number.String(), 64); err == nil && limit > 0 && parsed == float64(limit) {
				return true
			}
		}
	}
	return false
}

func oracleRead(raw []byte) sseOracle {
	o := sseOracle{parallel: map[string]bool{}}
	var events []string
	var data []string
	for _, line := range strings.Split(string(raw), "\n") {
		line = strings.TrimSuffix(line, "\r")
		switch {
		case line == "":
			if data != nil {
				events = append(events, strings.Join(data, "\n"))
				data = nil
			}
		case strings.HasPrefix(line, ":"):
		case strings.HasPrefix(line, "data:"):
			data = append(data, strings.TrimPrefix(strings.TrimPrefix(line, "data:"), " "))
		case line == "data":
			data = append(data, "")
		}
	}
	finished := false
	for _, event := range events {
		if event == "[DONE]" {
			continue
		}
		decoder := json.NewDecoder(strings.NewReader(event))
		decoder.UseNumber()
		var chunk map[string]any
		if err := decoder.Decode(&chunk); err != nil {
			o.err = err
			return o
		}
		if usage, ok := chunk["usage"].(map[string]any); ok {
			o.usage = append(o.usage, usage)
		}
		choices, _ := chunk["choices"].([]any)
		for _, rawChoice := range choices {
			choice, _ := rawChoice.(map[string]any)
			delta, _ := choice["delta"].(map[string]any)
			calls, _ := delta["tool_calls"].([]any)
			if finished && (len(calls) > 0 || delta["content"] != nil && delta["content"] != "") {
				o.smuggled = true
			}
			for _, rawCall := range calls {
				call, _ := rawCall.(map[string]any)
				index, _ := call["index"].(json.Number)
				if index.String() != "0" {
					o.parallel[index.String()] = true
					continue
				}
				if id, ok := call["id"].(string); ok {
					o.call.id = id
				}
				function, _ := call["function"].(map[string]any)
				if name, ok := function["name"].(string); ok {
					o.call.name += name
				}
				if args, ok := function["arguments"].(string); ok {
					o.call.args += args
				}
			}
			if native, ok := choice["native_finish_reason"].(string); ok && native == "length" {
				o.length = true
			}
			if finish, ok := choice["finish_reason"].(string); ok {
				o.length = o.length || finish == "length"
				if !finished {
					o.finish = finish
				}
				finished = true
			}
		}
	}
	return o
}
