//go:build linux && fuzz

package main

import (
	"bytes"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"math/big"
	"os"
	"path"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
	"unicode/utf8"

	"tbound/supervisor/internal/broker/protocol"
	"tbound/supervisor/internal/sessionrepo"
	"tbound/supervisor/internal/trialfix"
)

// The durable fuzz targets read seeds from TBOUND_FUZZ_SEEDS=<dir> (scripts/fuzz-seeds.py): args/<tool>.<sha>.json
// and text/<sha>.txt. None of them runs an executor, a Store or a command; they call the pure decoders only.

var fuzzTools = []string{"read", "write", "edit", "bash"}

// FuzzDurableArguments checks the durable argument decoders: every error is a no-effect refusal, and an accepted
// call names a Store path that denotes the file the model named, with the same text the registered schema saw.
func FuzzDurableArguments(f *testing.F) {
	for index := range fuzzTools {
		f.Add(uint8(index), []byte(`{"path":"/work/a/../b.txt","content":"x"}`))
	}
	for _, seed := range fuzzSeedFiles(f, "args", "*.json") {
		tool := strings.SplitN(filepath.Base(seed.name), ".", 2)[0]
		for index, candidate := range fuzzTools {
			if candidate == tool {
				f.Add(uint8(index), seed.data)
			}
		}
	}
	f.Fuzz(func(t *testing.T, toolIndex uint8, raw []byte) {
		tool := fuzzTools[int(toolIndex)%len(fuzzTools)]
		storePath, decoded, err := fuzzDecodeArguments(tool, raw)
		refusal := durableArgumentRefusal(tool, raw)
		var noEffect *protocol.NoEffectError
		if (err != nil) != (refusal != nil) || err != nil && !errors.As(err, &noEffect) {
			t.Fatalf("decoder error %v but refusal %v", err, refusal)
		}
		if err != nil {
			return
		}
		if _, canonicalErr := protocol.CanonicalArguments(tool, raw); canonicalErr != nil {
			return // the capture refuses this call before any decoder sees it
		}
		var object map[string]any
		if err := json.Unmarshal(raw, &object); err != nil {
			t.Fatalf("decoder accepted arguments that are not a JSON object: %v", err)
		}
		if tool == "bash" {
			if decoded["command"] != object["command"] {
				t.Fatalf("command %q, schema saw %q", decoded["command"], object["command"])
			}
			return
		}
		requireDenotes(t, object["path"].(string), storePath)
		switch tool {
		case "write":
			if decoded["content"] != object["content"] {
				t.Fatal("write content differs from the schema's content")
			}
		case "edit":
			edits := object["edits"].([]any)
			if len(decoded) != 2*len(edits) {
				t.Fatalf("%d edits, schema saw %d", len(decoded), len(edits))
			}
			for index, rawEdit := range edits {
				edit := rawEdit.(map[string]any)
				if decoded[fmt.Sprintf("old%d", index)] != edit["oldText"] || decoded[fmt.Sprintf("new%d", index)] != edit["newText"] {
					t.Fatalf("edit %d differs from the schema's edit", index)
				}
			}
		}
	})
}

func fuzzDecodeArguments(tool string, raw []byte) (string, map[string]any, error) {
	decoded := map[string]any{}
	switch tool {
	case "write":
		storePath, content, err := durableWriteArguments(raw)
		decoded["content"] = string(content)
		return storePath, decoded, err
	case "edit":
		storePath, edits, err := durableEditArguments(raw)
		for index, edit := range edits {
			decoded[fmt.Sprintf("old%d", index)], decoded[fmt.Sprintf("new%d", index)] = edit.OldText, edit.NewText
		}
		return storePath, decoded, err
	case "bash":
		command, err := durableBashArguments(raw)
		decoded["command"] = command
		if err == nil && !sessionrepo.ValidCommandArgument(command) {
			return "", nil, errors.New("accepted command fails the Store's command bound")
		}
		return "", decoded, err
	default:
		storePath, _, err := durableReadArguments(raw)
		return storePath, decoded, err
	}
}

// requireDenotes checks that storePath, under the workspace, is the file modelPath names under the root it is
// relative to, and that it is in the Store's path grammar.
func requireDenotes(t *testing.T, modelPath, storePath string) {
	t.Helper()
	if storePath == "" || strings.HasPrefix(storePath, "/") || path.Clean(storePath) != storePath ||
		storePath == ".." || strings.HasPrefix(storePath, "../") || strings.Contains(storePath, "/../") {
		t.Fatalf("store path %q is not a clean relative path", storePath)
	}
	if sessionrepo.ValidateOutputScopePaths([]string{storePath}) != nil {
		t.Fatalf("store path %q is outside the Store grammar", storePath)
	}
	for _, segment := range strings.Split(storePath, "/") {
		if len(segment) > trialfix.MaxNameBytes {
			t.Fatalf("store path segment of %d bytes", len(segment))
		}
	}
	root := durableWorkspaceRoots[0]
	named := path.Join(root, modelPath)
	if strings.HasPrefix(modelPath, "/") {
		root, named = "", path.Clean(modelPath)
		for _, candidate := range durableWorkspaceRoots {
			if strings.HasPrefix(named+"/", candidate+"/") && root == "" {
				root = candidate
			}
		}
		if root == "" {
			t.Fatalf("absolute path %q outside every workspace root was accepted as %q", modelPath, storePath)
		}
	}
	if path.Join(root, storePath) != named {
		t.Fatalf("model path %q names %q, the Store path %q names %q", modelPath, named, storePath, path.Join(root, storePath))
	}
}

// FuzzDurableRead checks durableDecodeUTF8 against the Unicode maximal-subpart rule and the durable read window
// against a line-by-line port of pi-coding-agent 0.87.1 read.js:94-147 and truncate.js truncateHead.
func FuzzDurableRead(f *testing.F) {
	for _, seed := range [][]byte{{0xE2, 0x82}, {0xF0, 0x9F, 0x98}, {0xED, 0xA0, 0x80}, {0xC0, 0xAF}, {0xF4, 0x90, 0x80, 0x80},
		[]byte("a\r\nb\n"), []byte("\n"), {}} {
		f.Add(seed, uint32(0), uint32(0), uint16(0))
	}
	for _, seed := range fuzzSeedFiles(f, "text", "*.txt") {
		f.Add(seed.data, uint32(0), uint32(0), uint16(0))
		f.Add(seed.data, uint32(3), uint32(5), uint16(0))
		f.Add(seed.data, uint32(0), uint32(0), uint16(2048))
	}
	f.Fuzz(func(t *testing.T, content []byte, offset, limit uint32, repeat uint16) {
		if len(content)*(int(repeat%4096)+1) > durableReadMaxBytes {
			return
		}
		content = bytes.Repeat(content, int(repeat%4096)+1)
		decoded := durableDecodeUTF8(content)
		if want := maximalSubpartDecode(content); !bytes.Equal(decoded, want) {
			t.Fatalf("decode %x = %x, maximal subpart rule %x", content, decoded, want)
		}
		window := durableReadWindow{offset: int(offset % 5000), limit: int(limit % 5000), path: "a.txt"}
		want, outOfRange := piRead(string(decoded), window.offset, window.limit, window.path)
		got := window.apply(decoded)
		if outOfRange {
			if len(got) != 0 {
				t.Fatal("an offset past the last line is not the documented empty success")
			}
			return
		}
		if string(got) != want {
			t.Fatalf("window %+v of %d bytes:\n got %q\nwant %q", window, len(decoded), clip(got), clip([]byte(want)))
		}
	})
}

// FuzzCommandStream checks the released bash stream tails: valid UTF-8, the documented bounds, and a suffix of the
// whole decoded stream.
func FuzzCommandStream(f *testing.F) {
	for _, seed := range fuzzSeedFiles(f, "text", "*.txt") {
		f.Add(seed.data, uint16(0))
	}
	f.Add([]byte{0xE2, 0x82, 0xAC, 0xFF}, uint16(3))
	f.Fuzz(func(t *testing.T, stream []byte, limit uint16) {
		text, rawBytes, truncated := durableCommandStreamProjection(stream)
		whole := strings.ToValidUTF8(string(stream), "�")
		if rawBytes != len(stream) || truncated != (len(stream) > durableCommandStreamReleaseBytes) || !utf8.ValidString(text) {
			t.Fatalf("projection bytes %d truncated %v valid %v", rawBytes, truncated, utf8.ValidString(text))
		}
		if !truncated && text != whole {
			t.Fatal("an untruncated projection differs from the decoded stream")
		}
		if truncated && !strings.HasSuffix(whole, strings.TrimPrefix(text, "�")) {
			t.Fatal("a truncated projection is not a tail of the decoded stream")
		}
		if limit == 0 {
			return
		}
		bounded, cut := boundedCommandText(stream, int(limit))
		if len(bounded) > int(limit) || !utf8.ValidString(bounded) || !strings.HasSuffix(whole, bounded) || cut != (len(whole) > int(limit)) {
			t.Fatalf("bounded text of %d bytes under limit %d, cut %v", len(bounded), limit, cut)
		}
	})
}

// maximalSubpartDecode replaces each maximal subpart of an ill-formed sequence with one U+FFFD (Unicode 16.0
// section 3.9, Table 3-7 well-formed sequences).
func maximalSubpartDecode(content []byte) []byte {
	type span struct{ lo, hi byte }
	rows := [][]span{
		{{0x00, 0x7F}},
		{{0xC2, 0xDF}, {0x80, 0xBF}},
		{{0xE0, 0xE0}, {0xA0, 0xBF}, {0x80, 0xBF}},
		{{0xE1, 0xEC}, {0x80, 0xBF}, {0x80, 0xBF}},
		{{0xED, 0xED}, {0x80, 0x9F}, {0x80, 0xBF}},
		{{0xEE, 0xEF}, {0x80, 0xBF}, {0x80, 0xBF}},
		{{0xF0, 0xF0}, {0x90, 0xBF}, {0x80, 0xBF}, {0x80, 0xBF}},
		{{0xF1, 0xF3}, {0x80, 0xBF}, {0x80, 0xBF}, {0x80, 0xBF}},
		{{0xF4, 0xF4}, {0x80, 0x8F}, {0x80, 0xBF}, {0x80, 0xBF}},
	}
	var out []byte
	for i := 0; i < len(content); {
		var row []span
		for _, candidate := range rows {
			if content[i] >= candidate[0].lo && content[i] <= candidate[0].hi {
				row = candidate
			}
		}
		if row == nil {
			out, i = append(out, "�"...), i+1
			continue
		}
		matched := 1
		for matched < len(row) && i+matched < len(content) && content[i+matched] >= row[matched].lo && content[i+matched] <= row[matched].hi {
			matched++
		}
		if matched == len(row) {
			out = append(out, content[i:i+matched]...)
		} else {
			out = append(out, "�"...)
		}
		i += matched
	}
	if out == nil {
		return content[:0:0]
	}
	return out
}

// piRead ports read.js:94-147 for a text file: offset and limit 0 mean absent. outOfRange is read.js's
// "Offset ... is beyond end of file" error.
func piRead(text string, offset, limit int, filePath string) (output string, outOfRange bool) {
	const maxLines, maxBytes = 2000, 50 * 1024
	allLines := strings.Split(text, "\n")
	startLine := 0
	if offset != 0 {
		startLine = max(0, offset-1)
	}
	startLineDisplay := startLine + 1
	if startLine >= len(allLines) {
		return "", true
	}
	var selected string
	userLimitedLines := -1
	if limit != 0 {
		endLine := min(startLine+limit, len(allLines))
		selected = strings.Join(allLines[startLine:endLine], "\n")
		userLimitedLines = endLine - startLine
	} else {
		selected = strings.Join(allLines[startLine:], "\n")
	}
	// truncateHead
	var lines []string
	if selected != "" {
		lines = strings.Split(selected, "\n")
		if strings.HasSuffix(selected, "\n") {
			lines = lines[:len(lines)-1]
		}
	}
	if len(lines) <= maxLines && len(selected) <= maxBytes {
		if userLimitedLines >= 0 && startLine+userLimitedLines < len(allLines) {
			remaining := len(allLines) - (startLine + userLimitedLines)
			return fmt.Sprintf("%s\n\n[%d more lines in file. Use offset=%d to continue.]", selected, remaining, startLine+userLimitedLines+1), false
		}
		return selected, false
	}
	if len(lines[0]) > maxBytes {
		return fmt.Sprintf("[Line %d is %s, exceeds %s limit. Use bash: sed -n '%dp' %s | head -c %d]", startLineDisplay,
			jsFormatSize(len(allLines[startLine])), jsFormatSize(maxBytes), startLineDisplay, filePath, maxBytes), false
	}
	var kept []string
	count, truncatedBy := 0, "lines"
	for i := 0; i < len(lines) && i < maxLines; i++ {
		lineBytes := len(lines[i])
		if i > 0 {
			lineBytes++
		}
		if count+lineBytes > maxBytes {
			truncatedBy = "bytes"
			break
		}
		kept = append(kept, lines[i])
		count += lineBytes
	}
	if len(kept) >= maxLines && count <= maxBytes {
		truncatedBy = "lines"
	}
	endLineDisplay := startLineDisplay + len(kept) - 1
	output = strings.Join(kept, "\n")
	if truncatedBy == "lines" {
		return output + fmt.Sprintf("\n\n[Showing lines %d-%d of %d. Use offset=%d to continue.]", startLineDisplay, endLineDisplay,
			len(allLines), endLineDisplay+1), false
	}
	return output + fmt.Sprintf("\n\n[Showing lines %d-%d of %d (%s limit). Use offset=%d to continue.]", startLineDisplay,
		endLineDisplay, len(allLines), jsFormatSize(maxBytes), endLineDisplay+1), false
}

// jsFormatSize is truncate.js formatSize with Number.prototype.toFixed(1): of two equally near n, the larger.
func jsFormatSize(size int) string {
	if size < 1024 {
		return fmt.Sprintf("%dB", size)
	}
	unit, suffix := int64(1024), "KB"
	if size >= 1024*1024 {
		unit, suffix = 1024*1024, "MB"
	}
	tenths := new(big.Rat).SetFrac64(int64(size)*10, unit)
	tenths.Add(tenths, big.NewRat(1, 2))
	n := new(big.Int).Quo(tenths.Num(), tenths.Denom()).Int64()
	return fmt.Sprintf("%d.%d%s", n/10, n%10, suffix)
}

func clip(value []byte) []byte {
	if len(value) > 300 {
		return append(append(append([]byte{}, value[:150]...), "…"...), value[len(value)-150:]...)
	}
	return value
}

type fuzzSeed struct {
	name string
	data []byte
}

func fuzzSeedFiles(f *testing.F, sub, pattern string) []fuzzSeed {
	dir := os.Getenv("TBOUND_FUZZ_SEEDS")
	if dir == "" {
		return nil
	}
	paths, err := filepath.Glob(filepath.Join(dir, sub, pattern))
	if err != nil || len(paths) == 0 {
		f.Fatalf("no %s seeds under %s: %v", sub, dir, err)
	}
	seeds := make([]fuzzSeed, 0, len(paths))
	for _, seedPath := range paths {
		data, err := os.ReadFile(seedPath)
		if err != nil {
			f.Fatal(err)
		}
		seeds = append(seeds, fuzzSeed{name: seedPath, data: data})
	}
	return seeds
}

// TestNodeVectors compares durableDecodeUTF8 and piFormatSize with Node's own output, from
// scripts/fuzz-node-vectors.mjs: TBOUND_NODE_VECTORS=<dir> holding utf8.txt and formatsize.txt.
func TestNodeVectors(t *testing.T) {
	dir := os.Getenv("TBOUND_NODE_VECTORS")
	if dir == "" {
		t.Skip("TBOUND_NODE_VECTORS is not set")
	}
	utf8Vectors, err := os.ReadFile(filepath.Join(dir, "utf8.txt"))
	if err != nil {
		t.Fatal(err)
	}
	checked := 0
	for _, line := range strings.Split(strings.TrimSpace(string(utf8Vectors)), "\n") {
		input, output, _ := strings.Cut(line, " ")
		in, errIn := hex.DecodeString(input)
		want, errOut := hex.DecodeString(output)
		if errIn != nil || errOut != nil {
			t.Fatalf("bad vector %q", line)
		}
		if got := durableDecodeUTF8(in); !bytes.Equal(got, want) {
			t.Errorf("decode %x = %x, Node %x", in, got, want)
		}
		if got := maximalSubpartDecode(in); !bytes.Equal(got, want) {
			t.Errorf("maximal subpart oracle %x = %x, Node %x", in, got, want)
		}
		checked++
	}
	sizes, err := os.ReadFile(filepath.Join(dir, "formatsize.txt"))
	if err != nil {
		t.Fatal(err)
	}
	for _, line := range strings.Split(strings.TrimSpace(string(sizes)), "\n") {
		size, want, _ := strings.Cut(line, " ")
		n, err := strconv.Atoi(size)
		if err != nil {
			t.Fatalf("bad vector %q", line)
		}
		if got := piFormatSize(n); got != want {
			t.Errorf("piFormatSize(%d) = %q, Node %q", n, got, want)
		}
		if got := jsFormatSize(n); got != want {
			t.Errorf("jsFormatSize oracle (%d) = %q, Node %q", n, got, want)
		}
		checked++
	}
	t.Logf("%d Node vectors agree", checked)
}
