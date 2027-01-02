// One-shot, read-only public search. No account, no persistent index and no
// listening socket. Names and candidate links only pass through process pipes.
package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"github.com/PuerkitoBio/goquery"
	"html"
	"io"
	"log"
	"net"
	"net/http"
	"net/url"
	"os"
	"pansou/config"
	"pansou/model"
	"pansou/plugin"
	"pansou/plugin/aipan"
	"pansou/plugin/quarkres"
	"pansou/util"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"sync"
	"syscall"
	"time"
	"unicode"
	"unicode/utf8"
)

type batch struct {
	Groups map[string][]map[string]string `json:"merged_by_type"`
}
type task struct{ source, title string }

// Keep slow catalogues from occupying every slot. The first wave
// includes both the local and the international title on Quark channels.
func plan(names []string) []task {
	channels := strings.Fields("Quark_Movies quark_res gotopan dianying4k Oscar_4Kmovies QuarkFree kuakedongman ucquark SharePanFilms Netdisk_Movies PanjClub Q_dongman yunpanx tgsearchers7 bdwpzhpd dianyingshare")
	limits := [...]int{16, 5, 2, 2, 1, 1}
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
	// A technical suffix is a useful channel query, but not a distinct
	// spelling. Prefer a genuine alias on independent directory hosts.
	quarkresSlots := 4
	if len(queries) > 0 {
		q := strings.TrimRight(queries[0], "。！？!? ")
		if q != "" {
			if len([]rune(titleKey(q))) >= 2 && len([]rune(q)) <= 100 {
				alternate := directoryQuery(q)
				jobs = append(jobs, task{"meitizy", q}, task{"yunsou", q}, task{"panso", alternate}, task{"ikantv", q}, task{"melost", q})
				// Full-text indexes treat 4K and 2160p as unrelated terms.
				if !uhdLabel.MatchString(q) {
					jobs = append(jobs, task{"melost2160", q})
				}
				// The share is often named in Chinese but its MKV files
				// are indexed only under the international title.
				if strings.IndexFunc(q, func(r rune) bool { return unicode.Is(unicode.Han, r) }) >= 0 {
					for _, name := range queries[1:] {
						if utf8.RuneCountInString(name) <= 100 && internationalTitle.MatchString(name) && !uhdLabel.MatchString(name) {
							jobs = append(jobs, task{"melost", name})
							break
						}
					}
				}
				for _, raw := range queries[1:] {
					name := strings.TrimRight(raw, "。！？!? ")
					if utf8.RuneCountInString(name) > 100 || utf8.RuneCountInString(titleKey(name)) < 2 ||
						titleKey(name) == titleKey(q) || technicalQuery.MatchString(name) || directorySeason.MatchString(name) {
						continue
					}
					jobs = append(jobs, task{"ikantv", name})
					if alternate == q {
						alternate = name
					}
					break
				}
				if titleKey(alternate) != titleKey(q) && len([]rune(titleKey(alternate))) >= 2 && len([]rune(alternate)) <= 100 {
					jobs = append(jobs, task{"yunsou", alternate})
					quarkresSlots--
				}
			}
			jobs = append(jobs, task{"ouge", q}, task{"quark4k", q})
		}
	}
	for i, q := range queries {
		if i == 0 && !strings.HasSuffix(strings.ToUpper(q), " 4K") {
			jobs = append(jobs, task{"aipan", q})
		}
		if i < quarkresSlots {
			jobs = append(jobs, task{"quarkres", q})
		}
	}
	// Spend only repeat-channel slots on additional direct queries.
	// Never drop a whole provider, an alias, or raise the 40-job cap.
	total := len(jobs)
	for i := range queries {
		total += limits[i]
	}
	if total > 40 {
		// Keep all four leading channels for the second spelling, including
		// dianying4k. Retire a repeat of a lower-priority scoped term first.
		for i := len(queries) - 1; i >= 2 && total > 40; i-- {
			if limits[i] > 1 && (technicalQuery.MatchString(queries[i]) || directorySeason.MatchString(queries[i])) {
				limits[i]--
				total--
			}
		}
		if total > 40 {
			cut := min(total-40, limits[1]-4)
			limits[1] -= cut
			total -= cut
		}
		for i := len(queries) - 1; i >= 2 && total > 40; i-- {
			if limits[i] > 1 {
				limits[i]--
				total--
			}
		}
	}
	for i, c := range channels {
		for n, q := range queries {
			if i < limits[n] {
				jobs = append(jobs, task{c, q})
			}
		}
	}
	// Spend only a spare slot. Never evict UHD or a translated title.
	if len(jobs) < 40 && len(queries) != 0 {
		q := strings.TrimRight(queries[0], "。！？!? ")
		if n := utf8.RuneCountInString(titleKey(q)); n >= 2 && n <= 100 && !technicalQuery.MatchString(q) && !discLabel.MatchString(q) {
			jobs = append(jobs, task{"melostDisc", q})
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

// Only inspect plain public search responses. Never follow an index-provided
// link or mix the search process with the user's drive session.
var publicShare = regexp.MustCompile(`https://pan\.quark\.cn/s/[a-zA-Z0-9_-]{5,64}(?:[/?#][^\s"'<>]*)?`)
var catalogueYear = regexp.MustCompile(`^(?:19|20)\d{2}$`)

func catalogueLinks(s string) []model.Link {
	var links []model.Link
	for _, m := range publicShare.FindAllStringIndex(s, 40) {
		if m[1] < len(s) {
			next, _ := utf8.DecodeRuneInString(s[m[1]:])
			if !unicode.IsSpace(next) && !strings.ContainsRune("\"'<>，。、；！）】》", next) {
				continue
			}
		}
		raw := s[m[0]:m[1]]
		if quarkShare(raw) {
			links = append(links, model.Link{Type: "quark", URL: raw})
		}
	}
	return links
}

// MacCMS labels identify bonus links, never the work itself. Filter before
// spending any of the per-work link budget; only vod_name carries identity.
var bonusLabel = regexp.MustCompile(`(?i)预告|預告|花絮|先导片|先導片|幕后|幕後|特辑|特輯|彩蛋|片段|片花|宣传片|宣傳片|抢先看|搶先看|(?:^|[^a-z])(?:trailers?|teasers?|featurettes?|clips?|sample|behind[ ._-]+the[ ._-]+scenes)(?:[^a-z]|$)`)

func catalogueResults(t task, b []byte) ([]model.SearchResult, error) {
	var entries []model.SearchResult
	key := titleKey(t.title)
	if len([]rune(key)) < 2 {
		return nil, nil
	}
	if t.source == "ouge" {
		var data struct {
			Code int `json:"code"`
			List []struct {
				Name     string `json:"vod_name"`
				Year     string `json:"vod_year"`
				Download string `json:"vod_down_url"`
			} `json:"list"`
		}
		if err := json.Unmarshal(b, &data); err != nil || data.Code != 1 {
			return nil, io.ErrUnexpectedEOF
		}
		for _, r := range data.List {
			if !strings.Contains(titleKey(r.Name), key) {
				continue
			}
			var links []model.Link
			seen := make(map[string]bool)
			for _, raw := range strings.Split(r.Download, "$$$") {
				// MacCMS supports label$url#label$url as well as bare links.
				// Only accept a complete field, never a URL inside a redirect.
				for _, field := range strings.Split(raw, "#") {
					label, value, labelled := strings.Cut(field, "$")
					if labelled {
						// A work name can itself contain a term like "幕后".
						extra := strings.ReplaceAll(label, r.Name, "")
						if len(label) > 256 || strings.Contains(label, "://") || nonVideoCard.MatchString(extra) || bonusLabel.MatchString(extra) {
							continue
						}
					} else {
						value = field
					}
					if u := strings.TrimSpace(value); quarkShare(u) && !seen[u] {
						seen[u] = true
						links = append(links, model.Link{Type: "quark", URL: u})
						if len(links) == 32 {
							break
						}
					}
				}
				if len(links) == 32 {
					break
				}
			}
			if len(links) == 0 {
				continue
			}
			h := model.SearchResult{Title: r.Name, Links: links}
			if catalogueYear.MatchString(r.Year) {
				h.Tags = []string{r.Year}
			}
			entries = append(entries, h)
		}
		return entries, nil
	}
	// Flarum search sometimes returns the latest posts instead of matches.
	// Bind each link to the discussion's own first post by id, never by order.
	type ref struct {
		ID   string
		Type string
	}
	var page struct {
		Data []struct {
			Type          string
			Attributes    struct{ Title string }
			Relationships struct{ FirstPost struct{ Data ref } }
		}
		Included []struct {
			Type, ID   string
			Attributes struct{ ContentHtml string }
		}
	}
	if json.Unmarshal(b, &page) != nil || page.Data == nil {
		return nil, io.ErrUnexpectedEOF
	}
	posts := map[string]string{}
	for _, p := range page.Included {
		if p.Type == "posts" && p.ID != "" {
			posts[p.ID] = p.Attributes.ContentHtml
		}
	}
	for _, row := range page.Data {
		post := row.Relationships.FirstPost.Data
		name := strings.TrimSpace(row.Attributes.Title)
		if row.Type != "discussions" || post.Type != "posts" || !strings.Contains(titleKey(name), key) {
			continue
		}
		links := catalogueLinks(html.UnescapeString(posts[post.ID]))
		if len(links) > 0 {
			entries = append(entries, model.SearchResult{Title: name, Links: links})
		}
	}
	return entries, nil
}

// Use the same macOS route and TLS checks on both attempts. Retry only a
// failed GET transport. An HTTP refusal, malformed record or cancelled
// search must not cause another request.
func readCatalogue(req *http.Request, client *http.Client) ([]byte, error) {
	ctx := req.Context()
	if req.Method == http.MethodGet {
		first, cancel := context.WithTimeout(ctx, 3100*time.Millisecond)
		b, err := readPage(client, req.Clone(first))
		cancel()
		var network net.Error
		temporary := errors.Is(err, io.EOF) || errors.Is(err, io.ErrUnexpectedEOF) ||
			errors.Is(err, syscall.ECONNRESET) || errors.As(err, &network) && network.Timeout()
		if !temporary || ctx.Err() != nil {
			return b, err
		}
	}
	return readPage(client, req)
}

var catalogueHTTP = &http.Client{CheckRedirect: func(*http.Request, []*http.Request) error {
	return http.ErrUseLastResponse
}}
var catalogueRejected = errors.New("catalogue rejected search")

func readPage(client *http.Client, req *http.Request) ([]byte, error) {
	res, err := client.Do(req)
	if err != nil {
		return nil, err
	}
	defer res.Body.Close()
	if res.StatusCode == http.StatusTooManyRequests && (req.URL.Hostname() == "www.panso.vip" || req.URL.Hostname() == "www.melost.cn") {
		return nil, directoryLimited
	}
	if res.StatusCode == http.StatusTooManyRequests && req.URL.Hostname() == "apis.451024.xyz" {
		delay := res.Header.Get("Retry-After")
		seconds, _ := strconv.Atoi(delay)
		if until, err := http.ParseTime(delay); err == nil {
			seconds = int(time.Until(until).Seconds()) + 1
		}
		return nil, cooldown{min(86400, max(30, seconds))}
	}
	if res.StatusCode != http.StatusOK {
		return nil, catalogueRejected
	}
	return util.ReadAllLimited(res.Body, 2<<20)
}

// These two directories return the public share on the result itself.
// Never request a redirect, a transfer or a file from a directory host.
var technicalQuery = regexp.MustCompile(`(?i)(?:^|[ ._-])(?:4K|UHD|(?:720|1080|2160)p?|(?:18|19|20)\d\d|S\d{1,2}(?:E\d{1,3})?)$`)
var internationalTitle = regexp.MustCompile("^[A-Za-z0-9][A-Za-z0-9 :&'.,!?_-]{2,99}$")
var catalogueMarkup = regexp.MustCompile("(?i)</?em>")
var catalogueNoise = regexp.MustCompile("(?i)(?:提取码|访问码|口令|密码|://|<|>|[\\x00-\\x1f])")
var memberBoundary = regexp.MustCompile("(?i)(?:^|[[:space:]])(?:file|folder):|[\\r\\n]+")
var mediaMember = regexp.MustCompile("(?i)\\.(?:mkv|mov|mp4|m4v)(?:$|[[:space:]])")
var discLabel = regexp.MustCompile("(?i)(?:blu[ ._-]?ray|bd[ ._-]?(?:remux|rip|mv)|br[ ._-]?rip|蓝光|藍光)")
var discPixels = regexp.MustCompile("(?i)(?:1080[pＰ]|1920[x×]1080)")
var hasLowTag = regexp.MustCompile("(?i)(?:1080[pＰ]|720[pＰ]|1920x1080)")

func shareLabel(raw string) string {
	if len(raw) > 1600 {
		return ""
	}
	title := strings.TrimSpace(catalogueMarkup.ReplaceAllString(html.UnescapeString(raw), ""))
	if title == "" || len(title) > 850 || catalogueNoise.MatchString(title) || nonVideoCard.MatchString(title) {
		return ""
	}
	return title
}

const listingPageSize = 40

func sourceListings(t task, b []byte) ([]model.SearchResult, bool, error) {
	full := false
	key := titleKey(t.title)
	if utf8.RuneCountInString(key) < 2 || len(b) > 2<<20 {
		return nil, false, io.ErrUnexpectedEOF
	}
	type choice struct {
		title, link, pass, edition string
		score                      int
	}
	var choices []choice
	add := func(title, link, pass, edition string, score int, memberMatch bool) {
		title = shareLabel(title)
		pass = strings.TrimSpace(pass)
		if title == "" || (!memberMatch && !strings.Contains(titleKey(title), key)) || !quarkShare(link) || len(pass) > 32 || strings.IndexFunc(pass, unicode.IsControl) >= 0 {
			return
		}
		if strings.HasPrefix(titleKey(catalogueTag.ReplaceAllString(title, "")), key) {
			score += 2
		}
		if uhdLabel.MatchString(title) {
			score += 4
		} else if discLabel.MatchString(title) && discPixels.MatchString(title) {
			score += 2
		}
		if directorySeason.MatchString(title) {
			score++
		}
		choices = append(choices, choice{title, link, pass, edition, score})
	}
	switch t.source {
	case "ikantv":
		var data struct {
			Code *int
			Data []struct {
				Title string
				Links []struct {
					Type, URL, Password string
					Work                string `json:"work_title"`
				}
			}
		}
		if json.Unmarshal(b, &data) != nil || data.Code == nil || *data.Code != 0 || data.Data == nil || len(data.Data) > 100 {
			return nil, false, io.ErrUnexpectedEOF
		}
		for _, row := range data.Data {
			for _, link := range row.Links {
				if !strings.EqualFold(link.Type, "quark") {
					continue
				}
				title := strings.TrimSpace(link.Work)
				if title == "" {
					title = row.Title
				}
				add(title, link.URL, link.Password, "", 0, false)
			}
		}
	case "melost", "melost2160", "melostDisc":
		var data struct {
			Code int
			Data struct {
				List []struct {
					Title       string `json:"disk_name"`
					Kind        string `json:"disk_type"`
					Pass        string `json:"disk_pass"`
					Link, Files string
					Enabled     *bool
					Size        int64
				}
			}
		}
		if json.Unmarshal(b, &data) != nil || data.Code != 200 || data.Data.List == nil || len(data.Data.List) > 100 {
			return nil, false, io.ErrUnexpectedEOF
		}
		// A full source page can collapse to one item after deduplicating
		// mirrors. A genuinely short page never warrants another request.
		full = len(data.Data.List) == listingPageSize
		for _, r := range data.Data.List {
			if !strings.EqualFold(r.Kind, "quark") || r.Enabled != nil && !*r.Enabled || r.Size < 0 || (r.Size > 0 && r.Size < 64<<20) || len(r.Files) > 64000 {
				continue
			}
			// An index can label a 1080p or even a ZIP as UHD. The member
			// summary is for queue order only, never proof of identity or quality.
			score := 0
			video, high, disc, matched := false, false, false, false
			// Highlight tags split international words. Keep member boundaries
			// so a subtitle cannot lend its name to an unrelated video.
			members := catalogueMarkup.ReplaceAllString(r.Files, "")
			for _, line := range memberBoundary.Split(members, -1) {
				if !mediaMember.MatchString(line) {
					continue
				}
				video = true
				if strings.Contains(titleKey(line), key) {
					matched = true
				}
				if uhdLabel.MatchString(line) && !hasLowTag.MatchString(line) {
					high = true
				} else if discLabel.MatchString(line) && discPixels.MatchString(line) {
					disc = true
				}
			}
			if !video && strings.Contains(r.Files, "file:") && !strings.Contains(r.Files, "folder:") {
				continue
			}
			if high {
				score += 9
			} else if disc {
				score += 4
			} else if video {
				score++
			}
			edition := ""
			if r.Size > 0 {
				edition = strconv.FormatInt(r.Size, 10)
			} else if members != "" {
				edition = members
			}
			add(r.Title, r.Link, r.Pass, edition, score, matched)
		}
	default:
		return nil, false, io.ErrUnexpectedEOF
	}
	sort.SliceStable(choices, func(i, j int) bool { return choices[i].score > choices[j].score })
	// Keep one fallback share per edition, after the distinct editions.
	seen, editions := map[string]bool{}, map[string]int{}
	var result, backups []model.SearchResult
	for _, c := range choices {
		u, _ := url.Parse(c.link)
		if seen[u.Path] {
			continue
		}
		seen[u.Path] = true
		hit := model.SearchResult{Title: c.title, Links: []model.Link{{URL: c.link, Type: "quark", Password: c.pass}}}
		if c.edition != "" {
			editions[c.edition]++
			if editions[c.edition] > 1 {
				if editions[c.edition] == 2 {
					backups = append(backups, hit)
				}
				continue
			}
		}
		result = append(result, hit)
	}
	result = append(result, backups...)
	return result[:min(8, len(result))], full, nil
}

func lookupListings(ctx context.Context, t task, page int, plain bool) ([]model.SearchResult, bool, error) {
	var req *http.Request
	var err error
	switch t.source {
	case "ikantv":
		req, err = http.NewRequestWithContext(ctx, http.MethodGet, "https://api.naspt.vip/api/open/pansou/search?kw="+url.QueryEscape(t.title)+"&limit=50", nil)
	case "melost", "melost2160", "melostDisc":
		q := t.title
		if !plain && t.source == "melostDisc" {
			q += " BluRay 1080p"
		} else if !plain && t.source == "melost2160" {
			q += " 2160p"
		} else if !plain && !uhdLabel.MatchString(q) {
			q += " 4K"
		}
		body, _ := json.Marshal(map[string]any{"q": q, "page": page, "size": listingPageSize, "type": "QUARK", "exact": false, "format": []string{}, "user": "", "exclude_user": []string{}, "share_time": ""})
		req, err = http.NewRequestWithContext(ctx, http.MethodPost, "https://www.melost.cn/v1/search/disk", bytes.NewReader(body))
		if err == nil {
			req.Header.Set("Content-Type", "application/json")
		}
	default:
		return nil, false, io.ErrUnexpectedEOF
	}
	if err != nil {
		return nil, false, err
	}
	req.Header.Set("User-Agent", "NAKUPlayer/4.4")
	req.Header.Set("Accept", "application/json")
	b, err := readPage(catalogueHTTP, req)
	if err != nil {
		return nil, false, err
	}
	return sourceListings(t, b)
}

// One helper handles one title. All spellings share at most one second
// page and one literal-title request. A 429 from any of them closes only
// this host for the rest of that lookup. Already returned rows stay valid.
type listingBudget struct {
	mu                           sync.Mutex
	limited, secondPage, literal bool
}

func (b *listingBudget) read(ctx context.Context, t task, page int, plain bool) ([]model.SearchResult, bool, error) {
	if err := ctx.Err(); err != nil {
		return nil, false, err
	}
	b.mu.Lock()
	if b.limited || page > 1 && b.secondPage || plain && b.literal {
		b.mu.Unlock()
		return nil, false, directoryLimited
	}
	if page > 1 {
		b.secondPage = true
	}
	if plain {
		b.literal = true
	}
	b.mu.Unlock()
	rows, full, err := lookupListings(ctx, t, page, plain)
	if errors.Is(err, directoryLimited) {
		b.mu.Lock()
		b.limited = true
		b.mu.Unlock()
	}
	return rows, full, err
}

// Stream the first page before attempting any supplemental request. Both
// requests share the original deadline and worker slot.
func searchListings(ctx context.Context, t task, budget *listingBudget, emit chan<- []byte) {
	first, full, err := budget.read(ctx, t, 1, false)
	if err != nil || ctx.Err() != nil {
		return
	}
	send := func(hits []model.SearchResult) {
		body, _ := json.Marshal(quarkBatch(t, hits))
		select {
		case emit <- body:
		case <-ctx.Done():
		}
	}
	send(first)
	seen := make(map[string]bool)
	strong := 0
	for _, hit := range first {
		seen[hit.Links[0].URL] = true
		if uhdLabel.MatchString(hit.Title) && !weakListing.MatchString(hit.Title) {
			strong++
		}
	}
	if ctx.Err() != nil || strong >= 4 || t.source == "melostDisc" {
		return
	}
	// The less common 2160p query can broaden to the literal title.
	// A full page of unrelated entries may hide a match on page two.
	plain := t.source == "melost2160"
	page := 2
	if plain {
		page = 1
	} else if !full {
		return
	}
	rows, _, err := budget.read(ctx, t, page, plain)
	if err != nil || ctx.Err() != nil {
		return
	}
	fresh := rows[:0]
	for _, row := range rows {
		if !seen[row.Links[0].URL] {
			fresh = append(fresh, row)
		}
	}
	if len(fresh) > 0 {
		send(fresh)
	}
}

func publicCatalogue(ctx context.Context, t task) ([]model.SearchResult, error) {
	target := "https://woog.nxog.eu.org/api.php/provide/vod?ac=detail&wd=" + url.QueryEscape(t.title)
	if t.source == "quark4k" {
		target = "https://quark4k.com/api/discussions?" + url.Values{"include": {"firstPost"}, "filter[q]": {t.title}, "page[limit]": {"20"}}.Encode()
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, target, nil)
	if err != nil {
		return nil, err
	}
	req.Header.Set("Accept", "application/json")
	req.Header.Set("User-Agent", "NAKUPlayer/4.4")
	body, err := readCatalogue(req, catalogueHTTP)
	if err != nil {
		return nil, err
	}
	return catalogueResults(t, body)
}

// Read only catalogue metadata. Both sources return untrusted text, not
// playback URLs. Never evaluate scripts or follow links to other origins.
type listing struct {
	Title string `json:"title"`
	Link  string `json:"link"`
	Type  string `json:"link_type"`
	URL   string `json:"url"`
	Code  string `json:"code"`
}

var uhdLabel = regexp.MustCompile(`(?i)(?:4[kＫ]|2160|\buhd\b)`)
var catalogueTag = regexp.MustCompile(`^(?:【(?:电影|夸克网盘|夸克|剧集|影视|4K|高清)】|(?:片名|名称|标题)[：:]|[《「『 ])+`)
var weakListing = regexp.MustCompile(`(?i)附.+作品|影评|解说|原声|花絮|预告|1080[pP]|720[pP]`)

func cataloguePage(t task, b []byte) ([]model.SearchResult, bool, error) {
	var data struct {
		Rows []listing `json:"data"`
		More bool      `json:"hasMore"`
	}
	switch t.source {
	case "meitizy":
		if err := json.Unmarshal(b, &data); err != nil || data.Rows == nil {
			return nil, false, io.ErrUnexpectedEOF
		}
	case "yunsou":
		// Use only the site's embedded JSON array. Each link, code and
		// label must belong to the very same row.
		_, rest, ok := bytes.Cut(b, []byte("var jsonData = '"))
		if !ok {
			return nil, false, io.ErrUnexpectedEOF
		}
		raw, _, ok := bytes.Cut(rest, []byte("';"))
		if !ok || json.Unmarshal(raw, &data.Rows) != nil || data.Rows == nil {
			return nil, false, io.ErrUnexpectedEOF
		}
	default:
		return nil, false, io.ErrUnexpectedEOF
	}
	q := titleKey(t.title)
	if len([]rune(q)) < 2 || len(data.Rows) > 100 {
		return nil, false, nil
	}
	var results []model.SearchResult
	for _, row := range data.Rows {
		title := strings.Trim(strings.TrimSpace(html.UnescapeString(row.Title)), "* ")
		if title == "" || len(title) > 1536 || strings.Contains(title, "://") ||
			strings.IndexFunc(title, unicode.IsControl) >= 0 || !strings.Contains(titleKey(title), q) {
			continue
		}
		raw, code := row.Link, ""
		if t.source == "yunsou" {
			raw, code = row.URL, strings.TrimSpace(row.Code)
		} else if row.Type != "quark" {
			continue
		}
		raw = strings.TrimSpace(raw)
		if !quarkShare(raw) || len(code) > 64 || strings.IndexFunc(code, unicode.IsControl) >= 0 {
			continue
		}
		results = append(results, model.SearchResult{Title: title, Links: []model.Link{{URL: raw, Type: "quark", Password: code}}})
		// A later page can still contain the requested feature if the
		// quality tag belongs to a title that only mentions the query.
		if uhdLabel.MatchString(title) && !weakListing.MatchString(title) &&
			strings.HasPrefix(titleKey(catalogueTag.ReplaceAllString(title, "")), q) {
			data.More = false
		}
	}
	return results, data.More && len(data.Rows) == 10, nil
}

type cooldown struct {
	Seconds int `json:"catalogue_retry_seconds"`
}

func (c cooldown) Error() string { return "catalogue rate limited" }

func requestPage(ctx context.Context, t task, page int) ([]model.SearchResult, bool, error) {
	var req *http.Request
	var err error
	if t.source == "meitizy" {
		body, _ := json.Marshal(map[string]any{"title": t.title, "page": page, "size": 10})
		req, err = http.NewRequestWithContext(ctx, http.MethodPost, "https://apis.451024.xyz/api/media/search", bytes.NewReader(body))
		if err == nil {
			req.Header.Set("Content-Type", "application/json")
		}
	} else {
		req, err = http.NewRequestWithContext(ctx, http.MethodGet, "https://wpys.cc/s/"+url.PathEscape(t.title)+".html", nil)
	}
	if err != nil {
		return nil, false, err
	}
	req.Header.Set("User-Agent", "NAKUPlayer/4.4")
	b, err := readCatalogue(req, catalogueHTTP)
	if err != nil {
		return nil, false, err
	}
	return cataloguePage(t, b)
}

// Bounded, incremental pagination. Never delay a usable first page while
// checking for an original on the second. All pages share one time budget.
func searchPages(ctx context.Context, t task, emit chan<- []byte) {
	for page := 1; page <= 2; page++ {
		hits, next, err := requestPage(ctx, t, page)
		if err != nil {
			if pause, ok := err.(cooldown); ok {
				data, _ := json.Marshal(pause)
				emit <- data
			}
			return
		}
		data, _ := json.Marshal(quarkBatch(t, hits))
		emit <- data
		if !next || page == 2 {
			return
		}
		select {
		case <-time.After(1200 * time.Millisecond):
		case <-ctx.Done():
			return
		}
	}
}

// Title fragments are search terms only. Neither a card nor a document
// authorizes playback. Dart checks the full work and each member afresh.
var genericPart = regexp.MustCompile(`^(?:第?[零一二三四五六七八九十百0-9]+[部季集篇章]|剧场版|特別篇|特别篇|最终章|大结局)$`)

func directoryQuery(name string) string {
	if at := strings.LastIndexAny(name, ":："); at > 0 {
		part := strings.TrimSpace(strings.TrimLeft(name[at:], ":："))
		if len([]rune(titleKey(part))) >= 3 && strings.IndexFunc(part, func(r rune) bool { return unicode.Is(unicode.Han, r) }) >= 0 && !genericPart.MatchString(part) {
			return part
		}
	}
	return name
}

type directoryCard struct {
	path, title string
	rank        int
}

var directoryLimited = errors.New("directory rate limited")
var documentPath = regexp.MustCompile(`^/doc/[a-zA-Z0-9_-]{8,96}$`)
var directorySeason = regexp.MustCompile(`(?i)(?:全\d+季|[0-9]+[-~至～][0-9]+季|第[一二三四五六七八九十0-9]+季|S\d\d)`)
var nonVideoCard = regexp.MustCompile(`(?i)\.(?:pdf|epub|mobi|azw3?|mp3|txt|srt|ass|torrent)$|音乐专辑|原声带|有声书|解说|花絮|预告|提取码|密码|://`)

func directoryCards(t task, b []byte) ([]directoryCard, error) {
	doc, err := goquery.NewDocumentFromReader(bytes.NewReader(b))
	if err != nil {
		return nil, err
	}
	key := titleKey(t.title)
	if len([]rune(key)) < 2 {
		return nil, nil
	}
	seen := map[string]bool{}
	cards := []directoryCard{}
	doc.Find(".search-item").EachWithBreak(func(i int, item *goquery.Selection) bool {
		if i >= 30 {
			return false
		}
		logo := item.Find(".search-item-logo").First()
		if !strings.Contains(logo.Text()+" "+logo.AttrOr("title", "")+" "+logo.AttrOr("alt", ""), "夸克") {
			return true
		}
		a := item.Find("a.search-item-title[href]").First()
		path := a.AttrOr("href", "")
		title := strings.Join(strings.Fields(a.Text()), " ")
		clean := titleKey(title)
		if !documentPath.MatchString(path) || seen[path] || len(title) > 512 || !strings.Contains(clean, key) || nonVideoCard.MatchString(title) {
			return true
		}
		seen[path] = true
		rank := 0
		if clean == key {
			rank += 3
		} else if strings.HasPrefix(clean, key) {
			rank += 2
		}
		if directorySeason.MatchString(title) {
			rank += 2
		}
		if uhdLabel.MatchString(title) {
			rank += 8
		} else if weakListing.MatchString(title) {
			rank -= 4
		}
		if uhdLabel.MatchString(item.Find(".search-item-info").Text()) {
			rank += 4
		}
		cards = append(cards, directoryCard{path, title, rank})
		return true
	})
	sort.SliceStable(cards, func(i, j int) bool { return cards[i].rank > cards[j].rank })
	// Prefer distinct editions over three mirrors of the same release.
	unique, mirrors := []directoryCard{}, []directoryCard{}
	labels := map[string]bool{}
	for _, card := range cards {
		k := titleKey(card.title)
		if labels[k] {
			mirrors = append(mirrors, card)
		} else {
			unique = append(unique, card)
			labels[k] = true
		}
	}
	return append(unique, mirrors...), nil
}

func documentLinks(card directoryCard, b []byte) []model.Link {
	doc, err := goquery.NewDocumentFromReader(bytes.NewReader(b))
	if err != nil {
		return nil
	}
	title, _, _ := strings.Cut(doc.Find("h1.doc-title, .resource-box h1").First().Text(), " - 网盘搜索")
	if strings.Join(strings.Fields(title), " ") != card.title {
		return nil
	}
	// Ignore site-navigation links, advertising and ambiguous multi-share pages.
	var link string
	doc.Find("a.jump-link[href]").EachWithBreak(func(_ int, a *goquery.Selection) bool {
		href := strings.TrimSpace(a.AttrOr("href", ""))
		if !quarkShare(href) {
			return true
		}
		if link != "" && link != href {
			link = ""
			return false
		}
		link = href
		return true
	})
	if link == "" {
		return nil
	}
	return []model.Link{{Type: "quark", URL: link}}
}

// Read only public HTML from one fixed host. No redirects, scripts, drive
// login, transfer or arbitrary detail URLs. Stream each match independently.
func searchDirectory(ctx context.Context, t task, emit chan<- []byte) {
	ctx, cancel := context.WithCancel(ctx)
	defer cancel()
	get := func(path string) ([]byte, error) {
		req, err := http.NewRequestWithContext(ctx, http.MethodGet, "https://www.panso.vip"+path, nil)
		if err != nil {
			return nil, err
		}
		req.Header.Set("User-Agent", "NAKUPlayer/4.4")
		return readPage(catalogueHTTP, req)
	}
	b, err := get("/search?q=" + url.QueryEscape(t.title))
	if err != nil {
		return
	}
	cards, err := directoryCards(t, b)
	if err != nil {
		return
	}
	var wg sync.WaitGroup
	queue := make(chan directoryCard, 3)
	for _, c := range cards[:min(len(cards), 3)] {
		queue <- c
	}
	close(queue)
	for range 2 {
		wg.Add(1)
		go func() {
			defer wg.Done()
			for card := range queue {
				if ctx.Err() != nil {
					return
				}
				b, err := get(card.path)
				if errors.Is(err, directoryLimited) {
					cancel()
					return
				}
				if err != nil {
					continue
				}
				links := documentLinks(card, b)
				if len(links) == 0 {
					continue
				}
				hit := model.SearchResult{Title: card.title, Links: links}
				data, err := json.Marshal(quarkBatch(t, []model.SearchResult{hit}))
				if err == nil {
					select {
					case emit <- data:
					case <-ctx.Done():
						return
					}
				}
			}
		}()
	}
	wg.Wait()
}

func channel(t task) bool {
	switch t.source {
	case "aipan", "quarkres", "quark4k", "ouge", "yunsou", "meitizy", "panso", "melost", "melost2160", "melostDisc", "ikantv":
		return false
	}
	return true
}

// A failed channel page is not a failed host. Only transport failures
// before any healthy page can close the shared channel queue.
type channelHealth struct {
	listings listingBudget
	mu       sync.Mutex
	failed   int
	reached  bool
	stop     context.CancelFunc
}

func (h *channelHealth) report(err error) {
	h.mu.Lock()
	defer h.mu.Unlock()
	var transport *url.Error
	if errors.As(err, &transport) || errors.Is(err, context.DeadlineExceeded) {
		h.failed++
		if !h.reached && h.failed == 3 && h.stop != nil {
			h.stop()
		}
	} else if err == nil {
		h.reached = true
	}
}
func (h *channelHealth) blocked() bool {
	h.mu.Lock()
	defer h.mu.Unlock()
	return !h.reached && h.failed >= 3
}

func fetch(ctx context.Context, t task) ([]model.SearchResult, error) {
	var catalog model.PluginSearchResult
	var problem error
	switch t.source {
	case "ikantv":
		hits, _, err := lookupListings(ctx, t, 1, false)
		return hits, err
	case "ouge", "quark4k":
		return publicCatalogue(ctx, t)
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

func search(parent context.Context, t task, health *channelHealth, emit chan<- []byte) (data []byte) {
	defer func() {
		if recover() != nil {
			data = nil
		}
	}()
	if channel(t) && health.blocked() {
		return nil
	}
	limit := 4200 * time.Millisecond
	if !channel(t) {
		limit = 6200 * time.Millisecond
	}
	ctx, cancel := context.WithTimeout(parent, limit)
	defer cancel()
	if t.source == "melost" || t.source == "melost2160" || t.source == "melostDisc" {
		searchListings(ctx, t, &health.listings, emit)
		return nil
	}
	if t.source == "panso" {
		searchDirectory(ctx, t, emit)
		return nil
	}
	if t.source == "meitizy" || t.source == "yunsou" {
		searchPages(ctx, t, emit)
		return nil
	}
	hits, err := fetch(ctx, t)
	if channel(t) {
		health.report(err)
	}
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
		if t.source == "ouge" && len(h.Tags) == 1 && catalogueYear.MatchString(h.Tags[0]) {
			year = h.Tags[0]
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
	noChannels := os.Getenv("NAKU_CHANNEL_PAUSE") == "1"
	noMedia := os.Getenv("NAKU_MEDIA_PAUSE") == "1"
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
	results := make(chan []byte, len(jobs)+2)
	for _, j := range jobs {
		if noChannels && channel(j) || noMedia && j.source == "meitizy" {
			continue
		}
		pending <- j
	}
	close(pending)
	hostCtx, stopChannels := context.WithCancel(ctx)
	defer stopChannels()
	health := channelHealth{stop: stopChannels}
	var group sync.WaitGroup
	for i := 0; i < 12; i++ {
		group.Add(1)
		go func() {
			defer group.Done()
			for job := range pending {
				if ctx.Err() != nil {
					return
				}
				parent := ctx
				if channel(job) {
					parent = hostCtx
				}
				if v := search(parent, job, &health, results); v != nil {
					results <- v
				}
			}
		}()
	}
	go func() { group.Wait(); close(results) }()
	ok := false
loop:
	for {
		select {
		case data, more := <-results:
			if !more {
				break loop
			}
			if len(data) > 0 && len(data) < 2<<20 {
				if !bytes.HasPrefix(data, []byte(`{"catalogue_retry_seconds":`)) {
					ok = true
				}
				if _, err := out.Write(append(data, '\n')); err != nil {
					return
				}
			}
		case <-ctx.Done():
			break loop
		}
	}
	if noChannels || health.blocked() {
		_, _ = out.Write([]byte("{\"channels_unreachable\":true}\n"))
	}
	if !ok {
		os.Exit(4)
	}
}
