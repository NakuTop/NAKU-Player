package com.example.kazumi;

import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.Objects;

/** Main-thread-confined Media3 -> Flutter state deltas. No media URLs/headers. */
public final class NakuTVPlayerEvents {
    public static final long PLAYING_INTERVAL_MS = 250L;
    public static final long BUFFERING_INTERVAL_MS = 1000L;

    public static final int TARGET_BUFFER_BYTES = 64 * 1024 * 1024;

    /** Some progressive sources report the requested position while preparing,
     * then start decoding at zero. Correct once after a seek map is published.
     * The short deadline starts at READY, not during a slow peer connection. */
    public static final class OriginalResume {
        private int epoch;
        private long targetMs;
        private long deadlineMs;

        public void arm(int epoch, long targetMs) {
            this.epoch = epoch;
            this.targetMs = targetMs;
            this.deadlineMs = 0L;
        }

        public void cancel() { targetMs = 0L; }

        public long recover(int activeEpoch, long nowMs, boolean seekable,
                long actualMs, long lengthMs) {
            if (epoch != activeEpoch || targetMs <= 5000L) return -1L;
            if (deadlineMs == 0L) deadlineMs = nowMs + 5000L;
            if (nowMs >= deadlineMs || actualMs >= targetMs + 250L) {
                cancel();
                return -1L;
            }
            if (!seekable || lengthMs <= targetMs || actualMs < 0L ||
                    actualMs > 5000L || targetMs - actualMs <= 5000L) return -1L;
            long correction = targetMs;
            cancel();
            return correction;
        }
    }

    public static boolean canDeferIndex(boolean localPeer, boolean active, boolean firstFrame,
            boolean decoderStarted, boolean playIntent, long positionMs) {
        return localPeer && active && !firstFrame && !decoderStarted && playIntent && positionMs == 0;
    }

    public static boolean regularBufferReady(long bufferedUs, float speed,
            boolean rebuffering, long recoveringMs, int allocatedBytes) {
        if (allocatedBytes >= TARGET_BUFFER_BYTES || (rebuffering && recoveringMs >= 4000)) {
            return true;
        }
        // The first short HLS segment may be cached while the next still
        // needs a new CDN connection. Reserve more after a real underrun.
        long targetUs = rebuffering ? 5_000_000L : 4_000_000L;
        return bufferedUs >= targetUs * (speed > 0 && speed <= 4 ? speed : 1f);
    }

    /** Called only after Media3's normal startup gate succeeds. A peer reader
     * delivers whole pieces in bursts. Give those streams extra playout time
     * without allocating more memory, or trapping a high-bitrate remux at
     * the allocator ceiling. Explicit seeks use the initial gate. */
    public static boolean originalBufferReady(long bufferedUs, float speed,
            boolean rebuffering, long recoveringMs, int allocatedBytes) {
        if (allocatedBytes >= TARGET_BUFFER_BYTES) return true;
        if (rebuffering && recoveringMs >= 6000) return true;
        long targetUs = rebuffering ? 6_500_000L : 3_500_000L;
        return bufferedUs >= targetUs * (speed > 0 && speed <= 4 ? speed : 1f);
    }

    /** The startup and seek path only waits for the ordinary peer threshold.
     * A second real underrun within 45s warrants a longer cushion. Polling
     * the same event repeatedly must never count as another stall. */
    public static final class PeerReserve {
        private long previous = -1;
        private boolean recurring;

        public synchronized void reset() {
            previous = -1;
            recurring = false;
        }

        public synchronized boolean ready(long bufferedUs, float speed, boolean rebuffering,
                long lastMs, long recoveringMs, int allocatedBytes) {
            if (rebuffering && lastMs >= 0 && lastMs != previous) {
                recurring = previous >= 0 && lastMs > previous && lastMs - previous <= 45000;
                previous = lastMs;
            }
            if (!rebuffering || !recurring) {
                return originalBufferReady(bufferedUs, speed, rebuffering, recoveringMs, allocatedBytes);
            }
            if (allocatedBytes >= TARGET_BUFFER_BYTES || recoveringMs >= 10000) return true;
            float factor = speed > 0 && speed <= 4 ? speed : 1f;
            return bufferedUs >= Math.min(12_000_000L, (long) (9_500_000L * factor));
        }
    }

    /** Compare runtime class names so an R8 release uses the same predicate. */
    public static boolean missingMkvFormat(Throwable failure, String queue, String extractor) {
        if (!(failure instanceof NullPointerException)) return false;
        boolean fromQueue = false;
        for (StackTraceElement frame : failure.getStackTrace()) {
            if (queue.equals(frame.getClassName())) fromQueue = true;
            if (fromQueue && extractor.equals(frame.getClassName())) return true;
        }
        return false;
    }

    /** Platform view and Media3 are created independently. Only prepare once
     * for an attached output, and never acknowledge a frame from a retired one. */
    public static final class OutputGate {
        private int pending;
        private int active;
        public void arm(int epoch) {
            pending = epoch;
            active = 0;
        }
        public void cancel() { arm(0); }
        public boolean prepare(int epoch, boolean foreground, boolean validSurface) {
            if (epoch <= 0 || epoch != pending || !foreground || !validSurface) return false;
            pending = 0;
            active = epoch;
            return true;
        }
        public boolean active(int epoch) { return epoch > 0 && epoch == active; }
        public boolean acceptsFrame(int epoch, boolean currentOutput) {
            return active(epoch) && currentOutput;
        }
        public boolean shouldFail(int epoch, boolean unsupportedVideo,
                boolean unsupportedAudio, boolean rendered) {
            return active(epoch) && (unsupportedAudio || (unsupportedVideo && !rendered));
        }
    }

    public static long pollIntervalMs(boolean actuallyPlaying, boolean playIntent,
            boolean buffering, boolean foreground, boolean visible,
            boolean listening, boolean closed) {
        if (closed || !foreground || !visible || !listening) return 0L;
        if (actuallyPlaying) return PLAYING_INTERVAL_MS;
        return playIntent && buffering ? BUFFERING_INTERVAL_MS : 0L;
    }

    public static final class Snapshot {
        public final long positionMs, durationMs, bufferMs;
        public final boolean playing, buffering, completed, firstFrame;
        public final int width, height;
        public Snapshot(long positionMs, long durationMs, long bufferMs,
                boolean playing, boolean buffering, boolean completed,
                boolean firstFrame, int width, int height) {
            this.positionMs = positionMs;
            this.durationMs = durationMs;
            this.bufferMs = bufferMs;
            this.playing = playing;
            this.buffering = buffering;
            this.completed = completed;
            this.firstFrame = firstFrame;
            this.width = width;
            this.height = height;
        }
    }

    private Snapshot last;
    private final Map<String, Object> metadata = new HashMap<>();

    public void invalidate() {
        last = null;
        metadata.clear();
    }

    /** Null means no state changed. Full snapshots are forced on reconnect/resume. */
    public Map<String, Object> packet(int id, Snapshot next,
            Map<String, ?> extra, boolean full) {
        boolean all = full || last == null;
        Map<String, Object> out = new LinkedHashMap<>(12);
        out.put("id", id);
        if (all || next.positionMs != last.positionMs) out.put("positionMs", next.positionMs);
        if (all || next.durationMs != last.durationMs) out.put("durationMs", next.durationMs);
        if (all || next.bufferMs != last.bufferMs) out.put("bufferMs", next.bufferMs);
        if (all || next.playing != last.playing) out.put("playing", next.playing);
        if (all || next.buffering != last.buffering) out.put("buffering", next.buffering);
        if (all || next.completed != last.completed) out.put("completed", next.completed);
        if (all || next.firstFrame != last.firstFrame) out.put("firstFrame", next.firstFrame);
        if (all || next.width != last.width) out.put("width", next.width);
        if (all || next.height != last.height) out.put("height", next.height);
        last = next;
        for (Map.Entry<String, ?> entry : extra.entrySet()) {
            String key = entry.getKey();
            Object value = entry.getValue();
            // Every terminal error occurrence matters, even if its code repeats.
            if (all || "error".equals(key) || !metadata.containsKey(key)
                    || !Objects.equals(metadata.get(key), value)) out.put(key, value);
            if (!"error".equals(key)) metadata.put(key, value);
        }
        return out.size() == 1 ? null : out;
    }
}
