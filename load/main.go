// 응답을 기다리지 않고 정해진 요청률로 보내는(open-loop) 부하 생성기. 요청마다 발송 시각 · 지연 · 상태 코드 · 응답을 csv 로 기록한다.
package main

import (
	"flag"
	"fmt"
	"io"
	"net/http"
	"os"
	"sort"
	"strings"
	"sync"
	"time"
)

type rec struct {
	startMs int64
	offMs   float64 // 부하 시작부터의 경과 시간(단조 시계). 시계 보정의 영향을 받지 않는다
	latMs   float64
	code    int
	err     string
	body    string
}

func mark(name, file string) {
	f, err := os.OpenFile(file, os.O_APPEND|os.O_CREATE|os.O_WRONLY, 0o644)
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
	defer f.Close()
	fmt.Fprintf(f, "%d,%s\n", time.Now().UnixMilli(), name)
}

func main() {
	if len(os.Args) > 3 && os.Args[1] == "mark" {
		mark(os.Args[2], os.Args[3])
		return
	}
	fs := flag.NewFlagSet("run", flag.ExitOnError)
	url := fs.String("url", "", "대상 URL")
	rate := fs.Int("rate", 50, "초당 요청 수")
	dur := fs.Duration("dur", 30*time.Second, "발송 시간")
	timeout := fs.Duration("timeout", 30*time.Second, "요청 타임아웃")
	out := fs.String("out", "", "csv 경로")
	events := fs.String("events", "", "load_start / load_end 를 남길 이벤트 파일")
	tag := fs.String("tag", "main", "이벤트 접두어")
	if len(os.Args) < 2 || os.Args[1] != "run" {
		fmt.Fprintln(os.Stderr, "usage: loadgen run -url ... | loadgen mark <name> <file>")
		os.Exit(2)
	}
	fs.Parse(os.Args[2:])

	tr := &http.Transport{MaxIdleConnsPerHost: 1000, IdleConnTimeout: 90 * time.Second}
	cl := &http.Client{Transport: tr, Timeout: *timeout}

	var mu sync.Mutex
	var recs []rec
	var wg sync.WaitGroup
	interval := time.Second / time.Duration(*rate)
	if *events != "" {
		mark(*tag+"_load_start", *events)
	}
	start := time.Now()
	n := int(*dur / interval)
	for i := 0; i < n; i++ {
		if d := time.Until(start.Add(time.Duration(i) * interval)); d > 0 {
			time.Sleep(d)
		}
		wg.Add(1)
		go func() {
			defer wg.Done()
			t0 := time.Now()
			r := rec{startMs: t0.UnixMilli(), offMs: float64(t0.Sub(start).Microseconds()) / 1000}
			resp, err := cl.Get(*url)
			if err != nil {
				r.err = strings.ReplaceAll(err.Error(), ",", ";")
				if len(r.err) > 90 {
					r.err = r.err[len(r.err)-90:]
				}
			} else {
				b, rerr := io.ReadAll(io.LimitReader(resp.Body, 64))
				resp.Body.Close()
				r.code = resp.StatusCode
				r.body = strings.TrimSpace(strings.ReplaceAll(string(b), ",", ";"))
				r.body = strings.Map(func(c rune) rune {
					if c < 32 || c == 127 {
						return ' '
					}
					return c
				}, r.body)
				if rerr != nil {
					r.err = "body:" + strings.ReplaceAll(rerr.Error(), ",", ";")
				}
			}
			r.latMs = float64(time.Since(t0).Microseconds()) / 1000
			mu.Lock()
			recs = append(recs, r)
			mu.Unlock()
		}()
	}
	wg.Wait()
	if *events != "" {
		mark(*tag+"_load_end", *events)
	}
	sort.Slice(recs, func(i, j int) bool { return recs[i].offMs < recs[j].offMs })
	f, err := os.Create(*out)
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
	defer f.Close()
	fmt.Fprintln(f, "start_ms,offset_ms,latency_ms,status,error,body")
	for _, r := range recs {
		fmt.Fprintf(f, "%d,%.2f,%.2f,%d,%s,%s\n", r.startMs, r.offMs, r.latMs, r.code, r.err, r.body)
	}
}
