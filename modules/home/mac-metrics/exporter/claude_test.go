package main

import (
	"bytes"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func writeFile(t *testing.T, path, content string) {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, []byte(content), 0o644); err != nil {
		t.Fatal(err)
	}
}

func symlink(t *testing.T, target, link string) {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(link), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink(target, link); err != nil {
		t.Fatal(err)
	}
}

func TestReadClaude(t *testing.T) {
	tests := []struct {
		name  string
		setup func(t *testing.T, dir string)
		want  claudeState
	}{
		{
			name: "normal",
			setup: func(t *testing.T, dir string) {
				writeFile(t, filepath.Join(dir, "settings.json"), `{"cleanupPeriodDays": 100000}`)
				writeFile(t, filepath.Join(dir, "projects", "-Users-a", "1.jsonl"), "12345")
				writeFile(t, filepath.Join(dir, "projects", "-Users-a", "2.jsonl"), "123")
				writeFile(t, filepath.Join(dir, "projects", "-Users-b", "3.jsonl"), "1234567890")
				writeFile(t, filepath.Join(dir, "projects", "-Users-a", "1", "subagents", "agent-x.jsonl"), "deeper")
				writeFile(t, filepath.Join(dir, "projects", "-Users-a", "notes.txt"), "not a transcript")
				writeFile(t, filepath.Join(dir, "projects", "top.jsonl"), "outside a project")
				if err := os.MkdirAll(filepath.Join(dir, "projects", "-Users-b", "dir.jsonl"), 0o755); err != nil {
					t.Fatal(err)
				}
			},
			want: claudeState{settingsReadable: true, transcripts: 3, transcriptsBytes: 18},
		},
		{
			name: "settings symlink to a valid file",
			setup: func(t *testing.T, dir string) {
				target := filepath.Join(t.TempDir(), "settings.json")
				writeFile(t, target, `{}`)
				symlink(t, target, filepath.Join(dir, "settings.json"))
				writeFile(t, filepath.Join(dir, "projects", "-Users-a", "1.jsonl"), "1")
			},
			want: claudeState{settingsReadable: true, transcripts: 1, transcriptsBytes: 1},
		},
		{
			name: "dangling settings symlink",
			setup: func(t *testing.T, dir string) {
				symlink(t, filepath.Join(dir, "deleted.json"), filepath.Join(dir, "settings.json"))
				writeFile(t, filepath.Join(dir, "projects", "-Users-a", "1.jsonl"), "1")
			},
			want: claudeState{settingsReadable: false, transcripts: 1, transcriptsBytes: 1},
		},
		{
			name: "invalid settings JSON",
			setup: func(t *testing.T, dir string) {
				writeFile(t, filepath.Join(dir, "settings.json"), `{"cleanupPeriodDays": `)
			},
			want: claudeState{settingsReadable: false},
		},
		{
			name: "empty settings file",
			setup: func(t *testing.T, dir string) {
				writeFile(t, filepath.Join(dir, "settings.json"), "")
			},
			want: claudeState{settingsReadable: false},
		},
		{
			name: "missing projects dir",
			setup: func(t *testing.T, dir string) {
				writeFile(t, filepath.Join(dir, "settings.json"), `{}`)
			},
			want: claudeState{settingsReadable: true},
		},
		{
			name: "projects is a file",
			setup: func(t *testing.T, dir string) {
				writeFile(t, filepath.Join(dir, "settings.json"), `{}`)
				writeFile(t, filepath.Join(dir, "projects"), "")
			},
			want: claudeState{settingsReadable: true},
		},
		{
			name:  "missing claude dir",
			setup: func(t *testing.T, dir string) {},
			want:  claudeState{},
		},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			dir := filepath.Join(t.TempDir(), ".claude")
			tt.setup(t, dir)
			if got := readClaude(dir); got != tt.want {
				t.Errorf("readClaude() = %+v, want %+v", got, tt.want)
			}
		})
	}
}

func TestCollectorSchedule(t *testing.T) {
	tests := []struct {
		interval time.Duration
		want     string
	}{
		{15 * time.Second, "[0 4 8]"},
		{20 * time.Second, "[0 3 6]"},
		{25 * time.Second, "[0 2 4 6 8]"},
		{time.Minute, "[0 1 2 3 4 5 6 7 8]"},
		{5 * time.Minute, "[0 1 2 3 4 5 6 7 8]"},
		{0, "[0 1 2 3 4 5 6 7 8]"},
	}
	for _, tt := range tests {
		t.Run(tt.interval.String(), func(t *testing.T) {
			dir := filepath.Join(t.TempDir(), ".claude")
			c := newClaudeCollector(dir, tt.interval)
			var scanned []int
			for sample := range 9 {
				writeFile(t, filepath.Join(dir, "projects", "-Users-a", fmt.Sprintf("%d.jsonl", sample)), "1")
				c.refresh()
				if c.state.transcripts == sample+1 {
					scanned = append(scanned, sample)
				}
			}
			if got := fmt.Sprint(scanned); got != tt.want {
				t.Errorf("scanned on samples %s, want %s", got, tt.want)
			}
		})
	}
}

func TestUnreadableSettings(t *testing.T) {
	if os.Geteuid() == 0 {
		t.Skip("root reads files regardless of mode")
	}
	path := filepath.Join(t.TempDir(), "settings.json")
	writeFile(t, path, `{}`)
	if err := os.Chmod(path, 0); err != nil {
		t.Fatal(err)
	}
	if settingsReadable(path) {
		t.Error("settingsReadable() = true for a file without read permission")
	}
}

func TestCollectorWrite(t *testing.T) {
	var buf bytes.Buffer
	(&claudeCollector{state: claudeState{settingsReadable: true, transcripts: 5856, transcriptsBytes: 11083734536}, scan: 42 * time.Millisecond}).write(&buf)
	(&claudeCollector{}).write(&buf)
	got := buf.String()
	for _, line := range []string{
		"# TYPE claude_settings_readable gauge\nclaude_settings_readable 1\n",
		"# TYPE claude_transcripts gauge\nclaude_transcripts 5856\n",
		"# TYPE claude_transcripts_bytes gauge\nclaude_transcripts_bytes 1.1083734536e+10\n",
		"# TYPE claude_scan_duration_seconds gauge\nclaude_scan_duration_seconds 0.042\n",
		"claude_settings_readable 0\n",
		"claude_transcripts 0\n",
		"claude_transcripts_bytes 0\n",
	} {
		if !strings.Contains(got, line) {
			t.Errorf("output lacks %q:\n%s", line, got)
		}
	}
}
