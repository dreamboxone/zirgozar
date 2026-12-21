// SPDX-License-Identifier: AGPL-3.0-or-later
// Copyright (C) 2026 Zirgozar contributors
package main

import (
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"io"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"syscall"
	"time"
	"unicode"
	"unicode/utf8"
)

// An account may contain both the provider document and a copy of the
// rendered profile. Allow more space than the network document limit.
const maxAccountDocument = 16 << 20

// resolveAPIKey reads an administrator-provisioned secret without following
// links. The caller must keep the reference, not the returned value, in the
// account document. The parent of the secrets directory is administrator-owned.
func resolveAPIKey(cache, ref string) (string, error) {
	if len(ref) < 1 || len(ref) > 64 || strings.Trim(ref, "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-") != "" {
		return "", errors.New("Invalid Amnezia credential reference.")
	}
	root := filepath.Join(filepath.Dir(cache), "secrets")
	for _, dir := range []string{root, filepath.Join(root, "amnezia-"+ref)} {
		fd, err := syscall.Open(dir, syscall.O_RDONLY|syscall.O_DIRECTORY|syscall.O_NOFOLLOW|syscall.O_CLOEXEC, 0)
		if err != nil {
			return "", errors.New("Amnezia credential directory is not private or accessible.")
		}
		f := os.NewFile(uintptr(fd), dir)
		info, err := f.Stat()
		f.Close()
		if err != nil {
			return "", errors.New("Amnezia credential directory is not private or accessible.")
		}
		stat, ok := info.Sys().(*syscall.Stat_t)
		if !ok || !info.IsDir() || stat.Uid != uint32(os.Geteuid()) || info.Mode().Perm() != 0700 {
			return "", errors.New("Amnezia credential directory is not private or accessible.")
		}
	}
	path := filepath.Join(root, "amnezia-"+ref, "api-key")
	fd, err := syscall.Open(path, syscall.O_RDONLY|syscall.O_NOFOLLOW|syscall.O_NONBLOCK|syscall.O_CLOEXEC, 0)
	if err != nil {
		return "", errors.New("Amnezia credential file is not private or accessible.")
	}
	f := os.NewFile(uintptr(fd), path)
	defer f.Close()
	info, err := f.Stat()
	if err != nil {
		return "", errors.New("Amnezia credential file is not private or accessible.")
	}
	stat, ok := info.Sys().(*syscall.Stat_t)
	if !ok || !info.Mode().IsRegular() || stat.Nlink != 1 || stat.Uid != uint32(os.Geteuid()) || info.Mode().Perm() != 0600 {
		return "", errors.New("Amnezia credential file is not private or accessible.")
	}
	b, err := io.ReadAll(io.LimitReader(f, 4097))
	if err != nil || len(b) > 4096 {
		return "", errors.New("Invalid Amnezia credential file.")
	}
	key := strings.TrimSuffix(string(b), "\n")
	if key == "" || !utf8.ValidString(key) || strings.IndexFunc(key, unicode.IsControl) >= 0 {
		return "", errors.New("Invalid Amnezia credential file.")
	}
	return key, nil
}

// referenceAPIKey converts only the top-level API credential. Other fields,
// including an embedded VPN profile, may still contain secrets.
func referenceAPIKey(link, cache, ref string) (string, error) {
	if !strings.HasPrefix(link, "vpn://") {
		return "", errors.New("An Amnezia subscription link is required.")
	}
	m, err := decodeLink(link)
	if err != nil {
		return "", err
	}
	auth := obj(m["auth_data"])
	service := text(obj(m["api_config"]), "service_type")
	if service != "amnezia-premium" && service != "external-premium" {
		return "", errors.New("A premium Amnezia subscription is required.")
	}
	if _, err := profile(m); err != nil {
		return "", errors.New("The subscription must contain a complete client profile before conversion.")
	}
	inline := text(auth, "api_key")
	if inline == "" || text(auth, "api_key_ref") != "" {
		return "", errors.New("An inline API key without an existing reference is required.")
	}
	key, err := resolveAPIKey(cache, ref)
	if err != nil {
		return "", err
	}
	if key != inline {
		return "", errors.New("The credential file does not match the subscription API key.")
	}
	delete(auth, "api_key")
	auth["api_key_ref"] = ref
	b, err := json.Marshal(m)
	if err != nil || len(b) > maxDocument {
		return "", errors.New("Could not convert the Amnezia subscription.")
	}
	fragment := ""
	if i := strings.IndexByte(link, '#'); i >= 0 {
		fragment = link[i:]
	}
	decodedFragment, err := url.PathUnescape(fragment)
	if err != nil || containsCredential(m, inline) || strings.Contains(fragment, inline) || strings.Contains(decodedFragment, inline) {
		return "", errors.New("The API key also appears elsewhere in the subscription.")
	}
	return "vpn://" + base64.RawURLEncoding.EncodeToString(b) + fragment, nil
}

func containsCredential(value any, secret string) bool {
	switch v := value.(type) {
	case string:
		return strings.Contains(v, secret)
	case map[string]any:
		for key, item := range v {
			if strings.Contains(key, secret) || containsCredential(item, secret) {
				return true
			}
		}
	case []any:
		for _, item := range v {
			if containsCredential(item, secret) {
				return true
			}
		}
	}
	return false
}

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
	if validateJSON(b) != nil || json.Unmarshal(b, &a) != nil || bytes.Equal(bytes.TrimSpace(b), []byte("null")) {
		return account{}, false, errors.New("Stored Amnezia account is damaged.")
	}
	return a, true, nil
}
