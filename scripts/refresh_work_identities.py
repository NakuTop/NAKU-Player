#!/usr/bin/env python3
"""Refresh the small public Wikidata film crosswalk shipped for cold searches."""
import argparse
import json
import re
import time
from collections import defaultdict
from pathlib import Path
from urllib.parse import urlencode
from urllib.request import Request, urlopen


def read(url):
    for attempt in range(3):
        try:
            headers = {"User-Agent": "NAKUPlayer/4.0 (https://github.com/NakuTop/NAKU-Player)", "Referer": "https://m.douban.com/movie/"}
            with urlopen(Request(url, headers=headers), timeout=35) as response:
                return json.load(response)
        except (OSError, ValueError):
            if attempt == 2:
                raise
            time.sleep(1 + attempt)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("--dart", type=Path, help="Also write the native Flutter crosswalk.")
    args = parser.parse_args()
    ids = set()
    for start in (0, 100, 200):
        page = read("https://m.douban.com/rexxar/api/v2/subject_collection/movie_top250/items?" + urlencode({"start": start, "count": 100}))
        ids.update(row["id"] for row in page["subject_collection_items"] if re.fullmatch(r"\d+", str(row["id"])))
    works = []
    for start in range(0, len(ids), 25):
        values = " ".join(json.dumps(i) for i in sorted(ids)[start:start + 25])
        query = """SELECT ?id ?q ?imdb ?date ?en ?zh ?han ?ori WHERE {
  VALUES ?id { %s } ?q wdt:P4529 ?id; wdt:P345 ?imdb; wdt:P577 ?date .
  OPTIONAL { ?q rdfs:label ?en . FILTER(LANG(?en)="en") }
  OPTIONAL { ?q rdfs:label ?zh . FILTER(LANG(?zh)="zh") }
  OPTIONAL { ?q rdfs:label ?han . FILTER(LANG(?han)="zh-hans") }
  OPTIONAL { ?q wdt:P1476 ?ori }
}""" % values
        rows = read("https://query.wikidata.org/sparql?" + urlencode({"query": query, "format": "json"}))["results"]["bindings"]
        by_id = defaultdict(list)
        for row in rows:
            fields = {key: obj["value"] for key, obj in row.items()}
            by_id[fields["id"]].append(fields)
        for film_id, matches in by_id.items():
            identities = {(r["q"].rsplit("/", 1)[-1], r["imdb"]) for r in matches}
            if len(identities) != 1:
                continue
            entity, imdb = identities.pop()
            if not re.fullmatch(r"tt\d{6,10}", imdb):
                continue
            names = list(dict.fromkeys(r[key] for key in ("han", "zh", "en", "ori") for r in matches if r.get(key)))
            year = min(r["date"][:4] for r in matches)
            if names and year.isdigit():
                works.append([film_id, imdb, int(year), entity, names])
    if len(works) < 100:
        raise RuntimeError("Incomplete catalogue; retained previous output")
    data = {"schema": 1, "source": "Wikidata (CC0)", "works": sorted(works)}
    args.output.write_text(json.dumps(data, ensure_ascii=False, separators=(",", ":")) + "\n")
    if args.dart:
        def literal(value):
            return json.dumps(value, ensure_ascii=False).replace("$", "\\u0024")
        lines = ["// Wikidata CC0. Source and update procedure: scripts/refresh_work_identities.py.",
                 "const cinemaPublicFilms = <String, (String, String, List<String>)>{"]
        for film_id, imdb, premiere, _, names in data["works"]:
            aliases = ", ".join(literal(name) for name in names)
            lines.append(f"  {literal(film_id)}: ({literal(imdb)}, {literal(str(premiere))}, [{aliases}]),")
        args.dart.write_text("\n".join([*lines, "};", ""]))
    print(f"{len(works)} unambiguous Wikidata works")


if __name__ == "__main__":
    main()
