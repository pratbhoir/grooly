// Grooly: your music on your own server.
package main

import (
	"context"
	"crypto/rand"
	"errors"
	"flag"
	"fmt"
	"log"
	"net"
	"net/http"
	"os"
	"os/signal"
	"path/filepath"
	"strings"
	"syscall"
	"time"
	_ "time/tzdata"

	"grooly/api"
	"grooly/store"
	"grooly/web"
)

func env(k, d string) string {
	if v := os.Getenv(k); v != "" {
		return v
	}
	return d
}

func main() {
	data := flag.String("data", env("GROOLY_DATA", "data"), "where Grooly keeps its library, covers and accounts")
	addr := flag.String("addr", env("GROOLY_ADDR", ":1971"), "address to answer on; 127.0.0.1:1971 is this computer only")
	reset := flag.String("reset-password", "", "give this person a new password, show it, and stop")
	health := flag.Bool("health", false, "ask the running server if it is well, and stop")
	flag.Parse()
	if *health {
		if err := well(*addr); err != nil {
			log.Fatal(err)
		}
		return
	}
	if err := run(*data, *addr, *reset); err != nil {
		log.Fatal(err)
	}
}

// well asks the server on this computer to say hello.
func well(addr string) error {
	host, port, err := net.SplitHostPort(addr)
	if err != nil {
		return err
	}
	if ip := net.ParseIP(host); host == "" || ip != nil && ip.IsUnspecified() {
		host = "127.0.0.1"
	}
	c := http.Client{Timeout: 4 * time.Second}
	r, err := c.Get("http://" + net.JoinHostPort(host, port) + "/api/v1/hello")
	if err != nil {
		return err
	}
	r.Body.Close()
	if r.StatusCode != 200 {
		return errors.New(r.Status)
	}
	return nil
}

// writable finds out early, and says plainly, when Grooly may not keep anything in its folder.
func writable(data string) error {
	err := os.MkdirAll(data, 0o700)
	if err == nil {
		var f *os.File
		if f, err = os.CreateTemp(data, ".try-*"); err == nil {
			f.Close()
			return os.Remove(f.Name())
		}
	}
	who := ""
	if id := os.Getuid(); id >= 0 {
		who = fmt.Sprintf(" It runs as user %d, group %d: give that user the folder, or run Grooly as the folder's owner.", id, os.Getgid())
	}
	return fmt.Errorf("Grooly cannot write to its data folder %s (%w).%s", data, err, who)
}

// firstFolder adds the folder that GROOLY_MUSIC names, once. An owner who removes it later is not overruled.
func firstFolder(db *store.Store, path string) {
	if path == "" || db.Setting("firstFolder") != "" {
		return
	}
	if l, err := db.Folders(); err != nil || len(l) > 0 {
		return
	}
	if err := db.AddFolder(path, ""); err != nil {
		log.Printf("Music folder %s: %v", path, err)
		return
	}
	if err := db.Set("firstFolder", path); err != nil {
		log.Print(err)
	}
	log.Printf("Reading the music in %s", path)
}

func run(data, addr, reset string) error {
	if err := writable(data); err != nil {
		return err
	}
	db, err := store.Open(filepath.Join(data, "grooly.db"))
	if err != nil {
		return err
	}
	defer db.Close()
	if reset != "" {
		l, err := db.Users()
		if err != nil {
			return err
		}
		for _, u := range l {
			if strings.EqualFold(u.Name, reset) {
				p := strings.ToLower(rand.Text()[:12])
				if err := db.SetPass(u.ID, p, ""); err != nil {
					return err
				}
				fmt.Printf("New password for %s: %s\nChange it after signing in.\n", u.Name, p)
				return nil
			}
		}
		return fmt.Errorf("nobody is called %q", reset)
	}
	firstFolder(db, os.Getenv("GROOLY_MUSIC"))
	s := api.New(db, data, web.Files())
	ln, err := net.Listen("tcp", addr)
	if err != nil {
		return err
	}
	_, port, _ := net.SplitHostPort(ln.Addr().String())
	log.Printf("Grooly %s is ready: http://localhost:%s", api.Version, port)
	if !db.HasOwner() {
		log.Printf("Setup code, if you open it from another computer: %s", s.SetupCode)
	}
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	kept := make(chan struct{})
	go func() { s.Keep(ctx); close(kept) }()
	h := &http.Server{Handler: s.Handler(), ReadHeaderTimeout: 10 * time.Second, IdleTimeout: 2 * time.Minute, MaxHeaderBytes: 64 << 10}
	go func() {
		<-ctx.Done()
		c, end := context.WithTimeout(context.Background(), 5*time.Second)
		defer end()
		if h.Shutdown(c) != nil {
			h.Close()
		}
	}()
	err = h.Serve(ln)
	stop()
	<-kept
	if errors.Is(err, http.ErrServerClosed) {
		return nil
	}
	return err
}
