// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Zirgozar contributors
package main

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"os"
	"path/filepath"
	"strings"
	"syscall"
	"testing"
	"time"
)

func accountPath(dir, link string) string {
	id := sha256.Sum256([]byte(link))
	return filepath.Join(dir, hex.EncodeToString(id[:])+".json")
}

func TestAccountPermissionRepair(t *testing.T) {
	dir := filepath.Join(t.TempDir(), "cache")
	if err := os.Mkdir(dir, 0755); err != nil {
		t.Fatal(err)
	}
	if err := os.Chmod(dir, 0755); err != nil {
		t.Fatal(err)
	}
	link := "amnezia://free?country=ir"
	path := accountPath(dir, link)
	if err := saveAccount(path, account{Profile: "fixture"}); err != nil {
		t.Fatal(err)
	}
	if err := os.Chmod(path, 0644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path+".lock", nil, 0644); err != nil {
		t.Fatal(err)
	}
	if err := os.Chmod(path+".lock", 0644); err != nil {
		t.Fatal(err)
	}
	if profile, err := resolve(context.Background(), link, dir, true, gateway{}); err != nil || profile != "fixture" {
		t.Fatalf("existing private account could not be used: %v", err)
	}
	for name, mode := range map[string]os.FileMode{dir: 0700, path: 0600, path + ".lock": 0600} {
		info, err := os.Stat(name)
		if err != nil || info.Mode().Perm() != mode {
			t.Fatalf("unexpected repaired mode for %s: %v", filepath.Base(name), err)
		}
	}
}

func TestAccountRejectsUnsafeFileTypes(t *testing.T) {
	link := "amnezia://free?country=ir"
	for _, kind := range []string{"symlink", "dangling", "hardlink", "fifo", "directory", "lock-symlink", "lock-fifo", "lock-hardlink"} {
		t.Run(kind, func(t *testing.T) {
			dir := t.TempDir()
			path := accountPath(dir, link)
			target := filepath.Join(t.TempDir(), "sentinel")
			if err := os.WriteFile(target, []byte("unchanged"), 0644); err != nil {
				t.Fatal(err)
			}
			if err := os.Chmod(target, 0644); err != nil {
				t.Fatal(err)
			}
			var err error
			switch kind {
			case "symlink":
				err = os.Symlink(target, path)
			case "dangling":
				err = os.Symlink(target+".missing", path)
			case "hardlink":
				err = os.Link(target, path)
			case "fifo":
				err = syscall.Mkfifo(path, 0600)
			case "directory":
				err = os.Mkdir(path, 0700)
			case "lock-symlink":
				err = os.Symlink(target, path+".lock")
			case "lock-fifo":
				err = syscall.Mkfifo(path+".lock", 0600)
			case "lock-hardlink":
				err = os.Link(target, path+".lock")
			}
			if err != nil {
				t.Fatal(err)
			}
			ctx, cancel := context.WithTimeout(context.Background(), time.Second)
			defer cancel()
			if result, err := resolve(ctx, link, dir, false, gateway{}); result != "" || err == nil || !strings.Contains(err.Error(), "not private or accessible") {
				t.Fatalf("unsafe account did not fail closed: %v", err)
			}
			data, err := os.ReadFile(target)
			if err != nil || string(data) != "unchanged" {
				t.Fatal("unrelated target was modified")
			}
			info, err := os.Stat(target)
			if err != nil || info.Mode().Perm() != 0644 {
				t.Fatal("unrelated target mode was modified")
			}
		})
	}
}

func TestAccountRejectsLinkedDirectory(t *testing.T) {
	target := t.TempDir()
	if err := os.Chmod(target, 0755); err != nil {
		t.Fatal(err)
	}
	dir := filepath.Join(t.TempDir(), "cache")
	if err := os.Symlink(target, dir); err != nil {
		t.Fatal(err)
	}
	if _, err := resolve(context.Background(), "amnezia://free?country=ir", dir, true, gateway{}); err == nil || !strings.Contains(err.Error(), "directory is not private") {
		t.Fatalf("linked directory accepted: %v", err)
	}
	info, err := os.Stat(target)
	if err != nil || info.Mode().Perm() != 0755 {
		t.Fatal("linked directory target was modified")
	}
}

func TestAccountLockContention(t *testing.T) {
	dir := t.TempDir()
	link := "amnezia://free?country=ir"
	lock, err := openPrivateAccountFile(accountPath(dir, link)+".lock", syscall.O_CREAT|syscall.O_RDWR)
	if err != nil {
		t.Fatal(err)
	}
	defer lock.Close()
	if err := lockAccount(context.Background(), lock); err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 150*time.Millisecond)
	defer cancel()
	if _, err := resolve(ctx, link, dir, true, gateway{}); err == nil || !strings.Contains(err.Error(), "busy") {
		t.Fatalf("contended lock did not fail closed: %v", err)
	}
}

func TestAccountDocumentLimits(t *testing.T) {
	path := filepath.Join(t.TempDir(), "account.json")
	if _, loaded, err := loadAccount(path); loaded || err != nil {
		t.Fatalf("missing file must be distinguishable from damage: %v", err)
	}
	for _, data := range []string{"null", "broken", strings.Repeat("x", maxAccountDocument+1)} {
		if err := os.WriteFile(path, []byte(data), 0600); err != nil {
			t.Fatal(err)
		}
		if _, loaded, err := loadAccount(path); loaded || err == nil {
			t.Fatal("invalid document was accepted")
		}
	}
	if err := saveAccount(path, account{Profile: strings.Repeat("x", maxAccountDocument)}); err == nil {
		t.Fatal("oversized account was saved")
	}
}

func TestPrivateDocumentReplacement(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "challenge.json")
	target := filepath.Join(dir, "sentinel")
	if err := os.WriteFile(target, []byte("unrelated"), 0644); err != nil {
		t.Fatal(err)
	}
	for _, link := range []func(string, string) error{os.Symlink, os.Link} {
		if err := link(target, path); err != nil {
			t.Fatal(err)
		}
		if err := writePrivateDocument(path, []byte("challenge")); err != nil {
			t.Fatal(err)
		}
		data, err := os.ReadFile(path)
		if err != nil || string(data) != "challenge" {
			t.Fatal("private replacement was not written")
		}
		info, err := os.Lstat(path)
		if err != nil || !info.Mode().IsRegular() || info.Mode().Perm() != 0600 {
			t.Fatal("replacement is not a private regular file")
		}
		data, err = os.ReadFile(target)
		if err != nil || string(data) != "unrelated" {
			t.Fatal("destination link target was changed")
		}
		if err := os.Remove(path); err != nil {
			t.Fatal(err)
		}
	}
	if err := os.WriteFile(path, []byte("old"), 0644); err != nil {
		t.Fatal(err)
	}
	if err := writePrivateDocument(path, []byte("new")); err != nil {
		t.Fatal(err)
	}
	info, err := os.Stat(path)
	if err != nil || info.Mode().Perm() != 0600 {
		t.Fatal("replacement did not repair permissive destination")
	}
	if err := os.Mkdir(filepath.Join(dir, "directory"), 0700); err != nil {
		t.Fatal(err)
	}
	if err := writePrivateDocument(filepath.Join(dir, "directory"), []byte("invalid")); err == nil {
		t.Fatal("directory replacement succeeded")
	}
	entries, err := filepath.Glob(filepath.Join(dir, ".private-*"))
	if err != nil || len(entries) != 0 {
		t.Fatal("temporary credential file remained after failure")
	}
}

func TestPrivateAccountPathAndLockFailures(t *testing.T) {
	path := filepath.Join(t.TempDir(), "not-a-directory")
	if err := os.WriteFile(path, []byte("sentinel"), 0600); err != nil {
		t.Fatal(err)
	}
	if err := privateAccountDirectory(filepath.Join(path, "child")); err == nil {
		t.Fatal("accepted a regular file as a directory parent")
	}
	lock, err := os.Open(path)
	if err != nil {
		t.Fatal(err)
	}
	if err := lock.Close(); err != nil {
		t.Fatal(err)
	}
	if err := lockAccount(context.Background(), lock); err == nil || !strings.Contains(err.Error(), "lock failed") {
		t.Fatalf("closed descriptor did not report lock failure: %v", err)
	}
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	if err := lockAccount(ctx, lock); err == nil || !strings.Contains(err.Error(), "busy") {
		t.Fatalf("cancelled context did not stop lock acquisition: %v", err)
	}
	data, err := os.ReadFile(path)
	if err != nil || string(data) != "sentinel" {
		t.Fatal("failed operation changed unrelated file")
	}
}
