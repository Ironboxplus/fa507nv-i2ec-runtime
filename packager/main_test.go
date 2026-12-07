package main

import (
	"archive/zip"
	"bytes"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func buildTestZip(t *testing.T, files map[string]string) []byte {
	t.Helper()
	var buf bytes.Buffer
	zw := zip.NewWriter(&buf)
	for name, content := range files {
		w, err := zw.Create(name)
		if err != nil {
			t.Fatal(err)
		}
		if _, err := w.Write([]byte(content)); err != nil {
			t.Fatal(err)
		}
	}
	if err := zw.Close(); err != nil {
		t.Fatal(err)
	}
	return buf.Bytes()
}

func TestEnsureExtractedCachesAndCleansStale(t *testing.T) {
	root := t.TempDir()
	stale := filepath.Join(root, "old-00000000")
	if err := os.MkdirAll(stale, 0o755); err != nil {
		t.Fatal(err)
	}

	z := buildTestZip(t, map[string]string{
		"fa507nv_charge_ui.exe":             "ui-bin",
		"service/fa507nv_power_service.exe": "svc-bin",
	})

	dir1, err := ensureExtracted(root, "abc1234", z)
	if err != nil {
		t.Fatalf("first extract failed: %v", err)
	}
	if b, err := os.ReadFile(filepath.Join(dir1, "service", "fa507nv_power_service.exe")); err != nil || string(b) != "svc-bin" {
		t.Fatalf("unexpected service file: %q %v", string(b), err)
	}
	if _, err := os.Stat(stale); !os.IsNotExist(err) {
		t.Fatalf("expected stale cache directory to be pruned")
	}

	// Second call hits .ready cache cleanly
	dir2, err := ensureExtracted(root, "abc1234", z)
	if err != nil || dir2 != dir1 {
		t.Fatalf("cache hit failed: dir1=%s dir2=%s err=%v", dir1, dir2, err)
	}
}

func TestExtractZipRejectsZipSlip(t *testing.T) {
	z := buildTestZip(t, map[string]string{
		"../evil.txt": "nope",
	})
	err := extractZip(z, t.TempDir())
	if err == nil || !strings.Contains(err.Error(), "unsafe zip entry") {
		t.Fatalf("expected zip-slip rejection, got: %v", err)
	}
}
