// One-shot, read-only public search. No account, no persistent index and no
// listening socket. Names and candidate links only pass through process pipes.
package main

import (
	"context"
	"encoding/json"
	"io"
	"log"
	"net/http"
	"net/url"
	"os"
	"pansou/config"
	"pansou/model"
	"pansou/plugin"
	"pansou/plugin/aipan"
	"pansou/plugin/quarkres"
	"pansou/util"
	"strings"
	"time"
	"unicode"
)

type batch struct {
	Groups map[string][]map[string]string `json:"merged_by_type"`
}
type task struct{ source, title string }

// Keep the two slow catalogues from occupying every slot. The first wave
// includes both the local and the international title on Quark channels.
func plan(names []string) []task {
	channels := strings.Fields("Quark_Movies quark_res gotopan dianying4k Oscar_4Kmovies QuarkFree kuakedongman ucquark SharePanFilms Netdisk_Movies PanjClub Q_dongman yunpanx tgsearchers7 bdwpzhpd dianyingshare")
	limits := [...]int{16, 6, 4, 3, 2, 1}
	jobs := make([]task, 0, 40)
	seen := make(map[string]bool)
	var queries []string
	for _, raw := range names {
		q := strings.TrimSpace(raw)
		key := strings.ToLower(q)
		if q == "" || len(q) > 512 || seen[key] || strings.Contains(q, "://") || strings.IndexFunc(q, unicode.IsControl) >= 0 {
			continue
		}
		seen[key] = true
		queries = append(queries, q)
		if len(queries) == len(limits) {
			break
		}
	}
	for i, q := range queries {
		if i < 3 && !strings.HasSuffix(strings.ToUpper(q), " 4K") {
			jobs = append(jobs, task{"aipan", q})
		}
		if i < 5 {
			jobs = append(jobs, task{"quarkres", q})
		}
	}
	for i, c := range channels {
		for n, q := range queries {
			if i < limits[n] {
				jobs = append(jobs, task{c, q})
			}
		}
	}
	return jobs
}

func quarkShare(raw string) bool {
	if len(raw) > 2048 || !strings.HasPrefix(raw, "https://") {
		return false
	}
	u, err := url.Parse(raw)
	if err != nil || u.User != nil || (u.Host != "pan.quark.cn" && u.Host != "pan.quark.cn:443") || !strings.HasPrefix(u.Path, "/s/") {
		return false
	}
	key, _, _ := strings.Cut(strings.TrimPrefix(u.Path, "/s/"), "/")
	if len(key) < 5 || len(key) > 64 {
		return false
	}
	for _, c := range key {
		if !(c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z' || c >= '0' && c <= '9' || c == '_' || c == '-') {
			return false
		}
	}
	return true
}

// Matching a catalogue description can nominate a collection for inspection,
// never confirm an individual file. The player rechecks its name and tracks.
func titleKey(s string) string {
	return strings.Map(func(c rune) rune {
		if c >= '！' && c <= '～' {
			c -= '！' - '!'
		}
		if unicode.IsLetter(c) || unicode.IsNumber(c) {
			return unicode.ToLower(c)
		}
		return -1
	}, s)
}

func fetch(ctx context.Context, t task) ([]model.SearchResult, error) {
	var catalog model.PluginSearchResult
	var problem error
	switch t.source {
	case "aipan":
		catalog, problem = aipan.NewAipanPlugin().SearchWithResult(t.title, map[string]interface{}{plugin.ExtContextKey: ctx})
	case "quarkres":
		catalog, problem = quarkres.NewQuarkResPlugin().SearchWithResult(t.title, map[string]interface{}{plugin.ExtContextKey: ctx})
	}
	if t.source == "aipan" || t.source == "quarkres" {
		if problem != nil {
			return nil, problem
		}
		if !catalog.IsFinal && len(catalog.Results) == 0 {
			return nil, context.DeadlineExceeded
		}
		return catalog.Results, nil
	}
	req, err := http.NewRequestWithContext(ctx, "GET", util.BuildSearchURL(t.source, t.title, ""), nil)
	if err != nil {
		return nil, err
	}
	res, err := http.DefaultClient.Do(req)
	if err != nil {
		return nil, err
	}
	defer res.Body.Close()
	if res.StatusCode != http.StatusOK {
		return nil, io.ErrUnexpectedEOF
	}
	body, err := util.ReadAllLimited(res.Body, 2<<20)
	if err != nil {
		return nil, err
	}
	hits, _, status, err := util.ParseSearchResultsWithStatus(string(body), t.source)
	if status == util.ParseStatusStructureChanged {
		return nil, io.ErrUnexpectedEOF
	}
	return hits, err
}

func search(parent context.Context, t task) (data []byte) {
	defer func() {
		if recover() != nil {
			data = nil
		}
	}()
	limit := 4200 * time.Millisecond
	if t.source == "aipan" || t.source == "quarkres" {
		limit = 7 * time.Second
	}
	ctx, cancel := context.WithTimeout(parent, limit)
	defer cancel()
	hits, err := fetch(ctx, t)
	if err != nil {
		return nil
	}
	data, _ = json.Marshal(quarkBatch(t, hits))
	return data
}

func quarkBatch(t task, hits []model.SearchResult) batch {
	b := batch{Groups: map[string][]map[string]string{}}
	key := titleKey(t.title)
	seen := make(map[[3]string]bool)
	for _, h := range hits {
		year, aka, listed := "", "", ""
		if key != "" && strings.Contains(titleKey(h.Content), key) {
			listed = t.title
		}
		if t.source == "aipan" {
			for _, v := range strings.Split(strings.ReplaceAll(h.Content, " | ", "\n"), "\n") {
				if strings.HasPrefix(v, "年份：") {
					year = strings.TrimSpace(strings.TrimPrefix(v, "年份："))
				}
				if strings.HasPrefix(v, "别名：") && len(v) < 1024 {
					aka = strings.TrimSpace(strings.TrimPrefix(v, "别名："))
				}
			}
			for _, tag := range h.Tags {
				if len(tag) == 4 && (strings.HasPrefix(tag, "19") || strings.HasPrefix(tag, "20")) {
					year = tag
				}
			}
		}
		for _, l := range h.Links {
			if !quarkShare(l.URL) || len(l.Password) > 64 {
				continue
			}
			note := strings.TrimSpace(l.WorkTitle)
			if note == "" {
				note = strings.TrimSpace(h.Title)
			}
			if note == "" {
				note, _, _ = strings.Cut(strings.TrimSpace(h.Content), "\n")
			}
			entry := [3]string{l.URL, note, l.Password}
			if note == "" || len(note) > 1536 || strings.Contains(note, "://") || seen[entry] {
				continue
			}
			seen[entry] = true
			b.Groups["quark"] = append(b.Groups["quark"], map[string]string{"url": l.URL, "password": l.Password, "note": note, "listed": listed, "year": year, "aka": aka, "source": t.source})
			if len(seen) >= 128 {
				return b
			}
		}
	}
	return b
}

func main() {
	out := os.Stdout
	sink, err := os.OpenFile(os.DevNull, os.O_WRONLY, 0)
	if err != nil {
		os.Exit(1)
	}
	os.Stdout = sink
	log.SetOutput(io.Discard)
	var names []string
	if json.NewDecoder(io.LimitReader(os.Stdin, 4096)).Decode(&names) != nil || len(names) == 0 || len(names) > 6 {
		os.Exit(2)
	}
	jobs := plan(names)
	if len(jobs) == 0 {
		os.Exit(2)
	}
	os.Setenv("CACHE_ENABLED", "false")
	os.Setenv("ASYNC_PLUGIN_ENABLED", "false")
	os.Setenv("ASYNC_LOG_ENABLED", "false")
	// The server normally responds "pending" after 4 s and completes in the
	// background. This one-shot worker exits, so use the catalog job's own
	// deadline instead. Other sources continue streaming results immediately.
	os.Setenv("ASYNC_RESPONSE_TIMEOUT", "8")
	config.Init()
	util.InitHTTPClient()
	// A slow channel must not gate the catalogues or other completed results.
	ctx, cancel := context.WithTimeout(context.Background(), 9*time.Second)
	defer cancel()
	pending := make(chan task, len(jobs))
	results := make(chan []byte, len(jobs))
	for _, j := range jobs {
		pending <- j
	}
	close(pending)
	for i := 0; i < 12; i++ {
		go func() {
			for job := range pending {
				if ctx.Err() != nil {
					return
				}
				results <- search(ctx, job)
			}
		}()
	}
	ok := false
	for range jobs {
		select {
		case data := <-results:
			if len(data) > 0 && len(data) < 2<<20 {
				ok = true
				if _, err := out.Write(append(data, '\n')); err != nil {
					return
				}
			}
		case <-ctx.Done():
			if !ok {
				os.Exit(3)
			}
			return
		}
	}
	if !ok {
		os.Exit(4)
	}
}
