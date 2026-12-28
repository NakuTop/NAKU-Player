// Public Pages ingress to a private Worker. Never forward browser sessions.
const empty = status => new Response(null, {
  status, headers: { "Cache-Control": "no-store", "X-Robots-Tag": "noindex" }
});
export default {
  async fetch(request, env) {
    const {pathname,search} = new URL(request.url);
    if (search) return empty(404);
    if (pathname === "/health" && ["GET", "HEAD"].includes(request.method)) {
      return empty(env.DIRECTORY ? 204 : 503);
    }
    if (pathname === "/" && ["GET","HEAD"].includes(request.method)) {
      try { return await env.DIRECTORY.fetch(new Request(request.url)); }
      catch { return empty(503); }
    }
    if (pathname !== "/v1/catalogue") return empty(404);
    if (request.method !== "POST") return empty(405);
    if (request.headers.has("authorization") || request.headers.has("content-encoding")) return empty(400);
    const type = request.headers.get("content-type") || "";
    if (!/^application\/json(?:;|$)/i.test(type)) return empty(415);
    if (Number(request.headers.get("content-length")) > 1024) return empty(413);
    const headers = new Headers({"Content-Type":"application/json"});
    if (request.headers.get("accept")==="application/x-ndjson") headers.set("Accept","application/x-ndjson");
    const ip = request.headers.get("CF-Connecting-IP");
    if (ip) headers.set("CF-Connecting-IP",ip);
    try {
      return await env.DIRECTORY.fetch(new Request(request.url, {
        method:"POST", headers, body:request.body, redirect:"manual"
      }));
    } catch {
      return empty(503);
    }
  }
};
