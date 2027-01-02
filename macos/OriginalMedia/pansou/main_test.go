package main

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"pansou/model"
	"strings"
	"syscall"
	"testing"
)

func TestQuarkOnly(t *testing.T) {
	const ok = "https://pan.quark.cn/s/abc123"
	links := []model.Link{
		{Type: "uc", URL: "https://drive.uc.cn/s/abc123"},
		{Type: "quark", URL: "https://pan.quark.cn.evil.invalid/s/abc123"},
		{Type: "quark", URL: "http://pan.quark.cn/s/abc123"},
		{Type: "quark", URL: "https://pan.quark.cn:8443/s/abc123"},
		{Type: "quark", URL: "https://name@pan.quark.cn/s/abc123"},
		{Type: "quark", URL: "https://pan.quark.cn/s/"},
		{Type: "quark", URL: "https://pan.quark.cn/s/abc?#?"},
		{Type: "quark", URL: "https://pan.quark.cn/file/abc123"},
		{URL: ok, WorkTitle: "异名 (2000)"},
		{URL: ok, WorkTitle: "异名 (2000)"},
	}
	b := quarkBatch(task{"quarkres", "异名"}, []model.SearchResult{{Title: "合集", Links: links}})
	rows := b.Groups["quark"]
	if len(b.Groups) != 1 || len(rows) != 1 || rows[0]["url"] != ok || rows[0]["note"] != "异名 (2000)" {
		t.Fatal("must validate host, retain link title and suppress duplicates")
	}
}

func TestCatalogueKeepsAliasAndScopedCollectionHint(t *testing.T) {
	entries := []model.SearchResult{{
		Title: "导演作品合集", Tags: []string{"1998"},
		Content: "含有《海上·钢琴师》 | 别名：The Legend of 1900",
		Links:   []model.Link{{URL: "https://pan.quark.cn/s/entry1"}},
	}}
	for _, query := range []string{"海上钢琴师", "其他电影"} {
		rows := quarkBatch(task{"aipan", query}, entries).Groups["quark"]
		if len(rows) != 1 || rows[0]["year"] != "1998" || rows[0]["aka"] != "The Legend of 1900" ||
			(rows[0]["listed"] == query) != (query == "海上钢琴师") {
			t.Fatal("invalid scoped catalogue metadata")
		}
	}
}

func TestBoundedDiverseQueryPlan(t *testing.T) {
	names := []string{"千与千寻", "Spirited Away", "千と千尋の神隠し", "神隐少女", "千与千寻 4K", "千與千尋"}
	jobs := plan(append([]string{" ", "https://invalid/", "line\nbreak", strings.Repeat("x", 513), "千与千寻"}, names...))
	if len(jobs) > 40 || len(jobs) < 12 {
		t.Fatal(len(jobs))
	}
	first := map[string]bool{}
	seen := map[task]bool{}
	titles := map[string]bool{}
	for i, j := range jobs {
		if seen[j] {
			t.Fatal("duplicate search")
		}
		seen[j] = true
		titles[j.title] = true
		if i < 12 && j.source != "aipan" && j.source != "quarkres" {
			first[j.title] = true
		}
	}
	if !seen[task{"yunsou", names[1]}] || len(titles) != len(names) || !first[names[0]] || !first[names[1]] {
		t.Fatal("first wave must have channels and both leading titles")
	}
	for _, name := range names {
		if !titles[name] {
			t.Fatal("omitted alias")
		}
	}
}

func TestDiscoveryJoinsOwnPostOnly(t *testing.T) {
	q := task{"quark4k", "蓝色月光"}
	data := []byte(`{"data":[
 {"type":"discussions","attributes":{"title":"蓝色月光 2006"},"relationships":{"firstPost":{"data":{"type":"posts","id":"21"}}}},
 {"type":"discussions","attributes":{"title":"另一部作品"},"relationships":{"firstPost":{"data":{"type":"posts","id":"20"}}}}],
 "included":[
 {"type":"posts","id":"20","attributes":{"contentHtml":"https://pan.quark.cn/s/wrong4k"}},
 {"type":"posts","id":"21","attributes":{"contentHtml":"<a href=\"https://pan.quark.cn/s/match4k\">https://pan.quark.cn/s/match4k</a> https://pan.quark.cn.evil.invalid/s/wrong4k"}}]}`)
	rows, err := catalogueResults(q, data)
	if err != nil || len(rows) != 1 {
		t.Fatal(err)
	}
	batch := quarkBatch(q, rows).Groups["quark"]
	if len(batch) != 1 || batch[0]["url"] != "https://pan.quark.cn/s/match4k" {
		t.Fatal("mismatched posts or unsafe link")
	}
	if _, err = catalogueResults(q, []byte(`<html>Error</html>`)); err == nil {
		t.Fatal("HTML page was reported as no matches")
	}
}

func TestOnlyQuarkInPublicCatalogue(t *testing.T) {
	q := task{"ouge", "Blue"}
	rows, err := catalogueResults(q, []byte(`{"code":1,"list":[
 {"vod_name":"Blue","vod_year":"1993","vod_down_url":"https://drive.uc.cn/s/abc123$$$https://pan.quark.cn/s/blue1993"},
 {"vod_name":"Red","vod_down_url":"https://pan.quark.cn/s/red123"},
 {"vod_name":"Blue II","vod_down_url":"https://pan.quark.cn.evil.invalid/s/hostile"}]}`))
	if err != nil || len(rows) != 1 {
		t.Fatal(err)
	}
	b := quarkBatch(q, rows).Groups["quark"]
	if len(b) != 1 || b[0]["year"] != "1993" || b[0]["note"] != "Blue" || b[0]["url"] != "https://pan.quark.cn/s/blue1993" {
		t.Fatal("lost movie identity")
	}
}

func TestUnreachableHostScope(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	h := channelHealth{stop: cancel}
	for i := 0; i < 4; i++ {
		h.report(io.ErrUnexpectedEOF)
	}
	h.report(context.DeadlineExceeded)
	h.report(context.DeadlineExceeded)
	if h.blocked() || ctx.Err() != nil {
		t.Fatal("individual failures must not block channels")
	}
	h.report(context.DeadlineExceeded)
	if !h.blocked() || ctx.Err() == nil {
		t.Fatal("wasted channel retries")
	}
	if channel(task{"ouge", "test"}) || channel(task{"quark4k", "test"}) || !channel(task{"gotopan", "test"}) {
		t.Fatal("independent hosts share circuit")
	}
	var fresh channelHealth
	fresh.report(nil)
	for i := 0; i < 4; i++ {
		fresh.report(context.DeadlineExceeded)
	}
	if fresh.blocked() {
		t.Fatal("known healthy host cancelled")
	}
}

func TestDirectCataloguesNarrowToPublicQuark(t *testing.T) {
	q := task{"yunsou", "长日"}
	if channel(q) || channel(task{"meitizy", q.title}) {
		t.Fatal("independent catalogues stopped with channel queue")
	}
	b := []byte(`<script>var jsonData = '[{"title":"长日","url":"https://pan.quark.cn/s/test00","code":"abcd"},{"title":"长日","url":"https://pan.quark.cn.evil.test/s/wrong0"},{"title":"另一部","url":"https://pan.quark.cn/s/false0"}]';</script>https://pan.quark.cn/s/hidden`)
	list, more, err := cataloguePage(q, b)
	if err != nil || more || len(list) != 1 || list[0].Links[0].Password != "abcd" || list[0].Links[0].URL != "https://pan.quark.cn/s/test00" {
		t.Fatal("incorrect page scope")
	}
	if _, _, err := cataloguePage(q, []byte("<script>window.data='not a catalogue'</script>")); err == nil {
		t.Fatal("missing page treated as valid")
	}
}

func TestExactTitleControlsSecondPage(t *testing.T) {
	items := make([]listing, 10)
	for i := range items {
		items[i] = listing{Title: "另一个故事里的长日 4K", Type: "quark", Link: "https://pan.quark.cn/s/other0"}
	}
	items[0] = listing{Title: "长日 4K", Type: "baidu", Link: "https://pan.quark.cn/s/other1"}
	items[1] = listing{Title: "长日 4K", Type: "quark", Link: "http://pan.quark.cn/s/other2"}
	items[2] = listing{Title: "长日 1080P", Type: "quark", Link: "https://pan.quark.cn/s/other3"}
	q := task{"meitizy", "长日"}
	for _, test := range []struct {
		label string
		more  bool
	}{{"长日 附作者作品（4K）", true}, {"长日（2014）2160p", false}, {"长日(2014) 4K预告", true}} {
		items[3] = listing{Title: test.label, Type: "quark", Link: "https://pan.quark.cn/s/realtitle"}
		body, _ := json.Marshal(map[string]any{"data": items, "hasMore": true})
		list, more, err := cataloguePage(q, body)
		if err != nil || more != test.more || len(list) != 8 {
			t.Fatalf("unexpected result %s: %d %t %v", test.label, len(list), more, err)
		}
	}
}

type transportStub func(*http.Request) (*http.Response, error)

func (f transportStub) RoundTrip(r *http.Request) (*http.Response, error) { return f(r) }

func TestRetryTransportOnlyOnCatalogueGet(t *testing.T) {
	for _, tc := range []struct {
		method       string
		status, want int
	}{{"GET", 0, 2}, {"POST", 0, 1}, {"GET", 403, 1}, {"POST", 429, 1}} {
		n := 0
		client := &http.Client{Transport: transportStub(func(r *http.Request) (*http.Response, error) {
			n++
			if tc.status == 0 && n == 1 {
				return nil, syscall.ECONNRESET
			}
			status := tc.status
			if status == 0 {
				status = 200
			}
			return &http.Response{StatusCode: status, Body: io.NopCloser(strings.NewReader("ok")), Header: http.Header{"Retry-After": {"75"}}}, nil
		})}
		req, _ := http.NewRequest(tc.method, "https://apis.451024.xyz/api/media/search", nil)
		body, err := readCatalogue(req, client)
		if n != tc.want {
			t.Fatalf("%v got %d attempts", tc, n)
		}
		if n == 2 && (err != nil || string(body) != "ok") {
			t.Fatalf("failed recovery: %v", err)
		}
		var pause cooldown
		if tc.status == 429 && (!errors.As(err, &pause) || pause.Seconds != 75) {
			t.Fatalf("rate limit lost: %v", err)
		}
	}
}

func TestSupplementaryDirectoryBindsOneCardToOneDocument(t *testing.T) {
	q := task{"panso", "深海"}
	row := func(kind, link, title string) string {
		return "<div class='search-item'><span class='search-item-logo'>" + kind + "</span><a class='search-item-title' href='" + link + "'>" + title + "</a></div>"
	}
	const good = "/doc/abcde12345"
	body := row("其他网盘", "/doc/other12345", "深海") + row("夸克网盘", "//bad.invalid/doc/redirect", "深海 4K") + row("夸克网盘", "/doc/abcde12345?badquery", "深海") + row("夸克网盘", "/doc/fake123456", "新节目") + row("夸克网盘", "/doc/abcdef1323", "深海 (2023)") + row("夸克网盘", good, "<b>深海</b> 4K (2023)") + row("夸克网盘", good, "深海 4K (2023)")
	cards, err := directoryCards(q, []byte(body))
	if err != nil || len(cards) != 2 || cards[0].path != good {
		t.Fatalf("unsafe or unordered directory: %#v %v", cards, err)
	}
	doc := func(title, link string) []byte {
		return []byte("<h1 class='doc-title'>" + title + " - 网盘搜索</h1><a class='jump-link' href='" + link + "'>跳转</a><a class='jump-link' href='https://panso.vip/doc/abcde12345'>更多</a><a href='https://pan.quark.cn/s/ads999'>广告</a>")
	}
	const ok = "https://pan.quark.cn/s/valid456"
	links := documentLinks(cards[0], doc("深海 4K (2023)", ok))
	if len(links) != 1 || links[0].URL != ok {
		t.Fatal("no valid link")
	}
	if len(documentLinks(cards[0], doc("深海2 4K (2023)", ok))) > 0 || len(documentLinks(cards[0], doc("深海 4K (2023)", "https://pan.quark.cn.evil.invalid/s/bad123"))) > 0 {
		t.Fatal("document mismatch or unsafe link")
	}
}

func TestSplitTitlesAndSharePunctuation(t *testing.T) {
	names := []string{"明日计划：深海远航", "The Long Voyage", "明日计划深海远航", "明日计划深海远航 4K", "外文", "其他"}
	jobs := plan(names)
	seen := map[task]bool{}
	for _, j := range jobs {
		seen[j] = true
	}
	if !seen[task{"ouge", names[0]}] || !seen[task{"panso", "深海远航"}] || len(jobs) > 40 {
		t.Fatal("bounded literal and alternate coverage", jobs)
	}
	if directoryQuery("旧作：第二部") != "旧作：第二部" || directoryQuery("A:B") != "A:B" {
		t.Fatal("generic fragment used for discovery")
	}
	links := catalogueLinks("https://pan.quark.cn/s/valid123，高清 https://pan.quark.cn/s/valid234。 https://pan.quark.cn/s/invalid987.exe")
	if len(links) != 2 {
		t.Fatal("punctuated links", len(links))
	}
}

func TestDirectIndexesNoChannelDependency(t *testing.T) {
	jobs := plan([]string{"漫长的回家路", "Home Journey", "漫长的回家路 S01", "漫长的回家路第一季", "Home Journey S01", "漫长的回家路第1季"})
	planned := map[task]bool{}
	for _, j := range jobs {
		planned[j] = true
	}
	for _, j := range []task{{"ikantv", "漫长的回家路"}, {"melost", "漫长的回家路"}, {"melost2160", "漫长的回家路"}, {"melost", "Home Journey"}} {
		if !planned[j] || channel(j) {
			t.Fatalf("missing independent search %v", j)
		}
	}
	if len(jobs) > 40 {
		t.Fatal("unbounded fan-out", len(jobs))
	}
}

func TestListingKeepsOnlyOwnQuarkLabel(t *testing.T) {
	q := task{"ikantv", "春晓"}
	rows, _, err := sourceListings(q, []byte(`{"code":0,"data":[{"title":"春晓","links":[
    {"type":"quark","work_title":"冬日","url":"https://pan.quark.cn/s/wrong001"},
    {"type":"quark","work_title":"春晓","url":"https://pan.quark.cn.attacker.invalid/s/evil123"},
    {"type":"baidu","work_title":"春晓","url":"https://pan.quark.cn/s/wrong002"},
    {"type":"quark","work_title":"春晓 (1997) UHD","url":"https://pan.quark.cn/s/correct001"}]}]}`))
	if err != nil || len(rows) != 1 || rows[0].Title != "春晓 (1997) UHD" || rows[0].Links[0].URL != "https://pan.quark.cn/s/correct001" {
		t.Fatal("unbound link", err)
	}
	for _, bad := range []string{`{"data":[]}`, `{"code":429,"data":[]}`, `<html>blocked</html>`} {
		if _, _, err := sourceListings(q, []byte(bad)); err == nil {
			t.Fatal("accepted bad response")
		}
	}
}

func TestInternationalMemberIsOnlyAListingLead(t *testing.T) {
	body := []byte(`{"code":200,"data":{"list":[
    {"disk_name":"<em>春晓</em> 第一季","disk_type":"QUARK","files":"file:<em>Spring</em>.<em>Dawn</em>.S01E02.2160p.mp4\n","size":0,"link":"https://pan.quark.cn/s/series001"},
    {"disk_name":"Spring Dawn 4K","disk_type":"QUARK","files":"file:sample.zip","size":151,"link":"https://pan.quark.cn/s/tiny001"},
    {"disk_name":"Spring Dawn","disk_type":"QUARK","enabled":false,"link":"https://pan.quark.cn/s/closed001"},
    {"disk_name":"Spring Dawn","disk_type":"other","link":"https://pan.quark.cn/s/wrong001"},
    {"disk_name":"深海","disk_type":"QUARK","files":"file:Spring.Dawn.2160p.srt file:Other.2160p.mkv","link":"https://pan.quark.cn/s/wrong002"},
    {"disk_name":"Spring Dawn","disk_type":"QUARK","link":"https://example.net/s/notquark"},
    {"disk_name":"Spring Dawn","disk_type":"QUARK","size":3000000000,"link":"https://pan.quark.cn/s/firstlow"},
    {"disk_name":"Spring Dawn","disk_type":"QUARK","size":3000000000,"link":"https://pan.quark.cn/s/firstlow"},
    {"disk_name":"Spring Dawn","disk_type":"QUARK","size":3000000000,"link":"https://pan.quark.cn/s/backup12"},
    {"disk_name":"Spring Dawn","disk_type":"QUARK","size":3000000000,"link":"https://pan.quark.cn/s/duplicate9"},
    {"disk_name":"Spring Dawn","disk_type":"QUARK","size":510000000000,"link":"https://pan.quark.cn/s/largepack"}
    ]}}`)
	q := task{"melost", "Spring Dawn"}
	rows, _, err := sourceListings(q, body)
	if err != nil || len(rows) != 4 || rows[0].Title != "春晓 第一季" || !strings.HasSuffix(rows[3].Links[0].URL, "backup12") {
		t.Fatalf("mis-ranked or unbound member: %d, %v", len(rows), err)
	}
	out := quarkBatch(q, rows).Groups["quark"]
	if out[0]["listed"] != "" || out[0]["note"] != "春晓 第一季" || out[0]["aka"] != "" {
		t.Fatal("inferred identity/quality from snippet")
	}
}

func TestSecondSpellingOnIndependentIndex(t *testing.T) {
	for _, sample := range []struct {
		terms []string
		alias string
	}{
		{[]string{"花开时节", "花开时节 4K", "A Time to Bloom", "A Time to Bloom S02", "另一译名", "别名"}, "A Time to Bloom"},
		{[]string{"漫长冬季", "冬の物語"}, "冬の物語"},
		{[]string{"蓝海", "蓝海 S01", "蓝海第一季"}, ""},
	} {
		queries := sample.terms
		jobs := plan(queries)
		if len(jobs) > 40 {
			t.Fatal("too many jobs", len(jobs))
		}
		seen := map[task]bool{}
		for _, j := range jobs {
			if seen[j] {
				t.Fatal("duplicate", j)
			}
			seen[j] = true
		}
		if sample.alias != "" && !seen[task{"ikantv", sample.alias}] {
			t.Fatal("alternate index skipped", jobs)
		}
		if seen[task{"ikantv", queries[0] + " 4K"}] || seen[task{"ikantv", "蓝海 S01"}] {
			t.Fatal("scope used as an alias", jobs)
		}
	}
}

func TestPublicCatalogueLabelledQuarkEntries(t *testing.T) {
	q := task{"ouge", "蓝海"}
	body := []byte(`{"code":1,"list":[{"vod_name":"蓝海","vod_year":"2020","vod_down_url":"夸克原盘$https://pan.quark.cn/s/correct1#备用$https://pan.quark.cn/s/correct2$$$高清$https://pan.quark.cn.bad.invalid/s/unsafe1$$$https://example.invalid/?url=https://pan.quark.cn/s/unsafe2"}]}`)
	hits, err := catalogueResults(q, body)
	rows := quarkBatch(q, hits).Groups["quark"]
	if err != nil || len(rows) != 2 || rows[0]["year"] != "2020" || !strings.HasSuffix(rows[0]["url"], "/correct1") || !strings.HasSuffix(rows[1]["url"], "/correct2") {
		t.Fatal("lost a labelled share or accepted a redirect", len(rows), err)
	}
}

func TestLateDirectoryPagesRemainIndependent(t *testing.T) {
	for _, source := range []string{"melost", "melost2160"} {
		t.Run(source, func(t *testing.T) {
			original := catalogueHTTP
			defer func() { catalogueHTTP = original }()
			var calls []string
			out := make(chan []byte, 6)
			catalogueHTTP = &http.Client{Transport: transportStub(func(r *http.Request) (*http.Response, error) {
				var req struct {
					Q          string
					Page, Size int
				}
				if e := json.NewDecoder(r.Body).Decode(&req); e != nil || req.Size != 40 {
					t.Fatal("invalid page", req, e)
				}
				calls = append(calls, req.Q)
				var items []map[string]any
				if len(calls) == 1 {
					for range 40 {
						items = append(items, map[string]any{"disk_name": "蓝海", "disk_type": "QUARK", "link": "https://pan.quark.cn/s/same001"})
					}
				} else {
					if len(out) != 1 {
						t.Fatal("first result blocked by second request")
					}
					if source == "melost" && (req.Page != 2 || req.Q != "蓝海 4K") || source == "melost2160" && (req.Page != 1 || req.Q != "蓝海") {
						t.Fatal(req)
					}
					items = append(items, map[string]any{"disk_name": "蓝海", "disk_type": "QUARK", "link": "https://pan.quark.cn/s/same001"}, map[string]any{"disk_name": "蓝海 UHD", "disk_type": "QUARK", "link": "https://pan.quark.cn/s/other002"})
				}
				b, _ := json.Marshal(map[string]any{"code": 200, "data": map[string]any{"list": items}})
				return &http.Response{StatusCode: 200, Body: io.NopCloser(strings.NewReader(string(b)))}, nil
			})}
			if v := search(context.Background(), task{source, "蓝海"}, &channelHealth{}, out); len(v) > 0 {
				out <- v
			}
			if len(calls) != 2 || len(out) != 2 {
				t.Fatalf("missing broader catalogue search for %s, %v", source, calls)
			}
			first, second := string(<-out), string(<-out)
			if !strings.Contains(first, "same001") || strings.Contains(second, "same001") || !strings.Contains(second, "other002") {
				t.Fatal("independent rows required")
			}
		})
	}
}

func TestDirectCatalogueFollowupsAreBounded(t *testing.T) {
	for _, scenario := range []string{"rate-limit", "strong", "cancel", "no-result"} {
		t.Run(scenario, func(t *testing.T) {
			original := catalogueHTTP
			defer func() { catalogueHTTP = original }()
			ctx, cancel := context.WithCancel(context.Background())
			defer cancel()
			requests := 0
			catalogueHTTP = &http.Client{Transport: transportStub(func(r *http.Request) (*http.Response, error) {
				requests++
				status := 200
				items := []map[string]any{}
				switch scenario {
				case "rate-limit":
					status = 429
				case "strong":
					for _, id := range []string{"film001", "film002", "film003", "film004"} {
						items = append(items, map[string]any{"disk_name": "蓝海 4K", "disk_type": "QUARK", "link": "https://pan.quark.cn/s/" + id})
					}
				case "cancel":
					cancel()
				}
				b, _ := json.Marshal(map[string]any{"code": 200, "data": map[string]any{"list": items}})
				return &http.Response{StatusCode: status, Body: io.NopCloser(strings.NewReader(string(b)))}, nil
			})}
			out := make(chan []byte, 4)
			search(ctx, task{"melost", "蓝海"}, &channelHealth{}, out)
			if requests != 1 || len(out) > 1 {
				t.Fatal("unnecessary follow-up", requests, len(out))
			}
		})
	}
}

func TestSixQueriesKeepInternationalDianying4K(t *testing.T) {
	const second = "Endless Nights"
	for _, fourth := range []string{"长夜 S01", "长夜 4K", "漫漫长夜"} {
		names := []string{"长夜", second, "漫长的夜", fourth, "长夜第一季", "nights"}
		jobs := plan(names)
		if len(jobs) > 40 {
			t.Fatal("job cap exceeded", len(jobs))
		}
		seen := map[task]bool{}
		for _, j := range jobs {
			seen[j] = true
		}
		for _, want := range []task{{"dianying4k", second}, {"ikantv", second}, {"Quark_Movies", fourth}, {"dianyingshare", "长夜"}} {
			if !seen[want] {
				t.Fatal("missing query", want)
			}
		}
	}
}

func TestMelostHostBudgetAnd429(t *testing.T) {
	for _, scenario := range []string{"first-limited", "second-limited", "all-full", "short", "empty-2160"} {
		t.Run(scenario, func(t *testing.T) {
			original := catalogueHTTP
			defer func() { catalogueHTTP = original }()
			health := &channelHealth{}
			out := make(chan []byte, 12)
			pages, plain, requests := 0, 0, 0
			catalogueHTTP = &http.Client{Transport: transportStub(func(r *http.Request) (*http.Response, error) {
				var req struct {
					Q    string
					Page int
				}
				if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
					t.Fatal(err)
				}
				requests++
				if req.Page == 2 {
					pages++
				}
				if req.Q == "蓝海" {
					plain++
				}
				status, count := 200, 40
				switch scenario {
				case "first-limited":
					if requests == 1 {
						status = 429
					}
				case "second-limited":
					if requests == 2 {
						status = 429
					}
				case "short":
					count = 1
				case "empty-2160":
					if strings.HasSuffix(req.Q, "2160p") {
						count = 0
					}
				}
				list := make([]map[string]any, count)
				for i := range list {
					list[i] = map[string]any{"disk_name": "蓝海 Blue Sea", "disk_type": "QUARK", "link": "https://pan.quark.cn/s/test001"}
				}
				data, _ := json.Marshal(map[string]any{"code": 200, "data": map[string]any{"list": list}})
				return &http.Response{StatusCode: status, Body: io.NopCloser(strings.NewReader(string(data)))}, nil
			})}
			for _, job := range []task{{"melost", "蓝海"}, {"melost", "Blue Sea"}, {"melost2160", "蓝海"}} {
				search(context.Background(), job, health, out)
			}
			switch scenario {
			case "first-limited":
				if requests != 1 || len(out) != 0 {
					t.Fatal("requests after HTTP 429", requests)
				}
			case "second-limited":
				if requests != 2 || len(out) != 1 {
					t.Fatal("lost successful page or resent on 429", requests, len(out))
				}
			case "short":
				if pages != 0 {
					t.Fatal("short page had no more entries", pages)
				}
			case "all-full", "empty-2160":
				if requests != 5 || pages != 1 || plain != 1 {
					t.Fatal("queries did not share page and plain supplements", requests, pages, plain)
				}
			}
		})
	}
}

func TestLabelledExtrasCannotConsumeAFeatureSlot(t *testing.T) {
	labels := []string{"预告片", "花絮", "先导预告", "預告", "幕后特辑", "幕后花絮", "Trailer", "TEASER", "Featurette", "片段", "彩蛋", "Sample"}
	var parts []string
	for n := range 3 {
		for _, label := range labels {
			parts = append(parts, label+"$https://pan.quark.cn/s/extra"+strings.Repeat("x", n)+strings.Repeat("z", len(parts)))
		}
	}
	parts = append(parts, "独家版本$https://pan.quark.cn/s/main987")
	body, _ := json.Marshal(map[string]any{"code": 1, "list": []map[string]any{{"vod_name": "蓝海", "vod_year": "2020", "vod_down_url": strings.Join(parts, "#")}}})
	q := task{"ouge", "蓝海"}
	hits, err := catalogueResults(q, body)
	entries := quarkBatch(q, hits).Groups["quark"]
	if err != nil || len(entries) != 1 || !strings.HasSuffix(entries[0]["url"], "main987") || entries[0]["note"] != "蓝海" || entries[0]["aka"] != "" {
		t.Fatal("extra consumed feature slot or leaked label", len(entries), err)
	}
}

func TestFeatureTitleIsNotAnExtraLabel(t *testing.T) {
	q := task{"ouge", "幕后玩家"}
	body := []byte(`{"code":1,"list":[{"vod_name":"幕后玩家","vod_down_url":"幕后玩家 4K$https://pan.quark.cn/s/right001#幕后玩家 预告$https://pan.quark.cn/s/wrong001"}]}`)
	hits, err := catalogueResults(q, body)
	rows := quarkBatch(q, hits).Groups["quark"]
	if err != nil || len(rows) != 1 || !strings.HasSuffix(rows[0]["url"], "right001") {
		t.Fatal("work title confused with bonus label", len(rows), err)
	}
}

func TestOriginalListingCountControlsNextPage(t *testing.T) {
	for _, n := range []int{1, 39, 40} {
		func() {
			original := catalogueHTTP
			defer func() { catalogueHTTP = original }()
			out := make(chan []byte, 4)
			requests := 0
			catalogueHTTP = &http.Client{Transport: transportStub(func(r *http.Request) (*http.Response, error) {
				requests++
				var req struct{ Page int }
				if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
					t.Fatal(err)
				}
				rows := make([]map[string]any, n)
				for i := range rows {
					rows[i] = map[string]any{"disk_name": "其他作品", "disk_type": "QUARK", "link": "https://pan.quark.cn/s/skip123"}
				}
				if req.Page == 2 {
					rows = []map[string]any{{"disk_name": "蓝海", "disk_type": "QUARK", "link": "https://pan.quark.cn/s/correct001"}}
				}
				data, _ := json.Marshal(map[string]any{"code": 200, "data": map[string]any{"list": rows}})
				return &http.Response{StatusCode: 200, Body: io.NopCloser(strings.NewReader(string(data)))}, nil
			})}
			search(context.Background(), task{"melost", "蓝海"}, &channelHealth{}, out)
			if n == 40 {
				if requests != 2 || len(out) != 2 || strings.Contains(string(<-out), "skip123") || !strings.Contains(string(<-out), "correct001") {
					t.Fatal("full but completely filtered page suppressed follow-up", requests)
				}
			} else if requests != 1 {
				t.Fatal("short original page should stop", n, requests)
			}
		}()
	}
}

func TestDiscOriginalDiscovery(t *testing.T) {
	seen := map[task]bool{}
	for _, j := range plan([]string{"北境之光"}) {
		seen[j] = true
	}
	for _, source := range []string{"melost", "melost2160", "melostDisc"} {
		q := task{source, "北境之光"}
		if !seen[q] || channel(q) {
			t.Fatal("missing independent direct query", q)
		}
	}
	rows, _, err := sourceListings(task{"melostDisc", "北境之光"}, []byte(`{"code":200,"data":{"list":[
		{"disk_type":"QUARK","disk_name":"北境之光 WEB 1080p","link":"https://pan.quark.cn/s/plain000"},
		{"disk_type":"QUARK","disk_name":"北境之光 1080p Blu-ray","link":"https://pan.quark.cn/s/bluray00"},
		{"disk_type":"QUARK","disk_name":"北境之光 4K","link":"https://pan.quark.cn/s/ultrahd0"}
	]}}`))
	if err != nil || len(rows) != 3 || !strings.Contains(rows[0].Title, "4K") || !strings.Contains(rows[1].Title, "Blu-ray") {
		t.Fatal("bad order", rows, err)
	}
}
