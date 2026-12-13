package main

import (
	"encoding/json"
	"io"
	"os"
	"path/filepath"
	"strings"
	"time"
)

const claudeRefresh = time.Minute

type claudeState struct {
	settingsReadable bool
	transcripts      int
	transcriptsBytes int64
}

type claudeCollector struct {
	dir     string
	every   int
	samples int
	state   claudeState
	scan    time.Duration
}

func newClaudeCollector(dir string, interval time.Duration) *claudeCollector {
	return &claudeCollector{dir: dir, every: scanEvery(interval)}
}

func scanEvery(interval time.Duration) int {
	if interval <= 0 {
		return 1
	}
	return max(1, int((claudeRefresh+interval/2)/interval))
}

func readClaude(dir string) claudeState {
	count, size := countTranscripts(filepath.Join(dir, "projects"))
	return claudeState{
		settingsReadable: settingsReadable(filepath.Join(dir, "settings.json")),
		transcripts:      count,
		transcriptsBytes: size,
	}
}

func (c *claudeCollector) refresh() {
	due := c.samples%c.every == 0
	c.samples++
	if !due {
		return
	}
	began := time.Now()
	c.state = readClaude(c.dir)
	c.scan = time.Since(began)
}

func settingsReadable(path string) bool {
	data, err := os.ReadFile(path)
	return err == nil && json.Valid(data)
}

func countTranscripts(projects string) (count int, size int64) {
	entries, err := os.ReadDir(projects)
	if err != nil {
		return 0, 0
	}
	for _, project := range entries {
		files, err := os.ReadDir(filepath.Join(projects, project.Name()))
		if err != nil {
			continue
		}
		for _, f := range files {
			if !f.Type().IsRegular() || !strings.HasSuffix(f.Name(), ".jsonl") {
				continue
			}
			info, err := f.Info()
			if err != nil {
				continue
			}
			count++
			size += info.Size()
		}
	}
	return count, size
}

func (c *claudeCollector) write(w io.Writer) {
	readable := 0.0
	if c.state.settingsReadable {
		readable = 1
	}
	writeScalar(w, "claude_settings_readable", "gauge", "1 if ~/.claude/settings.json resolves, is readable and parses as JSON.", readable)
	writeScalar(w, "claude_transcripts", "gauge", "Main Claude Code session transcripts, ~/.claude/projects/*/*.jsonl.", float64(c.state.transcripts))
	writeScalar(w, "claude_transcripts_bytes", "gauge", "Total size of the main session transcripts.", float64(c.state.transcriptsBytes))
	writeScalar(w, "claude_scan_duration_seconds", "gauge", "Time spent on the last ~/.claude scan.", c.scan.Seconds())
}
