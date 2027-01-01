package com.example.kazumi;

import java.util.HashMap;
import java.util.Map;

/**
 * Geometry evidence from the lower 40% of an already decoded video frame.
 * This is deliberately not language OCR. A weak hit can reserve space; the
 * caller decides whether several independent hits justify hiding auto text.
 */
public final class NakuTVBurnedCaption {
    private NakuTVBurnedCaption() {}

    private static final class Line {
        int top, bottom, score;
        boolean bilingual;
        long fingerprint;
        int height() { return bottom - top; }
    }

    public static Map<String, Object> detect(int[] band, int width, int frameHeight) {
        if (band == null || width < 160 || width > 960 || frameHeight < 100 || frameHeight > 540 ||
                band.length != width * (frameHeight * 2 / 5)) return null;
        int height = band.length / width;
        int first = Math.max(2, height - frameHeight / 3);
        // Thin, pale or warm strokes against a dark outline/background.
        // A bright flat area or one long light/dark edge fails this test.
        byte[] mask = new byte[band.length];
        int[] rows = new int[height];
        for (int y = first; y < height - 2; y++) {
            for (int x = width / 18; x < width - width / 18; x++) {
                int i = y * width + x, rgb = band[i], green = (rgb >> 8) & 255;
                if (green < 115 || ((rgb >> 16) & 255) < green - 38) continue;
                int dark = Math.min(112, green - 58) << 8;
                if (((band[i - 2] & 0xff00) <= dark && (band[i + 2] & 0xff00) <= dark) ||
                        ((band[i - 2 * width] & 0xff00) <= dark && (band[i + 2 * width] & 0xff00) <= dark)) {
                    mask[i] = 1;
                    if (x > width / 4 && x < width * 3 / 4) rows[y]++;
                }
            }
        }

        // Work up from the bottom. Look for a second, smaller, centered row
        // just below the candidate. Latin text alone cannot promote a cue.
        Line below = null, best = null;
        int threshold = Math.max(6, width / 100);
        for (int y = height - 1; y >= 0; ) {
            if (rows[y] < threshold) { y--; continue; }
            int bottom = y + 1;
            while (y >= 0 && rows[y] >= threshold) y--;
            int top = y + 1;
            if (bottom - top < Math.max(4, frameHeight / 110) || bottom - top > frameHeight / 11) continue;
            Line line = measure(mask, width, top, bottom);
            if (line == null) continue;
            if (line.height() < Math.max(9, frameHeight / 55)) line.score = 0;
            if (below != null && below.top - bottom <= line.height() &&
                    below.height() * 10 >= line.height() * 3 && below.height() <= line.height() + 1) {
                line.bilingual = true;
                line.bottom = below.bottom;
            }
            if (line.score >= 60 && (best == null || line.score > best.score)) best = line;
            below = line;
        }
        Map<String, Object> result = new HashMap<>(8);
        result.put("score", best == null ? 0 : best.score);
        result.put("top", best == null ? 0.0 : (frameHeight - height + best.top) / (double) frameHeight);
        result.put("bottom", best == null ? 0.0 : (frameHeight - height + best.bottom) / (double) frameHeight);
        result.put("fingerprint", best == null ? 0L : best.fingerprint);
        result.put("bilingual", best != null && best.bilingual);
        return result;
    }

    private static Line measure(byte[] mask, int width, int top, int bottom) {
        int h = bottom - top;
        int[] ink = new int[width], strokes = new int[width];
        for (int y = top; y < bottom; y++) {
            for (int x = 0; x < width; x++) {
                int i = y * width + x;
                if (mask[i] == 0) continue;
                ink[x]++;
                if (mask[i - width] == 0) strokes[x]++;
            }
        }
        int left = 0, right = 0, min = Math.max(2, h / 7);
        for (int x = 0; x < width; x++) {
            if (ink[x] < min) continue;
            if (x - right > Math.max(width / 40, h * 3 / 2)) {
                if (right > width / 2) break;
                left = x;
            }
            right = x + 1;
        }
        // A corner watermark can touch the end of an otherwise centred
        // line. Only trim a strongly asymmetric wing when we can find a
        // real gutter near the reflected edge. Keep all stroke, shape and
        // alignment checks below, including for the shorter second line.
        int skew = left + right - width;
        if (Math.abs(skew) > width / 10 && left < width / 2 && right > width / 2) {
            boolean trailing = skew > 0;
            int centerEnd = width - (trailing ? left : right);
            int gap = 0, bestDistance = h + 1, cut = -1;
            int lo = Math.max(left, centerEnd - h - 3);
            int hi = Math.min(right, centerEnd + h + 3);
            for (int x = lo; x < hi; x++) {
                gap = ink[x] < min ? gap + 1 : 0;
                if (gap < Math.max(3, h / 4)) continue;
                int distance = Math.abs(x - gap / 2 - centerEnd);
                if (distance < bestDistance) {
                    bestDistance = distance;
                    cut = x - gap / 2;
                }
            }
            if (cut > 0) {
                if (trailing) {
                    right = cut;
                    while (right > left && ink[right - 1] < min) right--;
                } else {
                    left = cut;
                    while (left < right && ink[left] < min) left++;
                }
            }
        }
        int span = right - left;
        if (span < 3 * h || Math.abs(left + right - width) > width / 10) return null;
        int total = 0, full = 0, complex = 0, dense = 0;
        for (int x = left; x < right; x++) {
            total += ink[x];
            if (ink[x] * 4 >= h * 3) full++;
            if (strokes[x] >= 3) complex++;
            if (strokes[x] >= 4) dense++;
        }
        double fill = total / (double) (span * h);
        if (fill < .10 || fill > .58 || full * 3 > span) return null;
        Line line = new Line();
        line.top = top;
        line.bottom = bottom;
        // Compare repeated horizontal strokes across the row. Latin glyphs
        // seldom produce four separate strokes down a vertical scan line.
        if (complex * 100 >= 18 * span && dense * 100 >= 4 * span) {
            boolean regular = squareCells(ink, left, span, h);
            line.score = regular && complex * 100 >= 25 * span && dense * 100 >= 6 * span ? 92 : 65;
        }
        line.fingerprint = ((long) Math.round(span / 6f) << 16) | Math.round(top / 4f);
        return line;
    }

    // CJK glyphs usually have a regular square advance. Infer the grid from
    // line width and check for gutters where adjacent cells meet. This rejects
    // lower thirds made of narrow Latin capitals and digit-only counters.
    private static boolean squareCells(int[] ink, int left, int span, int h) {
        for (int count = Math.max(4, 10 * span / (14 * h)); count * h <= span + h / 2; count++) {
            int hits = 0;
            for (int j = 1; j < count; j++) {
                int x = left + j * span / count;
                if (Math.min(ink[x], Math.min(ink[x - 1], ink[x + 1])) <= h / 12) hits++;
            }
            if (hits * 4 >= 3 * (count - 1)) return true;
        }
        return false;
    }
}
