import 'dart:async';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:kazumi/features/cinema/cinema_external_subtitles.dart';
import 'package:kazumi/features/cinema/cinema_mac_caption_guard.dart';
import 'package:kazumi/features/cinema/cinema_online_subtitles.dart';
import 'package:kazumi/features/cinema/cinema_season_subtitle_controller.dart';
import 'package:kazumi/features/cinema/cinema_store.dart';
import 'package:kazumi/features/cinema/cinema_saved_subtitle.dart';
import 'package:kazumi/features/cinema/cinema_subtitle_catalogs.dart';
import 'package:kazumi/features/cinema/cinema_subtitle_timing.dart';

const _line2 = '1\n00:00:01,000 --> 00:00:03,000\n第二集自写测试对白\n';
const _line3 = '1\n00:00:01,000 --> 00:00:03,000\n第三集自写测试对白\n';

class _Player implements Player {
  _Player({bool playing = false, List<SubtitleTrack> subtitles = const []})
    : _state = PlayerState(
        playing: playing,
        tracks: Tracks(subtitle: subtitles),
        position: const Duration(seconds: 15),
      );
  PlayerState _state;
  final selections = <SubtitleTrack>[];
  @override
  Future<void> setSubtitleTrack(SubtitleTrack track) async {
    selections.add(track);
    if (rejected.contains(track.id)) throw StateError('bad track');
  }

  final rejected = <String>{};
  void tracks(List<SubtitleTrack> value) {
    _state = _state.copyWith(tracks: Tracks(subtitle: value));
  }

  int pauses = 0, plays = 0;
  Completer<void>? pauseGate;
  Completer<void>? playObserved;
  Completer<void>? pauseObserved;
  final pauseCompleted = Completer<void>();
  @override
  PlatformPlayer? get platform => null;
  @override
  PlayerState get state => _state;
  @override
  Future<void> pause() async {
    pauses++;
    if (pauseObserved?.isCompleted == false) pauseObserved!.complete();
    await pauseGate?.future;
    _state = _state.copyWith(playing: false);
    if (!pauseCompleted.isCompleted) pauseCompleted.complete();
  }

  @override
  Future<void> play() async {
    plays++;
    if (playObserved?.isCompleted == false) playObserved!.complete();
    _state = _state.copyWith(playing: true);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Client extends CinemaOnlineSubtitles {
  _Client() : super(dio: Dio(), useFallbackCatalog: false);
  final requests =
      <
        ({
          String title,
          String type,
          int season,
          int episode,
          String language,
          String release,
        })
      >[];
  final downloads = <String>[];
  final texts = <String, String>{};
  List<Map<String, dynamic>> rows = [];
  List<Map<String, dynamic>>? earlyRows;
  Completer<void>? aggregateGate, downloadGate;
  final aggregateStarted = Completer<void>();
  final downloadStarted = Completer<void>();
  bool emitEarly = false;
  List<CinemaSubtitleWebResult> web = const [];
  int closes = 0;
  void Function()? onAggregate;

  @override
  void close() {
    closes++;
  }

  @override
  Future<CinemaSubtitleCatalogResult> aggregate(
    String query,
    String type, {
    String imdbId = '',
    String year = '',
    int season = 1,
    int episode = 1,
    String language = 'zh-eng',
    String mediaRelease = '',
    void Function(List<Map<String, dynamic>> rows)? onVerified,
  }) async {
    onAggregate?.call();
    requests.add((
      title: query,
      type: type,
      season: season,
      episode: episode,
      language: language,
      release: mediaRelease,
    ));
    if (emitEarly) onVerified?.call(List.of(earlyRows ?? rows));
    if (!aggregateStarted.isCompleted) aggregateStarted.complete();
    await aggregateGate?.future;
    return CinemaSubtitleCatalogResult(
      List.of(rows),
      const {},
      chineseWeb: web,
    );
  }

  @override
  Future<String> download(String url, {String? archiveEntry}) async {
    downloads.add(url);
    if (!downloadStarted.isCompleted) downloadStarted.complete();
    await downloadGate?.future;
    return texts[url] ?? (url.contains('E02') ? _line2 : _line3);
  }
}

Map<String, dynamic> _row(
  int episode, {
  String lang = 'zh',
  String provider = 'fixture',
}) => {
  'url':
      'https://public-subtitles.invalid/AHS.S10E${episode.toString().padLeft(2, '0')}.srt',
  'subtitleFileName':
      'AHS.S10E${episode.toString().padLeft(2, '0')}.AMZN.FLUX.srt',
  'lang': lang,
  'provider': provider,
  'verified': true,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late CinemaStore store;
  final controllers = <CinemaSeasonSubtitleController>[];
  final players = <Player>[];
  final applied =
      <({Player player, String text, String title, String language})>[];
  Completer<void>? applyGate;
  Completer<void>? applyEntered;
  Completer<void>? applyCompleted;
  var applyStarted = 0;
  var failedAttachments = 0;

  Future<void> apply(
    Player player,
    String text, {
    String title = '在线字幕',
    String language = 'zh',
    bool Function()? isCurrent,
  }) async {
    applyStarted++;
    if (failedAttachments > 0) {
      failedAttachments--;
      throw const FormatException('unavailable native track');
    }
    if (applyEntered case final signal? when !signal.isCompleted) {
      signal.complete();
    }
    await applyGate?.future;
    if (isCurrent?.call() == false) return;
    applied.add((player: player, text: text, title: title, language: language));
    cinemaExternalSubtitleState(player).select(
      cinemaSubtitleSrt(text),
      'fixture-${applied.length}.srt',
      '${applied.length}',
      0,
    );
    if (applyCompleted case final signal? when !signal.isCompleted) {
      signal.complete();
    }
  }

  CinemaSeasonSubtitleController controller(
    int episode, {
    _Client? client,
    int season = 10,
    String series = 'private-nas-library::AHS',
    bool playing = false,
    bool automateMissing = false,
    bool originalPlayback = false,
    Future<CinemaCaptionMark?> Function()? captionReader,
    List<SubtitleTrack> tracks = const [],
    Future<({String name, String text})?> Function()? localChineseSubtitle,
    bool Function()? canResume,
  }) {
    final player = _Player(playing: playing, subtitles: tracks);
    players.add(player);
    final result = CinemaSeasonSubtitleController(
      player: player,
      automateMissing: automateMissing,
      originalPlayback: originalPlayback,
      captionReader: captionReader,
      localChineseSubtitle: localChineseSubtitle,
      store: store,
      seriesIdentity: series,
      mediaIdentity: 'private-media-S${season}E$episode?token=DO_NOT_SAVE',
      query: CinemaSubtitleQuery('美国恐怖故事', 'series', season, episode),
      imdbId: 'tt1844624',
      mediaRelease: 'AHS.S${season}E$episode.AMZN.FLUX.mkv',
      canResume: canResume,
      client: client ?? _Client(),
      apply: apply,
    );
    controllers.add(result);
    return result;
  }

  Future<CinemaSeasonSubtitleController> seed({
    CinemaSubtitleTiming timing = const CinemaSubtitleTiming(
      scale: .96,
      offsetSeconds: 12.25,
    ),
  }) async {
    final selected = controller(2);
    selected.beginManualSelection();
    final session = cinemaExternalSubtitleState(selected.player);
    session.select(_line2, 'manual-S10E02.srt', 'manual', 0);
    session.setTiming(timing);
    await selected.remember(
      CinemaOnlineSubtitleSelection(
        query: selected.query,
        imdbId: 'tt1844624',
        row: _row(2),
        applyToSeason: true,
      ),
    );
    await store.flush();
    return selected;
  }

  setUp(() async {
    directory = await Directory.systemTemp.createTemp(
      'naku-season-controller-',
    );
    store = CinemaStore(
      file: File('${directory.path}/library.json'),
      defaults: const [],
    );
    await store.load();
    applied.clear();
    applyGate = null;
    applyEntered = null;
    applyCompleted = null;
    applyStarted = 0;
    failedAttachments = 0;
  });

  tearDown(() async {
    for (final item in controllers) {
      item.close();
    }
    controllers.clear();
    for (final player in players) {
      await closeCinemaExternalSubtitles(player);
    }
    players.clear();
    await store.flush();
    store.dispose();
    await directory.delete(recursive: true);
  });

  const eng = SubtitleTrack('1', 'English', 'eng');
  const signs = SubtitleTrack('2', 'Chinese (Forced signs)', 'zho');
  const fullChinese = SubtitleTrack(
    '3',
    'Traditional Chinese',
    null,
    codec: 'hdmv_pgs_subtitle',
  );
  group('macOS local English-to-Chinese fallback', () {
    const channel = MethodChannel('naku/subtitle-tools');
    const source =
        '1\n00:00:01,025 --> 00:00:02,080\nHello!\n\n'
        '2\n00:00:15,012 --> 00:00:17,444\nLook up.\n\n'
        '3\n00:01:30,055 --> 00:01:32,501\nHello!\n';
    const englishUrl = 'https://public-subtitles.invalid/AHS.S10E03.eng.srt';
    final english = {..._row(3, lang: 'eng'), 'url': englishUrl};
    late _Client client;
    late List<List<String>> batches;
    late Completer<void> translating;
    Completer<void>? responseGate;
    bool installed = true;
    bool channelFailure = false;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    setUp(() {
      client = _Client()
        ..rows = [english]
        ..texts[englishUrl] = source;
      installed = true;
      channelFailure = false;
      batches = [];
      translating = Completer<void>();
      responseGate = null;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'canTranslateEnglishCaptions') return installed;
        if (call.method != 'translateEnglishCaptions') {
          throw MissingPluginException();
        }
        final lines = List<String>.from(call.arguments as List);
        batches.add(lines);
        if (!translating.isCompleted) translating.complete();
        await responseGate?.future;
        if (channelFailure) throw PlatformException(code: 'translation-failed');
        return [for (final line in lines) line == 'Hello!' ? '你好！' : '抬头看。'];
      });
    });
    tearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
    });

    test(
      'only the verified episode is translated, timed and restored offline',
      () async {
        client.rows = [
          _row(2, lang: 'eng'),
          {
            ...english,
            'subtitleFileName': 'Other.S10E03.srt',
            'url': 'wrong-show',
          },
          {...english, 'verified': false, 'url': 'not-verified'},
          english,
        ];
        final first = controller(
          3,
          client: client,
          originalPlayback: true,
          playing: true,
        );
        await first.load();
        await first.flush();
        expect(client.requests.single.language, 'zh-eng');
        expect(client.downloads, [englishUrl]);
        expect(batches, [
          ['Hello!', 'Look up.'],
        ]);
        expect(applied.single.language, 'zh');
        final session = cinemaExternalSubtitleState(first.player);
        expect(session.active.value, isTrue);
        expect(session.origin, 'automatic');
        expect(session.cues.map((cue) => (cue.start, cue.end, cue.text)), [
          (1025, 2080, '你好！'),
          (15012, 17444, '抬头看。'),
          (90055, 92501, '你好！'),
        ]);
        expect((first.player as _Player).pauses, 0);
        final translated = session.normalizedSubtitle;
        first.close();

        installed = false;
        final offline = _Client();
        final reopened = controller(3, client: offline, originalPlayback: true);
        await reopened.load();
        expect(applied, hasLength(2));
        expect(
          cinemaExternalSubtitleState(reopened.player).normalizedSubtitle,
          translated,
        );
        expect(offline.requests, isEmpty);
        expect(offline.downloads, isEmpty);
        expect(batches, hasLength(1));
      },
    );

    test('an early English file waits for a later Chinese result', () async {
      client
        ..emitEarly = true
        ..earlyRows = [english]
        ..rows = [english, _row(3)];
      final current = controller(3, client: client, originalPlayback: true);
      await current.load();
      expect(applied.single.text, _line3);
      expect(client.downloads, [_row(3)['url']]);
      expect(batches, isEmpty);
    });

    for (final action in ['disable', 'next episode', 'embedded Chinese']) {
      test('late translation is discarded after $action', () async {
        final response = responseGate = Completer<void>();
        final current = controller(3, client: client, originalPlayback: true);
        final pending = current.load();
        await translating.future.timeout(const Duration(seconds: 3));
        try {
          if (action == 'disable') {
            await current.disable();
          } else if (action == 'next episode') {
            current.close();
            final next = controller(
              4,
              originalPlayback: true,
              tracks: [fullChinese],
            );
            await next.load();
            expect((next.player as _Player).selections, [fullChinese]);
          } else {
            final player = current.player as _Player;
            player.tracks([fullChinese]);
            await current.onEmbeddedTracksChanged();
            expect(player.selections, [fullChinese]);
          }
        } finally {
          response.complete();
          await pending;
        }
        expect(applied, isEmpty);
        expect(
          cinemaExternalSubtitleState(current.player).active.value,
          isFalse,
        );
      });
    }

    for (final missingModel in [false, true]) {
      test(
        missingModel
            ? 'absent model keeps Chinese-only search'
            : 'a failed translation never attaches English',
        () async {
          installed = !missingModel;
          channelFailure = true;
          final current = controller(
            3,
            client: client,
            originalPlayback: true,
            playing: true,
          );
          await current.load();
          expect(
            client.requests.single.language,
            missingModel ? 'zh' : 'zh-eng',
          );
          expect(batches, hasLength(missingModel ? 0 : 1));
          expect(client.downloads, missingModel ? isEmpty : [englishUrl]);
          expect(applied, isEmpty);
          expect(
            cinemaExternalSubtitleState(current.player).active.value,
            isFalse,
          );
          expect((current.player as _Player).pauses, 0);
        },
      );
    }
  }, skip: !Platform.isMacOS);

  group('macOS picture captions', () {
    for (final source in [
      'companion',
      'cached',
      'embedded',
      'online',
      'season',
    ]) {
      test(
        'keeps only one layer with $source, manual choices still win',
        () async {
          if (source == 'season') await seed();
          if (source == 'cached') {
            final first = controller(
              3,
              originalPlayback: true,
              localChineseSubtitle: () async =>
                  (name: 'AHS.S10E03.Chs.srt', text: _line3),
            );
            await first.load();
            await first.flush();
            first.close();
          }
          var copies = 0;
          final ctrl = controller(
            3,
            originalPlayback: true,
            playing: true,
            tracks: source == 'embedded' ? [fullChinese] : [],
            localChineseSubtitle: source == 'companion'
                ? () async => (name: 'AHS.S10E03.Chs.srt', text: _line3)
                : null,
            client: _Client()..rows = [_row(3)],
            captionReader: () async => (id: ++copies, y: .41, pair: true),
          );
          await ctrl.load();
          final player = ctrl.player as _Player;
          final ext = cinemaExternalSubtitleState(player);
          for (int second in [1, 3]) {
            final time = Duration(seconds: second);
            player._state = player.state.copyWith(
              position: time,
              track: source == 'embedded'
                  ? const Track(subtitle: fullChinese)
                  : null,
            );
            ext.updatePosition(const Duration(seconds: 1));
            ctrl.sampleVideoCaptions(time);
            await Future<void>.delayed(Duration.zero);
          }
          if (source == 'season') {
            expect(copies, 0);
            expect(ext.pictureCaptions, isFalse);
            return;
          }
          expect(ext.pictureCaptions, isTrue);
          expect(ext.text.value, isEmpty);
          ctrl.beginManualSelection();
          expect(ext.pictureCaptions, isFalse);
          if (source != 'embedded') expect(ext.text.value, isNotEmpty);
        },
      );
    }
  }, skip: !Platform.isMacOS);

  group('macOS local subtitle priority', () {
    test(
      'distinguishes failed attachment from no match and keeps the video running',
      () async {
        failedAttachments = 1;
        final client = _Client()..rows = [_row(3)];
        final c = controller(
          3,
          playing: true,
          client: client,
          originalPlayback: true,
        );
        await c.load();
        expect(c.status.value, contains('字幕已匹配'));
        expect(applied, isEmpty);
        expect((c.player as _Player).pauses, 0);
      },
    );
    test(
      'a failed attachment tries the next matching track, then reuses it on reopen',
      () async {
        failedAttachments = 1;
        final client = _Client()
          ..rows = [
            _row(3),
            {
              ..._row(3),
              'url': 'https://public-subtitles.invalid/alternate.srt',
            },
          ];
        final first = controller(3, originalPlayback: true, client: client);
        await first.load();
        await first.flush();
        expect(applied, hasLength(1));
        expect(client.downloads, hasLength(2));
        first.close();
        final offline = _Client();
        final second = controller(3, originalPlayback: true, client: offline);
        await second.load();
        expect(applied, hasLength(2));
        expect(offline.requests, isEmpty);
      },
    );

    test(
      'late Chinese beats an active lookup and an English default',
      () async {
        final client = _Client()
          ..rows = [_row(3)]
          ..downloadGate = Completer<void>();
        final c = controller(
          3,
          originalPlayback: true,
          client: client,
          tracks: [eng],
        );
        final starting = c.load();
        await client.downloadStarted.future;
        final p = c.player as _Player;
        p.tracks([eng, fullChinese]);
        await c.onEmbeddedTracksChanged();
        await c.onEmbeddedTracksChanged();
        client.downloadGate!.complete();
        await starting;
        expect(p.selections.last, fullChinese);
        expect(p.selections.where((t) => t.id == fullChinese.id), hasLength(1));
        expect(applied, isEmpty);
        expect(p.pauses, 0);
      },
    );
    test(
      'late tracks respect manual selection, close and explicit off',
      () async {
        for (final op in ['manual', 'close', 'off']) {
          final c = controller(
            3,
            originalPlayback: true,
            tracks: [eng],
            series: op,
          );
          await c.load();
          if (op == 'close') c.close();
          if (op == 'manual') c.beginManualSelection();
          if (op == 'off') await c.disable();
          final p = c.player as _Player;
          p.tracks([eng, fullChinese]);
          await c.onEmbeddedTracksChanged();
          expect(p.selections, isNot(contains(fullChinese)));
        }
      },
    );
    test(
      'rejected Simplified falls through to full Traditional before search',
      () async {
        final client = _Client();
        const zh = SubtitleTrack('8', 'Simplified Chinese', 'zh-cn');
        final c = controller(
          3,
          originalPlayback: true,
          tracks: [signs, zh, fullChinese],
          client: client,
        );
        final p = c.player as _Player;
        p.rejected.add('8');
        await c.load();
        expect(p.selections, [zh, fullChinese]);
        expect(client.requests, isEmpty);
      },
    );
    test(
      'late embedded metadata replaces an automatic sidecar but never a forced-only track',
      () async {
        final c = controller(
          3,
          originalPlayback: true,
          localChineseSubtitle: () async =>
              (name: 'AHS.S10E03.简中.srt', text: _line3),
        );
        final p = c.player as _Player;
        await c.load();
        expect(applied, hasLength(1));
        p.tracks([eng, signs, const SubtitleTrack('9', '简体中文 仅招牌', 'zh')]);
        await c.onEmbeddedTracksChanged();
        expect(p.selections, isEmpty);
        p.tracks([eng, fullChinese]);
        await c.onEmbeddedTracksChanged();
        expect(p.selections, [fullChinese]);
      },
    );
    test(
      'an old automatic English profile does not hide the original Chinese track',
      () async {
        final c = controller(3, originalPlayback: true, tracks: [fullChinese]);
        await c.preferences.remember(
          seriesIdentity: c.seriesIdentity,
          season: 10,
          fromEpisode: 2,
          queryTitle: c.query.title,
          row: _row(2, lang: 'eng'),
        );
        await c.load();
        expect((c.player as _Player).selections, [fullChinese]);
      },
    );
    test(
      'website-only hits are not attached or counted as subtitles',
      () async {
        final client = _Client()
          ..web = [(name: '候选', page: Uri.https('subhd.tv', '/example'))];
        final c = controller(3, originalPlayback: true, client: client);
        await c.load();
        expect(c.status.value, '暂无匹配的中文字幕');
        expect(applied, isEmpty);
        expect(client.downloads, isEmpty);
      },
    );
    test(
      'an intentional English season choice survives playback and late Chinese metadata',
      () async {
        final client = _Client()..rows = [_row(3, lang: 'eng')];
        final c = controller(
          3,
          originalPlayback: true,
          tracks: [fullChinese],
          client: client,
        );
        await c.preferences.remember(
          seriesIdentity: c.seriesIdentity,
          season: 10,
          fromEpisode: 2,
          queryTitle: c.query.title,
          row: _row(2, lang: 'eng'),
          manual: true,
        );
        await c.load();
        await c.onEmbeddedTracksChanged();
        expect((c.player as _Player).selections, isEmpty);
        expect(client.requests.single.language, 'eng');
      },
    );
    test(
      'bad Chinese tag over Japanese dialogue falls through to a real Chinese result',
      () async {
        final client = _Client()
          ..rows = [
            {..._row(3), 'url': 'https://public-subtitles.invalid/bad.srt'},
            _row(3),
          ];
        client.texts['https://public-subtitles.invalid/bad.srt'] =
            '1\n00:00:00,100 --> 00:00:04,200\n今日は元気ですか\n';
        final c = controller(3, originalPlayback: true, client: client);
        await c.load();
        expect(applied.single.text, _line3);
      },
    );

    test(
      'a complete Simplified Chinese track wins before a sidecar and network',
      () async {
        const simplified = SubtitleTrack('5', '简中英', 'cmn-Hans');
        final client = _Client();
        var localReads = 0;
        final session = controller(
          3,
          originalPlayback: true,
          client: client,
          tracks: [
            eng,
            signs,
            fullChinese,
            const SubtitleTrack('4', 'Forced', 'zh-Hans'),
            simplified,
          ],
          localChineseSubtitle: () async {
            localReads++;
            return null;
          },
        );
        await session.load();
        expect((session.player as _Player).selections, [simplified]);
        expect(localReads, 0);
        expect(client.requests, isEmpty);
      },
    );

    test(
      'verified Chinese sidecar wins over English and is restored offline',
      () async {
        final client = _Client();
        final session = controller(
          3,
          originalPlayback: true,
          tracks: [eng, signs],
          client: client,
          localChineseSubtitle: () async =>
              (name: 'private/AHS.S10E03.ChsEng.ass', text: _line3),
        );
        await session.load();
        expect(applied.single.text, _line3);
        expect(applied.single.language, 'zh');
        expect(applied.single.title, 'AHS.S10E03.ChsEng.ass');
        expect(session.status.value, contains('同目录'));
        expect(client.requests, isEmpty);
        await session.flush();
        session.close();
        applied.clear();
        final reopened = controller(3, originalPlayback: true, client: client);
        await reopened.load();
        expect(applied.single.text, cinemaSubtitleSrt(_line3));
        expect(client.requests, isEmpty);
      },
    );

    test(
      'wrong episode and misleading language labels fall back to matching online captions',
      () async {
        for (final episode in [2, 3]) {
          final client = _Client()..rows = [_row(episode)];
          final session = controller(
            episode,
            originalPlayback: true,
            client: client,
            localChineseSubtitle: () async => episode == 2
                ? (name: 'AHS.S10E03.CHS.srt', text: _line3)
                : (
                    name: 'AHS.S10E03.CHS.srt',
                    text: '1\n00:00:01,000 --> 00:00:02,000\nEnglish only\n',
                  ),
          );
          await session.load();
          expect(client.requests.single.episode, episode);
          expect(applied.last.text, episode == 2 ? _line2 : _line3);
        }
      },
    );

    test('manual selection cancels outstanding local reads', () async {
      final started = Completer<void>();
      final read = Completer<({String name, String text})?>();
      final client = _Client();
      final session = controller(
        3,
        originalPlayback: true,
        client: client,
        localChineseSubtitle: () {
          started.complete();
          return read.future;
        },
      );
      final pending = session.load();
      await started.future.timeout(const Duration(seconds: 3));
      session.beginManualSelection();
      read.complete((name: 'AHS.S10E03.Chs.srt', text: _line3));
      await pending;
      expect(applied, isEmpty);
      expect(client.requests, isEmpty);
    });
  }, skip: !Platform.isMacOS);

  test(
    'original selects the full embedded Chinese PGS track without an online request',
    () async {
      final client = _Client();
      final session = controller(
        3,
        playing: true,
        originalPlayback: true,
        tracks: [eng, signs, fullChinese],
        client: client,
      );
      await session.load();
      final player = session.player as _Player;
      expect(player.selections, [fullChinese]);
      expect(player.pauses, 0);
      expect(client.requests, isEmpty);
    },
  );

  test(
    'the next edition with embedded Chinese replaces a previously automatic online track',
    () async {
      final first = controller(
        3,
        originalPlayback: true,
        client: _Client()..rows = [_row(3)],
      );
      await first.load();
      expect(applied, hasLength(1));
      first.close();
      final client = _Client();
      final second = controller(
        3,
        originalPlayback: true,
        tracks: [eng, fullChinese],
        client: client,
      );
      await second.load();
      expect((second.player as _Player).selections, [fullChinese]);
      expect(applied, hasLength(1));
      expect(client.requests, isEmpty);
    },
  );

  test(
    'original with English and forced Chinese keeps playing and finds the same episode in Chinese',
    () async {
      final bad = _row(3)
        ..['url'] = 'https://public-subtitles.invalid/incorrect.srt';
      final right = _row(3);
      final client = _Client()
        ..rows = [_row(2), _row(3, lang: 'eng'), bad, right]
        ..texts[bad['url'] as String] =
            '1\n00:00:01,000 --> 00:00:02,000\nEnglish dialogue only\n';
      final session = controller(
        3,
        playing: true,
        originalPlayback: true,
        tracks: [eng, signs],
        client: client,
      );
      await session.load();
      expect(client.requests.first.language, 'zh');
      expect(client.requests.first.episode, 3);
      expect(client.downloads, [bad['url'], right['url']]);
      expect(applied.single.language, 'zh');
      expect(applied.single.text, _line3);
      expect((session.player as _Player).pauses, 0);
    },
  );

  test(
    'verified original captions appear while slower sites are still searching',
    () async {
      final slow = Completer<void>();
      final client = _Client()
        ..emitEarly = true
        ..earlyRows = [_row(3)]
        ..aggregateGate = slow;
      final session = controller(
        3,
        playing: true,
        originalPlayback: true,
        client: client,
      );
      final pending = session.load();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      try {
        expect(applied.single.text, _line3);
      } finally {
        slow.complete();
        await pending;
      }
      expect(client.downloads, hasLength(1));
      expect((session.player as _Player).pauses, 0);
    },
  );

  test(
    'a saved manual subtitle opt-out survives a change of original edition',
    () async {
      final client = _Client()..rows = [_row(3)];
      final saved = CinemaSavedSubtitleStore(
        store,
        'private-media-S10E3?token=DO_NOT_SAVE',
      );
      await saved.save(const CinemaSavedSubtitle(disabled: true));
      final session = controller(
        3,
        originalPlayback: true,
        tracks: [fullChinese],
        client: client,
      );
      await session.load();
      expect((session.player as _Player).selections.single.id, 'no');
      expect(client.requests, isEmpty);
    },
  );

  test(
    'first playback makes no subtitle searches until a manual choice',
    () async {
      final client = _Client()..rows = [_row(3)];
      final first = controller(3, client: client);
      await first.load();
      expect(client.requests, isEmpty);
      expect(client.downloads, isEmpty);
      expect(applied, isEmpty);
      expect(first.status.value, contains('手动搜索'));
    },
  );

  test(
    'film ignores an unrelated legacy subtitle and a stale series profile',
    () async {
      final original = await seed();
      await original.preferences.remember(
        seriesIdentity: 'private-nas-library::AHS',
        season: 1,
        fromEpisode: 1,
        queryTitle: 'Shakugan no Shana',
        imdbId: 'tt0000001',
        row: {
          'verified': true,
          'subtitleFileName': 'Shakugan no Shana 01.srt',
          'lang': 'eng',
          'provider': 'legacy',
        },
        timing: const CinemaSubtitleTiming(),
      );
      final saved = CinemaSavedSubtitleStore(store, 'titanic-dubbed');
      await saved.save(
        const CinemaSavedSubtitle(
          text: _line2,
          title: 'Shakugan no Shana 01.srt',
          language: 'eng',
          inheritToSeason: true,
        ),
      );
      final player = _Player();
      players.add(player);
      final client = _Client()..rows = [_row(3)];
      final movie = CinemaSeasonSubtitleController(
        player: player,
        store: store,
        seriesIdentity: 'private-nas-library::AHS',
        mediaIdentity: 'titanic-dubbed',
        query: const CinemaSubtitleQuery('泰坦尼克号（普通话版）', 'movie', 1, 1),
        client: client,
        apply: apply,
      );
      controllers.add(movie);
      applied.clear();
      await movie.load();
      expect(applied, isEmpty);
      expect(client.requests, isEmpty);
      expect(client.downloads, isEmpty);
      expect(
        await saved.read(),
        isNotNull,
        reason: 'Keep the old file available for recovery',
      );
    },
  );

  test(
    'reopening the same video restores its calibrated file without network',
    () async {
      final first = await seed();
      // Exit immediately after a new calibration: no direct save callback or
      // artificial wait is allowed to make persistence pass.
      cinemaExternalSubtitleState(first.player).setTiming(
        const CinemaSubtitleTiming(scale: 1.025, offsetSeconds: 6.793222),
      );
      first.close();
      await closeCinemaExternalSubtitles(first.player);
      await store.flush();
      store.dispose();
      store = CinemaStore(
        file: File('${directory.path}/library.json'),
        defaults: const [],
      );
      await store.load();
      applied.clear();
      final unavailable = _Client();
      final reopened = controller(2, client: unavailable);
      await reopened.load();
      expect(applied, hasLength(1));
      expect(applied.single.text, cinemaSubtitleSrt(_line2));
      expect(unavailable.requests, isEmpty);
      final session = cinemaExternalSubtitleState(reopened.player);
      expect(session.timing.value.scale, 1.025);
      expect(session.delay, 6.793222);
      expect(session.sourceLabel.value, contains('手动搜索'));
    },
  );

  test(
    'first use automatically chooses Chinese before a better-matched English release',
    () async {
      final client = _Client()..rows = [_row(3, lang: 'eng'), _row(3)];
      final selected = controller(3, client: client, automateMissing: true);
      await selected.load();
      expect(applied.single.language, 'zh');
      expect(selected.status.value, contains('中文字幕'));
      expect((selected.player as _Player).pauses, 0);
      selected.close();
      await closeCinemaExternalSubtitles(selected.player);
      applied.clear();
      final offline = _Client();
      await controller(3, client: offline, automateMissing: true).load();
      expect(applied, hasLength(1));
      expect(offline.requests, isEmpty);
    },
  );

  test(
    'first use ignores an unverified candidate and another episode',
    () async {
      final client = _Client()
        ..rows = [
          _row(2),
          {..._row(3), 'verified': false},
        ];
      final selected = controller(3, client: client, automateMissing: true);
      await selected.load();
      expect(applied, isEmpty);
      expect(client.downloads, isEmpty);
    },
  );

  test('manual selection cancels a pending first-use search', () async {
    final gate = Completer<void>();
    final client = _Client()
      ..rows = [_row(3)]
      ..aggregateGate = gate;
    final selected = controller(3, client: client, automateMissing: true);
    final loading = selected.load();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    selected.beginManualSelection();
    gate.complete();
    await loading;
    expect(applied, isEmpty);
  });

  test(
    'explicitly disabling subtitles does not resurrect the saved file',
    () async {
      final first = await seed();
      await cinemaExternalSubtitleState(first.player).disableSavedSelection!();
      first.close();
      await closeCinemaExternalSubtitles(first.player);
      applied.clear();
      final client = _Client()..rows = [_row(2)];
      await controller(2, client: client).load();
      expect(applied, isEmpty);
      expect(client.requests, isEmpty);
    },
  );

  test(
    'the next episode searches its own file and inherits timing after reload',
    () async {
      await seed();
      await store.flush();
      store.dispose();
      store = CinemaStore(
        file: File('${directory.path}/library.json'),
        defaults: const [],
      );
      await store.load();
      final client = _Client()..rows = [_row(2), _row(3)];
      final next = controller(3, client: client);
      final notices = <String>[];
      await next.load(onNotice: notices.add);
      expect(client.requests.single.season, 10);
      expect(client.requests.single.episode, 3);
      expect(client.requests.single.language, 'zh');
      expect(client.downloads.single, contains('S10E03'));
      expect(applied.single.text, _line3);
      final session = cinemaExternalSubtitleState(next.player);
      expect(session.timing.value.scale, .96);
      expect(session.delay, 12.25);
      expect(notices.last, contains('已自动加载'));
      final text = await File('${directory.path}/library.json').readAsString();
      expect(text, isNot(contains('DO_NOT_SAVE')));
      expect(text, isNot(contains('private-nas-library')));
      expect(text, isNot(contains(_line2)));
    },
  );

  test(
    'an exact episode and content calibration takes priority over the season',
    () async {
      await seed();
      final previous = controller(3);
      final old = cinemaExternalSubtitleState(previous.player);
      old.select(cinemaSubtitleSrt(_line3), 'old-E03.srt', 'old', 0);
      await old.saveTiming!(
        old.fingerprint,
        const CinemaSubtitleTiming(scale: 1.001, offsetSeconds: -7.5),
      );
      previous.close();
      final next = controller(3, client: _Client()..rows = [_row(3)]);
      await next.load();
      final session = cinemaExternalSubtitleState(next.player);
      expect(session.timing.value.scale, 1.001);
      expect(session.delay, -7.5);
    },
  );

  test('later calibration is saved for subsequent episodes', () async {
    await seed();
    final current = controller(3, client: _Client()..rows = [_row(3)]);
    await current.load();
    final session = cinemaExternalSubtitleState(current.player);
    const adjusted = CinemaSubtitleTiming(scale: 1.02, offsetSeconds: -1.75);
    session.setTiming(adjusted);
    await session.saveTiming!(session.fingerprint, adjusted);
    final fourth = controller(4, client: _Client()..rows = [_row(4)]);
    await fourth.load();
    expect(cinemaExternalSubtitleState(fourth.player).timing.value.scale, 1.02);
    expect(cinemaExternalSubtitleState(fourth.player).delay, -1.75);
  });

  test(
    'calibration followed immediately by an episode change preserves latest timing',
    () async {
      await seed();
      final current = controller(3, client: _Client()..rows = [_row(3)]);
      await current.load();
      final session = cinemaExternalSubtitleState(current.player);
      session.setTiming(
        const CinemaSubtitleTiming(scale: .999, offsetSeconds: 8.125),
      );
      current.close();
      final fourth = controller(4, client: _Client()..rows = [_row(4)]);
      await fourth.load();
      expect(
        cinemaExternalSubtitleState(fourth.player).timing.value.scale,
        .999,
      );
      expect(cinemaExternalSubtitleState(fourth.player).delay, 8.125);
    },
  );

  test(
    'manual selection prevents late aggregate results from loading',
    () async {
      await seed();
      final gate = Completer<void>();
      final client = _Client()
        ..rows = [_row(3)]
        ..aggregateGate = gate;
      final next = controller(3, client: client);
      final pending = next.load();
      await client.aggregateStarted.future.timeout(const Duration(seconds: 5));
      expect(client.requests, hasLength(1));
      next.beginManualSelection();
      gate.complete();
      await pending;
      expect(applied, isEmpty);
      expect(client.downloads, isEmpty);
      expect(client.closes, 1);
    },
  );

  test(
    'manual selection prevents an in-flight download from applying',
    () async {
      await seed();
      final gate = Completer<void>();
      final client = _Client()
        ..rows = [_row(3)]
        ..downloadGate = gate;
      final next = controller(3, client: client);
      final pending = next.load();
      await client.downloadStarted.future.timeout(const Duration(seconds: 5));
      expect(client.downloads, hasLength(1));
      next.beginManualSelection();
      gate.complete();
      await pending;
      expect(applied, isEmpty);
    },
  );

  test('closing a session prevents a late download from applying', () async {
    await seed();
    final gate = Completer<void>();
    final client = _Client()
      ..rows = [_row(3)]
      ..downloadGate = gate;
    final next = controller(3, client: client);
    final pending = next.load();
    await client.downloadStarted.future.timeout(const Duration(seconds: 5));
    expect(client.downloads, hasLength(1));
    next.close();
    next.close();
    gate.complete();
    await pending;
    expect(applied, isEmpty);
    expect(client.closes, 1);
  });

  test(
    'manual selection during native apply never overrides the user choice',
    () async {
      await seed();
      applyGate = Completer<void>();
      applyEntered = Completer<void>();
      final client = _Client()..rows = [_row(3)];
      final next = controller(3, client: client);
      final pending = next.load();
      // Await the native apply boundary, rather than guessing how many event
      // loop turns filesystem work needs under concurrent test/build load.
      await applyEntered!.future.timeout(const Duration(seconds: 5));
      expect(applyStarted, 1);
      next.beginManualSelection();
      final session = cinemaExternalSubtitleState(next.player);
      session.select(_line2, 'USER_SELECTED.srt', 'manual', 0);
      applyGate!.complete();
      await pending;
      expect(applied, isEmpty);
      expect(session.sourceIdentity, 'USER_SELECTED.srt');
      expect(session.cues.single.text, contains('第二集'));
    },
  );

  test(
    'missing Chinese does not silently load English or the preceding episode',
    () async {
      await seed();
      final client = _Client()..rows = [_row(2), _row(3, lang: 'eng')];
      final next = controller(3, client: client);
      final notices = <String>[];
      await next.load(onNotice: notices.add);
      expect(applied, isEmpty);
      expect(client.downloads, isEmpty);
      expect(notices.last, contains('暂无'));
    },
  );

  test(
    'earlier episodes, other seasons and other works do not inherit',
    () async {
      await seed();
      for (final next in [
        controller(1),
        controller(3, season: 11),
        controller(3, series: 'some-other-work'),
      ]) {
        await next.load();
        expect(cinemaExternalSubtitleState(next.player).active.value, false);
      }
      expect(applied, isEmpty);
    },
  );

  test(
    'early verified rows load once while remaining catalogs continue',
    () async {
      await seed();
      final gate = Completer<void>();
      final client = _Client()
        ..rows = [_row(3)]
        ..emitEarly = true
        ..aggregateGate = gate;
      final next = controller(3, client: client);
      applyCompleted = Completer<void>();
      final pending = next.load();
      // Wait for the actual apply boundary, including asynchronous file IO.
      await applyCompleted!.future.timeout(const Duration(seconds: 5));
      expect(applied, hasLength(1));
      gate.complete();
      await pending;
      await next.load();
      expect(applied, hasLength(1));
      expect(client.requests, hasLength(1));
      expect(client.downloads, hasLength(1));
    },
  );

  test(
    'an early unrelated release waits for the selected family in final results',
    () async {
      await seed();
      final gate = Completer<void>();
      final unrelated = {
        ..._row(3),
        'url': 'https://public-subtitles.invalid/AHS.S10E03.HDTV.TBS.srt',
        'subtitleFileName': 'AHS.S10E03.HDTV.TBS.srt',
      };
      final preferred = _row(3);
      final client = _Client()
        ..rows = [unrelated, preferred]
        ..earlyRows = [unrelated]
        ..emitEarly = true
        ..aggregateGate = gate;
      final next = controller(3, client: client);
      final pending = next.load();
      await client.aggregateStarted.future.timeout(const Duration(seconds: 5));
      expect(applied, isEmpty);
      expect(client.downloads, isEmpty);
      gate.complete();
      await pending;
      expect(client.downloads, [preferred['url']]);
      expect(applied.single.title, preferred['subtitleFileName']);
    },
  );

  test('opting out clears the season rule for later episodes', () async {
    final selected = await seed();
    await selected.remember(
      CinemaOnlineSubtitleSelection(
        query: selected.query,
        imdbId: 'tt1844624',
        row: _row(2),
        applyToSeason: false,
      ),
    );
    final client = _Client()..rows = [_row(3)];
    await controller(3, client: client).load();
    expect(client.requests, isEmpty);
    expect(applied, isEmpty);
  });

  test(
    'automatic search awaits pause before issuing an aggregate request',
    () async {
      await seed();
      final gate = Completer<void>();
      final client = _Client()..rows = [_row(3)];
      final next = controller(3, client: client, playing: true);
      final player = next.player as _Player;
      player.pauseGate = gate;
      player.pauseObserved = Completer<void>();
      client.onAggregate = () {
        expect(player.state.playing, false);
        expect(player.pauses, 1);
      };
      final pending = next.load();
      await player.pauseObserved!.future.timeout(const Duration(seconds: 3));
      expect(player.pauses, 1);
      expect(client.requests, isEmpty);
      gate.complete();
      await pending;
      expect(applied, hasLength(1));
      expect(player.plays, 1);
      expect(player.state.playing, true);
    },
  );

  test(
    'an early matching subtitle resumes once before slower catalogs finish',
    () async {
      await seed();
      final gate = Completer<void>();
      final client = _Client()
        ..rows = [_row(3)]
        ..emitEarly = true
        ..aggregateGate = gate;
      final next = controller(3, client: client, playing: true);
      final player = next.player as _Player;
      player.playObserved = Completer<void>();
      final pending = next.load();
      await player.playObserved!.future.timeout(const Duration(seconds: 3));
      expect(applied, hasLength(1));
      expect(player.pauses, 1);
      expect(player.plays, 1);
      expect(player.state.playing, true);
      gate.complete();
      await pending;
      expect(player.plays, 1);
      expect(applied, hasLength(1));
    },
  );

  test(
    'an originally paused episode stays paused after automatic search',
    () async {
      await seed();
      final next = controller(3, client: _Client()..rows = [_row(3)]);
      final player = next.player as _Player;
      await next.load();
      expect(applied, hasLength(1));
      expect(player.pauses, 0);
      expect(player.plays, 0);
      expect(player.state.playing, false);
    },
  );

  test(
    'a completed empty search restores its owned playing intention',
    () async {
      await seed();
      final next = controller(3, client: _Client(), playing: true);
      final player = next.player as _Player;
      await next.load();
      expect(applied, isEmpty);
      expect(player.pauses, 1);
      expect(player.plays, 1);
      expect(player.state.playing, true);
    },
  );

  test('manual selection suppresses automatic playback resume', () async {
    await seed();
    final gate = Completer<void>();
    final client = _Client()
      ..rows = [_row(3)]
      ..aggregateGate = gate;
    final next = controller(3, client: client, playing: true);
    final player = next.player as _Player;
    final pending = next.load();
    await player.pauseCompleted.future.timeout(const Duration(seconds: 5));
    expect(player.state.playing, false);
    next.beginManualSelection();
    gate.complete();
    await pending;
    expect(player.plays, 0);
    expect(player.state.playing, false);
    expect(applied, isEmpty);
  });

  test('closing a playback suppresses automatic playback resume', () async {
    await seed();
    final gate = Completer<void>();
    final client = _Client()
      ..rows = [_row(3)]
      ..aggregateGate = gate;
    final next = controller(3, client: client, playing: true);
    final player = next.player as _Player;
    final pending = next.load();
    await player.pauseCompleted.future.timeout(const Duration(seconds: 5));
    next.close();
    gate.complete();
    await pending;
    expect(player.pauses, 1);
    expect(player.plays, 0);
    expect(player.state.playing, false);
  });

  test('a hidden window or changed manual intent can block resume', () async {
    await seed();
    final gate = Completer<void>();
    var allowed = true;
    final client = _Client()
      ..rows = [_row(3)]
      ..aggregateGate = gate;
    final next = controller(
      3,
      client: client,
      playing: true,
      canResume: () => allowed,
    );
    final player = next.player as _Player;
    final pending = next.load();
    await player.pauseCompleted.future.timeout(const Duration(seconds: 5));
    allowed = false;
    gate.complete();
    await pending;
    expect(applied, hasLength(1));
    expect(player.pauses, 1);
    expect(player.plays, 0);
    expect(player.state.playing, false);
  });
}
