package com.example.kazumi;

import java.io.EOFException;
import java.io.IOException;
import java.io.InterruptedIOException;
import java.net.SocketTimeoutException;
import java.util.Map;
import java.util.concurrent.TimeUnit;
import okhttp3.*;
import okio.*;

/** One exact, revocable Mini GET. Retries never follow redirects or reuse a proof. */
final class NakuMiniTransport {
    interface Grants {
        Map<?,?> grant(String range) throws IOException;
        void report(int id, long bytes, boolean end, int status);
        void log(String status);
    }

    private static boolean cancelled(Interceptor.Chain chain) {
        return chain.call().isCanceled() || Thread.currentThread().isInterrupted();
    }

    private static long elapsedMs(long start) {
        return TimeUnit.NANOSECONDS.toMillis(System.nanoTime() - start);
    }

    private static String kind(IOException error) {
        if (error instanceof SocketTimeoutException) return "timeout";
        if (error instanceof EOFException) return "eof";
        if (error instanceof InterruptedIOException) return "interrupted";
        return "io";
    }

    static Response open(String original, Grants grants, Interceptor.Chain chain) throws IOException {
        Request request = chain.request();
        if (!request.method().equals("GET") || !original.equals(request.url().toString()))
            return chain.proceed(request);
        String range = request.header("Range");
        String span = range == null ? "" : range;
        long started = System.nanoTime();
        Map<?,?> first = null;
        for (int attempt = 0; ; attempt++) {
            if (cancelled(chain)) throw new InterruptedIOException("Mini request cancelled");
            Map<?,?> grant = grants.grant(span);
            // Flutter can be busy during a seek. Downgrade only THIS request.
            if (grant == null) {
                if (attempt != 0 || cancelled(chain))
                    throw new InterruptedIOException("Mini request no longer active");
                grants.log("data path=loopback reason=grant");
                return chain.proceed(request);
            }
            int id = ((Number)grant.get("id")).intValue();
            if (cancelled(chain)) {
                grants.report(id, 0, true, 0);
                throw new InterruptedIOException("Mini request cancelled");
            }
            if (first != null && (!first.get("url").equals(grant.get("url")) ||
                    !first.get("tv").equals(grant.get("tv")) ||
                    !first.get("length").equals(grant.get("length")) ||
                    first.get("proof").equals(grant.get("proof")))) {
                grants.report(id, 0, true, 0);
                throw new IOException("Mini lease changed");
            }
            first = grant;
            Request.Builder direct = new Request.Builder().url((String)grant.get("url"))
                .header("X-Naku-TV", (String)grant.get("tv"))
                .header("X-Naku-Proof", (String)grant.get("proof"))
                .header("Accept-Encoding", "identity");
            if (range != null) direct.header("Range", range);
            Response response;
            try {
                // Only the LAN handshake is short. A cold cloud read can take longer.
                response = chain.withConnectTimeout(3, TimeUnit.SECONDS).proceed(direct.build());
            } catch (IOException error) {
                grants.report(id, 0, true, 0);
                if (cancelled(chain)) throw error;
                grants.log("nativeRange=" + id + " headers=" + kind(error) + " waitMs=" + elapsedMs(started));
                if (attempt != 0) throw error;
                // The exact local URL mints its own proof, even on older servers.
                grants.log("data path=loopback reason=headers");
                return chain.proceed(request);
            }
            int status = response.code();
            if (!response.isSuccessful()) {
                grants.report(id, 0, true, status);
                // Allow a single fresh grant on fast gateway errors from older
                // servers. New Mini already repairs failed reads on this lease.
                boolean retry = attempt == 0 && (status == 502 || status == 504) &&
                    response.header("Retry-After") == null &&
                    !"exhausted".equals(response.header("X-Naku-Recovery")) &&
                    elapsedMs(started) < 2500 && !cancelled(chain);
                grants.log("nativeRange=" + id + " status=" + status + " retry=" + retry +
                    " waitMs=" + elapsedMs(started));
                if (!retry) return response.newBuilder().request(request).build();
                response.close();
                continue;
            }
            ResponseBody body = response.body();
            long length = body == null ? -1 : NakuMiniSpan.verifiedLength(range, status,
                response.header("Content-Range"), body.contentLength(), ((Number)grant.get("length")).longValue());
            if (length <= 0 || !"identity".equalsIgnoreCase(response.header("Content-Encoding", "identity"))) {
                response.close();
                grants.report(id, 0, true, 0);
                grants.log("nativeRange=" + id + " rejected=interval status=" + status);
                throw new IOException("Unexpected Mini media interval");
            }
            return response.newBuilder().request(request)
                .body(counted(grants, id, started, status, body, length)).build();
        }
    }

    private static ResponseBody counted(Grants grants, int id, long opened,
                                        int status, ResponseBody body, long length) {
        final BufferedSource counted = Okio.buffer(new ForwardingSource(body.source()) {
            long received, pending, last;
            boolean ended;
            void emit(boolean end, int code) {
                if (ended) return;
                ended = end;
                grants.report(id, pending, end, code);
                pending = 0;
            }
            @Override public long read(Buffer dst, long count) throws IOException {
                if (received == length) return -1;
                try {
                    long n = super.read(dst, Math.min(count, length - received));
                    if (n < 0) throw new EOFException("Incomplete Mini media interval");
                    if (n > 0) {
                        long now = elapsedMs(opened);
                        if (received == 0) grants.log("nativeRange=" + id + " firstMs=" + now);
                        pending += n;
                        received += n;
                        if (received == length || received == n || now-last >= 400) {
                            emit(received == length, status);
                            last = now;
                        }
                    }
                    return n;
                } catch (IOException error) {
                    // Media3 owns the decoder cursor. Let it reopen at the
                    // consumed offset; never append a restarted body here.
                    emit(true, 0);
                    grants.log("nativeRange=" + id + " body=" + kind(error) +
                        " elapsedMs=" + elapsedMs(opened) + " received=" + received);
                    throw error;
                }
            }
            @Override public void close() throws IOException {
                try { super.close(); } finally { emit(true, status); }
            }
        });
        return new ResponseBody() {
            @Override public MediaType contentType() { return body.contentType(); }
            @Override public long contentLength() { return length; }
            @Override public BufferedSource source() { return counted; }
        };
    }
}
