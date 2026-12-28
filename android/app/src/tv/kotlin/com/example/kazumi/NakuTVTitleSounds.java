package com.example.kazumi;

import android.annotation.TargetApi;
import android.icu.text.Transliterator;
import java.util.List;

/** Never auto-replace the transcript. Offer a unique local homophone if one exists. */
@TargetApi(29)
final class NakuTVTitleSounds {
    private NakuTVTitleSounds() {}

    static String match(String title, List<String> choices) {
        if (title.length() < 2 || title.length() > 16 || choices.contains(title)) return null;
        Transliterator converter = Transliterator.getInstance("Han-Latin; Latin-ASCII; Lower");
        String key = converter.transliterate(title).trim();
        if (key.isEmpty()) return null;
        String found = null;
        for (String candidate : choices) {
            if (candidate.length() != title.length()) continue;
            if (!key.equals(converter.transliterate(candidate).trim())) continue;
            if (found != null && !found.equals(candidate)) return null;
            found = candidate;
        }
        return found;
    }
}
