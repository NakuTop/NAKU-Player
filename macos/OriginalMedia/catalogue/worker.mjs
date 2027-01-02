// Optional title directory. Only the search term leaves the player.
// Upstream hosts, paths, channels and response fields are fixed here.
const channels = [
  "Quark_Movies", "quark_res", "gotopan", "dianying4k", "Oscar_4Kmovies", "QuarkFree",
  "kuakedongman", "ucquark", "SharePanFilms", "Netdisk_Movies", "PanjClub", "Q_dongman",
  "yunpanx", "tgsearchers7", "bdwpzhpd", "dianyingshare",
];
const key = text => text.normalize("NFKC").toLowerCase().replace(/[^\p{L}\p{N}]/gu, "");
const share = /^https:\/\/pan\.quark\.cn\/s\/([a-zA-Z0-9_-]{5,64})\/?$/;
const unsafe = /https?:|[:：]\/\/|提取码|口令|访问码|密码|验证码|token\b|cookie\b|[\x00-\x1f]/i;
const empty = status => new Response(null, { status, headers: {"Cache-Control":"no-store"} });

async function records(response, terms) {
  const rows = [];
  let post = null, recognised = false;
  const queries = terms.map(key);
  const start = {
    element(element) {
      recognised = true;
      post = { ids: new Set(), text: "" };
      element.onEndTag(() => {
        const {ids, text} = post;
        post = null;
        if (!ids.size || ids.size > 3 || rows.length >= 32) return;
        // A public share may be printed beside the title instead of on
        // a separate line. Only remove the exact link already bound to
        // this post. Other URLs, passwords and tokens remain disqualifying.
        const title = text.split("\n").map(line => line
          .replace(/https:\/\/pan\.quark\.cn\/s\/([a-zA-Z0-9_-]{5,64})\/?(?=\s|$)/g,
            (url,id) => ids.has(id) ? "" : url).trim()
          .replace(/^(?:【标题】|片名|名称|资源名称|影片名称|标题)\s*[:：]\s*/, "")
          .replace(/&(?:nbsp|#160|#xA0);/gi, " ").replaceAll("&amp;", "&"))
          .find(line => line && !unsafe.test(line) && queries.some(q => key(line).includes(q))
            && !/^(?:简介|描述|链接|导演|演员|标签|剧情|豆瓣|下载|故事背景|该片讲述|该剧讲述|本片讲述)/.test(line)
            && !/^(?:.{18,}[，。；！？])/.test(line));
        if (!title || title.length > 200) return;
        for (const id of ids) rows.push({title, id});
      });
    }
  };
  const parsed = new HTMLRewriter()
    .on(".tgme_channel_history", {element() { recognised = true; }})
    .on(".tgme_widget_message[data-post]", start)
    .on(".tgme_widget_message_text", {text({text}) {
      if (post && post.text.length < 1200) post.text += text.slice(0,1200-post.text.length);
    }})
    .on(".tgme_widget_message_text br", {element() {
      if (post && post.text.length < 1200) post.text += "\n";
    }})
    .on(".tgme_widget_message a[href]", {element(el) {
      const match = share.exec(el.getAttribute("href") ?? "");
      if (match && post && post.ids.size < 4) post.ids.add(match[1]);
    }})
    .transform(response);
  let total = 0;
  for await (const part of parsed.body) {
    total += part.byteLength;
    if (total > 1024 * 1024) throw Error("Page too large");
  }
  // A generic HTML interstitial is not evidence of an empty search.
  if (!recognised) throw Error("Unrecognised catalogue response");
  return rows;
}

async function page(channel, name, signal, names) {
  const url = new URL("https://t.me/s/" + channel);
  url.searchParams.set("q", name);
  const response = await fetch(url, {signal, redirect:"manual", headers:{Accept:"text/html"}});
  if (!response.ok || !response.headers.get("Content-Type")?.includes("text/html")) {
    await response.body?.cancel();
    throw Error("Unavailable");
  }
  return records(response, names);
}

async function lookup(names, publish) {
  // Ask several channels about the plain title and compact title variants
  // immediately, before a slow channel can consume the entire deadline.
  const jobs = [];
  const limits = [16,6,4,3];
  // Rotate the starting spelling per channel. The first six requests
  // cover six distinct channels even when several aliases are provided.
  // Keep all original per-term limits and the same overall request cap.
  const rotations = channels.map((channel,i) => {
    const terms = names.filter((_,j) => i < limits[j]);
    // The fourth spelling can only run on channels 0–2. Give it a
    // first-wave slot too, without delaying the primary query.
    const start = names.length === 4 && i === 2 ? 3 :
      names.length === 4 && i === 3 ? 2 : i % terms.length;
    return [...terms.slice(start), ...terms.slice(0,start)];
  });
  for (let round=0;round<names.length;round++) {
    for (const [i,terms] of rotations.entries()) {
      if (round < terms.length) jobs.push([channels[i],terms[round]]);
    }
  }
  const expected = jobs.length;
  const hits = new Map();
  const deadline = AbortSignal.timeout(4600);
  let completed = 0;
  await Promise.all(Array.from({length:6}, async () => {
    while (!deadline.aborted && jobs.length) {
      const [channel, title] = jobs.shift();
      try {
        // Isolate a hanging channel. It cannot occupy a slot for a whole wave.
        const request = AbortSignal.timeout(1900);
        const rows = await page(channel, title, AbortSignal.any([deadline, request]), names);
        completed++;
        const fresh = [];
        for (const row of rows) {
          const k = row.id + "/" + row.title;
          if (hits.size < 100 && !hits.has(k)) {
            hits.set(k,row);
            fresh.push(row);
          }
        }
        if (fresh.length) publish?.(fresh);
      } catch { /* preserve independent results */ }
    }
  }));
  return {hits:[...hits.values()],completed,expected};
}

// Health check uses a constant, non-personal query. Return no results,
// request data or server identifiers. Up to one check per edge per 10 min.
async function readiness(url,env,ctx) {
  const key = new Request(url.origin+"/health-index-v1");
  const prior = await caches.default.match(key).catch(()=>null);
  if (prior) return empty(200);
  if (!env.LIMITER || !(await env.LIMITER.limit({key:"health"})).success) return empty(429);
  const signal = AbortSignal.timeout(2800);
  const hits = await Promise.all([channels[1],channels[3]].map(c =>
    page(c, "4K", signal, ["4K"]).catch(()=>[])));
  if (!hits.some(rows=>rows.length)) return empty(503);
  ctx.waitUntil(caches.default.put(key,new Response(null,{
    headers:{"Cache-Control":"public, max-age=600"}
  })).catch(()=>{}));
  return empty(200);
}

const inflight = new Map();
export default {
  async fetch(req,env,ctx) {
    const url = new URL(req.url);
    if (url.pathname === "/" && !url.search && ["GET","HEAD"].includes(req.method)) {
      return readiness(url,env,ctx);
    }
    if (url.pathname !== "/v1/catalogue" || url.search) return empty(404);
    if (req.method !== "POST") return empty(405);
    if (!/^application\/json(?:;|$)/i.test(req.headers.get("Content-Type") || "")) return empty(415);
    const length = Number(req.headers.get("Content-Length"));
    if (!Number.isInteger(length) || length < 0 || length > 1024) return empty(413);
    if (!env.LIMITER || !(await env.LIMITER.limit({key:req.headers.get("CF-Connecting-IP") || "local"})).success) return empty(429);
    if (req.headers.has("Content-Encoding")) return empty(415);
    if (!req.body) return empty(400);
    // Chunked POSTs can lack Content-Length. Enforce the limit while reading.
    const bytes = new Uint8Array(1024);
    let seen = 0;
    let body;
    try {
      for await (const chunk of req.body) {
        if (chunk.byteLength > bytes.length - seen) return empty(413);
        bytes.set(chunk, seen);
        seen += chunk.byteLength;
      }
      body = JSON.parse(new TextDecoder('utf-8', {fatal:true}).decode(bytes.subarray(0,seen)));
    } catch {return empty(400);}
    const names = body?.names;
    if (!Array.isArray(names) || names.length < 1 || names.length > 4 || new Set(names).size !== names.length ||
        Object.keys(body).length !== 1 || !names.every(s =>
          typeof s === "string" && s.length <= 100 && [...key(s)].length >= 2 &&
          !unsafe.test(s) && !s.includes("://"))) return empty(400);
    const digest = await crypto.subtle.digest("SHA-256",new TextEncoder().encode(JSON.stringify(names)));
    const cacheKey = new Request(url.origin+"/catalogue-v1/"+Array.from(new Uint8Array(digest),n=>n.toString(16).padStart(2,"0")).join(""));
    const prior = await caches.default.match(cacheKey).catch(()=>null);
    const send = data => Response.json(data,{headers:{"Cache-Control":"no-store"}});
    const saved = prior && await prior.json().catch(()=>null);
    const usable = Array.isArray(saved?.hits) && saved.hits.length;
    const stamp = Number(prior?.headers.get("X-Checked-At") || 0);
    // A partially completed wave gets a short grace period. Preserve
    // the previous successful rows until the replacement is ready.
    const fresh = Date.now() - stamp < (prior?.headers.get("X-Coverage") === "complete" ? 900000 : 60000);
    if (usable && fresh) return send({hits:saved.hits});

    // Only share plain data between requests. Streams belong to the original
    // request. A second reader can consume its completed result as JSON.
    const previous = inflight.get(cacheKey.url);
    if (previous) {
      if (usable) return send({hits:saved.hits});
      const other = await previous;
      return other.completed ? send({hits:other.hits}) : empty(503);
    }
    if (inflight.size >= 8) return usable ? send({hits:saved.hits}) : empty(503);

    const streaming = !usable && req.headers.get("Accept") === "application/x-ndjson";
    let output = null;
    const stream = streaming ? new ReadableStream({
      start(controller) { output = controller; },
      cancel() { output = null; }
    }) : null;
    const emit = hits => {
      if (!output) return;
      try {
        output.enqueue(new TextEncoder().encode(JSON.stringify({hits}) + "\n"));
      } catch { output = null; }
    };
    const task = lookup(names,emit).finally(()=>inflight.delete(cacheKey.url));
    inflight.set(cacheKey.url,task);
    ctx.waitUntil(task.then(async ({hits,completed,expected})=>{
      if (output) {
        if (!hits.length) emit([]);
        output?.close();
      }
      // Never overwrite a useful directory with a failed refresh or cache
      // an empty lookup. Every cached entry still needs device verification.
      if (!hits.length || completed < 4) return;
      const data = completed < expected && usable
        ? [...new Map([...hits,...saved.hits].map(row=>[row.id+"/"+row.title,row])).values()].slice(0,100)
        : hits;
      await caches.default.put(cacheKey,Response.json({hits:data},{
        headers:{"Cache-Control":"public, max-age=21600","X-Checked-At":String(Date.now()),
          "X-Coverage":completed===expected ? "complete" : "partial"}
      })).catch(()=>{});
    }).catch(()=>{ try { output?.close(); } catch {} }));
    if (usable) return send({hits:saved.hits});
    if (streaming) return new Response(stream,{headers:{
      "Content-Type":"application/x-ndjson","Cache-Control":"no-store, no-transform",
      "X-Content-Type-Options":"nosniff"
    }});
    const {hits,completed} = await task;
    return completed ? send({hits}) : empty(503);
  }
};
