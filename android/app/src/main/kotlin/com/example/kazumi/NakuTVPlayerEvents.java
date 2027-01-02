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

    /** Aggregates a single media epoch on Media3's application thread.
     * Samples from the foreground ticker cost O(1), even on very long VODs. */
    static final class RouteMetrics {
        private long lastMs = -1, eligibleSince = -1;
        private boolean playing, stalled;
        private long playedMs, rebufferMs, stallMs;
        private int rebufferCount;
        private long mediaBytes, mediaDurationMs, mediaReadMs, networkBytes, networkMs;

        void phase(long now, boolean moving, boolean buffering) {
            long elapsed = lastMs < 0 ? 0 : Math.max(0, now - lastMs);
            lastMs = now;
            if (playing) playedMs += elapsed;
            if (stalled) {
                // Debounce very short transitions, including an in-buffer seek
                // that briefly reports BUFFERING before its discontinuity.
                long prior = stallMs;
                stallMs += elapsed;
                if (prior < 250 && stallMs >= 250) {
                    rebufferCount++;
                    rebufferMs += stallMs;
                } else if (prior >= 250) rebufferMs += elapsed;
            }
            if (!buffering) stallMs = 0;
            if (moving && eligibleSince < 0) eligibleSince = now;
            playing = moving;
            stalled = buffering && !moving && eligibleSince >= 0;
            if (!playing && !stalled) eligibleSince = -1;
        }

        // Only completed media segments with a real duration qualify. The
        // average is weighted by duration, not a mean of per-request peaks.
        void segment(long end, long elapsed, long bytes, long duration, boolean upstream) {
            if (eligibleSince < 0 || elapsed <= 0 || end - elapsed < eligibleSince ||
                    duration <= 0 || duration > 120_000 || bytes <= 0 || bytes > 128L * 1024 * 1024) return;
            mediaBytes += bytes;
            mediaDurationMs += duration;
            mediaReadMs += elapsed;
            if (upstream) {
                networkBytes += bytes;
                networkMs += elapsed;
            }
        }

        Map<String,Object> snapshot() {
            Map<String,Object> values = new HashMap<>();
            values.put("playedMs", playedMs);
            values.put("rebufferMs", rebufferMs);
            values.put("rebufferCount", rebufferCount);
            values.put("mediaBitrateBps", mediaDurationMs > 0 ? mediaBytes * 8000L / mediaDurationMs : 0L);
            values.put("mediaBytes", mediaBytes);
            values.put("mediaReadMs", mediaReadMs);
            values.put("networkBytes", networkBytes);
            values.put("networkMbps", networkMs > 0 ? networkBytes * .008 / networkMs : 0.0);
            return values;
        }
    }

    /** Avoid resubmitting the same remote key to the decoder while it is
     * flushing. The TV may route a media button via two input callbacks. */
    static final class SeekWindow {
        private long target = -1L, issued;
        private int generation = -1;
        boolean accept(int epoch, long position, long now) {
            if (epoch == generation && target == position && now >= issued && now - issued <= 420L) {
                return false;
            }
            generation = epoch;
            target = position;
            issued = now;
            return true;
        }
    }

    // Only remove text overrides, preserving Spanned text outside the
    // matched block, ordinary braces, bitmap subtitles and positioned cues.
    static final java.util.regex.Pattern TEXT_OVERRIDE = java.util.regex.Pattern.compile(
        "\\{[ \\t]*\\\\+(?:fn|r(?=\\}|\\\\)|(?:pos|move|org|fad|fade|i?clip|t)\\s*\\(|" +
        "(?:an|a|b|be|blur|i|u|s|[xy]?(?:bord|shad)|fe|fs|fsc[xy]|fsp|fr[xyz]?|fa[xy]|" +
        "[1-4]?[ac]|alpha|k[oft]?|q|p|pbo)(?=[}\\\\&+.\\d \\t-]))[^{}\\r\\n]*\\}",
        java.util.regex.Pattern.CASE_INSENSITIVE);

    // Keep the authored aspect and location unless a lower overlay needs
    // room. Both ASS and PGS cues can bypass Media3's default text inset.
    public static int captionLiftPx(int screenHeight, int cueHeight, float clearance, float bottom) {
        if (screenHeight <= 0 || cueHeight <= 0 || !(clearance > .08f) || !(bottom > 0)) return 0;
        final float bars = Math.max(0, screenHeight - cueHeight) * .5f;
        final float space = bars + (1f - Math.min(bottom, 1f)) * cueHeight;
        return Math.max(0, Math.round(Math.min(.45f, clearance) * screenHeight - space));
    }

    // A ten-second remote rewind often lands 12-14 seconds behind by the
    // time OK arrives. Share the existing 64 MiB allocator with forward media.
    // Keep at least half its target available for upcoming video on average.
    public static int backBufferMs(double mbps) {
        if (!(mbps > 0) || Double.isInfinite(mbps)) return 0;
        // Leave more headroom for peaks in high bitrate remuxes. The
        // decoder must retain a preceding sync sample for a cache hit.
        final int budgetMiB = mbps <= 20 ? 30 : 20;
        return (int) Math.min(16_000.0, (budgetMiB * 1024 * 1024) / (125 * mbps));
    }

    // Keep one GOP clear of the discard boundary. Reset the floor on every
    // discontinuity rather than treating the whole EVENT playlist as buffered.
    public static long retainedBehind(long floor, long position, int backBufferMs) {
        if (floor < 0 || position <= floor || backBufferMs <= 2000) return 0;
        return Math.max(0L, Math.min(position - floor, (long) backBufferMs) - 2000);
    }

    public static boolean isDirectOriginal(boolean localPeer, String mimeType, String fileName) {
        // An EVENT playlist has its own clock starting at zero, even when
        // the Mini opened the original movie a long way into the file.
        return localPeer && !"application/x-mpegURL".equalsIgnoreCase(mimeType) &&
                !"application/vnd.apple.mpegurl".equalsIgnoreCase(mimeType) &&
                (fileName == null || !fileName.regionMatches(true, fileName.length() - 5, ".m3u8", 0, 5));
    }

    /** Some progressive sources report the requested position while preparing,
     * then start decoding at zero. Correct once after a seek map is published.
     * The short deadline starts at READY, not during a slow peer connection. */
    public static final class OriginalResume {
        public static final long UNSEEKABLE = -2L;
        private int epoch;
        private long targetMs;
        private long deadlineMs;
        private long unseekableSinceMs;
        private long unseekablePositionMs;

        public void arm(int epoch, long targetMs) {
            this.epoch = epoch;
            this.targetMs = targetMs;
            this.deadlineMs = 0L;
            this.unseekableSinceMs = -1L;
        }

        public void cancel() { targetMs = 0L; }

        public long recover(int activeEpoch, long nowMs, boolean seekable,
                long actualMs, long lengthMs, boolean renderedAndPlaying) {
            if (epoch != activeEpoch || targetMs <= 5000L) return -1L;
            if (deadlineMs == 0L) deadlineMs = nowMs + 5000L;
            if (nowMs >= deadlineMs || actualMs >= targetMs + 250L) {
                cancel();
                return -1L;
            }
            // Media3 may publish a temporary non-seekable timeline. Escalate
            // only if the opening is actually playing well short of the target.
            // A missing index may also mean that duration is unknown.
            if (!seekable && renderedAndPlaying && actualMs >= 0L && actualMs <= 5000L &&
                    targetMs - actualMs >= 10000L && (lengthMs <= 0L || lengthMs > targetMs)) {
                if (unseekableSinceMs < 0L || actualMs < unseekablePositionMs) {
                    unseekableSinceMs = nowMs;
                    unseekablePositionMs = actualMs;
                } else if (nowMs - unseekableSinceMs >= 1250L &&
                        actualMs - unseekablePositionMs >= 250L) {
                    cancel();
                    return UNSEEKABLE;
                }
            } else {
                unseekableSinceMs = -1L;
            }
            if (!seekable || lengthMs <= targetMs || actualMs < 0L ||
                    actualMs > 5000L || targetMs - actualMs <= 5000L) return -1L;
            long correction = targetMs;
            cancel();
            return correction;
        }
    }

    public static boolean canStartLinear(long positionMs) {
        return positionMs == 0L;
    }

    public static boolean canDeferIndex(boolean localPeer, boolean active, boolean firstFrame,
            boolean decoderStarted, boolean playIntent, long positionMs) {
        return localPeer && active && !firstFrame && !decoderStarted && playIntent && canStartLinear(positionMs);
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

    /** A verified Mini remux can release before the generic 3.5 second
     * peer threshold. Require two actual deliveries after the initial burst;
     * never use a previous window, a single fragment or an underrun. */
    public static final class RemuxLead {
        private long at = -1, buffered;
        private int advances;
        private boolean blocked;

        public synchronized void reset() {
            at = -1;
            advances = 0;
            blocked = false;
        }

        public synchronized boolean ready(long us, float speed, boolean recovering, long now) {
            if (recovering) blocked = true;
            if (blocked || !(speed > 0 && speed <= 2)) return false;
            if (at < 0 || now < at || now - at > 650 || us < buffered) {
                at = now;
                buffered = us;
                advances = 0;
                return false;
            }
            long elapsed = now - at;
            if (elapsed < 140) return false;
            advances = us - buffered >= elapsed * 2500L * speed ? advances + 1 : 0;
            at = now;
            buffered = us;
            return advances >= 2 && us >= 2_100_000L * speed;
        }
    }

    /** The startup and seek path only waits for the ordinary peer threshold.
     * A second real underrun within 45s warrants a longer cushion. Polling
     * the same event repeatedly must never count as another stall. */
    public static final class PeerReserve {
        // A validated, indexed LAN file already has an independent read-ahead
        // queue on the Mini. Release an early frame only after observing the
        // queue grow faster than playout, or after a substantial fast burst.
        private long leadAt = -1;
        private long firstBufferedUs;
        private boolean warmSeek;
        private boolean outsideWindow;
        private long seekAt, sampleAt, sampleUs, firstSampleMs;
        private boolean thinSeek;
        private boolean pacedStart;
        private boolean highDemand;
        private long seekReserveUs;
        private int growthSamples, strongSamples;
        private long windowBaseUs, lastGainMs;
        private int advances;

        private static final long RETRY_MS = 10_000, FIRST_MS = 6_000;
        private boolean miniRecovery;
        private long refillLimitMs, growthAtMs, growthUs;
        private long refillTargetMs;

        public synchronized void enableMiniRecovery() { miniRecovery = true; }

        public synchronized long targetMs() { return refillTargetMs; }

        private void clearRefill() {
            refillLimitMs = refillTargetMs = growthAtMs = growthUs = 0;
        }

        // A verified file can have a slow supply history. Let the decoder
        // paint immediately but do not commit to playout on a lone burst.
        public synchronized void beginPacedStart() { beginPacedStart(0.0); }

        public synchronized void beginPacedStart(double mediaMbps) {
            beginWindow();
            pacedStart = true;
            outsideWindow = true;
            highDemand = mediaMbps >= 20 && Double.isFinite(mediaMbps);
            seekReserveUs = highDemand ? 9_000_000L : 6_500_000L;
        }

        // Only the portion that remains after moving the playhead can be credited.
        // Actual retained keyframes are owned by Media3, not the file length.
        public synchronized boolean beginSeek(long aheadMs, long deltaMs, long backMs, long nowMs) {
            clearRefill();
            boolean cached = deltaMs >= -Math.max(0, backMs) && deltaMs < aheadMs;
            beginWindow(cached ? Math.max(0, aheadMs - Math.max(0, deltaMs)) : 0);
            outsideWindow = !cached;
            seekAt = nowMs;
            return cached;
        }

        // Report the same deadline to Flutter even while super.shouldStartPlayback
        // is still waiting for its minimum and hasn't called ready() yet.
        public synchronized long refillRemaining(long sinceMs, long nowMs) {
            if (sinceMs <= 0 || sinceMs > nowMs) return 0;
            if (refillLimitMs > 0 && Math.abs(previous - sinceMs) < 1000) {
                return Math.max(0, refillLimitMs - (nowMs - previous));
            }
            boolean repeated = previous >= 0 && (Math.abs(previous - sinceMs) < 1000
                    ? recurring : sinceMs > previous && sinceMs - previous <= 45000);
            return Math.max(0, (repeated || highDemand ? RETRY_MS : FIRST_MS) - (nowMs - sinceMs));
        }
        public synchronized void resume() {
            clearRefill();
            outsideWindow = false;
            pacedStart = false;
            warmSeek = false;
        }

        public synchronized void beginWindow() { beginWindow(0); }
        public synchronized void beginWindow(long previousAheadMs) {
            leadAt = -1;
            pacedStart = false;
            warmSeek = previousAheadMs >= 12_000 && previous < 0;
            outsideWindow = false;
            sampleAt = -1;
            growthSamples = strongSamples = 0;
            thinSeek = false;
            seekReserveUs = previous < 0 ? 4_500_000L : 5_500_000L;
        }
        public synchronized boolean indexedReady(long bufferedUs, float speed, boolean rebuffering, long nowMs) {
            if (outsideWindow && !rebuffering && speed > 0 && speed <= 2) {
                // A single remote cluster may arrive in a burst. Require a second
                // delivery interval at the new position, or the normal reserve.
                if (sampleAt < 0 || nowMs < sampleAt || bufferedUs < sampleUs) {
                    firstSampleMs = sampleAt = nowMs;
                    windowBaseUs = bufferedUs;
                    lastGainMs = nowMs;
                    advances = 0;
                    sampleUs = bufferedUs;
                    growthSamples = strongSamples = 0;
                    thinSeek = false;
                } else if (nowMs - sampleAt >= 240) {
                    if (bufferedUs - sampleUs >= 80_000L * speed) {
                        lastGainMs = nowMs;
                        advances++;
                    }
                    if (bufferedUs - sampleUs < (nowMs - sampleAt) * 1000L * speed) {
                        thinSeek = true;
                    }
                    // A real fast window must span consecutive deliveries at
                    // the new cursor. Never infer speed from the first burst.
                    strongSamples = bufferedUs - sampleUs >= (nowMs - sampleAt) * 3000L * speed
                            ? strongSamples + 1 : 0;
                    growthSamples = bufferedUs - sampleUs >= (nowMs - sampleAt) * 1350L * speed
                            ? growthSamples + 1 : 0;
                    sampleAt = nowMs;
                    sampleUs = bufferedUs;
                }
                // Time spent locating the file is not time spent refilling.
                // A slow cloud seek can exceed the old 6.5s escape hatch
                // before even the first playable byte. Give a weak reader
                // one bounded refill window after data actually arrives.
                boolean fragile = pacedStart || previous >= 0 || thinSeek;
                long fillingMs = nowMs - firstSampleMs;
                // A high-rate Mini file with a slow read history repeatedly
                // exhausted a 4s opening burst. Credit sustained throughput
                // only at the NEW position; never tax a retained seek.
                // Media3 publishes parsed MKV clusters in bursts, sometimes
                // separated by empty ticks. Measure the whole new window.
                // Never count the initial burst or the previous seek's queue.
                boolean settled = previous < 0 || nowMs - previous > 45_000;
                // A strong, steady LAN may already have delivered several
                // seconds of playable video. Never unlock on a single burst.
                if (miniRecovery && settled && !thinSeek && !pacedStart &&
                        strongSamples >= 2 && fillingMs >= 480 && nowMs - lastGainMs < 240 &&
                        bufferedUs - windowBaseUs >= fillingMs * 6000L * speed &&
                        bufferedUs >= (highDemand ? 3_600_000L : 3_000_000L) * speed) {
                    return true;
                }
                if (miniRecovery && settled && strongSamples >= 2 &&
                        fillingMs >= 480 && nowMs - lastGainMs < 240 &&
                        bufferedUs >= (highDemand ? 5_500_000L : 3_700_000L) * speed &&
                        bufferedUs - windowBaseUs >= fillingMs * 2700L * speed) {
                    return true;
                }
                if (miniRecovery && settled && fillingMs >= 950 &&
                        advances >= 3 && nowMs - lastGainMs < 380 &&
                        bufferedUs - windowBaseUs >= fillingMs * 1120L * speed &&
                        bufferedUs >= (highDemand ? 3_500_000L : 2_800_000L) * speed) {
                    return true;
                }
                if (highDemand) {
                    // On a near-realtime link with uneven cluster delivery,
                    // five seconds of growing video is safer than releasing
                    // at an arbitrary wall-clock deadline after a stall.
                    if (miniRecovery && settled && fillingMs >= 2000 &&
                            advances >= 4 && nowMs - lastGainMs < 380 &&
                            bufferedUs - windowBaseUs >= fillingMs * 880L * speed &&
                            bufferedUs >= 5_000_000L * speed) return true;
                    seekReserveUs = fillingMs >= 8_000 ? 6_000_000L : 9_000_000L;
                    return growthSamples >= 3 && fillingMs >= 900 &&
                            bufferedUs >= 5_500_000L * speed
                        || fillingMs >= 10_000 && bufferedUs >= 4_000_000L * speed;
                }
                if (miniRecovery && settled && !pacedStart && fillingMs >= 1500 &&
                        advances >= 3 && nowMs - lastGainMs < 380 &&
                        bufferedUs >= 4_200_000L * speed &&
                        bufferedUs - windowBaseUs >= fillingMs * 900L * speed) return true;
                if (fragile) {
                    seekReserveUs = fillingMs >= 6000 ? 5_500_000L
                            : pacedStart ? 6_500_000L : 7_500_000L;
                }
                return growthSamples >= 2 && bufferedUs >= (fragile ? 4_000_000L : 2_800_000L) * speed
                        || (fragile ? fillingMs >= 8000 : nowMs - seekAt >= 6500)
                            && bufferedUs >= 3_500_000L * speed;
            }
            if (rebuffering || speed <= 0 || speed > 2 || previous >= 0) return false;
            if (leadAt < 0 || nowMs < leadAt || bufferedUs < firstBufferedUs) {
                leadAt = nowMs;
                firstBufferedUs = bufferedUs;
            }
            long dt = nowMs - leadAt;
            if (bufferedUs >= 2_300_000L * speed && dt <= 400) return true;
            // A healthy stream can reuse its rate estimate after a user seek.
            if (warmSeek && bufferedUs >= 1_300_000L * speed) return true;
            if (dt >= 180 && bufferedUs >= 1_500_000L * speed &&
                    bufferedUs - firstBufferedUs >= dt * 1300L * speed) return true;
            // A delayed first range should not mask a subsequent burst.
            if (dt >= 650) {
                leadAt = nowMs;
                firstBufferedUs = bufferedUs;
            }
            return false;
        }
        private long previous = -1;
        private boolean recurring;

        public synchronized void reset() {
            miniRecovery = false;
            clearRefill();
            previous = -1;
            highDemand = false;
            pacedStart = false;
            leadAt = -1;
            outsideWindow = false;
            warmSeek = false;
            recurring = false;
        }

        public synchronized boolean ready(long bufferedUs, float speed, boolean rebuffering,
                long lastMs, long recoveringMs, int allocatedBytes) {
            if (rebuffering && lastMs >= 0 && lastMs != previous) {
                clearRefill();
                recurring = previous >= 0 && lastMs > previous && lastMs - previous <= 45000;
                previous = lastMs;
            }
            // Only a real underrun on a direct Mini file qualifies. Buffered
            // media time reflects the current scene better than file size,
            // radio link speed or the first few packets after a seek.
            if (miniRecovery && rebuffering && lastMs >= 0 && speed > 0 && speed <= 4) {
                long wallMs = (long)(bufferedUs / (1000.0 * speed));
                if (refillLimitMs == 0 && recoveringMs >= 3500 && wallMs < recoveringMs) {
                    refillLimitMs = recurring ? 34000 : 24000;
                    refillTargetMs = (long)(Math.min(28000, (recurring ? 22000 : 15500) * speed));
                    growthAtMs = recoveringMs;
                    growthUs = bufferedUs;
                }
                if (refillLimitMs > 0) {
                    if (bufferedUs - growthUs >= 250000) {
                        growthAtMs = recoveringMs;
                        growthUs = bufferedUs;
                    }
                    // A brief outage can be followed by a fast burst. Never
                    // wait for bytes that Media3 cannot or has stopped loading.
                    boolean healthy = wallMs >= Math.max(9500, recoveringMs * 12 / 10);
                    if (healthy || allocatedBytes >= TARGET_BUFFER_BYTES ||
                            bufferedUs / 1000 >= refillTargetMs ||
                            recoveringMs - growthAtMs >= 4500 || recoveringMs >= refillLimitMs) {
                        clearRefill();
                        return true;
                    }
                    return false;
                }
            }
            if (!rebuffering && outsideWindow && allocatedBytes < TARGET_BUFFER_BYTES) {
                float factor = speed > 0 && speed <= 4 ? speed : 1f;
                return bufferedUs >= seekReserveUs * factor;
            }
            // On an already slow high-rate file, do not restart on the
            // first trickle at 6s. Respect both the RAM cap and a finite wait.
            if (highDemand && rebuffering && !recurring &&
                    allocatedBytes < TARGET_BUFFER_BYTES && recoveringMs < RETRY_MS) {
                float factor = speed > 0 && speed <= 4 ? speed : 1f;
                return bufferedUs >= (recoveringMs < FIRST_MS ? 8_000_000L : 5_000_000L) * factor;
            }
            if (!rebuffering || !recurring) {
                return originalBufferReady(bufferedUs, speed, rebuffering, recoveringMs, allocatedBytes);
            }
            if (allocatedBytes >= TARGET_BUFFER_BYTES || recoveringMs >= RETRY_MS) return true;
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
