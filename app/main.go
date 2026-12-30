// 실험용 HTTP 서버. 기동 지연 · 기동 실패 · 종료 방식을 환경 변수로 지정한다.
package main

import (
	"context"
	"fmt"
	"log"
	"net/http"
	"os"
	"os/signal"
	"strconv"
	"syscall"
	"time"
)

func env(k, d string) string {
	if v := os.Getenv(k); v != "" {
		return v
	}
	return d
}

func main() {
	if len(os.Args) > 1 && os.Args[1] == "healthcheck" {
		c := http.Client{Timeout: 1500 * time.Millisecond}
		r, err := c.Get("http://127.0.0.1:8000/health")
		if err != nil || r.StatusCode != 200 {
			os.Exit(1)
		}
		os.Exit(0)
	}

	version := env("VERSION", "v1")
	delay, _ := strconv.Atoi(env("STARTUP_DELAY", "0")) // 초. 이 동안 포트를 열지 않는다
	fail := env("STARTUP_FAILURE", "")                  // exit | unhealthy | ""
	shutdown := env("SHUTDOWN", "immediate")            // immediate | graceful
	host, _ := os.Hostname()

	log.Printf("start version=%s delay=%ds fail=%q shutdown=%s", version, delay, fail, shutdown)
	time.Sleep(time.Duration(delay) * time.Second)
	if fail == "exit" {
		log.Printf("exit on startup")
		os.Exit(1)
	}

	mux := http.NewServeMux()
	mux.HandleFunc("/health", func(w http.ResponseWriter, r *http.Request) {
		if fail == "unhealthy" {
			http.Error(w, "unhealthy", 503)
			return
		}
		fmt.Fprint(w, "ok")
	})
	body := func(w http.ResponseWriter) {
		if fail == "unhealthy" {
			http.Error(w, "unhealthy", 503)
			return
		}
		fmt.Fprintf(w, "%s %s\n", version, host)
	}
	mux.HandleFunc("/version", func(w http.ResponseWriter, r *http.Request) { body(w) })
	mux.HandleFunc("/slow", func(w http.ResponseWriter, r *http.Request) {
		ms, _ := strconv.Atoi(r.URL.Query().Get("ms"))
		time.Sleep(time.Duration(ms) * time.Millisecond)
		body(w)
	})

	srv := &http.Server{Addr: ":8000", Handler: mux}
	done := make(chan struct{})
	go func() {
		sig := make(chan os.Signal, 1)
		signal.Notify(sig, syscall.SIGTERM, syscall.SIGINT)
		<-sig
		if shutdown == "graceful" {
			// 상한을 두지 않는다. 강제 종료 시점은 컨테이너의 stop_grace_period 만 정한다
			srv.Shutdown(context.Background())
			close(done)
			return
		}
		os.Exit(0)
	}()
	if err := srv.ListenAndServe(); err != http.ErrServerClosed {
		log.Fatal(err)
	}
	<-done // 처리 중인 요청이 끝날 때까지 종료하지 않는다
}
