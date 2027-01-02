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
    private static void routeMetrics() {
        NakuTVPlayerEvents.RouteMetrics stats = new NakuTVPlayerEvents.RouteMetrics();
        stats.phase(0, false, true);
        stats.phase(5000, true, false);
        stats.segment(5150, 1000, 8000000, 4000, true); // pre-playback
        stats.segment(6000, 1000, 1000000, 4000, true);
        stats.segment(6002, 2, 800000, 4000, false); // cache
        stats.phase(7000, false, true);
        stats.phase(7150, true, false); // short transition
        stats.phase(8000, false, true);
        stats.phase(8500, false, true);
        stats.phase(9000, false, false); // pause during stall
        stats.phase(11000, false, true); // still waiting after resume
        stats.phase(13000, true, false);
        stats.phase(15000, false, false); // seek
        stats.phase(18500, true, false);
        stats.segment(19000, 2300, 2000000, 4000, true); // crosses seek
        stats.segment(19000, 400, 100, -1, true); // bad duration
        stats.phase(19500, true, false);
        Map<String, Object> r = stats.snapshot();
        check((long)r.get("playedMs") == 5850L, "exclude pause, buffering, seek and startup");
        check((long)r.get("rebufferMs") == 1000L && (int)r.get("rebufferCount") == 1, "one real stall");
        check((long)r.get("mediaBytes") == 1800000L && (long)r.get("mediaBitrateBps") == 1800000L, "mux bitrate");
        check((long)r.get("networkBytes") == 1000000L && (double)r.get("networkMbps") == 8.0, "no warm hits");
    }

    public static void main(String[] args) {
        routeMetrics();
        NakuTVPlayerEvents.SeekWindow seeks = new NakuTVPlayerEvents.SeekWindow();
        check(seeks.accept(1, 40888, 1000), "first key");
        check(!seeks.accept(1, 40888, 1123), "duplicate does not flush a warm decoder");
        check(seeks.accept(1, 30888, 1124), "reverse can interrupt");
        check(seeks.accept(1, 40888, 1126), "last intent wins");
        check(seeks.accept(2, 40888, 1130), "new media");
        check(seeks.accept(2, 40888, 1600), "real retry");
        check("中文{注}hello".equals(NakuTVPlayerEvents.TEXT_OVERRIDE.matcher(
            "{\\an8}中文{注}{\\pos(0,12)\\fs16}hello").replaceAll("")), "inline ASS tags");
        check(!NakuTVPlayerEvents.TEXT_OVERRIDE.matcher("{\\example}").find(), "not a subtitle tag");
        check(NakuTVPlayerEvents.retainedBehind(5000, 13000, 5000) == 3000, "GOP margin");
        check(NakuTVPlayerEvents.retainedBehind(15000, 13000, 5000) == 0, "seek reset");
        check(NakuTVPlayerEvents.retainedBehind(0, 13000, 0) == 0, "no allocation");
        check(NakuTVPlayerEvents.captionLiftPx(1080, 1080, .30f, .92f) == 238, "plain text clears HUD exactly once");
        check(NakuTVPlayerEvents.captionLiftPx(1080, 1080, .30f, .98f) == 302, "ASS at bottom clears HUD");
        check(NakuTVPlayerEvents.captionLiftPx(1080, 1080, .08f, .98f) == 0, "restore authored position on dismiss");
        check(NakuTVPlayerEvents.captionLiftPx(1080, 1080, .30f, .12f) == 0, "top-aligned signs stay put");
        // A 2.40:1 image inside a 16:9 display has 140 px of bottom bars.
        check(NakuTVPlayerEvents.captionLiftPx(1080, 800, .08f, .95f) == 0, "keep authored PGS position");
        check(NakuTVPlayerEvents.captionLiftPx(1080, 800, .30f, .95f) == 144, "PGS clears HUD inside bars");
        check(NakuTVPlayerEvents.captionLiftPx(1080, 1080, .30f, 1f) == 324, "PGS clears 16:9 HUD");
        check(NakuTVPlayerEvents.captionLiftPx(1080, 800, .30f, .33f) == 0, "keep top cues");
        check(NakuTVPlayerEvents.captionLiftPx(1080, 800, .30f, 0f) == 0, "text needs no second inset");
        check(NakuTVPlayerEvents.captionLiftPx(1080, 0, .30f, .98f) == 0, "before layout");
        NakuTVPlayerEvents.OriginalResume resume = new NakuTVPlayerEvents.OriginalResume();
        resume.arm(7, 510_000);
        check(resume.recover(6, 40, true, 0, 6_299_000, false) < 0, "ignore old frame");
        check(resume.recover(7, 50, false, 0, 0, false) < 0, "wait for the seek map");
        check(resume.recover(7, 200, true, 150, 6_299_000, false) == 510_000, "repair a reset to the opening");
        check(resume.recover(7, 300, true, 40, 6_299_000, false) < 0, "only one correction");
        resume.arm(8, 510_000);
        check(resume.recover(8, 60, true, 509_000, 6_299_000, false) < 0, "keep a nearby keyframe");
        check(resume.recover(8, 70, true, 510_520, 6_299_000, false) < 0, "position advancing normally");
        check(resume.recover(8, 80, true, 50, 6_299_000, false) < 0, "do not snap back on later playback");
        resume.arm(9, 510_000);
        resume.cancel();
        check(resume.recover(9, 90, true, 0, 6_299_000, false) < 0, "explicit seek or stop wins");
        resume.arm(10, 510_000);
        check(resume.recover(10, 30, false, 0, 0, false) < 0, "duration not ready");
        check(resume.recover(10, 7_000, true, 0, 6_299_000, false) < 0, "no very late jump");
        resume.arm(11, 510_000);
        check(resume.recover(11, 100, true, 0, 490_000, false) < 0, "no seek past end");
        resume.arm(12, 0);
        check(resume.recover(12, 100, true, 0, 6_299_000, false) < 0, "start at zero");
        check(NakuTVPlayerEvents.isDirectOriginal(true, null, "video.mkv"), "direct MKV");
        check(NakuTVPlayerEvents.isDirectOriginal(true, "video/mp4", "video.mp4"), "direct MP4");
        check(!NakuTVPlayerEvents.isDirectOriginal(false, null, "video.mkv"), "ordinary source");
        check(!NakuTVPlayerEvents.isDirectOriginal(true, null, "index.m3u8"), "Mini EVENT has a relative clock");
        check(!NakuTVPlayerEvents.isDirectOriginal(true, "application/x-mpegURL", "video"), "extensionless HLS");
        check(resume.recover(12, 200, false, 0, 30_000, true) == -1L &&
              resume.recover(12, 2000, false, 1800, 30_000, true) == -1L, "relative zero is intentional");
        resume.arm(13, 510_000);
        check(resume.recover(13, 100, false, 0, 0, false) == -1L, "no rendered frame");
        check(resume.recover(13, 2000, false, 100, 0, true) == -1L, "first playing sample");
        check(resume.recover(13, 3000, false, 1100, 0, true) == -1L, "allow slow indexes");
        check(resume.recover(13, 3300, false, 1400, 0, true) == NakuTVPlayerEvents.OriginalResume.UNSEEKABLE,
                "confirmed playback at zero without a seek map or duration");
        check(resume.recover(13, 4800, false, 2900, 0, true) == -1L, "report lost position only once");
        resume.arm(14, 510_000);
        check(resume.recover(14, 100, false, 100, 6_299_000, true) == -1L, "wait for map");
        check(resume.recover(14, 1600, true, 1600, 6_299_000, true) == 510_000, "prefer in-place seek");
        resume.arm(15, 510_000);
        check(resume.recover(15, 100, false, 0, 6_299_000, true) == -1L &&
              resume.recover(15, 1900, false, 0, 6_299_000, true) == -1L, "stalled clock is not evidence");
        check(resume.recover(15, 2000, false, 500, 6_299_000, false) == -1L &&
              resume.recover(15, 3400, false, 1900, 6_299_000, true) == -1L, "ignore paused or unrendered samples");
        check(resume.recover(15, 4700, false, 3200, 6_299_000, true) == NakuTVPlayerEvents.OriginalResume.UNSEEKABLE,
                "require continuous evidence after interruption");
        resume.arm(16, 510_000);
        check(resume.recover(16, 100, false, 0, 6_299_000, true) == -1L &&
              resume.recover(16, 1600, false, 509_000, 6_299_000, true) == -1L, "valid nearby keyframe wins");
        resume.arm(17, 9000);
        check(resume.recover(17, 100, false, 0, 60_000, true) == -1L &&
              resume.recover(17, 1600, false, 1500, 60_000, true) == -1L, "avoid escalating small offsets");
        resume.arm(18, 510_000);
        check(resume.recover(18, 100, false, 0, 490_000, true) == -1L &&
              resume.recover(18, 1600, false, 1500, 490_000, true) == -1L, "target exceeds known film length");
        check(NakuTVPlayerEvents.canStartLinear(0), "linear retry for fresh MKV");
        check(!NakuTVPlayerEvents.canStartLinear(1), "even a small explicit offset blocks linear retry");
        check(!NakuTVPlayerEvents.canStartLinear(510_000), "never reset a resumed MKV");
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
        NakuTVPlayerEvents.PeerReserve fast = new NakuTVPlayerEvents.PeerReserve();
        check(!fast.indexedReady(1_000_000, 1f, false, 0), "one packet is insufficient");
        check(fast.indexedReady(1_600_000, 1f, false, 300), "sustained growth above playout");
        fast.beginWindow();
        check(!fast.indexedReady(1_200_000, 1f, false, 500), "seek resets growth");
        check(!fast.indexedReady(1_560_000, 1f, false, 1300), "slow refill waits for reserve");
        fast.beginWindow();
        check(fast.indexedReady(2_300_000, 1f, false, 1500), "indexed burst is usable");
        check(!fast.indexedReady(2_500_000, 2f, false, 1530), "reserve scales with speed");
        check(!fast.indexedReady(3_100_000, 1f, true, 1600), "never during underrun");
        fast.ready(1_000_000, 1f, true, 1580, 50, 0);
        fast.beginWindow();
        check(!fast.indexedReady(3_000_000, 1f, false, 1700), "protect a previously stalled stream");
        check(NakuTVPlayerEvents.backBufferMs(0) == 0, "ordinary source");
        check(NakuTVPlayerEvents.backBufferMs(Double.NaN) == 0, "unknown rate");
        check(NakuTVPlayerEvents.backBufferMs(15) == 16000, "allow one DPAD rewind");
        check(NakuTVPlayerEvents.backBufferMs(60) < 3400, "high-rate cap");
        for (int rate = 1; rate <= 250; ++rate) {
            check(NakuTVPlayerEvents.backBufferMs(rate) * 125L * rate <= ((rate <= 20 ? 30 : 20) << 20), "backbuffer budget");
        }
        fast.beginWindow(24000);
        check(!fast.indexedReady(1_500_000, 1f, false, 3000), "seek after underrun is conservative");
        fast.reset();
        fast.beginWindow(12000);
        check(fast.indexedReady(1_320_000, 1f, false, 4000), "established steady stream");
        fast.beginWindow(11999);
        check(!fast.indexedReady(1_320_000, 1f, false, 4300), "too little prior reserve");
        check(!fast.indexedReady(1_330_000, 1f, false, 5010), "first range was delayed");
        check(fast.indexedReady(1_990_000, 1f, false, 5270), "next ranges are fast");
        fast.reset();
        check(fast.beginSeek(17882, -12749, 16000, 0), "short rewind in backbuffer");
        check(fast.indexedReady(1408000,1f,false,290), "preserve fast in-buffer seek");
        check(!fast.beginSeek(17882, 356147, 16000, 0), "target outside previous window");
        check(!fast.indexedReady(1408000,1f,false,4228), "Fjord seek must not borrow the old window");
        check(!fast.indexedReady(2350000,1f,false,4528), "one new burst can starve");
        check(fast.indexedReady(3010000,1f,false,4828), "two deliveries at the new location");
        check(!fast.beginSeek(17882,-555395,16000,5000), "long rewind");
        check(!fast.ready(3904000,1f,false,0,0,0), "cold seek does not trust 3.9 seconds alone");
        check(fast.indexedReady(3904000,1f,false,15467), "bounded slow seek");
        check(fast.ready(1600000,1f,false,0,0,64<<20), "bounded slow seek on low memory");
        fast.resume();
        check(fast.ready(3500000,1f,false,0,0,0), "seek policy ends at ready");
        check(fast.refillRemaining(500,600) == 5900, "native first recovery deadline");
        fast.ready(3000000,1f,true,500,6500,0);
        check(fast.refillRemaining(15500,23717) == 1783, "repeat wait is protected before 2.5s");
        fast.ready(2700000,1f,true,15500,8217,0);
        check(fast.refillRemaining(15500,23717) == 1783, "aligned even when the base gate opens");
        check(fast.refillRemaining(15500,26000) == 0, "deadline is finite");
        check(!fast.beginSeek(17600, 356233, 16000, 30000), "repeat stall cold seek");
        check(!fast.indexedReady(3369000,1f,false,46078), "cloud wait gives no refill credit");
        check(!fast.indexedReady(3785000,1f,false,47594), "actual thin seek cannot immediately release");
        check(!fast.ready(5600000,1f,false,0,0,0), "allow enough contiguous video after repeat stall");
        check(fast.ready(7510000,1f,false,0,0,0), "sufficient contiguous video");
        check(fast.indexedReady(3850000,1f,false,54079), "refill still bounded from first data");
        fast.beginSeek(17000, -600000,16000,56000);
        check(!fast.indexedReady(1800000,1f,false,57000), "next target restarts measurement");
        check(!fast.indexedReady(3200000,1f,false,57250), "one interval is not enough");
        check(fast.indexedReady(4400000,1f,false,57500), "fast path on recovered cloud after underrun");
        fast.reset();
        fast.beginPacedStart();
        check(!fast.indexedReady(2153000,1f,false,30000), "a warm slow file must not start on its first packet");
        check(!fast.ready(3500000,1f,false,0,0,0), "ordinary startup must not override the slow file reserve");
        check(!fast.indexedReady(3540000,1f,false,30300), "validate a second interval");
        check(fast.indexedReady(4800000,1f,false,30650), "slow history with actual fast data");
        fast.resume();
        check(fast.beginSeek(16000,-11000,16000,41000), "history does not penalize cached seek");
        check(fast.indexedReady(1450000,1f,false,41100), "retained data still instant");
        fast.reset();
        check(fast.indexedReady(2400000,1f,false,42000), "new fast file has no slow flag");
        NakuTVPlayerEvents.PeerReserve heavy = new NakuTVPlayerEvents.PeerReserve();
        NakuTVPlayerEvents.PeerReserve bursts = new NakuTVPlayerEvents.PeerReserve();
        bursts.enableMiniRecovery();
        bursts.beginPacedStart(26.7);
        check(!bursts.indexedReady(1500000,1f,false,500), "credit only new growth");
        check(!bursts.indexedReady(2100000,1f,false,800), "one cluster");
        check(!bursts.indexedReady(2100000,1f,false,1100), "an empty media tick");
        check(!bursts.indexedReady(3200000,1f,false,1400), "two clusters");
        check(bursts.indexedReady(3600000,1f,false,1700), "sustained cluster delivery");
        bursts.resume();
        bursts.beginSeek(9000, 350000, 0, 2000);
        check(!bursts.indexedReady(4200000,1f,false,7800), "forget prior lead on cold seek");
        check(!bursts.indexedReady(4200000,1f,false,8100), "a new burst alone is insufficient");
        check(!bursts.indexedReady(4300000,1f,false,8400), "trickle protection");
        check(!bursts.indexedReady(4500000,1f,false,8700), "trickle protection 2");
        check(!bursts.indexedReady(4600000,1f,false,9000), "trickle protection 3");
        check(!bursts.indexedReady(7300000,1f,true,9500), "no override during refill");
        bursts.ready(4000000,1f,true,9800,200,0);
        bursts.beginSeek(0,120000,0,10100);
        for (int i = 0; i <= 4; ++i)
            check(!bursts.indexedReady(1500000 + 535000*i,1f,false,10500 + 300*i),
                    "recent starvation still needs the safe reserve");
        bursts.beginSeek(0,120000,0,60100);
        for (int i = 0; i <= 4; ++i)
            check(bursts.indexedReady(1500000 + 535000*i,1f,false,60500 + 300*i) == (i == 4),
                    "one brief stall must not penalize the whole movie");
        NakuTVPlayerEvents.RemuxLead remuxLead = new NakuTVPlayerEvents.RemuxLead();
        check(!remuxLead.ready(1200000, 1f, false, 0), "first fragment");
        check(!remuxLead.ready(1800000, 1f, false, 160), "one remux advance");
        check(remuxLead.ready(2300000, 1f, false, 320), "two sustained remux advances");
        check(!remuxLead.ready(2500000, 1f, true, 480), "never rush a remux underrun");
        check(!remuxLead.ready(3300000, 1f, false, 640), "underrun persists for this window");
        remuxLead.reset();
        check(!remuxLead.ready(3000000, 1f, false, 810), "seek invalidates remux rate");
        check(!remuxLead.ready(3000000, 1f, false, 1010), "no credit on a flat queue");
        NakuTVPlayerEvents.PeerReserve lan = new NakuTVPlayerEvents.PeerReserve();
        lan.enableMiniRecovery();
        lan.beginSeek(0, 120000, 0, 1000);
        check(!lan.indexedReady(200000,1f,false,1100), "initial sample");
        check(!lan.indexedReady(1800000,1f,false,1350), "one LAN fill");
        check(lan.indexedReady(3400000,1f,false,1600), "strong repeatable LAN fill");
        NakuTVPlayerEvents.PeerReserve fastMini = new NakuTVPlayerEvents.PeerReserve();
        fastMini.enableMiniRecovery();
        fastMini.beginPacedStart(28.0);
        check(!fastMini.indexedReady(2200000,1f,false,1000), "new Mini sample");
        check(!fastMini.indexedReady(4050000,1f,false,1250), "one large burst is not a rate");
        check(fastMini.indexedReady(5800000,1f,false,1500), "fast stable 4K start");
        fastMini.beginSeek(0, 480000,0,2000);
        check(!fastMini.indexedReady(2400000,1f,false,2100), "no earlier reserve credit");
        check(!fastMini.indexedReady(5400000,1f,false,2350), "one sharp burst");
        check(!fastMini.indexedReady(5660000,1f,false,2600), "second interval too weak");
        fastMini.beginSeek(0, 120000,0,3000);
        check(!fastMini.indexedReady(2400000,1f,false,3300), "second cold seek");
        check(!fastMini.indexedReady(4000000,1f,false,3550), "new cursor one interval");
        check(fastMini.indexedReady(6100000,1f,false,3800), "two new fast deliveries");
        fastMini.ready(3000000,1f,true,4100,100,0);
        fastMini.beginSeek(0,120000,0,4300);
        for (int i=0; i<=2; ++i)
            check(!fastMini.indexedReady(2400000+1700000*i,1f,false,4400+250*i),
                    "recent underrun disables early release");
        heavy.beginPacedStart(20.5);
        check(!heavy.indexedReady(1500000,1f,false,500), "start with real samples");
        check(!heavy.indexedReady(2800000,1f,false,810), "ignore a burst");
        check(!heavy.indexedReady(4320000,1f,false,1110), "avoid observed 4320 ms starvation");
        check(!heavy.ready(6500000,1f,false,0,0,0), "require sustained high-rate evidence");
        check(heavy.indexedReady(6000000,1f,false,1480), "sustained supply can start earlier");
        heavy.resume();
        check(heavy.beginSeek(13000, 3000, 8100, 1900), "high rate warm seek");
        check(heavy.indexedReady(8000000,1f,false,2100), "cached seek stays fast");
        check(!heavy.beginSeek(11000, 180000, 8100, 2400), "high rate remote seek");
        check(!heavy.indexedReady(4200000,1f,false,13200), "do not trust prior position");
        check(heavy.indexedReady(4400000,1f,false,23200), "slow reader remains bounded");
        check(!heavy.ready(2950000,1f,true,27000,6100,0), "do not resume on a trickle");
        check(heavy.refillRemaining(27000,33100) == 3900, "watchdog respects paced recovery");
        check(heavy.ready(3050000,1f,true,27000,10100,0), "bounded recovery");
        check(heavy.ready(1500000,1f,true,27500,1000,64<<20), "bounded memory");
        heavy.reset();
        check(heavy.refillRemaining(500,600)==5900, "do not leak pressure to a new file");
        NakuTVPlayerEvents.PeerReserve direct = new NakuTVPlayerEvents.PeerReserve();
        direct.enableMiniRecovery();
        check(direct.ready(3500000,1f,false,0,0,0), "no extra startup wait");
        check(direct.ready(7000000,1f,true,10000,1900,0), "fast Mini recovery");
        // HEGE-570, direct 20.495 Mbps. Media3 would previously release
        // at 10 s with only 6 s ahead, then run dry again within 20 s.
        check(!direct.ready(3100000,1f,true,40000,5000,0), "thin direct refill");
        check(!direct.ready(6053000,1f,true,40000,10026,0), "no ten second escape while growing");
        check(direct.refillRemaining(40000,50026)>0, "watchdog sees growing refill");
        check(!direct.ready(11500000,1f,true,40000,17000,0), "repeated starvation needs more");
        check(direct.ready(16500000,1f,true,40000,25000,64<<20), "respect allocator even when supply is poor");
        check(direct.refillRemaining(40000,65001)==0, "allocator releases the watch");
        check(!direct.ready(3250000,1f,true,100000,5500,0), "slower first recovery");
        check(direct.ready(10900000,1f,true,100000,8100,0), "recovered supply releases early");
        check(!direct.ready(2800000,1f,true,150000,5800,0), "grow before playout");
        check(direct.ready(2800000,1f,true,150000,12800,0), "stopped read cannot pin a wait");
        check(!direct.ready(3050000,1f,true,170000,6100,0), "reattempt");
        check(direct.ready(10000000,1f,true,170000,40000,0), "bounded even with a trickle");
        direct.reset();
        check(direct.ready(3000000,1f,true,175000,6200,0), "no effect on other peers");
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
