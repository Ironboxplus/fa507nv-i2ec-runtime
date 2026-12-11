//go:build windows

package main

import (
	"bytes"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"runtime"
	"sync"
	"syscall"
	"time"
	"unsafe"

	"golang.org/x/sys/windows"
	"golang.org/x/sys/windows/registry"
)

type PawnIOClient struct {
	dll          *windows.LazyDLL
	procOpen     *windows.LazyProc
	procLoad     *windows.LazyProc
	procExec     *windows.LazyProc
	procClose    *windows.LazyProc
	handle       uintptr
	dllPath      string
	moduleSource string
}

func resolvePawnIODLL(explicit string) (string, error) {
	candidates := []string{}
	if explicit != "" {
		candidates = append(candidates, explicit)
	}
	if pf := os.Getenv("ProgramFiles"); pf != "" {
		candidates = append(candidates, filepath.Join(pf, "PawnIO", "PawnIOLib.dll"))
	}
	candidates = append(candidates, `C:\Program Files\PawnIO\PawnIOLib.dll`)

	// Check PawnIO uninstall registry InstallLocation
	if k, err := registry.OpenKey(registry.LOCAL_MACHINE, `SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\PawnIO`, registry.QUERY_VALUE); err == nil {
		if loc, _, err2 := k.GetStringValue("InstallLocation"); err2 == nil && loc != "" {
			candidates = append(candidates, filepath.Join(loc, "PawnIOLib.dll"))
		}
		_ = k.Close()
	}

	if exe, err := os.Executable(); err == nil {
		exeDir := filepath.Dir(exe)
		parent := filepath.Dir(exeDir)
		candidates = append(candidates,
			filepath.Join(exeDir, "PawnIOLib.dll"),
			filepath.Join(exeDir, "pawnio-runtime", "PawnIOLib.dll"),
			filepath.Join(parent, "pawnio-runtime", "PawnIOLib.dll"),
			filepath.Join(parent, "PawnIOLib.dll"),
		)
	}

	for _, c := range candidates {
		if st, err := os.Stat(c); err == nil && !st.IsDir() {
			return c, nil
		}
	}
	return "", fmt.Errorf("未找到 PawnIOLib.dll（请先安装官方签名 PawnIO 2.x 驱动，默认路径 C:\\Program Files\\PawnIO\\PawnIOLib.dll）")
}

func resolveLpcIOBlob(explicit string) ([]byte, string, error) {
	if explicit != "" {
		b, err := os.ReadFile(explicit)
		if err != nil {
			return nil, "", fmt.Errorf("读取指定 LpcIO.bin 失败: %w", err)
		}
		return b, explicit, nil
	}
	// Prefer embedded official signed LpcIO.bin when present (real binary is >1KB and not placeholder text)
	if len(embeddedLpcIO) > 1024 && !bytes.HasPrefix(embeddedLpcIO, []byte("PLACEHOLDER")) {
		return embeddedLpcIO, "embedded:LpcIO.bin", nil
	}
	candidates := []string{}
	if exe, err := os.Executable(); err == nil {
		exeDir := filepath.Dir(exe)
		parent := filepath.Dir(exeDir)
		candidates = append(candidates,
			filepath.Join(exeDir, "LpcIO.bin"),
			filepath.Join(exeDir, "modules", "LpcIO.bin"),
			filepath.Join(exeDir, "pawnio-runtime", "modules", "LpcIO.bin"),
			filepath.Join(parent, "pawnio-runtime", "modules", "LpcIO.bin"),
		)
	}
	if pf := os.Getenv("ProgramFiles"); pf != "" {
		candidates = append(candidates,
			filepath.Join(pf, "PawnIO", "modules", "LpcIO.bin"),
			filepath.Join(pf, "PawnIO", "LpcIO.bin"),
		)
	}
	for _, c := range candidates {
		if b, err := os.ReadFile(c); err == nil && len(b) > 1024 {
			return b, c, nil
		}
	}
	return nil, "", errors.New("未找到已签名的 LpcIO.bin 模块（CI 发布版已内置，开发版请通过 --module 指定路径）")
}

func NewPawnIOClient(dllPath, modulePath string) (*PawnIOClient, error) {
	resolvedDLL, err := resolvePawnIODLL(dllPath)
	if err != nil {
		return nil, err
	}
	blob, modSrc, err := resolveLpcIOBlob(modulePath)
	if err != nil {
		return nil, err
	}

	dll := windows.NewLazyDLL(resolvedDLL)
	if err := dll.Load(); err != nil {
		return nil, fmt.Errorf("加载 %s 失败: %w", resolvedDLL, err)
	}

	c := &PawnIOClient{
		dll:          dll,
		procOpen:     dll.NewProc("pawnio_open_win32"),
		procLoad:     dll.NewProc("pawnio_load_win32"),
		procExec:     dll.NewProc("pawnio_execute_win32"),
		procClose:    dll.NewProc("pawnio_close_win32"),
		dllPath:      resolvedDLL,
		moduleSource: modSrc,
	}

	var h uintptr
	r1, _, callErr := c.procOpen.Call(uintptr(unsafe.Pointer(&h)))
	if r1 == 0 {
		return nil, fmt.Errorf("pawnio_open_win32 失败 (需要管理员/SYSTEM权限且 PawnIO 驱动运行中): %v", callErr)
	}
	c.handle = h

	r1, _, callErr = c.procLoad.Call(c.handle, uintptr(unsafe.Pointer(&blob[0])), uintptr(len(blob)))
	runtime.KeepAlive(blob)
	if r1 == 0 {
		_ = c.Close()
		return nil, fmt.Errorf("pawnio_load_win32 (%s) 失败: %v", modSrc, callErr)
	}
	return c, nil
}

func (c *PawnIOClient) Call(fn string, in []uint64, outCount int) ([]uint64, error) {
	nameBytes := append([]byte(fn), 0)
	var inPtr uintptr
	if len(in) > 0 {
		inPtr = uintptr(unsafe.Pointer(&in[0]))
	}
	var out []uint64
	var outPtr uintptr
	if outCount > 0 {
		out = make([]uint64, outCount)
		outPtr = uintptr(unsafe.Pointer(&out[0]))
	}
	var retCount uintptr
	r1, _, callErr := c.procExec.Call(
		c.handle,
		uintptr(unsafe.Pointer(&nameBytes[0])),
		inPtr,
		uintptr(len(in)),
		outPtr,
		uintptr(outCount),
		uintptr(unsafe.Pointer(&retCount)),
	)
	runtime.KeepAlive(nameBytes)
	runtime.KeepAlive(in)
	runtime.KeepAlive(out)
	if r1 == 0 {
		return nil, fmt.Errorf("pawnio_execute_win32(%s) failed: %v", fn, callErr)
	}
	if int(retCount) < len(out) {
		return out[:retCount], nil
	}
	return out, nil
}

func (c *PawnIOClient) Close() error {
	if c.handle != 0 {
		_, _, _ = c.procClose.Call(c.handle)
		c.handle = 0
	}
	return nil
}

// IT5570LiveBus implements ECBus using verified Depth-2 I2EC (0x2E/0x2F) + SMBus4 (0x1CA0).
type IT5570LiveBus struct {
	mu     sync.Mutex
	client *PawnIOClient
}

func NewIT5570LiveBus(dllPath, modulePath string) (*IT5570LiveBus, string, string, error) {
	c, err := NewPawnIOClient(dllPath, modulePath)
	if err != nil {
		return nil, "", "", err
	}
	if _, err := c.Call("ioctl_select_slot", []uint64{0}, 0); err != nil {
		_ = c.Close()
		return nil, "", "", fmt.Errorf("ioctl_select_slot(0) failed: %w", err)
	}
	return &IT5570LiveBus{client: c}, c.dllPath, c.moduleSource, nil
}

func (b *IT5570LiveBus) clearSMBus4PauseLocked(fallback uint8) {
	if cur, err := b.read8Locked(ECSMBus4PauseAddr); err == nil {
		_ = b.write8Locked(ECSMBus4PauseAddr, cur&^ECSMBus4PauseBit)
	} else {
		_ = b.write8Locked(ECSMBus4PauseAddr, fallback&^ECSMBus4PauseBit)
	}
}

func (b *IT5570LiveBus) Close() error {
	b.mu.Lock()
	defer b.mu.Unlock()
	if b.client != nil && b.client.handle != 0 {
		if cur, err := b.read8Locked(ECSMBus4PauseAddr); err == nil && (cur&ECSMBus4PauseBit) != 0 {
			_ = b.write8Locked(ECSMBus4PauseAddr, cur&^ECSMBus4PauseBit)
		}
		return b.client.Close()
	}
	return nil
}

func (b *IT5570LiveBus) read8Locked(addr uint16) (uint8, error) {
	if b.client == nil || b.client.handle == 0 {
		return 0, errors.New("pawnio bus closed")
	}
	if _, err := b.client.Call("ioctl_superio_outb", []uint64{0x2E, 0x11}, 0); err != nil {
		return 0, err
	}
	if _, err := b.client.Call("ioctl_superio_outb", []uint64{0x2F, uint64(addr >> 8)}, 0); err != nil {
		return 0, err
	}
	if _, err := b.client.Call("ioctl_superio_outb", []uint64{0x2E, 0x10}, 0); err != nil {
		return 0, err
	}
	if _, err := b.client.Call("ioctl_superio_outb", []uint64{0x2F, uint64(addr & 0xFF)}, 0); err != nil {
		return 0, err
	}
	if _, err := b.client.Call("ioctl_superio_outb", []uint64{0x2E, 0x12}, 0); err != nil {
		return 0, err
	}
	out, err := b.client.Call("ioctl_superio_inb", []uint64{0x2F}, 1)
	if err != nil {
		return 0, err
	}
	if len(out) == 0 {
		return 0, errors.New("empty superio_inb response")
	}
	return uint8(out[0] & 0xFF), nil
}

func (b *IT5570LiveBus) write8Locked(addr uint16, val uint8) error {
	if b.client == nil || b.client.handle == 0 {
		return errors.New("pawnio bus closed")
	}
	if _, err := b.client.Call("ioctl_superio_outb", []uint64{0x2E, 0x11}, 0); err != nil {
		return err
	}
	if _, err := b.client.Call("ioctl_superio_outb", []uint64{0x2F, uint64(addr >> 8)}, 0); err != nil {
		return err
	}
	if _, err := b.client.Call("ioctl_superio_outb", []uint64{0x2E, 0x10}, 0); err != nil {
		return err
	}
	if _, err := b.client.Call("ioctl_superio_outb", []uint64{0x2F, uint64(addr & 0xFF)}, 0); err != nil {
		return err
	}
	if _, err := b.client.Call("ioctl_superio_outb", []uint64{0x2E, 0x12}, 0); err != nil {
		return err
	}
	_, err := b.client.Call("ioctl_superio_outb", []uint64{0x2F, uint64(val)}, 0)
	return err
}

func (b *IT5570LiveBus) Read8(addr uint16) (uint8, error) {
	b.mu.Lock()
	defer b.mu.Unlock()
	return b.read8Locked(addr)
}

func (b *IT5570LiveBus) Write8(addr uint16, val uint8) error {
	b.mu.Lock()
	defer b.mu.Unlock()
	return b.write8Locked(addr, val)
}

func (b *IT5570LiveBus) smbus4WaitIdleLocked() error {
	deadline := time.Now().Add(50 * time.Millisecond)
	for time.Now().Before(deadline) {
		st, err := b.read8Locked(SMBus4HostA)
		if err != nil {
			return err
		}
		if (st & 0x01) == 0 {
			return nil
		}
		time.Sleep(1 * time.Millisecond)
	}
	st, _ := b.read8Locked(SMBus4HostA)
	return fmt.Errorf("SMBus4 busy (HOSTA=0x%02x)", st)
}

func (b *IT5570LiveBus) smbus4WaitDoneLocked() (uint8, error) {
	deadline := time.Now().Add(50 * time.Millisecond)
	for time.Now().Before(deadline) {
		st, err := b.read8Locked(SMBus4HostA)
		if err != nil {
			return 0, err
		}
		if (st & 0x7E) != 0 {
			_ = b.write8Locked(SMBus4HostA, 0xFE)
			return st, nil
		}
		time.Sleep(1 * time.Millisecond)
	}
	st, _ := b.read8Locked(SMBus4HostA)
	_ = b.write8Locked(SMBus4HostA, 0xFE)
	return st, fmt.Errorf("SMBus4 timeout (HOSTA=0x%02x)", st)
}

func (b *IT5570LiveBus) withSMBus4Paused(fn func() error) error {
	b.mu.Lock()
	defer b.mu.Unlock()
	orig, err := b.read8Locked(ECSMBus4PauseAddr)
	if err != nil {
		return err
	}
	if err := b.write8Locked(ECSMBus4PauseAddr, orig|ECSMBus4PauseBit); err != nil {
		return err
	}
	defer b.clearSMBus4PauseLocked(orig)
	time.Sleep(6 * time.Millisecond)
	return fn()
}

func (b *IT5570LiveBus) SMBus4ReadWord(addr8, reg uint8) (uint16, uint8, bool, error) {
	var val uint16
	var st uint8
	var ok bool
	err := b.withSMBus4Paused(func() error {
		if err := b.smbus4WaitIdleLocked(); err != nil {
			return err
		}
		if err := b.write8Locked(SMBus4HostA, 0xFE); err != nil {
			return err
		}
		if err := b.write8Locked(SMBus4Trasla, (addr8&0xFE)|0x01); err != nil {
			return err
		}
		if err := b.write8Locked(SMBus4HoCmd, reg); err != nil {
			return err
		}
		if err := b.write8Locked(SMBus4HoCtl, 0x4C); err != nil {
			return err
		}
		var err error
		st, err = b.smbus4WaitDoneLocked()
		if err != nil {
			return err
		}
		if (st & 0x7C) != 0 {
			ok = false
			return nil
		}
		lo, err := b.read8Locked(SMBus4D0Reg)
		if err != nil {
			return err
		}
		hi, err := b.read8Locked(SMBus4D1Reg)
		if err != nil {
			return err
		}
		val = (uint16(hi) << 8) | uint16(lo)
		ok = true
		return nil
	})
	return val, st, ok, err
}

func (b *IT5570LiveBus) SMBus4WriteWord(addr8, reg uint8, val uint16) (uint8, bool, error) {
	var st uint8
	var ok bool
	err := b.withSMBus4Paused(func() error {
		if err := b.smbus4WaitIdleLocked(); err != nil {
			return err
		}
		if err := b.write8Locked(SMBus4HostA, 0xFE); err != nil {
			return err
		}
		if err := b.write8Locked(SMBus4Trasla, addr8&0xFE); err != nil {
			return err
		}
		if err := b.write8Locked(SMBus4HoCmd, reg); err != nil {
			return err
		}
		if err := b.write8Locked(SMBus4D0Reg, uint8(val&0xFF)); err != nil {
			return err
		}
		if err := b.write8Locked(SMBus4D1Reg, uint8((val>>8)&0xFF)); err != nil {
			return err
		}
		if err := b.write8Locked(SMBus4HoCtl, 0x4C); err != nil {
			return err
		}
		var err error
		st, err = b.smbus4WaitDoneLocked()
		if err != nil {
			return err
		}
		ok = (st & 0x7C) == 0
		return nil
	})
	return st, ok, err
}

func (b *IT5570LiveBus) SMBus4ReadByte(addr8, reg uint8) (uint8, uint8, bool, error) {
	var val uint8
	var st uint8
	var ok bool
	err := b.withSMBus4Paused(func() error {
		if err := b.smbus4WaitIdleLocked(); err != nil {
			return err
		}
		if err := b.write8Locked(SMBus4HostA, 0xFE); err != nil {
			return err
		}
		if err := b.write8Locked(SMBus4Trasla, (addr8&0xFE)|0x01); err != nil {
			return err
		}
		if err := b.write8Locked(SMBus4HoCmd, reg); err != nil {
			return err
		}
		if err := b.write8Locked(SMBus4HoCtl, 0x48); err != nil {
			return err
		}
		var err error
		st, err = b.smbus4WaitDoneLocked()
		if err != nil {
			return err
		}
		if (st & 0x7C) != 0 {
			ok = false
			return nil
		}
		val, err = b.read8Locked(SMBus4D0Reg)
		if err != nil {
			return err
		}
		ok = true
		return nil
	})
	return val, st, ok, err
}

func (b *IT5570LiveBus) SMBus4WriteByte(addr8, reg, val uint8) (uint8, bool, error) {
	var st uint8
	var ok bool
	err := b.withSMBus4Paused(func() error {
		if err := b.smbus4WaitIdleLocked(); err != nil {
			return err
		}
		if err := b.write8Locked(SMBus4HostA, 0xFE); err != nil {
			return err
		}
		if err := b.write8Locked(SMBus4Trasla, addr8&0xFE); err != nil {
			return err
		}
		if err := b.write8Locked(SMBus4HoCmd, reg); err != nil {
			return err
		}
		if err := b.write8Locked(SMBus4D0Reg, val); err != nil {
			return err
		}
		if err := b.write8Locked(SMBus4HoCtl, 0x48); err != nil {
			return err
		}
		var err error
		st, err = b.smbus4WaitDoneLocked()
		if err != nil {
			return err
		}
		ok = (st & 0x7C) == 0
		return nil
	})
	return st, ok, err
}

// OSPowerStatus reads Windows GetSystemPowerStatus cleanly even inside Session 0 SYSTEM services.
type OSPowerStatus struct {
	Available bool
	ACOnline  *bool
	Percent   *int
}

type systemPowerStatus struct {
	ACLineStatus        byte
	BatteryFlag         byte
	BatteryLifePercent  byte
	SystemStatusFlag    byte
	BatteryLifeTime     uint32
	BatteryFullLifeTime uint32
}

var (
	kernel32DLL              = syscall.NewLazyDLL("kernel32.dll")
	procGetSystemPowerStatus = kernel32DLL.NewProc("GetSystemPowerStatus")
)

func ReadOSPowerStatus() OSPowerStatus {
	var s systemPowerStatus
	r1, _, _ := procGetSystemPowerStatus.Call(uintptr(unsafe.Pointer(&s)))
	if r1 == 0 {
		return OSPowerStatus{Available: false}
	}
	ac := s.ACLineStatus == 1
	var pct *int
	if s.BatteryLifePercent != 255 {
		v := int(s.BatteryLifePercent)
		pct = &v
	}
	return OSPowerStatus{
		Available: true,
		ACOnline:  &ac,
		Percent:   pct,
	}
}

func IsCurrentProcessAdmin() bool {
	var sid *windows.SID
	err := windows.AllocateAndInitializeSid(
		&windows.SECURITY_NT_AUTHORITY,
		2,
		windows.SECURITY_BUILTIN_DOMAIN_RID,
		windows.DOMAIN_ALIAS_RID_ADMINS,
		0, 0, 0, 0, 0, 0,
		&sid,
	)
	if err != nil {
		return false
	}
	defer windows.FreeSid(sid)
	token := windows.Token(0)
	member, err := token.IsMember(sid)
	if err == nil && member {
		return true
	}
	// LocalSystem service is also privileged
	var sysSid *windows.SID
	if err := windows.AllocateAndInitializeSid(
		&windows.SECURITY_NT_AUTHORITY,
		1,
		windows.SECURITY_LOCAL_SYSTEM_RID,
		0, 0, 0, 0, 0, 0, 0,
		&sysSid,
	); err == nil {
		defer windows.FreeSid(sysSid)
		if m, err2 := token.IsMember(sysSid); err2 == nil && m {
			return true
		}
	}
	return false
}
