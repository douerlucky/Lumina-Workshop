package main

import (
	"archive/zip"
	"errors"
	"os"
	"path/filepath"
	"testing"
)

type entry struct {
	name, content string
}

func buildFixture(t *testing.T, entries ...entry) string {
	t.Helper()
	archive := filepath.Join(t.TempDir(), "中文 样例.exe")
	f, err := os.Create(archive)
	if err != nil {
		t.Fatal(err)
	}
	// Match zipfile.ZipFile("launcher.exe", "a"): the offsets in the ZIP
	// central directory already include the executable.
	n, err := f.WriteString("MZ placeholder launcher")
	if err != nil {
		t.Fatal(err)
	}
	w := zip.NewWriter(f)
	w.SetOffset(int64(n))
	for _, e := range append([]entry{{gameName, "MZ standalone Godot"}}, entries...) {
		header := zip.FileHeader{Name: e.name, Method: zip.Deflate}
		if e.name == "link" {
			header.SetMode(os.ModeSymlink | 0700)
		}
		member, err := w.CreateHeader(&header)
		if err != nil {
			t.Fatal(err)
		}
		if _, err := member.Write([]byte(e.content)); err != nil {
			t.Fatal(err)
		}
	}
	if err := errors.Join(w.Close(), f.Close()); err != nil {
		t.Fatal(err)
	}
	return archive
}

func TestSingleExecutable(t *testing.T) {
	dir := t.TempDir()
	archive := buildFixture(t, entry{"server/.cache/model", "onnx"}, entry{"开始游戏.txt", "说明"})
	last := -1
	err := unpack(archive, dir, func(p int) {
		if p < last || p > 100 {
			t.Errorf("invalid progress %d", p)
		}
		last = p
	})
	if err != nil || last != 100 {
		t.Fatalf("unpack: %v, %d%%", err, last)
	}
	data, err := os.ReadFile(filepath.Join(dir, "server/.cache/model"))
	if err != nil || string(data) != "onnx" {
		t.Fatal("model missing")
	}
}

func TestInvalidPayload(t *testing.T) {
	for _, e := range [][]entry{
		{{"../escape", ""}}, {{"server/../escape", ""}}, {{"C:/escape", ""}},
		{{`..\escape`, ""}}, {{"link", "../escape"}}, {{"file.txt:stream", ""}},
		{{gameName, "duplicate"}}, {{".. /escape", ""}},
		{{"server/private_key", "dummy"}}, {{"server/.env", "dummy"}},
		{{"server/.env.local", "dummy"}}, {{"Model_Settings.json", "dummy"}},
	} {
		err := unpack(buildFixture(t, e...), t.TempDir(), func(int) {})
		if err == nil {
			t.Errorf("accepted invalid entry %q", e[0].name)
		}
	}
}
