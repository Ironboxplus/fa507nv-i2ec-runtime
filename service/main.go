package main

import (
	"context"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"
)

func main() {
	// If invoked directly by Windows SCM (Service Control Manager), run as a genuine Windows Service.
	if IsRunningAsWindowsService() {
		fs := flag.NewFlagSet("service", flag.ContinueOnError)
		port := fs.Int("port", 18787, "localhost HTTP port")
		cfgPath := fs.String("config", DefaultConfigPath(), "config json path")
		dllPath := fs.String("dll", "", "optional PawnIOLib.dll path")
		modPath := fs.String("module", "", "optional LpcIO.bin path")
		_ = fs.Parse(os.Args[1:])
		if err := RunWindowsService(*port, *cfgPath, *dllPath, *modPath); err != nil {
			os.Exit(1)
		}
		return
	}

	args := os.Args[1:]
	cmd := "run"
	if len(args) > 0 && args[0][0] != '-' {
		cmd = args[0]
		args = args[1:]
	}

	switch cmd {
	case "version":
		fmt.Printf("FA507NVPowerService v%s\n", ServiceVersion)
		return
	case "status":
		info := QueryWindowsServiceInfo()
		b, _ := json.MarshalIndent(info, "", "  ")
		fmt.Println(string(b))
		return
	case "install", "uninstall", "start", "stop", "restart":
		fs := flag.NewFlagSet(cmd, flag.ExitOnError)
		port := fs.Int("port", 18787, "localhost HTTP port")
		_ = fs.Parse(args)
		if err := ManageWindowsService(cmd, *port); err != nil {
			fmt.Fprintf(os.Stderr, "error: %v\n", err)
			os.Exit(1)
		}
		return
	case "run":
		fs := flag.NewFlagSet("run", flag.ExitOnError)
		mode := fs.String("mode", "live", "live or mock")
		scenario := fs.String("scenario", "qc_5v", "initial scenario for mock mode")
		port := fs.Int("port", 18787, "localhost HTTP port")
		cfgPath := fs.String("config", DefaultConfigPath(), "config json path")
		dllPath := fs.String("dll", "", "optional PawnIOLib.dll path")
		modPath := fs.String("module", "", "optional LpcIO.bin path")
		_ = fs.Parse(args)
		if err := runConsole(*mode, *scenario, *port, *cfgPath, *dllPath, *modPath); err != nil {
			fmt.Fprintf(os.Stderr, "error: %v\n", err)
			os.Exit(1)
		}
		return
	default:
		fmt.Fprintf(os.Stderr, "Usage: fa507nv_power_service [install|uninstall|start|stop|restart|status|version|run] [flags]\n")
		os.Exit(2)
	}
}

func runConsole(mode, scenario string, port int, cfgPath, dllPath, modPath string) error {
	var bus ECBus
	var resolvedDLL, resolvedMod string
	var err error

	if mode == "mock" {
		bus = NewMockECBus(scenario)
		resolvedDLL = "mock"
		resolvedMod = "mock"
	} else {
		bus, resolvedDLL, resolvedMod, err = NewIT5570LiveBus(dllPath, modPath)
		if err != nil {
			return err
		}
	}
	defer bus.Close()

	daemon, err := NewHotfixDaemon(
		bus, mode, "console", resolvedDLL, resolvedMod, cfgPath,
		500*time.Millisecond, 250*time.Millisecond, 300*time.Millisecond,
	)
	if err != nil {
		return err
	}
	daemon.Start()

	stopCh := make(chan struct{})
	stopOnce := func() {
		select {
		case <-stopCh:
		default:
			close(stopCh)
		}
	}

	srv := &http.Server{
		Addr:    fmt.Sprintf("127.0.0.1:%d", port),
		Handler: NewHTTPMux(daemon, stopOnce),
	}

	sigCh := make(chan os.Signal, 2)
	signal.Notify(sigCh, os.Interrupt, syscall.SIGTERM)
	go func() {
		select {
		case <-sigCh:
			stopOnce()
		case <-stopCh:
		}
		ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
		_ = srv.Shutdown(ctx)
		cancel()
	}()

	fmt.Printf("[FA507NV Power Service v%s] mode=%s listening on http://127.0.0.1:%d\n", ServiceVersion, mode, port)
	err = srv.ListenAndServe()
	daemon.Stop("console_exit")
	if err != nil && !errors.Is(err, http.ErrServerClosed) {
		return err
	}
	fmt.Println("[FA507NV Power Service] cleanly reverted and stopped.")
	return nil
}
