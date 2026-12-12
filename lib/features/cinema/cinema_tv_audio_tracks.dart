import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';

import 'cinema_store.dart';
import 'cinema_playback_preferences.dart';
import 'cinema_tv_auxiliary.dart';
import 'cinema_tv_native_player.dart';

const _audioLanguages = {
  '': '自动',
  'zh': '中文',
  'en': '英语',
  'ja': '日语',
  'ko': '韩语',
  'fr': '法语',
  'de': '德语',
  'es': '西班牙语',
};

const _trackLanguageCodes = {
  'chi': 'zh',
  'zho': 'zh',
  'cmn': 'zh',
  'eng': 'en',
  'jpn': 'ja',
  'kor': 'ko',
  'fra': 'fr',
  'fre': 'fr',
  'deu': 'de',
  'ger': 'de',
  'spa': 'es',
};

String _savedAudioLanguage(Object? trackPreferences) {
  final audio = trackPreferences is Map
      ? trackPreferences['audioLanguage']
      : null;
  return audio is String && _audioLanguages.containsKey(audio) ? audio : '';
}

/// Provider metadata can be a list of dubbing languages. Only an unambiguous
/// English label may change the original edition's automatic selection.
String? cinemaTVPreferredAudioLanguage({
  required Object? trackPreferences,
  required bool originalPlayback,
  required String workLanguage,
}) {
  final explicit = _savedAudioLanguage(trackPreferences);
  if (explicit.isNotEmpty) return explicit;
  if (!originalPlayback) return null;
  final language = workLanguage.trim().toLowerCase();
  return RegExp(
        r'^(en(?:[-_][a-z]{2})?|eng|english|英语(?:原声)?|英文|英語(?:原聲)?)$',
      ).hasMatch(language)
      ? 'en'
      : null;
}

String? _languageLabel(String? tag) {
  final code = tag?.trim().toLowerCase().split(RegExp('[-_]')).firstOrNull;
  if (code == null || code.isEmpty || code == 'und') return null;
  if (code == 'yue') return '粤语';
  if (code == 'rus' || code == 'ru') return '俄语';
  return _audioLanguages[_trackLanguageCodes[code] ?? code] ?? tag;
}

String? _codecLabel(String? mime) => switch (mime) {
  'audio/mp4a-latm' => 'AAC',
  'audio/ac3' => 'Dolby Digital',
  'audio/eac3' => 'Dolby Digital Plus',
  'audio/eac3-joc' => 'Dolby Atmos',
  'audio/true-hd' => 'Dolby TrueHD',
  'audio/vnd.dts' => 'DTS',
  'audio/vnd.dts.hd' => 'DTS-HD',
  'audio/raw' => 'PCM',
  null || '' => null,
  _ => mime.replaceFirst('audio/', '').toUpperCase(),
};

Future<void> showCinemaTVAudioTracks(
  BuildContext context, {
  required Player player,
  required CinemaStore store,
  required bool originalPlayback,
  required String workLanguage,
  ValueChanged<CinemaTrackPreference>? onSelected,
  Future<void> Function()? beforeSelect,
}) => showCinemaTVPanel<void>(
  context,
  title: '音轨',
  builder: (_) => CinemaTVAudioTracksPanel(
    player: player,
    store: store,
    originalPlayback: originalPlayback,
    workLanguage: workLanguage,
    onSelected: onSelected,
    beforeSelect: beforeSelect,
  ),
);

class CinemaTVAudioTracksPanel extends StatefulWidget {
  const CinemaTVAudioTracksPanel({
    super.key,
    required this.player,
    required this.store,
    required this.originalPlayback,
    required this.workLanguage,
    this.onSelected,
    this.beforeSelect,
  });

  final Player player;
  final CinemaStore store;
  final bool originalPlayback;
  final String workLanguage;
  final ValueChanged<CinemaTrackPreference>? onSelected;
  final Future<void> Function()? beforeSelect;

  @override
  State<CinemaTVAudioTracksPanel> createState() =>
      _CinemaTVAudioTracksPanelState();
}

class _CinemaTVAudioTracksPanelState extends State<CinemaTVAudioTracksPanel> {
  bool _busy = false;
  String? _error;

  Future<void> _act(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (_) {
      if (mounted) setState(() => _error = '音轨设置失败，请重试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _select(AudioTrack track) async {
    final native = widget.player;
    final onSelected = widget.onSelected;
    final selected = track.id == 'auto'
        ? const CinemaTrackPreference(mode: 'auto')
        : CinemaTrackPreference.describe(
            language: track.language,
            label: track.title,
            role: native is CinemaTVNativePlayer
                ? native.trackRole('audio', track.id)
                : null,
          );
    await widget.beforeSelect?.call();
    await native.setAudioTrack(track);
    onSelected?.call(selected ?? const CinemaTrackPreference(mode: 'auto'));
  }

  Future<void> _changeDefault() async {
    final raw = widget.store.extras['trackPreferences'];
    final choice = await showCinemaTVPanel<String>(
      context,
      title: '默认音轨语言',
      builder: (context) => ListView(
        padding: const EdgeInsets.fromLTRB(24, 6, 24, 24),
        children: [
          for (final MapEntry(:key, :value) in _audioLanguages.entries)
            CinemaTVAuxiliaryAction(
              label: value,
              selected: _savedAudioLanguage(raw) == key,
              autofocus: _savedAudioLanguage(raw) == key,
              onPressed: () => Navigator.pop(context, key),
            ),
        ],
      ),
    );
    if (choice == null || !mounted) return;
    final prefs = widget.store.extras['trackPreferences'];
    final next = {if (prefs is Map) ...prefs, 'audioLanguage': choice};
    await widget.store.setExtra('trackPreferences', next);
    if (widget.player case final CinemaTVNativePlayer native) {
      await native.setPreferredAudioLanguage(
        cinemaTVPreferredAudioLanguage(
          trackPreferences: next,
          originalPlayback: widget.originalPlayback,
          workLanguage: widget.workLanguage,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<Tracks>(
    stream: widget.player.stream.tracks,
    initialData: widget.player.state.tracks,
    builder: (context, available) => StreamBuilder<Track>(
      stream: widget.player.stream.track,
      initialData: widget.player.state.track,
      builder: (context, current) {
        final audio = (available.data?.audio ?? const <AudioTrack>[])
            .where((track) => track.id != 'auto' && track.id != 'no')
            .toList(growable: false);
        final selected = current.data?.audio.id;
        final native = widget.player;
        bool supported(AudioTrack audio) =>
            native is! CinemaTVNativePlayer || native.supportsAudioTrack(audio);
        final active = audio.any(
          (track) => track.id == selected && supported(track),
        );
        return ListView(
          padding: const EdgeInsets.fromLTRB(24, 6, 24, 24),
          children: [
            if (audio.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Text('当前片源暂无可选音轨', style: TextStyle(fontSize: 18)),
              ),
            for (final (index, track) in audio.indexed)
              _trackAction(
                track,
                index,
                selected: track.id == selected,
                supported: supported(track),
              ),
            CinemaTVAuxiliaryAction(
              key: const ValueKey('tv-audio-auto'),
              label: '自动选择',
              autofocus: !active,
              onPressed: () => _act(() => _select(AudioTrack.auto())),
            ),
            CinemaTVAuxiliaryAction(
              key: const ValueKey('tv-audio-language'),
              label: '默认音轨语言',
              subtitle:
                  _audioLanguages[_savedAudioLanguage(
                    widget.store.extras['trackPreferences'],
                  )],
              onPressed: () => _act(_changeDefault),
            ),
            if (_error case final error?)
              Semantics(
                liveRegion: true,
                child: Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    error,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    ),
  );

  Widget _trackAction(
    AudioTrack track,
    int index, {
    required bool selected,
    required bool supported,
  }) {
    final language = _languageLabel(track.language);
    final title = track.title?.trim();
    final hasTitle = title != null && title.isNotEmpty;
    final label = language ?? (hasTitle ? title : '音轨 ${index + 1}');
    final details = [
      if (hasTitle &&
          language != null &&
          title.toLowerCase() != language.toLowerCase())
        title,
      ?_codecLabel(track.codec),
      if (int.tryParse(track.channelscount?.toString() ?? '')
          case final channels?)
        if (channels > 0) '$channels 声道',
      if (!supported) '当前设备不支持',
    ];
    return Semantics(
      selected: selected,
      child: CinemaTVAuxiliaryAction(
        key: ValueKey('tv-audio-${track.id}'),
        label: label,
        subtitle: details.isEmpty ? null : details.join(' · '),
        selected: selected,
        autofocus: selected && supported,
        onPressed: supported ? () => _act(() => _select(track)) : null,
      ),
    );
  }
}
