//go:build windows

package main

import (
	"context"
	"errors"
	"fmt"
	"io"
	"log"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"time"

	"golang.org/x/sys/windows/svc"
	"golang.org/x/sys/windows/svc/mgr"
)

const (
	WinServiceName        = "FA507NVPowerService"
	WinServiceDisplayName = "FA507NV USB-C Power Service"
	WinServiceDescription = "Zero-flash IT5570 Depth-2 I2EC + ISL9238C runtime hotfix service for ASUS TUF FA507NV (127.0.0.1:18787)"
)

type WinServiceInfo struct {
	ServiceName string `json:"service_name"`
	DisplayName string `json:"display_name"`
	Installed   bool   `json:"installed"`
	Running     bool   `json:"running"`
	State       string `json:"state"`
	StartType   string `json:"start_type"`
	BinPath     string `json:"bin_path"`
	InstallDir  string `json:"install_dir"`
}

func DefaultInstallDir() string {
	pd := os.Getenv("ProgramData")
	if pd == "" {
		pd = `C:\ProgramData`
	}
	return filepath.Join(pd, "FA507NVPowerConsole")
}

func DefaultInstalledExePath() string {
	return filepath.Join(DefaultInstallDir(), "fa507nv_power_service.exe")
}

func DefaultConfigPath() string {
	return filepath.Join(DefaultInstallDir(), "config.json")
}

func serviceStateName(st svc.State) string {
	switch st {
	case svc.Stopped:
		return "Stopped"
	case svc.StartPending:
		return "StartPending"
	case svc.StopPending:
		return "StopPending"
	case svc.Running:
		return "Running"
	case svc.ContinuePending:
		return "ContinuePending"
	case svc.PausePending:
		return "PausePending"
	case svc.Paused:
		return "Paused"
	default:
		return fmt.Sprintf("Unknown(%d)", st)
	}
}

func startTypeName(st uint32) string {
	switch st {
	case mgr.StartAutomatic:
		return "Automatic"
	case mgr.StartManual:
		return "Manual"
	case mgr.StartDisabled:
		return "Disabled"
	default:
		return fmt.Sprintf("Type(%d)", st)
	}
}

func QueryWindowsServiceInfo() WinServiceInfo {
	info := WinServiceInfo{
		ServiceName: WinServiceName,
		DisplayName: WinServiceDisplayName,
		State:       "NotInstalled",
		InstallDir:  DefaultInstallDir(),
	}
	m, err := mgr.Connect()
	if err != nil {
		info.State = "SCMUnavailable"
		return info
	}
	defer m.Disconnect()

	candidates := []string{WinServiceName, "FA507NVPowerSvc"}
	var fallback *WinServiceInfo
	for _, name := range candidates {
		s, err := m.OpenService(name)
		if err != nil {
			continue
		}
		cur := WinServiceInfo{
			Installed:   true,
			ServiceName: name,
			DisplayName: WinServiceDisplayName,
			State:       "Unknown",
			InstallDir:  DefaultInstallDir(),
		}
		if st, err := s.Query(); err == nil {
			cur.State = serviceStateName(st.State)
			cur.Running = st.State == svc.Running
		}
		if cfg, err := s.Config(); err == nil {
			cur.BinPath = cfg.BinaryPathName
			cur.StartType = startTypeName(cfg.StartType)
		}
		_ = s.Close()
		if cur.Running {
			return cur
		}
		if fallback == nil {
			cp := cur
			fallback = &cp
		}
	}
	if fallback != nil {
		return *fallback
	}
	return info
}

func IsRunningAsWindowsService() bool {
	ok, err := svc.IsWindowsService()
	return err == nil && ok
}

type winServiceHandler struct {
	port       int
	configPath string
	dllPath    string
	modulePath string
}

func (h *winServiceHandler) Execute(_ []string, r <-chan svc.ChangeRequest, changes chan<- svc.Status) (bool, uint32) {
	const accepts = svc.AcceptStop | svc.AcceptShutdown
	changes <- svc.Status{State: svc.StartPending}

	logFile := setupServiceLogger(filepath.Join(filepath.Dir(h.configPath), "service.log"))
	if logFile != nil {
		defer logFile.Close()
	}

	bus, dllPath, modSrc, err := NewIT5570LiveBus(h.dllPath, h.modulePath)
	if err != nil {
		log.Printf("FATAL: NewIT5570LiveBus failed: %v", err)
		return true, 1
	}
	defer bus.Close()

	daemon, err := NewHotfixDaemon(
		bus, "live", "windows_service", dllPath, modSrc, h.configPath,
		500*time.Millisecond, 250*time.Millisecond, 300*time.Millisecond,
	)
	if err != nil {
		log.Printf("FATAL: NewHotfixDaemon failed: %v", err)
		return true, 2
	}
	daemon.Start()

	srvStop := make(chan struct{})
	srv := &http.Server{
		Addr: fmt.Sprintf("127.0.0.1:%d", h.port),
		Handler: NewHTTPMux(daemon, func() {
			select {
			case <-srvStop:
			default:
				close(srvStop)
			}
		}),
	}
	go func() {
		log.Printf("FA507NVPowerService v%s listening on http://127.0.0.1:%d (dll=%s, mod=%s)", ServiceVersion, h.port, dllPath, modSrc)
		if err := srv.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
			log.Printf("HTTP server error: %v", err)
		}
	}()

	changes <- svc.Status{State: svc.Running, Accepts: accepts}

loop:
	for {
		select {
		case <-srvStop:
			break loop
		case c := <-r:
			switch c.Cmd {
			case svc.Interrogate:
				changes <- c.CurrentStatus
			case svc.Stop, svc.Shutdown:
				log.Printf("Received SCM control %d -> cleanly reverting EC and stopping", c.Cmd)
				break loop
			}
		}
	}

	changes <- svc.Status{State: svc.StopPending}
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	_ = srv.Shutdown(ctx)
	cancel()
	daemon.Stop("windows_service_stop")
	log.Printf("FA507NVPowerService stopped cleanly.")
	return false, 0
}

func RunWindowsService(port int, configPath, dllPath, modulePath string) error {
	return svc.Run(WinServiceName, &winServiceHandler{
		port:       port,
		configPath: configPath,
		dllPath:    dllPath,
		modulePath: modulePath,
	})
}

func setupServiceLogger(logPath string) *os.File {
	_ = os.MkdirAll(filepath.Dir(logPath), 0o755)
	if st, err := os.Stat(logPath); err == nil && st.Size() > 2*1024*1024 {
		_ = os.Rename(logPath, logPath+".old")
	}
	f, err := os.OpenFile(logPath, os.O_CREATE|os.O_APPEND|os.O_WRONLY, 0o644)
	if err != nil {
		return nil
	}
	log.SetOutput(f)
	log.SetFlags(log.LstdFlags | log.Lmicroseconds)
	return f
}

func copyFileAtomic(src, dst string) error {
	if strings.EqualFold(filepath.Clean(src), filepath.Clean(dst)) {
		return nil
	}
	if err := os.MkdirAll(filepath.Dir(dst), 0o755); err != nil {
		return err
	}
	in, err := os.Open(src)
	if err != nil {
		return err
	}
	defer in.Close()
	tmp := dst + ".new"
	out, err := os.Create(tmp)
	if err != nil {
		return err
	}
	if _, err := io.Copy(out, in); err != nil {
		_ = out.Close()
		_ = os.Remove(tmp)
		return err
	}
	if err := out.Close(); err != nil {
		_ = os.Remove(tmp)
		return err
	}
	_ = os.Remove(dst)
	return os.Rename(tmp, dst)
}

func stopAndWait(s *mgr.Service, timeout time.Duration) error {
	st, err := s.Query()
	if err != nil {
		return err
	}
	if st.State == svc.Stopped {
		return nil
	}
	if _, err := s.Control(svc.Stop); err != nil {
		return err
	}
	deadline := time.Now().Add(timeout)
	for time.Now().Before(deadline) {
		st, err = s.Query()
		if err != nil {
			return err
		}
		if st.State == svc.Stopped {
			return nil
		}
		time.Sleep(250 * time.Millisecond)
	}
	return fmt.Errorf("timeout waiting for %s to stop", WinServiceName)
}

func startAndWait(s *mgr.Service, timeout time.Duration) error {
	st, err := s.Query()
	if err == nil && st.State == svc.Running {
		return nil
	}
	if err := s.Start(); err != nil {
		return err
	}
	deadline := time.Now().Add(timeout)
	for time.Now().Before(deadline) {
		st, err := s.Query()
		if err != nil {
			return err
		}
		if st.State == svc.Running {
			return nil
		}
		if st.State == svc.Stopped {
			return fmt.Errorf("service exited immediately during startup (check %s)", filepath.Join(DefaultInstallDir(), "service.log"))
		}
		time.Sleep(250 * time.Millisecond)
	}
	return fmt.Errorf("timeout waiting for %s to reach Running", WinServiceName)
}

func ManageWindowsService(action string, port int) error {
	m, err := mgr.Connect()
	if err != nil {
		return fmt.Errorf("连接 Windows 服务管理器失败（需要管理员权限）: %w", err)
	}
	defer m.Disconnect()

	switch action {
	case "install":
		selfExe, err := os.Executable()
		if err != nil {
			return err
		}
		targetExe := DefaultInstalledExePath()
		// Stop existing service before replacing binary
		if existing, err := m.OpenService(WinServiceName); err == nil {
			_ = stopAndWait(existing, 10*time.Second)
			_ = existing.Close()
			time.Sleep(300 * time.Millisecond)
		}
		if err := copyFileAtomic(selfExe, targetExe); err != nil {
			return fmt.Errorf("复制服务二进制到 %s 失败: %w", targetExe, err)
		}

		// Also copy sibling PawnIOLib.dll if present and Program Files does not have it
		if _, err := os.Stat(`C:\Program Files\PawnIO\PawnIOLib.dll`); err != nil {
			sibling := filepath.Join(filepath.Dir(selfExe), "PawnIOLib.dll")
			if _, err2 := os.Stat(sibling); err2 == nil {
				_ = copyFileAtomic(sibling, filepath.Join(DefaultInstallDir(), "PawnIOLib.dll"))
			}
		}

		var s *mgr.Service
		if existing, err := m.OpenService(WinServiceName); err == nil {
			s = existing
			cfg, err := s.Config()
			if err == nil {
				cfg.BinaryPathName = fmt.Sprintf(`"%s" --port %d --config "%s"`, targetExe, port, DefaultConfigPath())
				cfg.DisplayName = WinServiceDisplayName
				cfg.Description = WinServiceDescription
				cfg.StartType = mgr.StartAutomatic
				_ = s.UpdateConfig(cfg)
			}
		} else {
			s, err = m.CreateService(
				WinServiceName,
				targetExe,
				mgr.Config{
					DisplayName: WinServiceDisplayName,
					Description: WinServiceDescription,
					StartType:   mgr.StartAutomatic,
				},
				"--port", fmt.Sprintf("%d", port),
				"--config", DefaultConfigPath(),
			)
			if err != nil {
				return fmt.Errorf("创建 Windows 服务失败: %w", err)
			}
		}
		defer s.Close()

		_ = s.SetRecoveryActions([]mgr.RecoveryAction{
			{Type: mgr.ServiceRestart, Delay: 5 * time.Second},
			{Type: mgr.ServiceRestart, Delay: 15 * time.Second},
			{Type: mgr.ServiceRestart, Delay: 30 * time.Second},
		}, 3600)

		if err := startAndWait(s, 12*time.Second); err != nil {
			return fmt.Errorf("服务已安装，但启动失败: %w", err)
		}
		fmt.Printf("已安装并启动 Windows 服务: %s (%s)\n", WinServiceName, targetExe)
		return nil

	case "uninstall":
		s, err := m.OpenService(WinServiceName)
		if err != nil {
			fmt.Printf("服务 %s 未安装。\n", WinServiceName)
			return nil
		}
		defer s.Close()
		_ = stopAndWait(s, 10*time.Second)
		if err := s.Delete(); err != nil {
			return fmt.Errorf("卸载服务失败: %w", err)
		}
		fmt.Printf("已停止并卸载 Windows 服务: %s\n", WinServiceName)
		return nil

	case "start":
		s, err := m.OpenService(WinServiceName)
		if err != nil {
			return fmt.Errorf("服务未安装，请先执行 install: %w", err)
		}
		defer s.Close()
		if err := startAndWait(s, 12*time.Second); err != nil {
			return err
		}
		fmt.Printf("服务已启动: %s\n", WinServiceName)
		return nil

	case "stop":
		s, err := m.OpenService(WinServiceName)
		if err != nil {
			return fmt.Errorf("服务未安装: %w", err)
		}
		defer s.Close()
		if err := stopAndWait(s, 10*time.Second); err != nil {
			return err
		}
		fmt.Printf("服务已停止: %s\n", WinServiceName)
		return nil

	case "restart":
		s, err := m.OpenService(WinServiceName)
		if err != nil {
			return fmt.Errorf("服务未安装: %w", err)
		}
		defer s.Close()
		_ = stopAndWait(s, 10*time.Second)
		if err := startAndWait(s, 12*time.Second); err != nil {
			return err
		}
		fmt.Printf("服务已重启: %s\n", WinServiceName)
		return nil

	default:
		return fmt.Errorf("unknown service action: %s", action)
	}
}
