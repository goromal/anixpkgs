package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func writeAsk(t *testing.T, dir, name, id, socket, notAfter string) string {
	t.Helper()
	p := filepath.Join(dir, name)
	body := "[Ask]\nPID=0\nSocket=" + socket + "\nAcceptCached=1\nEcho=0\nNotAfter=" + notAfter + "\nId=" + id + "\nMessage=Please enter passphrase for disk cryptroot\n"
	if err := os.WriteFile(p, []byte(body), 0o600); err != nil {
		t.Fatal(err)
	}
	return p
}

func TestFindCryptsetupAskFiltersIdAndExpiry(t *testing.T) {
	dir := t.TempDir()
	writeAsk(t, dir, "ask.a", "other:service", "/x", "0")
	writeAsk(t, dir, "ask.b", "cryptsetup:/dev/vdb", "/x", "1") // expired long ago
	if a, _ := findCryptsetupAsk(dir); a != nil {
		t.Fatalf("expected no answerable request, got %+v", a)
	}
	live := writeAsk(t, dir, "ask.c", "cryptsetup:/dev/vdb", "/x", "0")
	a, err := findCryptsetupAsk(dir)
	if err != nil || a == nil || a.path != live {
		t.Fatalf("expected %s, got %+v (%v)", live, a, err)
	}
}

func TestReplySendsPlusPrefixedDatagram(t *testing.T) {
	dir := t.TempDir()
	sock := filepath.Join(dir, "sck")
	conn, err := net.ListenUnixgram("unixgram", &net.UnixAddr{Name: sock, Net: "unixgram"})
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Close()
	a := &ask{socket: sock}
	if err := a.reply([]byte("correct horse")); err != nil {
		t.Fatal(err)
	}
	buf := make([]byte, 64)
	conn.SetReadDeadline(time.Now().Add(2 * time.Second))
	n, err := conn.Read(buf)
	if err != nil || string(buf[:n]) != "+correct horse" {
		t.Fatalf("got %q (%v)", buf[:n], err)
	}
}

// fakeSystem simulates systemd-cryptsetup: a correct passphrase creates a
// mapper device, a wrong one raises a new request.
type fakeSystem struct {
	t       *testing.T
	askDir  string
	mapper  string
	correct string
	n       int
}

func (f *fakeSystem) newAsk() {
	f.n++
	writeAsk(f.t, f.askDir, "ask."+string(rune('a'+f.n)), "cryptsetup:/dev/vdb", "/unused", "0")
}

func (f *fakeSystem) reply(a *ask, p []byte) error {
	os.Remove(a.path)
	// Copy first: the caller clears its buffer as soon as reply returns.
	cp := bytes.Clone(p)
	go func() {
		time.Sleep(100 * time.Millisecond)
		if string(cp) == f.correct {
			os.WriteFile(filepath.Join(f.mapper, "cryptroot"), nil, 0o600)
		} else {
			f.newAsk()
		}
	}()
	return nil
}

func newTestServer(t *testing.T, maxFailures int) (*unlocker, *fakeSystem, *httptest.Server) {
	fs := &fakeSystem{t: t, askDir: t.TempDir(), mapper: t.TempDir(), correct: "right"}
	u := newUnlocker(config{host: "testhost", askDir: fs.askDir, mapperDir: fs.mapper, maxFailures: maxFailures, window: time.Minute, settle: 5 * time.Second})
	u.reply = fs.reply
	srv := httptest.NewServer(u.routes())
	t.Cleanup(srv.Close)
	return u, fs, srv
}

func post(t *testing.T, srv *httptest.Server, pass string) (int, map[string]any) {
	t.Helper()
	body, _ := json.Marshal(map[string]string{"passphrase": pass})
	res, err := http.Post(srv.URL+"/api/unlock", "application/json", bytes.NewReader(body))
	if err != nil {
		t.Fatal(err)
	}
	defer res.Body.Close()
	var m map[string]any
	json.NewDecoder(res.Body).Decode(&m)
	return res.StatusCode, m
}

func TestUnlockFlow(t *testing.T) {
	_, fs, srv := newTestServer(t, 3)

	if code, m := post(t, srv, "right"); code != http.StatusConflict || !strings.Contains(m["error"].(string), "no passphrase") {
		t.Fatalf("without a request: %d %v", code, m)
	}
	fs.newAsk()
	if code, m := post(t, srv, "wrong"); code != 200 || m["result"] != "rejected" {
		t.Fatalf("wrong passphrase: %d %v", code, m)
	}
	if code, m := post(t, srv, "right"); code != 200 || m["result"] != "accepted" {
		t.Fatalf("right passphrase: %d %v", code, m)
	}
}

func TestLockoutAfterRepeatedFailures(t *testing.T) {
	_, fs, srv := newTestServer(t, 2)
	fs.newAsk()
	post(t, srv, "wrong1")
	post(t, srv, "wrong2")
	code, m := post(t, srv, "right")
	if code != http.StatusTooManyRequests || m["result"] != "locked_out" {
		t.Fatalf("expected lockout, got %d %v", code, m)
	}
	res, _ := http.Get(srv.URL + "/api/status")
	var s status
	json.NewDecoder(res.Body).Decode(&s)
	if s.LockedOutSeconds <= 0 || s.FailuresRemaining != 0 || s.Host != "testhost" {
		t.Fatalf("status during lockout: %+v", s)
	}
}

func TestConcurrentAttemptIsRefused(t *testing.T) {
	u, fs, srv := newTestServer(t, 5)
	fs.newAsk()
	slow := make(chan struct{})
	u.reply = func(a *ask, p []byte) error { <-slow; return errors.New("done") }
	go http.Post(srv.URL+"/api/unlock", "application/json", strings.NewReader(`{"passphrase":"first"}`))
	time.Sleep(200 * time.Millisecond)
	if code, _ := post(t, srv, "second"); code != http.StatusConflict {
		t.Fatalf("second concurrent attempt: %d", code)
	}
	close(slow)
}

func TestRejectsNonJSONAndOversizedBodies(t *testing.T) {
	_, fs, srv := newTestServer(t, 5)
	fs.newAsk()
	res, _ := http.Post(srv.URL+"/api/unlock", "application/x-www-form-urlencoded", strings.NewReader("passphrase=right"))
	if res.StatusCode != http.StatusUnsupportedMediaType {
		t.Fatalf("form body: %d", res.StatusCode)
	}
	big := `{"passphrase":"` + strings.Repeat("x", 5000) + `"}`
	res, _ = http.Post(srv.URL+"/api/unlock", "application/json", strings.NewReader(big))
	if res.StatusCode != http.StatusBadRequest {
		t.Fatalf("oversized body: %d", res.StatusCode)
	}
}

func TestPageAndHeaders(t *testing.T) {
	_, _, srv := newTestServer(t, 5)
	res, _ := http.Get(srv.URL + "/")
	if res.Header.Get("Cache-Control") != "no-store" || !strings.Contains(res.Header.Get("Content-Security-Policy"), "script-src 'self'") {
		t.Fatalf("missing security headers: %v", res.Header)
	}
	b := new(bytes.Buffer)
	b.ReadFrom(res.Body)
	if !strings.Contains(b.String(), `id="pass"`) || strings.Contains(b.String(), "<script>") {
		t.Fatalf("unexpected page body")
	}
}

func TestOriginPolicy(t *testing.T) {
	p := originPolicy{hosts: map[string]bool{"ats": true, "ats.local": true}, privateIP: true}
	for _, c := range []struct {
		origin string
		want   bool
	}{
		{"https://ats.local", true},
		{"https://ATS", true},
		{"https://ats.local:8443", true},
		{"https://192.168.50.194", true},
		{"https://[fe80::1]", true},
		{"https://unlock.example", true}, // same origin as the request below
		{"http://ats.local", false},      // never plain HTTP
		{"https://evil.example", false},
		{"https://8.8.8.8", false},
		{"null", false},
		{"https://user@ats.local", false},
	} {
		if got := p.allows(c.origin, "unlock.example"); got != c.want {
			t.Errorf("allows(%q) = %v, want %v", c.origin, got, c.want)
		}
	}
	if (originPolicy{}).allows("https://192.168.50.194", "x") {
		t.Error("private IP origins must be opt-in")
	}
}

func TestCORSPreflightAndCrossOriginUnlock(t *testing.T) {
	u, fs, srv := newTestServer(t, 5)
	u.cfg.origins = originPolicy{hosts: map[string]bool{"ats.local": true}}
	fs.newAsk()

	req, _ := http.NewRequest(http.MethodOptions, srv.URL+"/api/unlock", nil)
	req.Header.Set("Origin", "https://ats.local")
	req.Header.Set("Access-Control-Request-Method", "POST")
	req.Header.Set("Access-Control-Request-Private-Network", "true")
	res, _ := http.DefaultClient.Do(req)
	if res.StatusCode != http.StatusNoContent || res.Header.Get("Access-Control-Allow-Origin") != "https://ats.local" ||
		res.Header.Get("Access-Control-Allow-Private-Network") != "true" || !strings.Contains(res.Header.Get("Access-Control-Allow-Headers"), "Content-Type") {
		t.Fatalf("allowed preflight: %d %v", res.StatusCode, res.Header)
	}
	req.Header.Set("Origin", "https://evil.example")
	if res, _ = http.DefaultClient.Do(req); res.StatusCode != http.StatusForbidden || res.Header.Get("Access-Control-Allow-Origin") != "" {
		t.Fatalf("disallowed preflight: %d %v", res.StatusCode, res.Header)
	}

	unlock := func(origin string) (int, map[string]any) {
		req, _ := http.NewRequest(http.MethodPost, srv.URL+"/api/unlock", strings.NewReader(`{"passphrase":"right"}`))
		req.Header.Set("Content-Type", "application/json")
		req.Header.Set("Origin", origin)
		res, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		defer res.Body.Close()
		var m map[string]any
		json.NewDecoder(res.Body).Decode(&m)
		return res.StatusCode, m
	}
	if code, _ := unlock("https://evil.example"); code != http.StatusForbidden {
		t.Fatalf("disallowed origin unlock: %d", code)
	}
	if _, err := os.Stat(filepath.Join(fs.mapper, "cryptroot")); err == nil {
		t.Fatal("a refused origin must not reach the password agent")
	}
	if code, m := unlock("https://ats.local"); code != 200 || m["result"] != "accepted" {
		t.Fatalf("allowed origin unlock: %d %v", code, m)
	}

	// Status stays readable only by allowed origins (no ACAO otherwise).
	req, _ = http.NewRequest(http.MethodGet, srv.URL+"/api/status", nil)
	req.Header.Set("Origin", "https://evil.example")
	if res, _ = http.DefaultClient.Do(req); res.StatusCode != 200 || res.Header.Get("Access-Control-Allow-Origin") != "" {
		t.Fatalf("status from a disallowed origin: %d %v", res.StatusCode, res.Header)
	}
}
