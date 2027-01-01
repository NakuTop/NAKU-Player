package com.example.kazumi;

import android.os.Handler;
import android.os.SystemClock;
import android.util.Log;
import java.io.IOException;
import java.io.InterruptedIOException;
import java.util.HashMap;
import java.util.Map;
import java.util.concurrent.ArrayBlockingQueue;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;
import io.flutter.plugin.common.MethodChannel;
import okhttp3.*;
import okio.*;

/** Direct Media3 reads. The control isolate issues a new signed capability
 * per range. It never proxies a video frame and receives no media bytes. */
public final class NakuMiniRange implements Interceptor {
    private final MethodChannel channel;
    private final Handler ui;
    private final String original;
    private volatile boolean legacy;

    NakuMiniRange(MethodChannel channel, Handler ui, String original) {
        this.channel = channel;
        this.ui = ui;
        this.original = original;
    }

    private void report(int id, long bytes, boolean end, int status) {
        Map<String,Object> args = new HashMap<>();
        args.put("url", original);
        args.put("id", id);
        args.put("end", end);
        args.put("bytes", bytes);
        args.put("code", status);
        ui.post(() -> channel.invokeMethod("bytes", args));
    }

    private Map<?,?> grant(String range) throws IOException {
        // OkHttp invokes application interceptors on the loader, never on UI.
        Map<String,Object> args = new HashMap<>();
        args.put("url", original);
        args.put("range", range);
        ArrayBlockingQueue<Object> reply = new ArrayBlockingQueue<>(1);
        AtomicBoolean pending = new AtomicBoolean(true);
        ui.post(() -> {
            if (!pending.get()) return;
            channel.invokeMethod("open", args, new MethodChannel.Result() {
                @Override public void success(Object value) {
                    if (value instanceof Map) {
                        synchronized (reply) {
                            if (pending.get() && reply.offer(value)) return;
                        }
                        report(((Number)((Map<?,?>)value).get("id")).intValue(), 0L, true, 0);
                    } else reply.offer(false);
                }
                @Override public void error(String code, String message, Object details) { reply.offer(false); }
                @Override public void notImplemented() { reply.offer(false); }
            });
        });
        try {
            Object response = reply.poll(1500, TimeUnit.MILLISECONDS);
            return response instanceof Map ? (Map<?,?>)response : null;
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            throw new InterruptedIOException("Mini request cancelled");
        } finally {
            // A seek can interrupt poll just as the UI delivers a fresh grant.
            Object abandoned;
            synchronized (reply) {
                pending.set(false);
                abandoned = reply.poll();
            }
            if (abandoned instanceof Map) {
                report(((Number)((Map<?,?>)abandoned).get("id")).intValue(), 0L, true, 0);
            }
        }
    }

    @Override public Response intercept(Chain chain) throws IOException {
        Request request = chain.request();
        if (legacy || !request.method().equals("GET") || !original.equals(request.url().toString()))
            return chain.proceed(request);
        String range = request.header("Range");
        Map<?,?> grant = grant(range == null ? "" : range);
        if (grant == null) {
            legacy = true;
            return chain.proceed(request);
        }
        final int id = ((Number)grant.get("id")).intValue();
        final long opened = SystemClock.elapsedRealtime();
        Response upstream = null;
        try {
            Request direct = new Request.Builder().url((String)grant.get("url"))
                .header("X-Naku-TV", (String)grant.get("tv"))
                .header("X-Naku-Proof", (String)grant.get("proof"))
                .header("Accept-Encoding", "identity").build();
            if (range != null) direct = direct.newBuilder().header("Range", range).build();
            upstream = chain.proceed(direct);
            if (!upstream.isSuccessful()) {
                report(id, 0, true, upstream.code());
                return upstream.newBuilder().request(request).build();
            }
            final ResponseBody body = upstream.body();
            if (body == null || !NakuMiniSpan.matches(range, upstream.code(),
                    upstream.header("Content-Range"), body.contentLength(),
                    ((Number)grant.get("length")).longValue())) {
                throw new IOException("Unexpected Mini media interval");
            }
            final BufferedSource counted = Okio.buffer(new ForwardingSource(body.source()) {
                long received, pending, last;
                boolean ended;
                void emit(boolean end) {
                    if (ended) return;
                    ended = end;
                    report(id, pending, end, 200);
                    pending = 0;
                }
                @Override public long read(Buffer dst, long count) throws IOException {
                    try {
                        long n = super.read(dst, count);
                        if (n < 0) emit(true);
                        if (n > 0) {
                            long now = SystemClock.elapsedRealtime();
                            if (received == 0) Log.i("NAKU-TV", "Mini nativeRange=" + id +
                                " firstMs=" + (now-opened));
                            pending += n;
                            received += n;
                            if (last == 0 || now-last >= 400) { emit(false); last = now; }
                        }
                        return n;
                    } catch (IOException error) { emit(true); throw error; }
                }
                @Override public void close() throws IOException {
                    try { super.close(); } finally { emit(true); }
                }
            });
            return upstream.newBuilder().request(request).body(new ResponseBody() {
                @Override public MediaType contentType() { return body.contentType(); }
                @Override public long contentLength() { return body.contentLength(); }
                @Override public BufferedSource source() { return counted; }
            }).build();
        } catch (IOException e) {
            if (upstream != null) upstream.close();
            report(id, 0L, true, 0);
            if (chain.call().isCanceled() || Thread.currentThread().isInterrupted()) throw e;
            // A new proof on the trusted loopback path. Never replay a grant.
            legacy = true;
            Log.i("NAKU-TV", "Mini data path=loopback");
            return chain.proceed(request);
        }
    }
}
