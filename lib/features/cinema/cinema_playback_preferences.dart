/// Only explicit user choices travel with playback. Track numbers and external
/// subtitle paths belong to a single decoder session.
class CinemaTrackPreference {
  const CinemaTrackPreference({
    this.mode = 'track',
    this.language = '',
    this.label = '',
    this.role = '',
  });
  final String mode, language, label, role;
  static const _aliases = {
    'eng': 'en',
    'zho': 'zh',
    'chi': 'zh',
    'cmn': 'zh',
    'jpn': 'ja',
    'kor': 'ko',
    'fra': 'fr',
    'fre': 'fr',
    'deu': 'de',
    'ger': 'de',
    'spa': 'es',
    'ita': 'it',
    'rus': 'ru',
    'por': 'pt',
    'ara': 'ar',
    'nld': 'nl',
    'dut': 'nl',
  };
  static String _language(String? value) {
    final tag = (value ?? '').trim().toLowerCase().replaceAll('_', '-');
    if (!RegExp(r'^[a-z]{2,3}(?:-[a-z0-9]{2,8}){0,3}$').hasMatch(tag) ||
        ['und', 'mul', 'zxx'].contains(tag)) {
      return '';
    }
    final bits = tag.split('-');
    bits[0] = _aliases[bits[0]] ?? bits[0];
    if (bits[0] == 'zh' && bits.length == 2) {
      if (['cn', 'sg'].contains(bits[1])) bits[1] = 'hans';
      if (['hk', 'tw', 'mo'].contains(bits[1])) bits[1] = 'hant';
    }
    return bits.join('-');
  }

  static String _label(String? value) {
    final s = (value ?? '').trim().replaceAll(RegExp(r'\s+'), ' ');
    if (s.length > 96 ||
        RegExp(
          r'[\x00-\x1f/\\:@?#]|^(?:(?:audio|track|sub(?:title)?|音轨|字幕)\s*#?\s*)?\d+$|\.(?:ass|ssa|srt|vtt)$',
          caseSensitive: false,
        ).hasMatch(s)) {
      return '';
    }
    return s;
  }

  static CinemaTrackPreference? describe({
    String? language,
    String? label,
    String? kind,
    String? role,
  }) {
    final name = _label(label), lang = _language(language);
    if (name.isEmpty && lang.isEmpty) return null;
    final text = '${role ?? ''} ${kind ?? ''} $name'.toLowerCase();
    final type = RegExp(r'commentary|评论音轨|讲评|評論').hasMatch(text)
        ? 'commentary'
        : RegExp(
            r'audio description|descriptions?|descriptive|口述|视障|視障',
          ).hasMatch(text)
        ? 'description'
        : RegExp(r'forced|强制|強制').hasMatch(text)
        ? 'forced'
        : RegExp(r'\b(?:sdh|cc|hoh)\b|captions|听障|聽障').hasMatch(text)
        ? 'sdh'
        : '';
    return CinemaTrackPreference(language: lang, label: name, role: type);
  }

  static CinemaTrackPreference? parse(Object? raw, {required bool subtitle}) {
    if (raw is! Map) return null;
    if (raw['mode'] == 'auto' || subtitle && raw['mode'] == 'off') {
      return CinemaTrackPreference(mode: raw['mode'] as String);
    }
    if (raw['mode'] != 'track') return null;
    String? s(String k) => raw[k] is String ? raw[k] as String : null;
    return describe(
      language: s('language'),
      label: s('label'),
      role: s('role'),
    );
  }

  Map<String, dynamic> toJson() => {
    'mode': mode,
    if (language.isNotEmpty) 'language': language,
    if (label.isNotEmpty) 'label': label,
    if (role.isNotEmpty) 'role': role,
  };
  int match(List<CinemaTrackPreference?> candidates) {
    if (mode != 'track') return -1;
    final matches = <int>[], exact = <int>[], languageMatches = <int>[];
    for (var i = 0; i < candidates.length; i++) {
      final c = candidates[i];
      if (c == null || c.mode != 'track' || c.role != role) continue;
      final sameLanguage = language.isNotEmpty && language == c.language;
      final sameBase =
          language.isNotEmpty &&
          c.language.isNotEmpty &&
          language.split('-').first == c.language.split('-').first;
      if (language.isNotEmpty &&
          c.language.isNotEmpty &&
          !sameLanguage &&
          (!sameBase || language.contains('-') && c.language.contains('-'))) {
        continue;
      }
      if (label.isNotEmpty && label.toLowerCase() == c.label.toLowerCase()) {
        exact.add(i);
      }
      if (sameLanguage) languageMatches.add(i);
      if (sameBase) matches.add(i);
    }
    if (exact.isNotEmpty) return exact.length == 1 ? exact.first : -1;
    if (languageMatches.isNotEmpty) {
      return languageMatches.length == 1 ? languageMatches.first : -1;
    }
    return matches.length == 1 ? matches.first : -1;
  }
}

class CinemaPlaybackPreferences {
  const CinemaPlaybackPreferences({
    this.audio,
    this.subtitle,
    this.danmakuSources,
  });
  final CinemaTrackPreference? audio, subtitle;
  final List<String>? danmakuSources;
  static const _sources = {
    'renren',
    'aiyifan',
    'youku',
    'qq',
    'qiyi',
    'imgo',
    'bilibili1',
  };
  static CinemaPlaybackPreferences? parse(Object? raw) {
    if (raw is! Map) return null;
    final audio = CinemaTrackPreference.parse(raw['audio'], subtitle: false);
    final sub = CinemaTrackPreference.parse(raw['subtitle'], subtitle: true);
    final list = raw['danmakuSources'];
    final ids = list is List && list.length <= 32
        ? list.whereType<String>().where(_sources.contains).toSet().toList()
        : null;
    final usable = ids != null && (ids.isNotEmpty || list.isEmpty)
        ? List<String>.unmodifiable(ids)
        : null;
    return audio == null && sub == null && usable == null
        ? null
        : CinemaPlaybackPreferences(
            audio: audio,
            subtitle: sub,
            danmakuSources: usable,
          );
  }

  CinemaPlaybackPreferences merge(CinemaPlaybackPreferences newer) =>
      CinemaPlaybackPreferences(
        audio: newer.audio ?? audio,
        subtitle: newer.subtitle ?? subtitle,
        danmakuSources: newer.danmakuSources ?? danmakuSources,
      );
  Map<String, dynamic> toJson() => {
    if (audio != null) 'audio': audio!.toJson(),
    if (subtitle != null) 'subtitle': subtitle!.toJson(),
    if (danmakuSources != null) 'danmakuSources': danmakuSources,
  };
}
