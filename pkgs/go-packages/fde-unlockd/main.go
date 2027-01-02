// fde-unlockd serves a small HTTPS page and JSON API from the initrd for
// unlocking an encrypted root: it answers systemd-cryptsetup's password request
// with a passphrase submitted by a browser or by Nexus. TLS 1.3 with the
// X25519MLKEM768 hybrid key exchange is the only accepted handshake.
//
// The passphrase is never logged, placed in a URL or process argument, written
// to disk, or echoed in a response.
package main

import (
	"crypto/tls"
	"embed"
	"encoding/json"
	"errors"
	"flag"
	"io"
	"log"
	"net"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"
)

//go:embed static/index.html static/app.js
var static embed.FS

type config struct {
	host        string
	askDir      string
	mapperDir   string
	maxFailures int
	window      time.Duration
	settle      time.Duration // how long to wait for a verdict after replying
	origins     originPolicy
}

// originPolicy decides which other HTTPS pages (the Nexus hub) may call the
// API from a browser. Same-origin requests from this server's own page are
// always allowed. Plain-HTTP origins never are: a passphrase typed into an
// HTTP page is exposed before it is ever sent here.
type originPolicy struct {
	hosts     map[string]bool // lowercase host names
	privateIP bool            // also allow private, link-local and loopback IP literals
}

func (p originPolicy) allows(origin, requestHost string) bool {
	u, err := url.Parse(origin)
	if err != nil || u.Scheme != "https" || u.Host == "" || u.User != nil || (u.Path != "" && u.Path != "/") {
		return false
	}
	if strings.EqualFold(u.Host, requestHost) {
		return true
	}
	h := strings.ToLower(u.Hostname())
	if p.hosts[h] {
		return true
	}
	ip := net.ParseIP(h)
	return p.privateIP && ip != nil && (ip.IsPrivate() || ip.IsLinkLocalUnicast() || ip.IsLoopback())
}

// cors answers preflights and tags responses for allowed origins. A
// cross-origin unlock from anywhere else is refused outright, not just left
// unreadable.
func (u *unlocker) cors(h http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		origin := r.Header.Get("Origin")
		if origin == "" {
			h.ServeHTTP(w, r)
			return
		}
		allowed := u.cfg.origins.allows(origin, r.Host)
		if allowed {
			hd := w.Header()
			hd.Set("Access-Control-Allow-Origin", origin)
			hd.Add("Vary", "Origin")
			if r.Header.Get("Access-Control-Request-Private-Network") == "true" {
				hd.Set("Access-Control-Allow-Private-Network", "true")
			}
		}
		if r.Method == http.MethodOptions {
			if !allowed || !strings.HasPrefix(r.URL.Path, "/api/") {
				w.WriteHeader(http.StatusForbidden)
				return
			}
			hd := w.Header()
			hd.Set("Access-Control-Allow-Methods", "GET, POST")
			hd.Set("Access-Control-Allow-Headers", "Content-Type")
			hd.Set("Access-Control-Max-Age", "600")
			w.WriteHeader(http.StatusNoContent)
			return
		}
		if !allowed && r.Method != http.MethodGet {
			writeJSON(w, http.StatusForbidden, map[string]string{"error": "origin not allowed"})
			return
		}
		h.ServeHTTP(w, r)
	})
}

type unlocker struct {
	cfg      config
	mu       sync.Mutex
	inFlight bool
	failures []time.Time
	now      func() time.Time
	// overridable for tests
	find  func(dir string) (*ask, error)
	reply func(a *ask, passphrase []byte) error
}

func newUnlocker(cfg config) *unlocker {
	return &unlocker{
		cfg:   cfg,
		now:   time.Now,
		find:  findCryptsetupAsk,
		reply: func(a *ask, p []byte) error { return a.reply(p) },
	}
}

// lockout returns how long new attempts are refused; callers hold u.mu.
func (u *unlocker) lockout() time.Duration {
	cutoff := u.now().Add(-u.cfg.window)
	recent := u.failures[:0]
	for _, t := range u.failures {
		if t.After(cutoff) {
			recent = append(recent, t)
		}
	}
	u.failures = recent
	if len(recent) < u.cfg.maxFailures {
		return 0
	}
	return recent[0].Add(u.cfg.window).Sub(u.now())
}

type status struct {
	Host              string `json:"host"`
	State             string `json:"state"` // awaiting | checking | no_prompt
	LockedOutSeconds  int    `json:"locked_out_seconds"`
	FailuresRemaining int    `json:"failures_remaining"`
}

func (u *unlocker) status() status {
	u.mu.Lock()
	defer u.mu.Unlock()
	s := status{Host: u.cfg.host, State: "no_prompt"}
	if d := u.lockout(); d > 0 {
		s.LockedOutSeconds = int(d.Seconds()) + 1
	}
	s.FailuresRemaining = max(u.cfg.maxFailures-len(u.failures), 0)
	if u.inFlight {
		s.State = "checking"
	} else if a, _ := u.find(u.cfg.askDir); a != nil {
		s.State = "awaiting"
	}
	return s
}

func mapperEntries(dir string) map[string]bool {
	m := map[string]bool{}
	entries, _ := os.ReadDir(dir)
	for _, e := range entries {
		if e.Name() != "control" {
			m[e.Name()] = true
		}
	}
	return m
}

var (
	errBusy     = errors.New("busy")
	errNoPrompt = errors.New("no_prompt")
)

// attempt answers the pending request and waits for the verdict: a new
// device-mapper device means accepted; a new password request means rejected.
func (u *unlocker) attempt(passphrase []byte) (string, time.Duration, error) {
	u.mu.Lock()
	if u.inFlight {
		u.mu.Unlock()
		return "", 0, errBusy
	}
	if d := u.lockout(); d > 0 {
		u.mu.Unlock()
		return "locked_out", d, nil
	}
	a, _ := u.find(u.cfg.askDir)
	if a == nil {
		u.mu.Unlock()
		return "", 0, errNoPrompt
	}
	u.inFlight = true
	u.mu.Unlock()
	defer func() {
		u.mu.Lock()
		u.inFlight = false
		u.mu.Unlock()
	}()

	before := mapperEntries(u.cfg.mapperDir)
	if err := u.reply(a, passphrase); err != nil {
		return "", 0, err
	}
	deadline := u.now().Add(u.cfg.settle)
	for u.now().Before(deadline) {
		time.Sleep(250 * time.Millisecond)
		for name := range mapperEntries(u.cfg.mapperDir) {
			if !before[name] {
				log.Printf("unlock attempt accepted")
				return "accepted", 0, nil
			}
		}
		if next, _ := u.find(u.cfg.askDir); next != nil && next.path != a.path {
			u.mu.Lock()
			u.failures = append(u.failures, u.now())
			u.mu.Unlock()
			log.Printf("unlock attempt rejected")
			return "rejected", 0, nil
		}
	}
	log.Printf("unlock attempt: no verdict within %s", u.cfg.settle)
	return "unknown", 0, nil
}

func securityHeaders(h http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		hd := w.Header()
		hd.Set("Cache-Control", "no-store")
		hd.Set("Content-Security-Policy", "default-src 'none'; script-src 'self'; connect-src 'self'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'")
		hd.Set("X-Content-Type-Options", "nosniff")
		hd.Set("Referrer-Policy", "no-referrer")
		hd.Set("Strict-Transport-Security", "max-age=0")
		h.ServeHTTP(w, r)
	})
}

func writeJSON(w http.ResponseWriter, code int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(code)
	json.NewEncoder(w).Encode(v)
}

func (u *unlocker) routes() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /{$}", func(w http.ResponseWriter, r *http.Request) {
		b, _ := static.ReadFile("static/index.html")
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		w.Write(b)
	})
	mux.HandleFunc("GET /app.js", func(w http.ResponseWriter, r *http.Request) {
		b, _ := static.ReadFile("static/app.js")
		w.Header().Set("Content-Type", "text/javascript; charset=utf-8")
		w.Write(b)
	})
	mux.HandleFunc("GET /api/status", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, http.StatusOK, u.status())
	})
	mux.HandleFunc("POST /api/unlock", func(w http.ResponseWriter, r *http.Request) {
		if !strings.HasPrefix(r.Header.Get("Content-Type"), "application/json") {
			writeJSON(w, http.StatusUnsupportedMediaType, map[string]string{"error": "expected application/json"})
			return
		}
		var req struct {
			Passphrase string `json:"passphrase"`
		}
		dec := json.NewDecoder(http.MaxBytesReader(w, r.Body, 4096))
		if err := dec.Decode(&req); err != nil || req.Passphrase == "" || len(req.Passphrase) > 1024 {
			writeJSON(w, http.StatusBadRequest, map[string]string{"error": "invalid request"})
			return
		}
		pass := []byte(req.Passphrase)
		req.Passphrase = ""
		result, wait, err := u.attempt(pass)
		clear(pass)
		switch {
		case errors.Is(err, errBusy):
			writeJSON(w, http.StatusConflict, map[string]string{"error": "another unlock attempt is in progress"})
		case errors.Is(err, errNoPrompt):
			writeJSON(w, http.StatusConflict, map[string]string{"error": "no passphrase is being requested right now"})
		case err != nil:
			log.Printf("unlock attempt failed to deliver")
			writeJSON(w, http.StatusInternalServerError, map[string]string{"error": "could not deliver the passphrase"})
		case result == "locked_out":
			w.Header().Set("Retry-After", itoa(int(wait.Seconds())+1))
			writeJSON(w, http.StatusTooManyRequests, map[string]any{"result": result, "retry_after_seconds": int(wait.Seconds()) + 1})
		default:
			writeJSON(w, http.StatusOK, map[string]string{"result": result})
		}
	})
	return securityHeaders(u.cors(mux))
}

func itoa(n int) string {
	b, _ := json.Marshal(n)
	return string(b)
}

func main() {
	listen := flag.String("listen", ":443", "HTTPS listen address")
	redirect := flag.String("redirect", ":80", "HTTP listen address that redirects to HTTPS (empty disables)")
	certFile := flag.String("cert", "/etc/secrets/initrd/unlock-https.crt", "TLS certificate (PEM)")
	keyFile := flag.String("key", "/etc/secrets/initrd/unlock-https.key", "TLS private key (PEM)")
	host := flag.String("host", "", "hostname shown on the page (default: system hostname)")
	askDir := flag.String("ask-dir", "/run/systemd/ask-password", "systemd password request directory")
	mapperDir := flag.String("mapper-dir", "/dev/mapper", "device-mapper directory")
	maxFailures := flag.Int("max-failures", 5, "wrong passphrases allowed per window before refusing attempts")
	window := flag.Duration("window", 10*time.Minute, "failure counting window and lockout length")
	originHosts := flag.String("allow-origin-hosts", "", "comma-separated host names whose HTTPS pages (Nexus) may call the API")
	privateIP := flag.Bool("allow-private-ip-origins", false, "also allow HTTPS pages served from private, link-local or loopback IP addresses")
	flag.Parse()

	origins := originPolicy{hosts: map[string]bool{}, privateIP: *privateIP}
	for _, h := range strings.Split(*originHosts, ",") {
		if h = strings.ToLower(strings.TrimSpace(h)); h != "" {
			origins.hosts[h] = true
		}
	}

	if *host == "" {
		*host, _ = os.Hostname()
	}
	cert, err := tls.LoadX509KeyPair(*certFile, *keyFile)
	if err != nil {
		log.Fatalf("loading certificate: %v", err)
	}
	u := newUnlocker(config{
		host:        *host,
		askDir:      filepath.Clean(*askDir),
		mapperDir:   *mapperDir,
		maxFailures: *maxFailures,
		window:      *window,
		settle:      60 * time.Second,
		origins:     origins,
	})

	quiet := log.New(io.Discard, "", 0) // TLS/HTTP error details stay out of the journal
	if *redirect != "" {
		go func() {
			srv := &http.Server{
				Addr:              *redirect,
				ErrorLog:          quiet,
				ReadHeaderTimeout: 10 * time.Second,
				Handler: http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
					host := r.Host
					if h, _, ok := strings.Cut(host, ":"); ok {
						host = h
					}
					http.Redirect(w, r, "https://"+host+"/", http.StatusMovedPermanently)
				}),
			}
			log.Printf("redirect listener: %v", srv.ListenAndServe())
		}()
	}
	srv := &http.Server{
		Addr:              *listen,
		Handler:           u.routes(),
		ErrorLog:          quiet,
		ReadHeaderTimeout: 10 * time.Second,
		ReadTimeout:       30 * time.Second,
		WriteTimeout:      90 * time.Second, // an unlock waits up to a minute for its verdict
		IdleTimeout:       60 * time.Second,
		TLSConfig: &tls.Config{
			MinVersion:       tls.VersionTLS13,
			CurvePreferences: []tls.CurveID{tls.X25519MLKEM768},
			Certificates:     []tls.Certificate{cert},
		},
	}
	log.Printf("serving the unlock page for %s on %s", *host, *listen)
	log.Fatal(srv.ListenAndServeTLS("", ""))
}
