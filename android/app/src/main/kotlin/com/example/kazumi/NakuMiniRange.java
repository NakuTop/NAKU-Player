package com.example.kazumi;

import android.os.Handler;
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

/** Direct Media3 reads. The control isolate issues a new signed capability
 * per range. It never proxies a video frame and receives no media bytes. */
public final class NakuMiniRange implements Interceptor, NakuMiniTransport.Grants {
    private final MethodChannel channel;
    private final Handler ui;
    private final String original;

    NakuMiniRange(MethodChannel channel, Handler ui, String original) {
        this.channel = channel;
        this.ui = ui;
        this.original = original;
    }

    @Override public void report(int id, long bytes, boolean end, int status) {
        Map<String,Object> args = new HashMap<>();
        args.put("url", original);
        args.put("id", id);
        args.put("end", end);
        args.put("bytes", bytes);
        args.put("code", status);
        ui.post(() -> channel.invokeMethod("bytes", args));
    }

    @Override public Map<?,?> grant(String range) throws IOException {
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

    @Override public void log(String status) {
        Log.i("NAKU-TV", "Mini " + status);
    }

    @Override public Response intercept(Chain chain) throws IOException {
        return NakuMiniTransport.open(original, this, chain);
    }
}
