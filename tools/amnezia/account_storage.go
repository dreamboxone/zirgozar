// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Zirgozar contributors
package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"os"
	"syscall"
	"time"
)

// An account may contain both the provider document and a copy of the
// rendered profile. Allow more space than the network document limit.
const maxAccountDocument = 16 << 20

func privateAccountDirectory(path string) error {
	if err := os.MkdirAll(path, 0700); err != nil {
		return err
	}
	fd, err := syscall.Open(path, syscall.O_RDONLY|syscall.O_DIRECTORY|syscall.O_NOFOLLOW|syscall.O_CLOEXEC, 0)
	if err != nil {
		return err
	}
	dir := os.NewFile(uintptr(fd), path)
	defer dir.Close()
	info, err := dir.Stat()
	if err != nil {
		return err
	}
	stat, ok := info.Sys().(*syscall.Stat_t)
	if !ok || !info.IsDir() || stat.Uid != uint32(os.Geteuid()) {
		return errors.New("account directory must be owned by the current user")
	}
	if info.Mode().Perm() != 0700 {
		return dir.Chmod(0700)
	}
	return nil
}

// Open without following links and without blocking on a FIFO. Check the
// opened descriptor before changing permissions or reading secret material.
func openPrivateAccountFile(path string, flags int) (*os.File, error) {
	fd, err := syscall.Open(path, flags|syscall.O_NOFOLLOW|syscall.O_CLOEXEC|syscall.O_NONBLOCK, 0600)
	if err != nil {
		return nil, err
	}
	f := os.NewFile(uintptr(fd), path)
	info, err := f.Stat()
	if err != nil {
		f.Close()
		return nil, err
	}
	stat, ok := info.Sys().(*syscall.Stat_t)
	if !ok || !info.Mode().IsRegular() || stat.Uid != uint32(os.Geteuid()) || stat.Nlink != 1 {
		f.Close()
		return nil, errors.New("account file must be a regular, singly linked, privately owned file")
	}
	if info.Mode().Perm() != 0600 {
		if err := f.Chmod(0600); err != nil {
			f.Close()
			return nil, err
		}
	}
	return f, nil
}

func lockAccount(ctx context.Context, lock *os.File) error {
	for {
		if ctx.Err() != nil {
			return errors.New("Amnezia configuration is busy.")
		}
		err := syscall.Flock(int(lock.Fd()), syscall.LOCK_EX|syscall.LOCK_NB)
		if err == nil {
			return nil
		}
		if err != syscall.EWOULDBLOCK && err != syscall.EAGAIN && err != syscall.EINTR {
			return errors.New("Amnezia account lock failed.")
		}
		select {
		case <-ctx.Done():
			return errors.New("Amnezia configuration is busy.")
		case <-time.After(100 * time.Millisecond):
		}
	}
}

func loadAccount(path string) (account, bool, error) {
	var a account
	f, err := openPrivateAccountFile(path, syscall.O_RDONLY)
	if errors.Is(err, os.ErrNotExist) {
		return a, false, nil
	}
	if err != nil {
		return a, false, errors.New("Stored Amnezia account is not private or accessible.")
	}
	defer f.Close()
	b, err := io.ReadAll(io.LimitReader(f, maxAccountDocument+1))
	if err != nil || len(b) > maxAccountDocument {
		return a, false, errors.New("Stored Amnezia account cannot be read or is too large.")
	}
	// Reject null as well as malformed JSON, rather than provisioning a
	// replacement identity after a damaged or unreadable account.
	if err := json.Unmarshal(b, &a); err != nil || bytes.Equal(bytes.TrimSpace(b), []byte("null")) {
		return account{}, false, errors.New("Stored Amnezia account is damaged.")
	}
	return a, true, nil
}
