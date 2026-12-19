package com.example.kazumi;

import java.util.Collections;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

public final class NakuTVPlayerEventsTest {
    private static int checks;
    private static void check(boolean value, String message) {
        checks++;
        if (!value) throw new AssertionError(message);
    }
    private static NakuTVPlayerEvents.Snapshot state(long position, long buffer,
            boolean playing, boolean buffering, boolean ended, boolean first) {
        return new NakuTVPlayerEvents.Snapshot(position, 7_200_000L, buffer,
                playing, buffering, ended, first, 3840, 2160);
    }
    private static Map<String, Object> full(NakuTVPlayerEvents.Snapshot s) {
        Map<String, Object> expected = new HashMap<>();
        expected.put("id", 7);
        expected.put("positionMs", s.positionMs);
        expected.put("durationMs", s.durationMs);
        expected.put("bufferMs", s.bufferMs);
        expected.put("playing", s.playing);
        expected.put("buffering", s.buffering);
        expected.put("completed", s.completed);
        expected.put("firstFrame", s.firstFrame);
        expected.put("width", s.width);
        expected.put("height", s.height);
        return expected;
    }
    public static void main(String[] args) {
        NakuTVPlayerEvents.OriginalResume resume = new NakuTVPlayerEvents.OriginalResume();
        resume.arm(7, 510_000);
        check(resume.recover(6, 40, true, 0, 6_299_000) < 0, "ignore old frame");
        check(resume.recover(7, 50, false, 0, 0) < 0, "wait for the seek map");
        check(resume.recover(7, 200, true, 150, 6_299_000) == 510_000, "repair a reset to the opening");
        check(resume.recover(7, 300, true, 40, 6_299_000) < 0, "only one correction");
        resume.arm(8, 510_000);
        check(resume.recover(8, 60, true, 509_000, 6_299_000) < 0, "keep a nearby keyframe");
        check(resume.recover(8, 70, true, 510_520, 6_299_000) < 0, "position advancing normally");
        check(resume.recover(8, 80, true, 50, 6_299_000) < 0, "do not snap back on later playback");
        resume.arm(9, 510_000);
        resume.cancel();
        check(resume.recover(9, 90, true, 0, 6_299_000) < 0, "explicit seek or stop wins");
        resume.arm(10, 510_000);
        check(resume.recover(10, 30, false, 0, 0) < 0, "duration not ready");
        check(resume.recover(10, 7_000, true, 0, 6_299_000) < 0, "no very late jump");
        resume.arm(11, 510_000);
        check(resume.recover(11, 100, true, 0, 490_000) < 0, "no seek past end");
        resume.arm(12, 0);
        check(resume.recover(12, 100, true, 0, 6_299_000) < 0, "start at zero");
        check(NakuTVPlayerEvents.canDeferIndex(true, true, false, false, true, 0), "fresh local MKV");
        check(!NakuTVPlayerEvents.canDeferIndex(true, true, false, false, true, 90000), "retain resume offset");
        check(!NakuTVPlayerEvents.canDeferIndex(true, true, true, false, true, 0), "do not replace a rendered frame");
        check(!NakuTVPlayerEvents.canDeferIndex(true, true, false, true, true, 0), "a decoder is already starting");
        check(!NakuTVPlayerEvents.canDeferIndex(true, false, false, false, true, 0), "retired request");
        check(!NakuTVPlayerEvents.canDeferIndex(false, true, false, false, true, 0), "not an original");
        check(!NakuTVPlayerEvents.canDeferIndex(true, true, false, false, false, 0), "paused by user");
        check(!NakuTVPlayerEvents.regularBufferReady(1_000_000, 1f, false, 0, 0), "one cached HLS burst");
        check(!NakuTVPlayerEvents.regularBufferReady(2_500_000, 1f, false, 0, 0), "do not drain a short opening segment");
        check(NakuTVPlayerEvents.regularBufferReady(4_000_000, 1f, false, 0, 0), "ordinary start");
        check(!NakuTVPlayerEvents.regularBufferReady(3_067_000, 1f, true, 444, 0), "avoid a second short rebuffer");
        check(NakuTVPlayerEvents.regularBufferReady(5_000_000, 1f, true, 1500, 0), "ordinary recovery");
        check(NakuTVPlayerEvents.regularBufferReady(2_655_000, 1f, true, 4000, 0), "bounded recovery");
        check(NakuTVPlayerEvents.regularBufferReady(1_000_000, 1f, false, 0, 64 << 20), "allocator full");
        NakuTVPlayerEvents.PeerReserve reserve = new NakuTVPlayerEvents.PeerReserve();
        check(reserve.ready(3_500_000L, 1f, false, 0L, 0L, 0), "normal startup is unchanged");
        check(reserve.ready(6_500_000L, 1f, true, 500L, 1200L, 0), "first underrun");
        check(reserve.ready(6_500_000L, 1f, true, 500L, 1900L, 0), "same underrun polling");
        check(!reserve.ready(6_500_000L, 1f, true, 20500L, 6200L, 0), "avoid repeat stutter");
        check(reserve.ready(9_500_000L, 1f, true, 20500L, 7200L, 0), "resume with reserve");
        check(reserve.ready(3_000_000L, 1f, true, 20500L, 10000L, 0), "bounded recovery");
        check(reserve.ready(3_000_000L, 1f, true, 20500L, 700L, 64 << 20), "RAM cap");
        check(reserve.ready(6_500_000L, 1f, true, 80000L, 3100L, 0), "old stall expires");
        reserve.reset();
        check(reserve.ready(6_500_000L, 1f, true, 80300L, 500L, 0), "seek resets reserve");
        check(!NakuTVPlayerEvents.originalBufferReady(1_000_000L, 1f, false, 0L, 0),
            "a one-second burst is too short on a peer stream");
        check(NakuTVPlayerEvents.originalBufferReady(3_500_000L, 1f, false, 0L, 0),
            "initial reserve in seconds of playout");
        check(!NakuTVPlayerEvents.originalBufferReady(3_500_000L, 2f, false, 0L, 0),
            "double speed consumes twice the media");
        check(!NakuTVPlayerEvents.originalBufferReady(3_500_000L, 1f, true, 4500L, 0),
            "a starved peer stream replenishes a larger reserve");
        check(NakuTVPlayerEvents.originalBufferReady(6_500_000L, 1f, true, 2500L, 0),
            "full recovery buffer releases the player");
        check(NakuTVPlayerEvents.originalBufferReady(2_500_000L, 1f, true, 6000L, 0),
            "extra rebuffering cannot trap slow peers");
        check(NakuTVPlayerEvents.originalBufferReady(1_000_000L, 1f, false, 0L, 64 << 20),
            "a high bitrate file at the allocation ceiling can always start");
        NullPointerException missing = new NullPointerException();
        StackTraceElement queue = new StackTraceElement("H0.g0","a","SourceFile",278);
        StackTraceElement controlled = new StackTraceElement("H0.U","a","SourceFile",10);
        StackTraceElement matroska = new StackTraceElement("i1.g","h","SourceFile",266);
        missing.setStackTrace(new StackTraceElement[]{queue,controlled,matroska});
        check(NakuTVPlayerEvents.missingMkvFormat(missing,"H0.g0","i1.g"),"actual R8 MKV format failure");
        check(!NakuTVPlayerEvents.missingMkvFormat(missing,"H0.g0","mp4"),"no other extractor retry");
        check(!NakuTVPlayerEvents.missingMkvFormat(missing,"network","i1.g"),"no unrelated null retry");
        check(!NakuTVPlayerEvents.missingMkvFormat(new java.io.IOException(),"H0.g0","i1.g"),"no network retry");
        check(!NakuTVPlayerEvents.missingMkvFormat(null,"H0.g0","i1.g"),"no missing cause retry");
        missing.setStackTrace(new StackTraceElement[]{matroska,queue});
        check(!NakuTVPlayerEvents.missingMkvFormat(missing,"H0.g0","i1.g"),"wrong stack order");
        NakuTVPlayerEvents.OutputGate gate = new NakuTVPlayerEvents.OutputGate();
        gate.arm(1);
        check(!gate.prepare(1, true, false), "wait for SurfaceView before starting MediaCodec");
        check(!gate.prepare(1, false, true), "no prepare while suspended");
        check(!gate.acceptsFrame(1, true), "frame cannot precede prepare");
        check(gate.prepare(1, true, true), "first attached output starts decoder");
        check(!gate.prepare(1, true, true), "layout changes cannot reopen playback");
        check(!gate.acceptsFrame(1, false), "retired output cannot release loading screen");
        check(gate.acceptsFrame(1, true), "real frame accepted");
        check(!gate.shouldFail(1, true, false, true), "playing video beats transient capability report");
        check(!gate.shouldFail(1, false, false, false), "late supported tracks cancel fallback");
        check(gate.shouldFail(1, true, false, false), "unsupported video cannot play audio only");
        check(gate.shouldFail(1, false, true, true), "permanently unsupported audio must be handled");
        gate.arm(2);
        check(!gate.acceptsFrame(1, true), "prior epoch cannot signal frame on reuse");
        check(!gate.prepare(1, true, true), "old attachment cannot start a different request");
        check(gate.prepare(2, true, true), "new epoch starts once");
        check(!gate.shouldFail(1, true, true, false), "old error cannot fail next request");
        gate.cancel();
        check(!gate.acceptsFrame(2, true), "stop cancels active epoch");
        gate.arm(3);
        gate.cancel();
        check(!gate.prepare(3, true, true), "stop before SurfaceView prevents auto restart");
        int gateChecks = 0;
        for (int bits = 0; bits < 128; bits++) {
            boolean playing = (bits & 1) != 0, intent = (bits & 2) != 0;
            boolean buffering = (bits & 4) != 0, foreground = (bits & 8) != 0;
            boolean visible = (bits & 16) != 0, listening = (bits & 32) != 0;
            boolean closed = (bits & 64) != 0;
            long interval = NakuTVPlayerEvents.pollIntervalMs(playing, intent, buffering,
                    foreground, visible, listening, closed);
            long expected = closed || !foreground || !visible || !listening ? 0L
                    : playing ? 250L : intent && buffering ? 1000L : 0L;
            check(interval == expected, "poll lifecycle/intent gate " + bits);
            gateChecks++;
        }
        NakuTVPlayerEvents packets = new NakuTVPlayerEvents();
        Map<String, Object> reconstructed = new HashMap<>();
        int fields = 0;
        for (int frame = 0; frame < 240; frame++) {
            NakuTVPlayerEvents.Snapshot s = state(frame * 250L, 30_000L + frame * 250L,
                    true, false, false, true);
            Map<String, Object> delta = packets.packet(7, s, Collections.emptyMap(), false);
            check(delta != null, "250ms playback clock never coalesced away");
            fields += delta.size() - 1;
            reconstructed.putAll(delta);
            check(reconstructed.equals(full(s)), "delta reconstructs exact playback state " + frame);
        }
        check(fields == 487, "static metadata excluded from 239 following clock packets");
        int baseline = 240 * 9;
        check(fields * 4 < baseline, "state serialization fields reduced by over 75 percent");
        NakuTVPlayerEvents.Snapshot paused = state(60_000L, 90_000L, false, false, false, true);
        check(packets.packet(7, paused, Collections.emptyMap(), false) != null, "pause immediate");
        for (int sample = 0; sample < 600; sample++) {
            check(packets.packet(7, paused, Collections.emptyMap(), false) == null, "idle produces no packet");
        }
        NakuTVPlayerEvents.Snapshot seek = state(120_000L, 120_000L, false, true, false, true);
        Map<String, Object> sought = packets.packet(7, seek, Collections.emptyMap(), false);
        check(Long.valueOf(120_000L).equals(sought.get("positionMs")), "paused seek emitted immediately");
        check(Boolean.TRUE.equals(sought.get("buffering")), "paused seek buffering state emitted");
        NakuTVPlayerEvents.Snapshot stalled = state(120_000L, 135_000L, true, true, false, true);
        Map<String, Object> ramp = packets.packet(7, stalled, Collections.emptyMap(), false);
        check(Long.valueOf(135_000L).equals(ramp.get("bufferMs")), "buffer progress preserved");
        NakuTVPlayerEvents.Snapshot ended = state(7_200_000L, 7_200_000L, false, false, true, true);
        Map<String, Object> end = packets.packet(7, ended, Collections.emptyMap(), false);
        check(Boolean.TRUE.equals(end.get("completed")), "completion immediate");
        check(Boolean.FALSE.equals(end.get("playing")), "end clears playback intent state");
        Map<String, Object> tracks = Map.of("tracks", List.of(Map.of("id", "2:0", "label", "中文")),
                "cues", List.of("字幕"));
        Map<String, Object> replay = packets.packet(7, ended, tracks, true);
        check(replay.keySet().containsAll(full(ended).keySet()), "resume forces every state key");
        check(replay.get("tracks").equals(tracks.get("tracks")), "resume replays native track metadata");
        check(replay.get("cues").equals(tracks.get("cues")), "resume replays current cues");
        check(packets.packet(7, ended, tracks, false) == null, "repeated metadata is suppressed");
        check(packets.packet(7, ended, Map.of("error", "4005"), false) != null, "terminal error immediate");
        check(packets.packet(7, ended, Map.of("error", "4005"), false) != null, "repeat error not lost");
        packets.invalidate();
        check(packets.packet(7, paused, tracks, false).size() == 12, "new open invalidates metadata cache");
        System.out.println("PASS " + checks + " native bridge checks; lifecycle table=" + gateChecks
                + "; 60s clock fields " + baseline + " -> " + fields
                + "; idle duplicate packets=0/600; subtitle clock=250ms; buffering=1000ms.");
    }
}
