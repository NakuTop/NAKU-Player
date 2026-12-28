package com.example.kazumi;

import java.util.Locale;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/** Output compatibility, independent of codec size support. Never re-label DV5 as HDR10. */
public final class NakuTVColorPolicy {
    private static final Pattern DV = Pattern.compile(
            "(?:^|[,\\s])(?:dvhe|dvh1|dvav|dva1|dav1)(?:\\.(\\d{1,2}))?(?=[.,\\s]|$)",
            Pattern.CASE_INSENSITIVE);
    public static final int SDR = 0, HDR10 = 1, HLG = 2, DOLBY_VISION = 3,
            BASE_LAYER = 4, UNSUPPORTED = -1;
    private NakuTVColorPolicy() {}

    public static boolean legacyHuawei(String model) {
        return model != null && model.toUpperCase(Locale.ROOT).replaceAll("[^A-Z0-9]", "").equals("HEGE570");
    }

    public static boolean legacyHuaweiAudio(String... identities) {
        for (String identity : identities) {
            if (legacyHuawei(identity)) return true;
            if (identity != null && identity.toUpperCase(Locale.ROOT)
                    .replaceAll("[^A-Z0-9]", "").equals("HONGHU818")) return true;
        }
        return false;
    }

    /** The HEGE-570 firmware can terminate mediaserver in the HiSi ADEC
     * command thread. Never retry that decoder, even as a fallback. */
    public static boolean needsSoftwareAudio(boolean affected, String mime) {
        return affected && ("audio/ac3".equals(mime) || "audio/eac3".equals(mime)
                || "audio/eac3-joc".equals(mime));
    }

    public static boolean preferFfmpegAudio(boolean affected, int sdk) {
        return affected && sdk >= 26;
    }

    public static boolean safeAudioDecoder(boolean affected, String mime, String name,
            boolean softwareOnly) {
        if (!needsSoftwareAudio(affected, mime)) return true;
        if (name == null) return false;
        String codec = name.toLowerCase(Locale.ROOT);
        if (codec.contains("hisi") || codec.contains("huawei")) return false;
        return softwareOnly || codec.startsWith("omx.google.") || codec.startsWith("c2.android.");
    }

    public static int dolbyProfile(String codecs) {
        Matcher match = DV.matcher(codecs == null ? "" : codecs);
        if (!match.find()) return -1;
        // A Dolby sample entry without a usable profile must not be
        // treated as ordinary HEVC by a non-DV decoder.
        return match.group(1) == null ? 0 : Integer.parseInt(match.group(1));
    }

    public static boolean allowDecoder(String mime, boolean hardware, boolean softwareOnly,
            boolean displayDolbyVision) {
        if (mime == null || !mime.startsWith("video/")) return true;
        return hardware && !softwareOnly &&
                (!"video/dolby-vision".equals(mime) || displayDolbyVision);
    }

    /** Last resort for ordinary SDR streams. Never advertise software UHD,
     * high frame rate, or unknown-size decoding to the adaptive selector. */
    public static boolean allowAvcFallback(String mime, int width, int height,
            float frameRate, int transfer) {
        return "video/avc".equals(mime) && width > 0 && width <= 1920 &&
                height > 0 && height <= 1088 && frameRate <= 30.01f &&
                transfer != 6 && transfer != 7;
    }

    /** transfer is Android/Media3 COLOR_TRANSFER: PQ=6, HLG=7; full range=1. */
    public static int mode(String mime, String codecs, int transfer, int range,
            boolean displayKnown, boolean dolbyVision, boolean hdr10, boolean hlg) {
        int profile = dolbyProfile(codecs);
        boolean dv = "video/dolby-vision".equals(mime) || profile >= 0;
        if (dv && dolbyVision) return DOLBY_VISION;
        if (dv) {
            // Media3's supported base-layer profiles. Profile 4/5/unknown must
            // never be sent to an ordinary HEVC decoder. DV10 ICtCp is not SDR.
            if (profile != 7 && profile != 8 && profile != 9 && profile != 10) return UNSUPPORTED;
            if (profile == 10 && transfer == 6 && range == 1) return UNSUPPORTED;
            if (profile == 7 && displayKnown && !hdr10) return UNSUPPORTED;
        }
        if (displayKnown && ((transfer == 6 && !hdr10) || (transfer == 7 && !hlg))) return UNSUPPORTED;
        if (dv) return BASE_LAYER;
        return transfer == 6 ? HDR10 : transfer == 7 ? HLG : SDR;
    }
}
