package com.example.kazumi;
import java.util.regex.*;
final class NakuMiniSpan {
    static final Pattern WANT = Pattern.compile("bytes=([0-9]{1,17})-([0-9]{0,17})");
    static final Pattern HAVE = Pattern.compile("bytes ([0-9]{1,17})-([0-9]{1,17})/([0-9]{1,17})");
    static boolean matches(String range, int code, String reply, long length) {
        return matches(range, code, reply, length, -1);
    }
    static boolean matches(String range, int code, String reply, long length, long expected) {
        return verifiedLength(range, code, reply, length, expected) > 0;
    }
    // Preserve the exact interval even if chunked transfer omits Content-Length.
    static long verifiedLength(String range, int code, String reply, long length, long expected) {
        if (range == null && code == 200)
            return length > 0 && reply == null && (expected < 0 || length == expected) ? length : -1;
        if (code != 206 || reply == null) return -1;
        Matcher want = WANT.matcher(range == null ? "bytes=0-" : range);
        Matcher have = HAVE.matcher(reply);
        if (!want.matches() || !have.matches()) return -1;
        long start = Long.parseLong(have.group(1)), end = Long.parseLong(have.group(2));
        long total = Long.parseLong(have.group(3));
        if (expected >= 0 && total != expected) return -1;
        long last = want.group(2).isEmpty() ? total-1 : Math.min(total-1, Long.parseLong(want.group(2)));
        return start == Long.parseLong(want.group(1)) && end == last && end >= start &&
                (length == -1 || length == end - start + 1) ? end - start + 1 : -1;
    }
}
