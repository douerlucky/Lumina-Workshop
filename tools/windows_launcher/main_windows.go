package main

import (
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"slices"
	"time"
)

func main() {
	headless := slices.Contains(os.Args[1:], "--headless")
	if err := run(headless); err != nil {
		fmt.Fprintln(os.Stderr, err)
		if !headless {
			showError(err.Error())
		}
		var exit *exec.ExitError
		if errors.As(err, &exit) {
			os.Exit(exit.ExitCode())
		}
		os.Exit(1)
	}
}

func run(headless bool) error {
	self, err := os.Executable()
	if err != nil {
		return err
	}
	dir, err := os.MkdirTemp("", "tpg-")
	if err != nil {
		return fmt.Errorf("无法创建临时目录，请检查磁盘空间和权限。\n%w", err)
	}
	defer cleanup(dir)

	progress, closeWindow := startProgress(headless)
	err = unpack(self, dir, progress)
	closeWindow()
	if err != nil {
		return fmt.Errorf("无法准备游戏文件，请检查程序是否完整以及磁盘空间。\n%w", err)
	}

	game := exec.Command(filepath.Join(dir, gameName), os.Args[1:]...)
	game.Dir = dir
	// GUI launches from Explorer need not have console handles. Preserve
	// redirected output when invoked from a terminal or a headless smoke test.
	if _, err := os.Stdout.Stat(); err == nil {
		game.Stdout = os.Stdout
	}
	if _, err := os.Stderr.Stat(); err == nil {
		game.Stderr = os.Stderr
	}
	if err := game.Start(); err != nil {
		return fmt.Errorf("游戏启动失败。\n%w", err)
	}
	err = game.Wait()
	// Python notices stdin EOF and shuts down its worker after Godot exits.
	time.Sleep(time.Second)
	return err
}

func cleanup(dir string) {
	// A closing Python process or file indexer can briefly hold a DLL open.
	var err error
	for i := 0; i < 20; i++ {
		if err = os.RemoveAll(dir); err == nil {
			return
		}
		time.Sleep(250 * time.Millisecond)
	}
	fmt.Fprintln(os.Stderr, "无法删除临时文件", err)
}
