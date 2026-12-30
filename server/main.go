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
	flag.Parse()
	if err := run(*data, *addr, *reset); err != nil {
		log.Fatal(err)
	}
}

func run(data, addr, reset string) error {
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
