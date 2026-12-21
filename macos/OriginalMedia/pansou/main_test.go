package main

import (
	"pansou/model"
	"strings"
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
	if len(titles) != len(names) || !first[names[0]] || !first[names[1]] {
		t.Fatal("first wave must have channels and both leading titles")
	}
	for _, name := range names {
		if !titles[name] {
			t.Fatal("omitted alias")
		}
	}
}
