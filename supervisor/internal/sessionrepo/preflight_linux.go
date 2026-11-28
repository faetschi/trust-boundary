//go:build linux

package sessionrepo

import (
	"bytes"
	"path"
	"strings"
	"unicode/utf8"

	"tbound/supervisor/internal/delta"
)

// ProductPreflight contains the same typed inputs used by the effect path. It grants no authority.
type ProductPreflight struct {
	Tool     string
	Path     string
	MaxBytes int64
	Content  []byte
	Edits    []Replacement
}

type PreflightRefusal struct {
	ArgumentDigest string `json:"typed_argument_digest"`
	Code           string `json:"code"`
	Hint           string `json:"hint"`
}

// CheckProductPreflight verifies the sealed generation under the Store lock without authorizing,
// reserving, or executing an effect. Historical generations are accepted for inert replay only.
func (s *Store) CheckProductPreflight(generationID, tree string, input ProductPreflight) (*PreflightRefusal, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if err := s.checkUsableLocked(); err != nil {
		return nil, err
	}
	g := s.generationByID(generationID)
	if g == nil || g.snapshot.TreeDigest != tree {
		return nil, ErrGenerationModified
	}
	if err := s.verifyGenerationLocked(g); err != nil {
		return nil, err
	}
	if err := validateRelativePath(input.Path); err != nil {
		return nil, err
	}
	var value any
	switch input.Tool {
	case "read":
		if input.MaxBytes <= 0 || input.MaxBytes > maxReadBytes {
			return nil, ErrOperationOutputLimit
		}
		value = struct {
			Path     string `json:"path"`
			MaxBytes int64  `json:"max_bytes"`
		}{input.Path, input.MaxBytes}
	case "write":
		if int64(len(input.Content)) > s.options.Limits.MaxFileBytes {
			return nil, ErrOperationOutputLimit
		}
		value = struct {
			Path          string `json:"path"`
			ContentDigest string `json:"content_digest"`
			ContentBytes  int    `json:"content_bytes"`
		}{input.Path, digestBytes(input.Content), len(input.Content)}
	case "edit":
		if len(input.Edits) == 0 || len(input.Edits) > maxEditReplacements {
			return nil, ErrInvalidEdit
		}
		for _, e := range input.Edits {
			if e.OldText == "" || !utf8.ValidString(e.OldText) || !utf8.ValidString(e.NewText) {
				return nil, ErrInvalidEdit
			}
		}
		value = struct {
			Path  string        `json:"path"`
			Edits []Replacement `json:"edits"`
		}{input.Path, input.Edits}
	default:
		return nil, ErrInvalidOptions
	}
	digest, err := argumentsDigest(value)
	if err != nil {
		return nil, err
	}
	refuse := func(code, hint string) (*PreflightRefusal, error) { return &PreflightRefusal{digest, code, hint}, nil }
	var target delta.ObjectState
	parentPath, parentExists := path.Dir(input.Path), !strings.Contains(input.Path, "/")
	for _, object := range g.snapshot.Manifest.Objects {
		switch object.Path {
		case input.Path:
			target = object.State
		case parentPath:
			parentExists = true
		}
		// The effect opens every ancestor as a directory without following links, so a non-directory one fails it.
		if strings.HasPrefix(input.Path, object.Path+"/") && object.State.Type != delta.ObjectDirectory {
			return refuse("target_not_directory", "Choose a path whose parent is a directory.")
		}
	}
	switch {
	case !target.Exists && input.Tool == "read":
		return refuse("read_missing", "Check the path and read an existing file.")
	case !target.Exists && input.Tool == "edit":
		return refuse("edit_target_missing", "Check the path and edit an existing file.")
	case !target.Exists && !parentExists:
		return refuse("target_parent_missing", "Write into an existing directory.")
	case !target.Exists:
		return nil, nil
	case target.Type != delta.ObjectRegular:
		return refuse("target_not_regular", "Choose a regular file path.")
	case input.Tool == "read":
		parent, leaf, err := openParent(g.root, input.Path)
		if err != nil {
			return nil, err
		}
		info, _, err := targetIdentity(parent, leaf)
		_ = parent.Close()
		if err != nil || info.Size <= input.MaxBytes {
			return nil, err
		}
		if err := s.verifyGenerationLocked(g); err != nil {
			return nil, err
		}
		return refuse("target_too_large", "Choose a smaller file; this one is over the read limit.")
	case input.Tool != "edit":
		return nil, nil
	}
	original, _, err := readRegularAt(g.root, input.Path, s.options.Limits.MaxFileBytes)
	if err != nil {
		return nil, err
	}
	if err := s.verifyGenerationLocked(g); err != nil {
		return nil, err
	}
	for _, edit := range input.Edits {
		needle := []byte(edit.OldText)
		first := bytes.Index(original, needle)
		if first < 0 {
			return refuse("edit_old_text_absent", "Read the file and use old text that occurs exactly once.")
		}
		if bytes.Index(original[first+len(needle):], needle) >= 0 {
			return refuse("edit_old_text_ambiguous", "Include more surrounding text so the old text occurs exactly once.")
		}
	}
	if _, err := applyReplacements(original, input.Edits); err != nil {
		return refuse("edit_overlap", "Use replacements that do not overlap.")
	}
	return nil, nil
}
