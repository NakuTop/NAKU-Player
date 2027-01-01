package com.example.kazumi;

import com.sun.net.httpserver.HttpExchange;
import com.sun.net.httpserver.HttpServer;
import java.io.IOException;
import java.net.InetSocketAddress;
import java.net.Proxy;
import java.util.*;
import okhttp3.*;

/** Run on the JVM with NakuMini{Transport,Span}, OkHttp, Okio and kotlin-stdlib. */
public final class NakuMiniTransportTest implements NakuMiniTransport.Grants {
    private final List<String> logs = new ArrayList<>();
    private final List<String> requests = Collections.synchronizedList(new ArrayList<>());
    private final List<String> ranges = new ArrayList<>();
    private final List<Integer> finished = new ArrayList<>();
    private final Set<Integer> active = new HashSet<>();
    private int next, checks;
    private long bytes;
    private String direct, local;
    private volatile String mode;
    private Call current;
    private final OkHttpClient client = new OkHttpClient.Builder()
        .proxy(Proxy.NO_PROXY).retryOnConnectionFailure(false).followRedirects(false)
        .addInterceptor(chain -> NakuMiniTransport.open(local, this, chain)).build();

    @Override public Map<?,?> grant(String range) {
        if ("busy".equals(mode)) return null;
        ranges.add(range);
        active.add(++next);
        if ("seek".equals(mode)) current.cancel();
        String url = mode.equals("change") && ranges.size() == 2 ? direct + "-other" : direct;
        return Map.of("id", next, "length", 16000000000L, "tv", "test-id",
                "proof", "test-proof-" + next, "url", url);
    }

    @Override public void report(int id, long count, boolean end, int status) {
        check(active.contains(id), "unauthorized progress");
        bytes += count;
        if (end) {
            active.remove(id);
            finished.add(status);
        }
    }

    @Override public void log(String message) {
        check(!message.contains("test-") && !message.contains("http") && !message.contains("bytes="),
            "credential or file detail in log");
        logs.add(message);
    }

    private void check(boolean condition, String name) {
        checks++;
        if (!condition) throw new AssertionError(name + " " + mode + " " + requests + " " + logs);
    }

    private void serve(HttpExchange x) throws IOException {
        try (x) {
            var h = x.getRequestHeaders();
            String proof = h.getFirst("X-Naku-Proof");
            boolean fallback = x.getRequestURI().getPath().equals("/loop");
            requests.add(fallback ? "local:" + proof : "direct:" + proof);
            if (("gateway".equals(mode) && requests.size() == 1) || "always".equals(mode)
                    || "change".equals(mode) || "cooldown".equals(mode) || "exhausted".equals(mode)) {
                if ("cooldown".equals(mode)) x.getResponseHeaders().set("Retry-After", "3");
                if ("exhausted".equals(mode)) x.getResponseHeaders().set("X-Naku-Recovery", "exhausted");
                x.sendResponseHeaders(502, -1);
                return;
            }
            if ("refused".equals(mode)) {
                x.sendResponseHeaders(403, -1);
                return;
            }
            if ("lost".equals(mode) && !fallback) return;
            String range = h.getFirst("Range");
            long start = Long.parseLong(range.substring(6, range.indexOf('-')));
            if ("wrong".equals(mode)) start--;
            x.getResponseHeaders().set("Content-Range", "bytes " + start + "-15999999999/16000000000");
            x.sendResponseHeaders(206, 0); // chunked, no content-length
            byte[] data = new byte[] {1,2,3,4,5,6};
            int offset = start == 15999999997L ? 3 : 0;
            x.getResponseBody().write(data, offset, "short".equals(mode) ? 3 : data.length - offset);
        }
    }

    private Response read(String scenario, String range) throws IOException {
        check(active.isEmpty(), "leaked previous grant");
        mode = scenario;
        logs.clear();
        requests.clear();
        ranges.clear();
        bytes = 0;
        finished.clear();
        current = client.newCall(new Request.Builder().url(local).header("Range", range).build());
        return current.execute();
    }

    private void run() throws Exception {
        HttpServer server = HttpServer.create(new InetSocketAddress("127.0.0.1", 0), 0);
        server.createContext("/", this::serve);
        server.start();
        String base = "http://127.0.0.1:" + server.getAddress().getPort();
        direct = base + "/source";
        local = base + "/loop";
        String seek = "bytes=15999999994-";
        try {
            try (Response r = read("gateway", seek)) {
                check(r.request().url().toString().equals(local), "private URL leaked");
                check(r.body().bytes().length == 6 && bytes == 6, "seek body");
                check(ranges.equals(List.of(seek, seek)), "range changed");
                check(requests.equals(List.of("direct:test-proof-1", "direct:test-proof-2")), "proof replay");
                check(finished.equals(List.of(502, 206)), "single completion per grant");
            }
            for (String code : List.of("always","refused","cooldown","exhausted")) {
                try (Response r = read(code, seek)) {
                    check(r.code() == (code.equals("refused") ? 403 : 502), "wrong status");
                    check(requests.size() == (code.equals("always") ? 2 : 1), "unbounded retries");
                }
            }
            try {
                read("seek", seek).close();
                throw new AssertionError("obsolete range sent after seek");
            } catch (IOException e) {
                check(requests.isEmpty() && finished.equals(List.of(0)), "seek leaked a request");
            }
            for (String code : List.of("change","wrong")) {
                try {
                    read(code, seek).close();
                    throw new AssertionError("wrong file accepted");
                } catch (IOException e) {
                    check(requests.size() == 1 && bytes == 0 && active.isEmpty(), "replayed wrong interval");
                }
            }
            for (String failure : List.of("busy","lost")) {
                try (Response r = read(failure, seek)) {
                    check(r.body().bytes().length == 6 && requests.contains("local:null"), "loopback leaked grant");
                }
                try (Response r = read("recovered", seek)) {
                    check(r.body().bytes().length == 6 && bytes == 6 && requests.size() == 1 &&
                        requests.get(0).startsWith("direct:"), "direct did not recover");
                }
            }
            try (Response r = read("short", seek)) {
                try {
                    r.body().bytes();
                    throw new AssertionError("truncated range accepted");
                } catch (IOException e) {
                    check(bytes == 3 && finished.equals(List.of(0)), "short read sent success");
                }
            }
            try (Response r = read("resume", "bytes=15999999997-")) {
                check(Arrays.equals(r.body().bytes(), new byte[]{4,5,6}) && bytes == 3, "resume cursor");
            }
            check(active.isEmpty(), "unfinished request");
            System.out.println("PASS " + checks + " TV Mini transport checks");
        } finally {
            server.stop(0);
            client.connectionPool().evictAll();
        }
    }

    public static void main(String[] args) throws Exception {
        new NakuMiniTransportTest().run();
    }
}
