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


def premiere_year(dates, catalogue_year):
    evidence = []
    for date in dates:
        if not isinstance(date, dict):
            continue
        match = re.match(r"^\+((?:18|19|20)\d{2})-", str(date.get("time", "")))
        if match:
            evidence.append((int(match[1]), int(date.get("precision", 9))))
    if not evidence:
        return None
    earliest = min(year for year, _ in evidence)
    dated = min((year for year, precision in evidence if precision >= 10), default=earliest)
    # A standalone approximate year can precede the documented premiere.
    # Only correct that ambiguity with an independent matching catalogue year.
    if dated == earliest + 1 and str(dated) == str(catalogue_year):
        return dated
    return earliest


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("--dart", type=Path, help="Also write the native Flutter crosswalk.")
    parser.add_argument("--previous", type=Path, help="Reuse known entity IDs, rechecking their public identifiers.")
    args = parser.parse_args()
    last = args.previous or args.output
    known = {row[0]: (row[3], row[1]) for row in json.loads(last.read_text())["works"]} if last.is_file() else {}
    catalogue_year = {}
    catalogue_title = {}
    for start in (0, 100, 200):
        page = read("https://m.douban.com/rexxar/api/v2/subject_collection/movie_top250/items?" + urlencode({"start": start, "count": 100}))
        for film in page["subject_collection_items"]:
            film_id = str(film["id"])
            if re.fullmatch(r"\d+", film_id):
                catalogue_title[film_id] = str(film.get("title") or "").strip()
                shown = str(film.get("year") or film.get("card_subtitle") or "")
                year = re.match(r"^((?:18|19|20)\d{2})(?:$|\s|/)", shown)
                catalogue_year[film_id] = year[1] if year else ""
    ids = sorted(catalogue_year)
    works = []
    for start in range(0, len(ids), 25):
        block = ids[start:start + 25]
        values = " ".join(json.dumps(i) for i in block if i not in known)
        query = """SELECT DISTINCT ?id ?q ?imdb WHERE {
          VALUES ?id { %s } ?q wdt:P4529 ?id; wdt:P345 ?imdb .
        }""" % values
        rows = read("https://query.wikidata.org/sparql?" + urlencode({"query": query, "format": "json"}))["results"]["bindings"] if values else []
        mapping = defaultdict(set)
        for row in rows:
            mapping[row["id"]["value"]].add((row["q"]["value"].rsplit("/", 1)[-1], row["imdb"]["value"]))
        unique = {film_id: next(iter(pairs)) for film_id, pairs in mapping.items() if len(pairs) == 1}
        unique.update({i: known[i] for i in block if i in known})
        requested = {q for q, imdb in unique.values() if re.fullmatch(r"Q\d+", q) and re.fullmatch(r"tt\d{6,10}", imdb)}
        # A single entity response keeps its date precision, language variants,
        # Wikipedia article title and identifiers together.
        for offset in range(0, len(requested), 6):
            batch = sorted(requested)[offset:offset + 6]
            entities = read("https://www.wikidata.org/w/api.php?" + urlencode({
                "action": "wbgetentities", "ids": "|".join(batch), "format": "json",
                "props": "labels|aliases|claims|sitelinks", "sitefilter": "enwiki|zhwiki",
                "languages": "zh-cn|zh-hans|zh|en|mul",
            }))["entities"]
            for film_id, (qid, imdb) in unique.items():
                if qid not in entities:
                    continue
                entity = entities[qid]
                def facts(prop):
                    return [c["mainsnak"].get("datavalue", {}).get("value") for c in entity.get("claims", {}).get(prop, [])
                            if c.get("rank") != "deprecated"]
                if set(facts("P345")) != {imdb} or film_id not in facts("P4529"):
                    continue
                year = premiere_year(facts("P577"), catalogue_year[film_id])
                labels = entity.get("labels", {})
                sitelinks = entity.get("sitelinks", {})
                article = sitelinks.get("enwiki", {}).get("title", "")
                article = re.sub(r" \((?:\d{4} )?(?:American |British |animated )?film\)$", "", article, flags=re.I)
                aliases = entity.get("aliases", {})
                candidates = [catalogue_title[film_id]] + [labels.get(lang, {}).get("value") for lang in ("zh-cn", "zh-hans", "zh", "en", "mul")]
                candidates += [article, sitelinks.get("zhwiki", {}).get("title")]
                candidates += [v.get("text") for v in facts("P1476") if isinstance(v, dict)]
                candidates += [v.get("value") for lang in ("zh-cn", "zh-hans", "zh", "en") for v in aliases.get(lang, [])]
                names = list(dict.fromkeys(n for n in candidates if isinstance(n, str) and 1 < len(n.strip()) <= 150))
                if names and year:
                    works.append([film_id, imdb, int(year), qid, names[:32]])
    if len(works) < 100 or (set(known) & set(ids)) - {w[0] for w in works}:
        raise RuntimeError("Incomplete catalogue; retained previous output")
    data = {"schema": 1, "source": "Wikidata (CC0); Douban catalogue titles and release years", "works": sorted(works)}
    args.output.write_text(json.dumps(data, ensure_ascii=False, separators=(",", ":")) + "\n")
    if args.dart:
        def literal(value):
            return json.dumps(value, ensure_ascii=False).replace("$", "\\u0024")
        lines = ["// Wikidata CC0 and Douban catalogue titles. Refresh with scripts/refresh_work_identities.py.",
                 "const cinemaPublicFilms = <String, (String, String, List<String>)>{"]
        for film_id, imdb, premiere, _, names in data["works"]:
            aliases = ", ".join(literal(name) for name in names)
            lines.append(f"  {literal(film_id)}: ({literal(imdb)}, {literal(str(premiere))}, [{aliases}]),")
        args.dart.write_text("\n".join([*lines, "};", ""]))
    print(f"{len(works)} unambiguous Wikidata works")


if __name__ == "__main__":
    main()
