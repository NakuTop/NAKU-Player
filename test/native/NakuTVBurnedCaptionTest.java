package com.example.kazumi;

import java.util.Arrays;
import java.util.Map;

/** Offline synthetic video bands. No film data or system fonts required. */
public final class NakuTVBurnedCaptionTest {
    private static final int WIDTH = 960, HEIGHT = 540, Y = 153;
    private static final int[] pixels = new int[WIDTH * (HEIGHT * 2 / 5)];
    private static int checks;
    private static void check(boolean value, String name) {
        checks++;
        if (!value) throw new AssertionError(name);
    }
    private static Map<String, Object> probe() {
        return NakuTVBurnedCaption.detect(pixels, WIDTH, HEIGHT);
    }
    private static int score() { return (int) probe().get("score"); }
    private static void clear() { Arrays.fill(pixels, 0xff131315); }
    private static void bar(int x, int y, int w, int h) {
        for (int row = y; row < y + h; row++) {
            Arrays.fill(pixels, row * WIDTH + x, row * WIDTH + x + w, 0xffeddaab);
        }
    }
    private static void characters(int x, int count) {
        for (int i = 0; i < count; i++, x += 20) {
            // Repeated square ideograms with a different internal radical.
            bar(x, Y, 2, 18);
            bar(x + 15, Y, 2, 18);
            if ((i & 1) != 0) bar(x + 8, Y, 2, 18);
            for (int j = 0; j < 4; j++) bar(x, Y + 5 * j, 17, 2);
        }
    }
    private static void latin() {
        for (int i = 0; i < 25; i++) {
            int x = WIDTH / 2 + i * 10 - 125;
            bar(x, Y + 21, 2, 12);
            bar(x, Y + 21, 7, 2);
            bar(x, Y + 26, 7, 2);
            if ((i & 1) != 0) bar(x, Y + 31, 7, 2);
        }
    }
    public static void main(String[] args) {
        check(NakuTVBurnedCaption.detect(null, WIDTH, HEIGHT) == null, "no decode");
        check(NakuTVBurnedCaption.detect(pixels, WIDTH + 1, HEIGHT) == null, "wrong bitmap");
        clear();
        check(score() == 0, "black bars");
        bar(0, 0, WIDTH, Y);
        check(score() == 0, "letterbox boundary");
        clear();
        characters(60, 6);
        check(score() == 0, "corner logo");
        clear();
        latin();
        check(score() == 0, "English only");
        characters(WIDTH / 2 - 80, 8);
        Map<String, Object> dual = probe();
        check((int) dual.get("score") >= 80 && (boolean) dual.get("bilingual"), "two centered lines");
        check((double) dual.get("top") > .86 && (double) dual.get("top") < .9 &&
                (double) dual.get("bottom") > .94, "bounds relative to complete frame");
        check(probe().equals(dual), "frozen frame must not count as a new cue");
        // A corner ticker extends inward, past the right gutter used for
        // detecting the two lines. It must not become part of either row.
        for (int j = 0; j < 2; j++) {
            for (int x = 595; x < 850; x+=10) {
                bar(x, Y + 21*j, 2, 14);
                bar(x, Y + 21*j + 5, 7, 2);
            }
        }
        check((boolean) probe().get("bilingual"), "two lines beside a ticker");
        clear();
        characters(WIDTH / 2 - 80, 8);
        Map<String, Object> single = probe();
        check((int) single.get("score") >= 80 && !(boolean) single.get("bilingual"), "single line");
        clear();
        characters(WIDTH / 2 - 120, 12);
        check(!probe().get("fingerprint").equals(dual.get("fingerprint")), "distinct cue");
        clear();
        bar(120, Y, 720, 14);
        check(score() == 0, "solid progress bar");
        System.out.println("PASS " + checks + " TV frame-caption checks");
    }
}
