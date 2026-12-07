package main

import (
	"archive/zip"
	"bytes"
	"crypto/sha256"
	_ "embed"
	"encoding/hex"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
)

//go:embed payload/payload.zip
var embeddedZip []byte

//go:embed payload/build_id.txt
var embeddedBuildID string

func sanitizeTag(s string) string {
	s = strings.TrimSpace(s)
	var b strings.Builder
	for _, r := range s {
		if (r >= 'a' && r <= 'z') || (r >= 'A' && r <= 'Z') || (r >= '0' && r <= '9') || r == '-' || r == '_' || r == '.' {
			b.WriteRune(r)
		}
	}
	if b.Len() == 0 {
		return "dev"
	}
	return b.String()
}

func payloadDigest(data []byte) string {
	sum := sha256.Sum256(data)
	return hex.EncodeToString(sum[:8])
}

func extractZip(data []byte, destDir string) error {
	zr, err := zip.NewReader(bytes.NewReader(data), int64(len(data)))
	if err != nil {
		return fmt.Errorf("invalid embedded archive: %w", err)
	}
	cleanDest := filepath.Clean(destDir)
	prefix := cleanDest + string(os.PathSeparator)

	for _, f := range zr.File {
		rel := filepath.Clean(strings.ReplaceAll(f.Name, "\\", "/"))
		if rel == "." || rel == "" {
			continue
		}
		target := filepath.Join(cleanDest, rel)
		if !strings.HasPrefix(target, prefix) {
			return fmt.Errorf("unsafe zip entry path: %s", f.Name)
		}
		if f.FileInfo().IsDir() {
			if err := os.MkdirAll(target, 0o755); err != nil {
				return err
			}
			continue
		}
		if err := os.MkdirAll(filepath.Dir(target), 0o755); err != nil {
			return err
		}
		rc, err := f.Open()
		if err != nil {
			return err
		}
		out, err := os.OpenFile(target, os.O_CREATE|os.O_WRONLY|os.O_TRUNC, 0o755)
		if err != nil {
			_ = rc.Close()
			return err
		}
		_, copyErr := io.Copy(out, rc)
		closeErr := out.Close()
		_ = rc.Close()
		if copyErr != nil {
			return copyErr
		}
		if closeErr != nil {
			return closeErr
		}
	}
	return nil
}

func ensureExtracted(runtimeRoot, buildID string, zipBytes []byte) (string, error) {
	tag := sanitizeTag(buildID) + "-" + payloadDigest(zipBytes)
	targetDir := filepath.Join(runtimeRoot, tag)
	sentinel := filepath.Join(targetDir, ".ready")
	if b, err := os.ReadFile(sentinel); err == nil && strings.TrimSpace(string(b)) == tag {
		return targetDir, nil
	}

	if err := os.MkdirAll(runtimeRoot, 0o755); err != nil {
		return "", err
	}
	tmpDir := fmt.Sprintf("%s.tmp-%d", targetDir, os.Getpid())
	_ = os.RemoveAll(tmpDir)
	if err := os.MkdirAll(tmpDir, 0o755); err != nil {
		return "", err
	}
	if err := extractZip(zipBytes, tmpDir); err != nil {
		_ = os.RemoveAll(tmpDir)
		return "", err
	}
	if err := os.WriteFile(filepath.Join(tmpDir, ".ready"), []byte(tag), 0o644); err != nil {
		_ = os.RemoveAll(tmpDir)
		return "", err
	}
	if err := os.Rename(tmpDir, targetDir); err != nil {
		// Another instance may have extracted concurrently
		if b, err2 := os.ReadFile(sentinel); err2 == nil && strings.TrimSpace(string(b)) == tag {
			_ = os.RemoveAll(tmpDir)
			return targetDir, nil
		}
		_ = os.RemoveAll(targetDir)
		if err3 := os.Rename(tmpDir, targetDir); err3 != nil {
			_ = os.RemoveAll(tmpDir)
			return "", err3
		}
	}

	// Best-effort cleanup of older cached versions
	if entries, err := os.ReadDir(runtimeRoot); err == nil {
		for _, e := range entries {
			if e.IsDir() && e.Name() != tag && !strings.HasPrefix(e.Name(), tag+".tmp-") {
				_ = os.RemoveAll(filepath.Join(runtimeRoot, e.Name()))
			}
		}
	}
	return targetDir, nil
}

func defaultRuntimeRoot() string {
	if base := os.Getenv("LOCALAPPDATA"); base != "" {
		return filepath.Join(base, "FA507NVPowerConsole", "runtime")
	}
	if dir, err := os.UserCacheDir(); err == nil && dir != "" {
		return filepath.Join(dir, "FA507NVPowerConsole", "runtime")
	}
	return filepath.Join(os.TempDir(), "FA507NVPowerConsole", "runtime")
}

func main() {
	dir, err := ensureExtracted(defaultRuntimeRoot(), embeddedBuildID, embeddedZip)
	if err != nil {
		showErrorDialog("FA507NV Power Console", fmt.Sprintf("解压内置运行环境失败：\n%v", err))
		os.Exit(1)
	}

	args := os.Args[1:]
	// Optional CLI passthrough: `FA507NV-Power-Console.exe --service install`
	if len(args) > 0 && args[0] == "--service" {
		svcExe := filepath.Join(dir, "service", "fa507nv_power_service.exe")
		cmd := exec.Command(svcExe, args[1:]...)
		cmd.Dir = filepath.Dir(svcExe)
		cmd.Stdout = os.Stdout
		cmd.Stderr = os.Stderr
		if err := cmd.Run(); err != nil {
			showErrorDialog("FA507NV Power Service", fmt.Sprintf("服务命令执行失败：\n%v", err))
			os.Exit(1)
		}
		return
	}

	uiExe := filepath.Join(dir, "fa507nv_charge_ui.exe")
	cmd := exec.Command(uiExe, args...)
	cmd.Dir = dir
	if err := cmd.Start(); err != nil {
		showErrorDialog("FA507NV Power Console", fmt.Sprintf("启动 Flutter 桌面端失败：\n%v", err))
		os.Exit(1)
	}
}
