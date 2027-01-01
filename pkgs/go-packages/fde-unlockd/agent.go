package main

// Minimal systemd password agent: find a pending cryptsetup request under
// /run/systemd/ask-password and answer it over its datagram socket. See
// https://systemd.io/PASSWORD_AGENTS/ for the protocol.

import (
	"bufio"
	"errors"
	"net"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
	"syscall"
	"unsafe"
)

type ask struct {
	path     string
	socket   string
	id       string
	message  string
	pid      int
	notAfter uint64 // CLOCK_MONOTONIC microseconds; 0 means no deadline
}

// monotonicMicros returns CLOCK_MONOTONIC in microseconds, the clock used by
// the NotAfter field of ask files.
func monotonicMicros() uint64 {
	var ts syscall.Timespec
	const clockMonotonic = 1
	syscall.Syscall(syscall.SYS_CLOCK_GETTIME, clockMonotonic, uintptr(unsafe.Pointer(&ts)), 0)
	return uint64(ts.Sec)*1_000_000 + uint64(ts.Nsec)/1_000
}

func parseAsk(path string) (*ask, error) {
	f, err := os.Open(path)
	if err != nil {
		return nil, err
	}
	defer f.Close()
	a := &ask{path: path}
	inAsk := false
	sc := bufio.NewScanner(f)
	for sc.Scan() {
		line := strings.TrimSpace(sc.Text())
		if strings.HasPrefix(line, "[") {
			inAsk = line == "[Ask]"
			continue
		}
		k, v, ok := strings.Cut(line, "=")
		if !inAsk || !ok {
			continue
		}
		switch k {
		case "Socket":
			a.socket = v
		case "Id":
			a.id = v
		case "Message":
			a.message = v
		case "PID":
			a.pid, _ = strconv.Atoi(v)
		case "NotAfter":
			a.notAfter, _ = strconv.ParseUint(v, 10, 64)
		}
	}
	if err := sc.Err(); err != nil {
		return nil, err
	}
	if a.socket == "" {
		return nil, errors.New("ask file has no Socket")
	}
	return a, nil
}

// live reports whether the request is still answerable: not expired and, when
// a PID is given, the asking process still exists.
func (a *ask) live(now uint64) bool {
	if a.notAfter != 0 && now > a.notAfter {
		return false
	}
	if a.pid > 0 && syscall.Kill(a.pid, 0) == syscall.ESRCH {
		return false
	}
	return true
}

// findCryptsetupAsk returns the oldest live cryptsetup password request, or
// nil when none is pending. Requests from other services are never answered.
func findCryptsetupAsk(dir string) (*ask, error) {
	paths, err := filepath.Glob(filepath.Join(dir, "ask.*"))
	if err != nil {
		return nil, err
	}
	sort.Strings(paths)
	now := monotonicMicros()
	for _, p := range paths {
		a, err := parseAsk(p)
		if err != nil {
			continue
		}
		if strings.HasPrefix(a.id, "cryptsetup:") && a.live(now) {
			return a, nil
		}
	}
	return nil, nil
}

// reply sends the passphrase to the requester. The buffer holding the
// message is cleared afterwards; Go cannot guarantee other copies are erased.
func (a *ask) reply(passphrase []byte) error {
	conn, err := net.DialUnix("unixgram", nil, &net.UnixAddr{Name: a.socket, Net: "unixgram"})
	if err != nil {
		return err
	}
	defer conn.Close()
	msg := make([]byte, 0, len(passphrase)+1)
	msg = append(msg, '+')
	msg = append(msg, passphrase...)
	_, err = conn.Write(msg)
	clear(msg)
	return err
}
