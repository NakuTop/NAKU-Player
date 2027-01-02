import 'package:kazumi/pages/player/player_keyboard_shortcuts.dart';
import 'package:kazumi/features/cinema/mini/mini_client.dart';
import 'package:kazumi/features/cinema/cinema_cloud_index.dart';
import 'package:kazumi/features/cinema/cinema_playback_preferences.dart';
import 'dart:async';

import 'package:clock/clock.dart' as monotonic;
import 'cinema_video_metadata_test.dart' show metadataMp4;
import 'package:kazumi/features/cinema/cinema_original_match.dart';
import 'package:kazumi/features/cinema/cinema_original_engine.dart';
import 'package:kazumi/features/cinema/cinema_original_stream_view.dart';
import 'package:kazumi/features/cinema/cinema_video_metadata.dart';
import 'package:kazumi/features/cinema/cinema_original_search.dart';
import 'package:kazumi/features/cinema/cinema_nas_media.dart';
import 'package:kazumi/features/cinema/cinema_nas_playback.dart';
import 'package:kazumi/features/cinema/cinema_mobile_playback_bar.dart';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:kazumi/services/platform/desktop_fullscreen.dart';
import 'package:kazumi/services/platform/naku_device.dart';
import 'package:kazumi/features/cinema/cinema_tv_session.dart';
import 'package:kazumi/features/cinema/cinema_tv_player_controls.dart';
import 'package:kazumi/features/cinema/cinema_tv_auxiliary.dart';
import 'package:kazumi/features/cinema/cinema_tracks_sheet.dart';
import 'package:kazumi/features/cinema/cinema_external_subtitles.dart';
import 'package:kazumi/features/cinema/cinema_danmaku.dart';
import 'package:kazumi/features/cinema/cinema_tv_native_player.dart';
import 'package:kazumi/features/cinema/cinema_lan_cast.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_models.dart';
import 'package:kazumi/features/cinema/cinema_media_transport.dart';
import 'package:kazumi/features/cinema/cinema_media_routing.dart';
import 'package:kazumi/features/cinema/cinema_media_cache.dart';
import 'package:kazumi/features/cinema/cinema_online_subtitles.dart';
import 'package:kazumi/features/cinema/cinema_season_subtitle_preferences.dart';
import 'package:kazumi/features/cinema/cinema_season_subtitle_prefetch.dart';
import 'package:kazumi/features/cinema/cinema_subtitle_catalogs.dart';
import 'package:dio/dio.dart';
import 'package:kazumi/features/cinema/cinema_player_page.dart';
import 'package:kazumi/features/cinema/cinema_player_entrance.dart';
import 'package:kazumi/features/cinema/cinema_player_preferences.dart';
import 'package:kazumi/features/cinema/cinema_ratings.dart';
import 'package:kazumi/features/cinema/cinema_ratings_panel.dart';
import 'package:kazumi/features/cinema/cinema_repository.dart';
import 'package:kazumi/features/cinema/cinema_show_picker.dart';
import 'package:kazumi/features/cinema/cinema_show_calendar.dart';
import 'package:kazumi/features/cinema/cinema_store.dart';
import 'package:kazumi/features/cinema/cinema_watch_together.dart';
import 'package:kazumi/features/cinema/cinema_video_gestures.dart';
import 'package:kazumi/services/storage/storage.dart';
import 'package:kazumi/services/platform/desktop_window_controls.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

const _source = CinemaSource(
  id: 'fixture',
  name: 'Fixture',
  kind: CinemaSourceKind.maccms,
  url: 'https://fixture.invalid/api',
);
const _title = CinemaTitle(
  id: '1',
  sourceId: 'fixture',
  title: '播放偏好测试',
  routes: [
    CinemaRoute(
      name: 'mp4',
      episodes: [
        CinemaEpisode(name: '第1集', url: 'https://fixture.invalid/1.mp4'),
        CinemaEpisode(name: '第2集', url: 'https://fixture.invalid/2.mp4'),
      ],
    ),
    CinemaRoute(
      name: 'backup mp4',
      episodes: [
        CinemaEpisode(name: '第1集', url: 'https://fixture.invalid/backup.mp4'),
      ],
    ),
    CinemaRoute(
      name: 'manual mp4',
      episodes: [
        CinemaEpisode(name: '花絮', url: 'https://fixture.invalid/extra.mp4'),
      ],
    ),
  ],
);

class _PopObserver extends NavigatorObserver {
  int pops = 0;
  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    pops++;
  }
}

class _PairedIndex extends CinemaCloudIndex {
  _PairedIndex(this.mode):super.quark();
  final String mode;
  bool includeOtherEditionOnRefresh = false;
  final coordinates=<int?>[];
  final release=Completer<void>();
  @override
  Future<void> search(OriginalWork work, void Function(OriginalEdition) found, {
      required bool Function() current,void Function(CloudShare)? share,
      void Function()? updated,void Function(String)? unavailable,bool explicit=false,
      bool supplemental=false, Iterable<CloudShare> directories=const []}) async {
    coordinates.add(work.episode);
    if (mode == 'next-retry' && work.episode == 2 &&
        coordinates.where((e) => e == 2).length == 1) {
      await Future<void>.delayed(const Duration(milliseconds: 450));
      unavailable?.call('Mac mini');
      return;
    }
    if (mode == 'missing' || mode.startsWith('catalogue')) return;
    if (mode.endsWith('late-renew') && coordinates.length == 2) {
      await Future<void>.delayed(const Duration(seconds: 12));
    }
    if (mode == 'bounded-retry') {
      if (coordinates.length == 1) {
        await Future<void>.delayed(const Duration(seconds: 20));
        unavailable?.call('Mac mini');
        return;
      }
      await release.future;
    }
    if ((mode == 'detail-error' || mode == 'handoff-transient') && coordinates.length == 1) {
      if (mode == 'handoff-transient') {
        await Future<void>.delayed(const Duration(milliseconds: 600));
      }
      unavailable?.call('Mac mini');
      return;
    }
    if (mode == 'late-second' || mode.endsWith('late-sibling')) {
      found(OriginalEdition.fromOnline('夸克原画', OriginalOnline(
        OriginalTransport.cloud, Uri.parse('mini-media:first'),
        miniTicket: mode == 'panel-late-sibling' ? 'first-ticket' : 'opaque-1', source: '夸克'),
        size: mode == 'panel-late-sibling' ? 9000000000 : 8000000000));
      await Future<void>.delayed(Duration(seconds: mode.endsWith('late-sibling') ? 10 : 5));
    }
    if (mode=='skip' || mode=='late' || mode=='cold') {
      await release.future;
    }
    if ((mode == 'alternate' || mode.endsWith('-sibling-open')) && current()) {
      found(OriginalEdition.fromOnline('夸克原画', OriginalOnline(
        OriginalTransport.cloud, Uri.parse('mini-media:second'),
        miniTicket: 'other-ticket', source: '夸克'), size: 18000000000));
    }
    if (mode == 'expired-missing' && coordinates.length > 1 && current()) {
      found(OriginalEdition.fromOnline('夸克原画', OriginalOnline(
        OriginalTransport.cloud, Uri.parse('mini-media:unrelated'),
        miniTicket: 'unrelated', source: '夸克'), size: 9000000000));
      return;
    }
    if (includeOtherEditionOnRefresh && coordinates.length > 1 && current()) {
      // A smaller version may rank first, but it is not the user's choice.
      found(OriginalEdition.fromOnline('夸克原画', OriginalOnline(
        OriginalTransport.cloud, Uri.parse('mini-media:other'),
        miniTicket: 'other-ticket', source: '夸克'), size: 7000000000));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
    if(current()) found(OriginalEdition.fromOnline('夸克原画', OriginalOnline(
      OriginalTransport.cloud,Uri.parse('mini-media:sample'),miniTicket:'opaque-${coordinates.length}',source:'夸克'),size:9000000000));
  }
}
class _PairedMini extends CinemaMiniClient {
  _PairedMini(String mode):index=_PairedIndex(mode) {
    if (mode.startsWith('discovery')) {
      attached = false;
      announcing();
    }
  }
  bool attached = true;
  void pairTV() {
    attached = true;
    notifyListeners();
  }
  final _PairedIndex index;
  final opened=<int?>[];
  final quickStarts = <bool>[];
  final outputModes = <String>[];
  final requests = <({String? ticket, String hash, Duration position})>[];
  String? timelineMode;
  final closedWindows = <Duration>[];
  Completer<void>? prepareGate;
  CancelToken? prepareToken;
  OriginalSelection? lastSelection;
  @override
  bool get connected=>attached;
  @override
  CinemaCloudIndex? cloud(Object? preference)=>enabled(preference)?index:null;
  @override
  Future<OriginalStream?> open(OriginalSelection selection,CancelToken cancel,void Function(OriginalStartupPhase) stage,{
      String mode='direct',bool sharedOnly=false,bool pinned=false,Duration position=Duration.zero}) async {
    quickStarts.add(pinned);
    requests.add((
      ticket: selection.edition.online?.miniTicket,
      hash: selection.edition.hash,
      position: position,
    ));
    lastSelection = selection;
    outputModes.add(mode);
    if (prepareGate != null) {
      prepareToken = cancel;
      await prepareGate!.future;
    }
    if (index.mode.endsWith('-sibling-open')) {
      if (opened.isEmpty) {
        opened.add(selection.matches.work.episode);
        throw const FormatException('first unavailable');
      }
      stage(OriginalStartupPhase.requestingVideo);
      await Future<void>.delayed(const Duration(seconds: 6));
      if (index.mode != 'idle-sibling-open') {
        stage(OriginalStartupPhase.readingVideo);
      }
      await Future<void>.delayed(const Duration(seconds: 6));
    }
    if ((index.mode == 'late-second' || index.mode.endsWith('late-sibling')) && opened.isEmpty) {
      opened.add(selection.matches.work.episode);
      throw const FormatException('first unavailable');
    }
    if (index.mode == 'socket' && opened.isEmpty || index.mode == 'offline') {
      opened.add(selection.matches.work.episode);
      throw const SocketException('fixture');
    }
    if (index.mode == 'output' && mode != 'hevc' || index.mode == 'broken') {
      throw MiniOutputFailed(mode: mode);
    }
    opened.add(selection.matches.work.episode);
    if (index.mode == 'read-closed' && opened.length == 1 ||
        index.mode == 'read-twice' || index.mode == 'read-host-exhausted') {
      throw MiniStreamResponse(recoveredAtHost: index.mode == 'read-host-exhausted');
    }
    if (index.mode == 'alternate' && opened.length == 1) {
      throw const FormatException('file unavailable');
    }
    if (!index.mode.endsWith('-sibling-open')) {
      expectSync(selection.edition.online?.miniTicket,
          index.mode == 'alternate' ? 'other-ticket' : 'opaque-${index.coordinates.length}');
    }
    if (index.mode == 'expired' || index.mode == 'expired-missing' ||
        (index.mode == 'renew' || index.mode == 'late-renew') && opened.length == 1) {
      throw const MiniTicketExpired();
    }
    if(index.mode=='denied') return null;
    if (timelineMode case final output?) {
      if (opened.length > 1) {
        if (index.mode == 'seek-failed') return null;
        if (index.mode == 'seek-hd-only') {
          throw const MiniOutputFailed(mode: 'hevc');
        }
        if ((index.mode == 'seek-expired' || index.mode == 'seek-late-renew') && index.coordinates.length == 1) {
          throw const MiniTicketExpired();
        }
      }
      final window = output != 'direct';
      final path = window ? 'index.m3u8' : 'drive.mp4';
      return OriginalStream(
        Uri.parse('http://127.0.0.1:9812/${position.inSeconds}/$path'),
        const {},
        OriginalFile(0, 'video.mp4', 9000000000),
        () async { closedWindows.add(position); },
        miniMode: output,
        miniOffset: window ? position : null,
        containerDuration: const Duration(minutes: 173),
      );
    }
    return OriginalStream(Uri.parse('http://127.0.0.1:9812/drive.mp4'),const {},OriginalFile(0,'video.mp4',9000000000),()async{},miniMode: switch (index.mode) {
      'converted' => 'hd',
      'output' => mode,
      _ => 'direct',
    });
  }
}

class _OriginalFixture extends CinemaOriginalEngine {
  @override
  Future<CinemaVideoMetadata?> readOriginalHead(
    OriginalStream stream,
    CancelToken cancel,
    Duration remaining,
  ) async => null;
  _OriginalFixture({this.failAll = false, this.failHashes = const {'first'}});
  final Set<String> failHashes;
  final bool failAll;
  Completer<void>? openGate;
  OriginalReadActivity? Function(String)? activity;
  Duration? fileDuration;
  final attempts = <String>[], released = <String>[];
  final attemptTokens = <CancelToken>[];
  @override
  bool get available => true;
  @override
  Future<OriginalStream> open(
    OriginalMatches matches,
    OriginalEdition edition, {
    required CancelToken cancel,
    Duration budget = const Duration(seconds: 1),
    void Function()? onMetadataRequested,
  }) async {
    onMetadataRequested?.call();
    attempts.add(edition.hash);
    attemptTokens.add(cancel);
    if (openGate != null) await openGate!.future;
    if (cancel.isCancelled) throw const FormatException('cancelled');
    if (failHashes.contains(edition.hash) || failAll) {
      throw const FormatException('此版本暂时无法连接');
    }
    return _OriginalFixtureStream(
      Uri.parse('http://127.0.0.1:7777/video'),
      {},
      OriginalFile(3, 'episode.mkv', fileDuration == null ? 100 : edition.size),
      () async {
        released.add(edition.hash);
      },
      () => activity?.call(edition.hash),
      fileDuration,
    );
  }
}

class _OriginalFixtureStream extends OriginalStream {
  _OriginalFixtureStream(
    Uri originalUrl,
    Map<String, String> headers,
    OriginalFile file,
    Future<void> Function() release,
    this.activity,
    Duration? fileDuration,
  ) : super(originalUrl, headers, file, release, containerDuration: fileDuration);
  final OriginalReadActivity? Function() activity;
  @override
  OriginalReadActivity? get readActivity => activity();
}

class _OriginalIndexFixture extends CinemaOriginalSearch {
  _OriginalIndexFixture(this.results);
  final OriginalMatches results;
  @override
  OriginalLookup find(CinemaTitle title, String episode) => OriginalLookup()
    ..matches = results
    ..done = true;
}

class _ResumeLookup extends OriginalLookup {
  void deliver(OriginalMatches result) {
    this.matches = result;
    done = true;
    notifyListeners();
  }
}

class _QuarkIndex extends CinemaOriginalSearch {
  _QuarkIndex() : super(quarkPlaybackOnly: true);
  final lookup = _ResumeLookup();
  @override
  OriginalLookup findForPlayback(CinemaTitle title, String episode,
      {required bool includeArchive}) => lookup;
}

class _ResumeIndex extends CinemaOriginalSearch {
  final lookup = _ResumeLookup();
  @override
  OriginalLookup find(CinemaTitle title, String episode) => lookup;
}

class _Backend extends PlatformPlayer {
  _Backend(
    PlayerConfiguration configuration, {
    this.failOpen = false,
    this.emitVideo = true,
    this.rejectOpen,
    this.videoWidth = 1280,
    this.videoHeight = 720,
  }) : super(configuration: configuration);
  final bool failOpen;
  final bool emitVideo;
  final int videoWidth, videoHeight;
  final bool Function(Media media)? rejectOpen;
  void emitVideoDimensions() {
    widthController.add(videoWidth);
    heightController.add(videoHeight);
  }

  Media? opened;
  int pauses = 0;
  final subtitles = <SubtitleTrack>[];
  final audios = <AudioTrack>[];
  void reportTracks(Tracks next) {
    state = state.copyWith(tracks: next);
    tracksController.add(next);
  }
  bool disposed = false;
  @override
  Future<void> open(Playable playable, {bool play = true}) async {
    if (rejectOpen?.call(playable as Media) == true) {
      throw StateError('HTTP error 404');
    }
    if (failOpen) throw StateError('fixture route unavailable');
    opened = playable as Media;
    state = state.copyWith(
      playing: play,
      duration: const Duration(minutes: 20),
      position: opened!.start ?? Duration.zero,
    );
    durationController.add(state.duration);
    if (emitVideo) {
      widthController.add(videoWidth);
      heightController.add(videoHeight);
    }
    positionController.add(state.position);
    playingController.add(play);
  }

  @override
  Future<void> setVolume(double value) async {
    state = state.copyWith(volume: value);
    volumeController.add(value);
  }

  @override
  Future<void> setRate(double value) async {
    state = state.copyWith(rate: value);
    rateController.add(value);
  }

  @override
  Future<void> seek(Duration value) async {
    state = state.copyWith(position: value);
    positionController.add(value);
  }

  @override
  Future<void> play() async {
    state = state.copyWith(playing: true);
    playingController.add(true);
  }

  @override
  Future<void> pause() async {
    pauses++;
    state = state.copyWith(playing: false);
    playingController.add(false);
  }

  @override
  Future<void> playOrPause() => state.playing ? pause() : play();
  void reportBuffering(bool value) {
    state = state.copyWith(buffering: value);
    bufferingController.add(value);
  }

  void reportBuffer(Duration value) {
    state = state.copyWith(buffer: value);
    bufferController.add(value);
  }

  void reportLog(PlayerLog event) => logController.add(event);

  void resetTimelineAtEnd({Duration? reportedDuration}) {
    state = state.copyWith(
      position: Duration.zero,
      duration: reportedDuration ?? state.duration,
    );
    if (reportedDuration != null) durationController.add(reportedDuration);
    positionController.add(Duration.zero);
  }

  void complete() {
    state = state.copyWith(completed: true, playing: false);
    completedController.add(true);
  }

  @override
  Future<void> dispose() async {
    disposed = true;
    await super.dispose();
  }
}

class _Player implements Player {
  _Player(this.backend);
  final _Backend backend;
  @override
  PlatformPlayer? get platform => backend;
  @override
  PlayerState get state => backend.state;
  @override
  PlayerStream get stream => backend.stream;
  @override
  Future<void> open(Playable media, {bool play = true}) =>
      backend.open(media, play: play);
  @override
  Future<void> setVolume(double value) => backend.setVolume(value);
  @override
  Future<void> setRate(double value) => backend.setRate(value);
  @override
  Future<void> seek(Duration value) => backend.seek(value);
  @override
  Future<void> play() => backend.play();
  @override
  Future<void> pause() => backend.pause();
  @override
  Future<void> playOrPause() => backend.playOrPause();
  @override
  Future<void> setSubtitleTrack(SubtitleTrack track) async {
    backend.subtitles.add(track);
  }
  @override
  Future<void> setAudioTrack(AudioTrack track) async {
    backend.audios.add(track);
  }


  @override
  Future<void> dispose() => backend.dispose();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Repository extends CinemaRepository {
  @override
  Future<CinemaPage> search(
    CinemaSource source,
    String keyword, {
    int page = 1,
  }) async => const CinemaPage(items: []);
}

class _RotatedHistoryRepository extends _Repository {
  int calls = 0;
  @override
  Future<CinemaTitle> detail(CinemaSource source, CinemaTitle title) async {
    calls++;
    return title.copyWith(
      routes: [
        const CinemaRoute(
          name: 'mp4',
          episodes: [
            CinemaEpisode(
              name: '第2集',
              url: 'https://fixture.invalid/new-2.mp4',
            ),
            CinemaEpisode(
              name: '第1集',
              url: 'https://fixture.invalid/new-1.mp4',
            ),
          ],
        ),
      ],
    );
  }
}

class _EpisodeSubtitleClient extends CinemaOnlineSubtitles {
  _EpisodeSubtitleClient() : super(dio: Dio(), useFallbackCatalog: false);
  final requests = <Map<String, dynamic>>[];
  final downloads = <String>[];
  bool closed = false;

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
    requests.add({
      'query': query,
      'type': type,
      'imdbId': imdbId,
      'season': season,
      'episode': episode,
      'language': language,
    });
    final rows = <Map<String, dynamic>>[
      {
        'url': 'https://fixture.invalid/subtitle-$episode.srt',
        'subtitleFileName':
            'Fixture.S${season.toString().padLeft(2, '0')}E${episode.toString().padLeft(2, '0')}.简体.srt',
        'lang': 'zh',
        'verified': true,
        'provider': 'fixture',
      },
    ];
    onVerified?.call(rows);
    return CinemaSubtitleCatalogResult(rows, const {});
  }

  @override
  Future<String> download(String url, {String? archiveEntry}) async {
    downloads.add(url);
    final episode = RegExp(r'subtitle-(\d+)\.srt').firstMatch(url)![1]!;
    return '1\n00:00:01,000 --> 00:00:02,000\n第 $episode 集的中文字幕\n';
  }

  @override
  void close() {
    closed = true;
    super.close();
  }
}

class _Ratings extends CinemaRatingsRepository {
  static const result = CinemaRatings(
    identity: RatingIdentity(),
    ratings: [],
    message: 'fixture',
  );
  @override
  Future<CinemaRatings> load(CinemaTitle title, {bool force = false}) async =>
      result;
  @override
  Future<CinemaRatings> loadQuickRatings(CinemaTitle title) async => result;
}

class _Probe extends CinemaMediaProbe {
  _Probe() : super(transport: CinemaMediaTransport(dio: Dio()));
  CinemaMediaProbeResult Function(String)? immediate;
  final requests = <String, Completer<CinemaMediaProbeResult>>{};
  final tokens = <CancelToken>[];
  final calls = <String>[];
  @override
  Future<CinemaMediaProbeResult> measure(
    String url,
    Map<String, String> headers, {
    CancelToken? cancel,
    Duration timeout = const Duration(seconds: 8),
    bool hls = false,
  }) {
    calls.add(url);
    if (cancel != null) tokens.add(cancel);
    if (immediate != null) return Future.value(immediate!(url));
    return requests
        .putIfAbsent(url, Completer<CinemaMediaProbeResult>.new)
        .future;
  }

  void complete() {
    for (final entry in requests.entries) {
      if (!entry.value.isCompleted) {
        entry.value.complete(
          CinemaMediaProbeResult(
            ok: true,
            elapsedMs: 100,
            firstByteMs: 20,
            mbps: entry.key.contains('backup') ? 40 : 8,
          ),
        );
      }
    }
  }
}

class _Warmup {
  _Warmup(this.url, this.cancel);
  final String url;
  final CancelToken cancel;
  final finished = Completer<void>();
}

class _Cache extends CinemaMediaCache {
  final warmups = <_Warmup>[];

  @override
  Future<void> warmNext(
    String url,
    Map<String, String> headers, {
    CancelToken? cancel,
    String? titleKey,
    ({int width, int height})? playingSize,
    CinemaMediaRoutingPolicy routingPolicy =
        CinemaMediaRoutingPolicy.configured,
  }) {
    final request = _Warmup(url, cancel!);
    warmups.add(request);
    return request.finished.future;
  }

  void finish() {
    for (final request in warmups) {
      if (!request.finished.isCompleted) request.finished.complete();
    }
  }
}

class _NAS extends CinemaNASClient {
  bool routeChanged = false;
  final calls = <String>[];
  final starts = <Map<String, dynamic>>[];
  @override
  Future<Map<String, dynamic>> call(
    String method, [
    Map<String, dynamic>? args,
  ]) async {
    calls.add(method);
    if (method == 'autoConnect') {
      final changed = routeChanged;
      routeChanged = false;
      return {'changed': changed};
    }
    if (method == 'playbackOptions') {
      return {
        'isRelayOrigin': true,
        'profiles': [
          {'id': '1080P', 'label': '1080P'},
          {'id': '480P', 'label': '480P'},
        ],
        'audios': [
          {'id': 4354, 'label': '中文'},
        ],
        'subtitles': [
          {'id': -1, 'label': '关闭'},
          {'id': 6145, 'label': '中文'},
        ],
      };
    }
    if (method == 'startPlayback') {
      starts.add(Map.of(args!));
      return {
        'url': 'https://fixture.invalid/stream.m3u8?token=ephemeral',
        'taskId': 'task-${starts.length}',
        'resolution': args['resolution'],
        'audio': args['audio'] ?? 4354,
        'subtitle': args['subtitle'] ?? -1,
      };
    }
    if (method == 'closePlayback') return {};
    throw StateError(method);
  }
}

class _TVNAS extends _NAS {
  @override
  Future<Map<String, dynamic>> call(
    String method, [
    Map<String, dynamic>? args,
  ]) async {
    final result = await super.call(method, args);
    if (method != 'playbackOptions') return result;
    return {
      ...result,
      'profiles': [
        {'id': '1920x1080', 'label': '1080P'},
        {'id': '1280x720', 'label': '720P'},
      ],
    };
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    if (Platform.environment['NAKU_QA_SCREENSHOTS'] == null) return;
    for (final family in ['Roboto', '.AppleSystemUIFont']) {
      final font = FontLoader(family)
        ..addFont(
          File(
            '/System/Library/Fonts/STHeiti Light.ttc',
          ).readAsBytes().then(ByteData.sublistView),
        );
      await font.load();
    }
    await (FontLoader('MI_Sans_Regular')
          ..addFont(rootBundle.load('assets/fonts/MiSans-Regular.ttf')))
        .load();
    final icons = FontLoader('MaterialIcons')
      ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await icons.load();
  });
  late Directory directory;
  late CinemaStore store;
  late CinemaWatchTogether together;
  final backends = <_Backend>[];
  const channel = MethodChannel('window_manager');
  const systemNetwork = MethodChannel('yingchuan/network');
  const screenChannel = MethodChannel(
    'dev.leanflutter.plugins/screen_retriever',
  );
  const visibilityChannel = MethodChannel('naku/cinema-player-window-test');
  late DesktopWindowControls windowControls;
  late Map<String, dynamic> nativeWindowState;
  final visibilityCalls = <String>[];
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp(
      'cinema-shared-preferences-',
    );
    store = CinemaStore(
      file: File('${directory.path}/library.json'),
      defaults: [_source],
    );
    await store.load();
    together = CinemaWatchTogether(
      pairingFile: File('${directory.path}/pairing.json'),
      clientFactory: (_, _) => throw StateError('fixture must stay offline'),
    );
    await together.initialize();
    messenger.setMockMethodCallHandler(
      screenChannel,
      (call) async => {
        'displays': [
          {
            'id': 'main',
            'size': {'width': 1440.0, 'height': 1000.0},
            'visiblePosition': {'dx': 0.0, 'dy': 24.0},
            'visibleSize': {'width': 1440.0, 'height': 976.0},
          },
        ],
      },
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('com.predidit.kazumi/intent'),
      (call) async => call.method == 'isFullscreen' ? false : null,
    );
    backends.clear();
    visibilityCalls.clear();
    nativeWindowState = {
      'registered': true,
      'hidden': false,
      'reduceTransparency': false,
    };
    messenger.setMockMethodCallHandler(visibilityChannel, (call) async {
      visibilityCalls.add(call.method);
      return Map.of(nativeWindowState);
    });
    windowControls = DesktopWindowControls(
      supported: true,
      channel: visibilityChannel,
      read: () => '{"pauseOnHide":true}',
      save: (_) async {},
    );
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'isFullScreen' ? false : null,
    );
    messenger.setMockMethodCallHandler(systemNetwork, (_) async => {});
  });
  tearDown(() async {
    messenger.setMockMethodCallHandler(
      const MethodChannel('com.predidit.kazumi/intent'),
      null,
    );
    windowControls.dispose();
    messenger.setMockMethodCallHandler(visibilityChannel, null);
    messenger.setMockMethodCallHandler(channel, null);
    messenger.setMockMethodCallHandler(systemNetwork, null);
    messenger.setMockMethodCallHandler(screenChannel, null);
    together.dispose();
    store.dispose();
    await directory.delete(recursive: true);
  });

  Future<void> mount(
    WidgetTester tester,
    Map<String, Object?> values, {
    bool failFirst = false,
    bool stallFirst = false,
    Size viewport = const Size(1200, 900),
    Map<String, String>? offlinePaths,
    bool renderToolbar = false,
    bool withLibraryRoute = false,
    NavigatorObserver? navigatorObserver,
    bool? mobileControls,
    bool? autoBest = false,
    bool manualRouteSelection = false,
    CinemaMediaProbeResult? measuredQuality,
    CinemaPlaybackQuality? qualityMode,
    OriginalSelection? initialOriginal,
    OriginalLookup? initialOriginalLookup,
    CinemaOriginalEngine? originalEngine,
    CinemaOriginalSearch? originalSearch,
    CinemaMiniClient? miniClient,
    Future<void> Function(Player)? originalFrameSignal,
    CinemaRepository? repository,
    CinemaMediaProbe? probe,
    CinemaMediaCache? cache,
    int? initialPosition,
    CinemaHistory? resumeHistory,
    CinemaShowPlaylist? showPlaylist,
    bool castHandoff = false,
    CinemaPlaybackPreferences? initialPlaybackPreferences,
    CinemaTitle? selectedTitle,
    CinemaSource? selectedSource,
    List<CinemaTitle> variants = const [],
    Player Function(PlayerConfiguration)? playerFactory,
    CinemaNASPlaybackClient? nasPlayback,
    Future<CinemaTitle> Function(CinemaTitle)? resolveNASRatings,
    CinemaOnlineSubtitles Function()? subtitleClientFactory,
    int initialEpisode = 0,
    Duration Function()? backgroundClock,
    VoidCallback? onSurfaceBuild,
  }) async {
    await windowControls.initialize();
    tester.view.physicalSize = viewport;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final prefs = CinemaPlayerPreferences.read(
      readSetting: <T>(SettingKey<T> key) =>
          (values.containsKey(key.name)
                  ? values[key.name]
                  : key.name == 'privateMode'
                  ? true
                  : key.defaultValue)
              as T,
      readShortcut: (name, defaults) =>
          name == 'shortcut_forward' ? ['L'] : defaults,
      isMetered: false,
    );
    final playbackPage = CinemaPlayerPage(
      title: selectedTitle ?? _title,
      variants: variants,
      episodeIndex: initialEpisode,
      castHandoff: castHandoff,
      initialPlaybackPreferences: initialPlaybackPreferences,
      subtitleClientFactory:
          subtitleClientFactory ??
          (originalEngine == null ? null : _EpisodeSubtitleClient.new),
      nasPlayback: nasPlayback,
      mobileControls: mobileControls,
      resolveNASRatings: resolveNASRatings,
      autoSelectBestRoute: autoBest,
      measuredQuality: measuredQuality,
      qualityMode: qualityMode,
      manualRouteSelection: manualRouteSelection,
      initialOriginal: initialOriginal,
      initialOriginalLookup: initialOriginalLookup,
      originalEngine: originalEngine,
      originalSearch: originalSearch ?? _ResumeIndex(),
      miniClient:miniClient,
      originalFrameSignal: originalFrameSignal,
      backgroundPlaybackClock: backgroundClock,
      mediaProbe: probe,
      mediaCache: cache,
      initialPositionSeconds: initialPosition,
      resumeHistory: resumeHistory,
      showPlaylist: showPlaylist,
      offlinePaths: offlinePaths,
      source: selectedSource ?? _source,
      store: store,
      watchTogether: together,
      repository: repository ?? _Repository(),
      ratingsRepository: _Ratings(),
      preferences: prefs,
      windowControls: windowControls,
      createPlayer:
          playerFactory ??
          (config) {
            final backend = _Backend(
              config,
              failOpen: failFirst && backends.isEmpty,
              emitVideo: !(stallFirst && backends.isEmpty),
            );
            backends.add(backend);
            return _Player(backend);
          },
      videoSurfaceBuilder: (_, player) {
        onSurfaceBuild?.call();
        return renderToolbar
            ? Builder(
                builder: (context) => Column(
                  children: [
                    Row(
                      children: MaterialDesktopVideoControlsTheme.of(
                        context,
                      ).normal.topButtonBar,
                    ),
                    Expanded(
                      child: StreamBuilder<bool>(
                        stream: player.stream.buffering,
                        initialData: false,
                        builder: (context, snapshot) {
                          final theme = MaterialDesktopVideoControlsTheme.of(
                            context,
                          ).normal;
                          if (snapshot.data == true) {
                            return theme.bufferingIndicatorBuilder?.call(
                                  context,
                                ) ??
                                const SizedBox();
                          }
                          return theme.primaryButtonBar.isEmpty
                              ? const Text('fake video')
                              : Row(children: theme.primaryButtonBar);
                        },
                      ),
                    ),
                    Row(
                      children: MaterialDesktopVideoControlsTheme.of(
                        context,
                      ).normal.bottomButtonBar.toList(),
                    ),
                  ],
                ),
              )
            : const SizedBox.expand(child: Text('fake video'));
      },
    );
    await tester.pumpWidget(
      MaterialApp(
        navigatorObservers: [?navigatorObserver],
        home: withLibraryRoute
            ? const Scaffold(body: Text('测试片库'))
            : playbackPage,
      ),
    );
    if (withLibraryRoute) {
      unawaited(
        tester
            .state<NavigatorState>(find.byType(Navigator))
            .push(
              PageRouteBuilder<void>(
                transitionDuration: Duration.zero,
                reverseTransitionDuration: Duration.zero,
                pageBuilder: (_, _, _) => playbackPage,
              ),
            ),
      );
      await tester.pump();
    }
    if (offlinePaths != null) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
    }
    if (stallFirst || probe != null) {
      await tester.pump();
    } else {
      await tester.pumpAndSettle();
    }
    expect(tester.takeException(), isNull);
  }

  _Probe fullHDProbe() {
    final probe = _Probe()
      ..immediate = (_) => const CinemaMediaProbeResult(
        ok: true,
        elapsedMs: 20,
        mbps: 20,
        width: 1920,
        height: 1080,
        qualityEvidence: CinemaQualityEvidence.videoHeader,
      );
    addTearDown(() => probe.transport.dio.close(force: true));
    return probe;
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    expect(tester.takeException(), isNull);
  }

  testWidgets(
    'handoff waits for unambiguous tracks and restores semantic selection after a late manifest',
    (tester) async {
      await mount(
        tester,
        {},
        initialPlaybackPreferences: const CinemaPlaybackPreferences(
          audio: CinemaTrackPreference(language: 'en'),
          subtitle: CinemaTrackPreference(language: 'zh-hant'),
        ),
      );
      final b = backends.single;
      b.reportTracks(
        const Tracks(
          audio: [
            AudioTrack('1', 'Original', 'fr'),
            AudioTrack('2', 'Alternative', 'en'),
            AudioTrack('3', 'Original', 'en'),
          ],
          subtitle: [SubtitleTrack('7', '简体', 'zh-hans')],
        ),
      );
      await tester.pump();
      expect(b.audios, isEmpty);
      expect(b.subtitles.where((t) => t.id == '7'), isEmpty);
      b.reportTracks(
        const Tracks(
          audio: [
            AudioTrack('1', 'Original', 'fr'),
            AudioTrack('9', 'Home mix', 'eng'),
            AudioTrack('2', 'Commentary', 'en'),
          ],
          subtitle: [
            SubtitleTrack('7', '简体', 'zh-hans'),
            SubtitleTrack('12', '繁體', 'zh-TW'),
          ],
        ),
      );
      await tester.pump();
      expect(b.audios.map((t) => t.id), ['9']);
      expect(b.subtitles.last.id, '12');
      await unmount(tester);
    },
  );

  testWidgets(
    'handoff explicit subtitle off survives late manifest updates',
    (tester) async {
      await mount(
        tester,
        {},
        initialPlaybackPreferences: const CinemaPlaybackPreferences(
          subtitle: CinemaTrackPreference(mode: 'off'),
        ),
      );
      final b = backends.single;
      b.reportTracks(
        const Tracks(subtitle: [SubtitleTrack('7', 'English', 'en')]),
      );
      await tester.pump();
      expect(b.subtitles.map((t) => t.id), ['no']);
      expect(b.audios, isEmpty);
      await unmount(tester);
    },
  );

  Future<void> waitForSubtitles(WidgetTester tester, _Backend backend) async {
    for (
      var attempt = 0;
      attempt < 100 && backend.subtitles.isEmpty;
      attempt++
    ) {
      // File I/O finishes outside the widget test's fake clock, while its
      // continuation must be pumped inside it. Wait for the actual selection.
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(backend.subtitles, isNotEmpty);
  }

  Future<void> snapshotRecommendation(
    WidgetTester tester,
    String name, {
    Finder? target,
  }) async {
    final output = Platform.environment['NAKU_QA_SCREENSHOTS'];
    if (output == null) return;
    await tester.runAsync(() async {
      RenderObject? render = tester
          .element(
            target ?? find.byKey(const ValueKey('route-recommendation-main')),
          )
          .findRenderObject();
      RenderRepaintBoundary? boundary;
      while (render != null) {
        if (render is RenderRepaintBoundary) boundary = render;
        render = render.parent;
      }
      final image = await boundary!.toImage();
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await Directory(output).create(recursive: true);
      await File('$output/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    });
  }

  testWidgets('buffering keeps only the spinner in the video center', (
    tester,
  ) async {
    await mount(tester, {}, renderToolbar: true);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.pump(const Duration(milliseconds: 500));
    backends.single.reportBuffering(true);
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(
      find.text('字幕与音轨'),
      findsNothing,
      reason: 'Buffering must not mount a second tools bar under the spinner',
    );
    expect(find.text('线路 / 选集'), findsNothing);
    expect(
      find.byTooltip('字幕与音轨'),
      findsWidgets,
      reason: 'Regular playback controls remain available',
    );
    backends.single.reportBuffering(false);
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byType(CircularProgressIndicator), findsNothing);
    await unmount(tester);
  });

  testWidgets(
    'Android phone exposes quality, tracks and online subtitles in a touch menu',
    (tester) async {
      await mount(
        tester,
        {},
        viewport: const Size(360, 800),
        mobileControls: true,
        renderToolbar: true,
      );
      expect(find.byType(CinemaMobilePlaybackBar), findsOneWidget);
      await tester.tap(find.byTooltip('播放工具'));
      // The synthetic video uses raw rows instead of the real mobile control
      // hit regions, so its mock toolbar waits through the double-tap window.
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      final tools = find.ancestor(
        of: find.text('播放工具'),
        matching: find.byType(BottomSheet),
      );
      final open = find.descendant(
        of: tools,
        matching: find.text('在线搜索字幕'),
      );
      expect(open, findsOneWidget);
      await tester.tap(open);
      await tester.pumpAndSettle();
      expect(find.text('片名或 IMDb ID'), findsOneWidget);
      expect(backends.single.state.playing, isFalse);
      final pauses = backends.single.pauses;
      expect(tools, findsNothing);
      await tester.tapAt(const Offset(24, 24));
      await tester.pumpAndSettle();
      expect(find.byType(CinemaOnlineSubtitlesPanel), findsNothing);
      expect(backends.single.state.playing, isFalse);
      expect(backends.single.pauses, pauses);
      await unmount(tester);
    },
  );

  testWidgets(
    'player automatically loads each subsequent season episode into its own player',
    (tester) async {
      const title = CinemaTitle(
        id: 'season-subtitle-fixture',
        sourceId: 'fixture',
        title: '自动字幕测试 第十季',
        category: '电视剧',
        imdbId: 'tt1844624',
        routes: [
          CinemaRoute(
            name: 'mp4',
            episodes: [
              CinemaEpisode(
                name: 'S10E02',
                url: 'https://fixture.invalid/season-10-2.mp4',
              ),
              CinemaEpisode(
                name: 'S10E03',
                url: 'https://fixture.invalid/season-10-3.mp4',
              ),
              CinemaEpisode(
                name: 'S10E04',
                url: 'https://fixture.invalid/season-10-4.mp4',
              ),
            ],
          ),
        ],
      );
      await tester.runAsync(
        () => CinemaSeasonSubtitlePreferences(store).remember(
          seriesIdentity: title.key,
          season: 10,
          fromEpisode: 2,
          queryTitle: '自动字幕测试',
          imdbId: title.imdbId,
          row: const {
            'subtitleFileName': 'Fixture.S10E02.简体.srt',
            'lang': 'zh',
            'verified': true,
            'provider': 'fixture',
          },
        ),
      );
      final clients = <_EpisodeSubtitleClient>[];
      await mount(
        tester,
        {'autoPlay': true},
        selectedTitle: title,
        initialEpisode: 1,
        renderToolbar: true,
        subtitleClientFactory: () {
          final client = _EpisodeSubtitleClient();
          clients.add(client);
          return client;
        },
      );
      expect(backends.single.opened!.uri, endsWith('/season-10-3.mp4'));
      await waitForSubtitles(tester, backends.single);
      await tester.pumpAndSettle();
      final batch = CinemaSeasonSubtitlePrefetch.forStore(store);
      for (var i = 0; i < 200; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
        if (batch.total > 0 && !batch.busy) break;
      }
      expect(batch.ready, 3);
      expect(
        clients
            .expand((client) => client.requests)
            .map((row) => row['episode']),
        unorderedEquals([2, 3, 4]),
        reason:
            'each episode is searched once, including foreground reuse of the background queue',
      );
      final clientsBeforeNext = clients.length;
      expect(backends.single.subtitles, hasLength(1));
      expect(backends.single.subtitles.single.id, contains('第 3 集的中文字幕'));
      expect(backends.single.subtitles.single.language, 'zh');
      final previous = backends.single;
      final previousClient = clients.first;
      final next = find.widgetWithIcon(IconButton, Icons.skip_next_rounded);
      await tester.ensureVisible(next);
      await tester.tap(next);
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
      expect(backends, hasLength(2));
      await waitForSubtitles(tester, backends.last);
      await tester.pumpAndSettle();
      expect(clients, hasLength(clientsBeforeNext + 1));
      expect(previous.disposed, isTrue);
      expect(previousClient.closed, isTrue);
      expect(previous.subtitles, hasLength(1));
      expect(backends.last.opened!.uri, endsWith('/season-10-4.mp4'));
      expect(
        clients.last.requests,
        isEmpty,
        reason: 'next episode must load from the season cache',
      );
      expect(clients.last.downloads, isEmpty);
      expect(backends.last.subtitles, hasLength(1));
      expect(backends.last.subtitles.single.id, contains('第 4 集的中文字幕'));
      expect(backends.last.subtitles.single.id, isNot(contains('第 3 集的中文字幕')));
      // Wait for the completed selection notice, which follows releasing the
      // owned pause and writing the selected file, rather than track arrival.
      for (var i = 0; i < 100; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
        if (find.textContaining('已从本季缓存加载').evaluate().isNotEmpty &&
            backends.last.state.playing) {
          break;
        }
      }
      expect(backends.last.state.playing, isTrue);
      await unmount(tester);
      expect(clients.every((client) => client.closed), isTrue);
    },
  );

  testWidgets(
    'NAS quality is selectable before the first video frame and keeps resume intent',
    (tester) async {
      final nas = _NAS();
      final reference = nasMediaReference(
        namespace: 'a' * 64,
        id: 1,
        library: 1,
        path: '/movie.mkv',
      );
      final title = CinemaTitle(
        id: 'nas-stall',
        sourceId: cinemaNASSource.id,
        title: 'NAS stalled fixture',
        routes: [
          CinemaRoute(
            name: 'NAS',
            episodes: [CinemaEpisode(name: '电影', url: reference)],
          ),
        ],
      );
      await mount(
        tester,
        {'autoPlay': false},
        stallFirst: true,
        selectedTitle: title,
        nasPlayback: CinemaNASPlaybackClient(client: nas),
        initialPosition: 123,
      );
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(nas.starts, hasLength(1));
      // The loading mask itself exposes a working quality selector.
      await tester.tap(find.text('清晰度').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.tap(find.text('1080P').last);
      await tester.pumpAndSettle();
      expect(nas.starts, hasLength(2));
      expect(nas.starts.last['resolution'], '1080P');
      expect(backends.last.state.position.inSeconds, 123);
      expect(backends.last.state.playing, false);
      await unmount(tester);
    },
  );

  testWidgets(
    'NAS streaming retains resume, hide pause, and closes tasks on quality switch and exit',
    (tester) async {
      final nas = _NAS();
      final identity = Completer<CinemaTitle>();
      final reference = nasMediaReference(
        namespace: 'a' * 64,
        id: 1,
        library: 1,
        path: '/movie.mkv',
      );
      final title = CinemaTitle(
        id: 'nas-1',
        sourceId: cinemaNASSource.id,
        title: 'NAS fixture',
        routes: [
          CinemaRoute(
            name: 'NAS',
            episodes: [CinemaEpisode(name: '电影', url: reference)],
          ),
        ],
      );
      await mount(
        tester,
        {},
        selectedTitle: title,
        nasPlayback: CinemaNASPlaybackClient(client: nas),
        resolveNASRatings: (_) => identity.future,
        initialPosition: 123,
        renderToolbar: true,
      );
      expect(nas.starts.single['resolution'], '480P');
      identity.complete(title.copyWith(doubanId: '25662329'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<CinemaRatingsPanel>(find.byType(CinemaRatingsPanel))
            .title
            .doubanId,
        '25662329',
      );
      expect(nas.starts.length, 1);
      expect(backends.single.opened!.uri, contains('stream.m3u8'));
      expect(backends.single.state.position.inSeconds, 123);
      expect(find.byType(CinemaNASInlinePlaybackControls), findsWidgets);
      expect(find.byTooltip('更多选项'), findsNothing);
      await tester.ensureVisible(find.text('清晰度').last);
      await tester.pumpAndSettle();
      await snapshotRecommendation(
        tester,
        'nas-detail-direct-controls',
        target: find.byType(CinemaPlayerPage),
      );
      await tester.ensureVisible(find.text('清晰度与 NAS 播放设置'));
      await tester.tap(find.text('清晰度与 NAS 播放设置'));
      await tester.pumpAndSettle();
      expect(find.text('NAS 清晰度、音轨与字幕'), findsOneWidget);
      await tester.tap(find.byType(DropdownButtonFormField<String>).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('1080P · NAS 流式输出').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('应用并保留播放进度'));
      await tester.pumpAndSettle();
      expect(nas.starts.length, 2);
      expect(nas.calls.where((v) => v == 'closePlayback').length, 1);
      expect(backends.last.state.position.inSeconds, 123);
      final fullscreenEntered = Completer<void>();
      messenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('onEvent', {'eventName': 'enter-full-screen'}),
        ),
        (_) => fullscreenEntered.complete(),
      );
      await fullscreenEntered.future;
      await tester.pumpAndSettle();
      expect(find.byType(CinemaNASInlinePlaybackControls), findsWidgets);
      await snapshotRecommendation(
        tester,
        'nas-fullscreen-direct-controls',
        target: find.byType(CinemaPlayerPage),
      );
      expect(find.byTooltip('外挂字幕 / 播放器音轨'), findsOneWidget);
      expect(find.byTooltip('画中画'), findsWidgets);
      expect(find.byTooltip('更多选项'), findsNothing);
      backends.last.reportBuffering(true);
      await tester.pump();
      expect(find.byType(CinemaNASInlinePlaybackControls), findsWidgets);
      expect(find.text('清晰度'), findsWidgets);
      await tester.tap(find.text('清晰度').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.tap(find.text('480P').last);
      await tester.pump(const Duration(milliseconds: 350));
      backends.last.reportBuffering(false);
      await tester.pumpAndSettle();
      expect(nas.starts.length, 3);
      expect(nas.starts.last['resolution'], '480P');
      expect(backends.last.state.position.inSeconds, 123);
      backends.last.reportBuffering(false);
      await tester.pump();
      nativeWindowState['hidden'] = true;
      await windowControls.refreshVisibility();
      await tester.pumpAndSettle();
      expect(backends.last.state.playing, false);
      nas.routeChanged = true;
      await tester.pump(const Duration(seconds: 15));
      await tester.pumpAndSettle();
      expect(nas.starts.length, 4);
      expect(backends.last.state.position.inSeconds, 123);
      expect(backends.last.state.playing, false);
      expect(nas.starts.last['resolution'], '480P');
      await unmount(tester);
      expect(nas.calls.where((v) => v == 'closePlayback').length, 4);
    },
  );

  Future<void> waitForProbe(
    WidgetTester tester,
    _Probe probe, {
    int simultaneous = 2,
  }) async {
    for (var i = 0; i < 30 && probe.requests.length < simultaneous; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(probe.requests.length, simultaneous);
    expect(
      probe.requests.keys,
      isNot(contains('https://fixture.invalid/extra.mp4')),
    );
  }

  const juliangSource = CinemaSource(
    id: 'maccms-juliang',
    name: '巨量资源',
    kind: CinemaSourceKind.maccms,
    url: 'https://api.juliang.live/api/provide/vod/',
  );
  const juliangTitle = CinemaTitle(
    id: 'j1',
    sourceId: 'maccms-juliang',
    title: '同一作品',
    year: '2025',
    category: '电视剧',
    routes: [
      CinemaRoute(
        name: 'jlm3u8',
        episodes: [
          CinemaEpisode(
            name: '第1集',
            url: 'https://fixture.invalid/juliang.mp4',
          ),
          CinemaEpisode(
            name: '第2集',
            url: 'https://fixture.invalid/juliang-2.mp4',
          ),
        ],
      ),
      CinemaRoute(
        name: 'jlplayer',
        episodes: [
          CinemaEpisode(
            name: '第1集',
            url: 'https://fixture.invalid/juliang-backup.mp4',
          ),
          CinemaEpisode(
            name: '第2集',
            url: 'https://fixture.invalid/juliang-backup-2.mp4',
          ),
        ],
      ),
    ],
  );
  for (final platform in [TargetPlatform.windows]) {
    testWidgets(
      '$platform opens user-first source without foreground speed tests',
      (tester) async {
        debugDefaultTargetPlatformOverride = platform;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        final probe = _Probe();
        addTearDown(() => probe.transport.dio.close(force: true));
        await mount(
          tester,
          {},
          autoBest: true,
          probe: probe,
          selectedSource: juliangSource,
          selectedTitle: juliangTitle,
          initialPosition: 77,
        );
        await waitForProbe(tester, probe);
        expect(backends, isNotEmpty);
        expect(
          backends.first.opened!.uri,
          'https://fixture.invalid/juliang.mp4',
        );
        expect(backends.first.opened!.start, const Duration(seconds: 77));
        probe.complete();
        await tester.pumpAndSettle();
        await unmount(tester);
        debugDefaultTargetPlatformOverride = null;
      },
    );
  }
  for (final rejectFirstEndpoint in [false, true]) {
    testWidgets(
      'Mac unified startup keeps one entrance through opening and fallback ($rejectFirstEndpoint)',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        final probe = _Probe();
        addTearDown(() => probe.transport.dio.close(force: true));
        await mount(
          tester,
          {},
          autoBest: false,
          probe: probe,
          selectedSource: juliangSource,
          selectedTitle: juliangTitle,
          playerFactory: (config) {
            final backend = _Backend(
              config,
              emitVideo: false,
              rejectOpen: (media) =>
                  rejectFirstEndpoint && media.uri.endsWith('/juliang.mp4'),
            );
            backends.add(backend);
            return _Player(backend);
          },
        );
        for (
          var i = 0;
          i < 25 && (backends.isEmpty || backends.last.opened == null);
          i++
        ) {
          await tester.pump(const Duration(milliseconds: 20));
        }
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        final entrance = tester.state<CinemaPlayerEntranceState>(
          find.byType(CinemaPlayerEntrance),
        );
        expect(entrance.debugPhase, 'waiting');
        expect(entrance.debugGeneration, 0);
        expect(probe.calls, isEmpty);
        backends.last.emitVideoDimensions();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(entrance.debugPhase, 'lighting');
        await tester.pump(const Duration(milliseconds: 1600));
        expect(entrance.debugPhase, 'complete');
        await unmount(tester);
        debugDefaultTargetPlatformOverride = null;
      },
    );
  }
  testWidgets(
    'Mac unified next episode has one new entrance without a preflight',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final probe = _Probe();
      addTearDown(() => probe.transport.dio.close(force: true));
      await mount(
        tester,
        {'autoPlay': true},
        autoBest: false,
        probe: probe,
        renderToolbar: true,
        selectedSource: juliangSource,
        selectedTitle: juliangTitle,
        playerFactory: (config) {
          final backend = _Backend(config, emitVideo: backends.isEmpty);
          backends.add(backend);
          return _Player(backend);
        },
      );
      await tester.pumpAndSettle();
      final entrance = tester.state<CinemaPlayerEntranceState>(
        find.byType(CinemaPlayerEntrance),
      );
      final first = entrance.debugGeneration;
      await tester.tap(find.byTooltip('下一集').hitTestable());
      for (
        var i = 0;
        i < 25 && (backends.length < 2 || backends.last.opened == null);
        i++
      ) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(entrance.debugGeneration, first + 1);
      expect(entrance.debugPhase, 'waiting');
      expect(probe.calls, isEmpty);
      backends.last.emitVideoDimensions();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(entrance.debugGeneration, first + 1);
      expect(entrance.debugPhase, 'lighting');
      await tester.pump(const Duration(milliseconds: 1600));
      expect(entrance.debugPhase, 'complete');
      await unmount(tester);
      debugDefaultTargetPlatformOverride = null;
    },
  );

  testWidgets('manual episode choice ignores late background probes', (
    tester,
  ) async {
    final probe = _Probe();
    addTearDown(() => probe.transport.dio.close(force: true));
    await mount(
      tester,
      {},
      autoBest: true,
      probe: probe,
      selectedSource: juliangSource,
      selectedTitle: juliangTitle,
    );
    await waitForProbe(tester, probe);
    final episode = find.widgetWithText(OutlinedButton, '第2集');
    await tester.ensureVisible(episode);
    await tester.tap(episode);
    await tester.pump();
    probe.complete();
    await tester.pumpAndSettle();
    expect(backends.last.opened!.uri, 'https://fixture.invalid/juliang-2.mp4');
    expect(
      backends.where((b) => b.opened?.uri.contains('backup') ?? false),
      isEmpty,
    );
    await unmount(tester);
  });
  testWidgets(
    'a failed source tries its other route before the next ordered source',
    (tester) async {
      final probe = _Probe();
      addTearDown(() => probe.transport.dio.close(force: true));
      final attempted = <String>[];
      await mount(
        tester,
        {},
        autoBest: true,
        probe: probe,
        selectedSource: juliangSource,
        selectedTitle: juliangTitle,
        initialPosition: 77,
        playerFactory: (config) {
          final backend = _Backend(
            config,
            rejectOpen: (media) {
              attempted.add(media.uri);
              return media.uri.endsWith('/juliang.mp4');
            },
          );
          backends.add(backend);
          return _Player(backend);
        },
      );
      await waitForProbe(tester, probe, simultaneous: 1);
      expect(probe.requests.keys, ['https://fixture.invalid/juliang-backup.mp4']);
      probe.complete();
      await tester.pumpAndSettle();
      expect(attempted.take(2), [
        'https://fixture.invalid/juliang.mp4',
        'https://fixture.invalid/juliang-backup.mp4',
      ]);
      expect(backends.last.opened!.start, const Duration(seconds: 77));
      await unmount(tester);
    },
  );

  CinemaTitle fallbackTitle() => CinemaTitle(
    id: _title.id,
    sourceId: _title.sourceId,
    title: juliangTitle.title,
    year: juliangTitle.year,
    category: juliangTitle.category,
    routes: _title.routes,
  );
  testWidgets(
    'TV resume waits for the same episode original and keeps the saved clock',
    (tester) async {
      final wasTV = NakuDevice.isTV;
      NakuDevice.isTV = true;
      addTearDown(() => NakuDevice.isTV = wasTV);
      final hash = 'b' * 40;
      final history = CinemaHistory(
        title: _title.copyWith(
          originalReference: CinemaOriginalReference(
            season: 1,
            episode: 1,
            hash: hash,
          ),
        ),
        routeIndex: 0,
        episodeIndex: 0,
        positionSeconds: 510,
        durationSeconds: 6200,
        updatedAt: DateTime.now(),
        playedOriginal: true,
      );
      expect(cinemaResumesOriginal(_title, history, 0, 1), isFalse);
      expect(cinemaResumesOriginal(_title, history, 0, 0), isTrue);
      final delayed = _ResumeIndex();
      final engine = _OriginalFixture(failHashes: {});
      await mount(
        tester,
        {},
        autoBest: true,
        initialPosition: 510,
        resumeHistory: history,
        qualityMode: CinemaPlaybackQuality.ultraHD,
        originalSearch: delayed,
        originalEngine: engine,
        probe: fullHDProbe(),
        playerFactory: (c) {
          final b = _Backend(c, videoWidth: 3840, videoHeight: 2160);
          backends.add(b);
          return _Player(b);
        },
      );
      await tester.pump(const Duration(milliseconds: 250));
      expect(backends, isEmpty);
      delayed.lookup.deliver(
        OriginalMatches(
          OriginalWork(
            names: ['Series'],
            years: {'2023'},
            season: 1,
            episode: 1,
          ),
          [
            OriginalEdition(
              hash: hash,
              name: 'Series.2160p.WEB',
              size: 10,
              seeds: 3,
              pack: false,
              magnet: '',
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();
      expect(engine.attempts, contains(hash));
      expect(backends.last.opened?.uri, 'http://127.0.0.1:7777/video');
      expect(backends.last.opened?.start, const Duration(seconds: 510));
      await unmount(tester);
    },
  );

  Future<void> enableMacSources(
    WidgetTester tester, {
    bool automatic = true,
  }) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await tester.runAsync(() async {
      await store.addSources([juliangSource]);
      await store.setExtra('autoBestRoute', automatic);
    });
  }

  Future<void> finishUnifiedProbe(
    WidgetTester tester,
    _Probe probe, {
    bool allFail = false,
  }) async {
    for (var i = 0; i < 8; i++) {
      for (final entry in probe.requests.entries.toList()) {
        if (!entry.value.isCompleted) {
          entry.value.complete(
            CinemaMediaProbeResult(
              ok: !allFail,
              elapsedMs: 100,
              firstByteMs: 20,
              mbps: entry.key.contains('juliang')
                  ? 8
                  : entry.key.contains('backup')
                  ? 120
                  : 80,
            ),
          );
        }
      }
      await tester.pump(const Duration(milliseconds: 20));
    }
    await tester.pumpAndSettle();
  }

  const androidHD = CinemaMediaProbeResult(
    ok: true, elapsedMs: 140, mbps: 18, bitrate: 5000000,
    sampleBytes: 262144, width: 1920, height: 1080,
    qualityEvidence: CinemaQualityEvidence.videoHeader,
  );
  const androidLow = CinemaMediaProbeResult(
    ok: true, elapsedMs: 20, mbps: 80, bitrate: 3000000,
    sampleBytes: 262144, width: 1280, height: 720,
    qualityEvidence: CinemaQualityEvidence.videoHeader,
  );

  testWidgets('Android HD race gives line 14 a chance behind two hung routes', (tester) async {
    await enableMacSources(tester);
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final title = juliangTitle.copyWith(routes: [
      for (var i = 1; i <= 14; i++)
        CinemaRoute(name: 'route $i', episodes: [
          CinemaEpisode(name: '第1集', url: 'https://cdn$i.invalid/e1.mp4'),
          CinemaEpisode(name: '第2集', url: 'https://cdn$i.invalid/e2.mp4'),
        ]),
    ]);
    final probe = _Probe();
    addTearDown(() => probe.transport.dio.close(force: true));
    await mount(tester, {}, selectedSource: juliangSource, selectedTitle: title,
        autoBest: true, probe: probe, qualityMode: CinemaPlaybackQuality.fullHD);
    await tester.pump(const Duration(milliseconds: 140));
    const winner = 'https://cdn14.invalid/e1.mp4';
    for (final e in probe.requests.entries) {
      if (e.key != winner && !e.key.contains('cdn1.') && !e.key.contains('cdn2.')) {
        e.value.complete(androidLow);
      }
    }
    probe.requests[winner]?.complete(androidHD);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 260));
    expect(probe.calls, hasLength(14));
    expect(probe.calls.every((url) => url.endsWith('e1.mp4')), isTrue);
    expect(backends.single.opened!.uri, winner);
    expect(probe.tokens.every((token) => token.isCancelled), isTrue);
    await unmount(tester);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('Android HD race compares a close challenger after a strong sample', (tester) async {
    await enableMacSources(tester);
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final probe = _Probe();
    addTearDown(() => probe.transport.dio.close(force: true));
    await mount(tester, {}, selectedSource: juliangSource, selectedTitle: juliangTitle,
        autoBest: true, probe: probe, qualityMode: CinemaPlaybackQuality.fullHD);
    await waitForProbe(tester, probe);
    probe.requests.values.first.complete(androidHD);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    probe.requests.values.last.complete(const CinemaMediaProbeResult(
      ok: true, elapsedMs: 180, mediaQueueMs: 100, mbps: 26,
      sampleBytes: 262144, width: 1920, height: 1080,
      qualityEvidence: CinemaQualityEvidence.videoHeader,
    ));
    await tester.pumpAndSettle();
    expect(backends.single.opened!.uri, probe.requests.keys.last);
    await unmount(tester);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('Android HD race resumes the same episode on a better route and preserves the clock', (tester) async {
    await enableMacSources(tester);
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final history = CinemaHistory(title: juliangTitle, routeIndex: 0,
        episodeIndex: 1, positionSeconds: 83, durationSeconds: 900, updatedAt: DateTime.now());
    final probe = _Probe()..immediate = (url) => url.endsWith('/2.mp4') ? androidHD : androidLow;
    addTearDown(() => probe.transport.dio.close(force: true));
    await mount(tester, {}, selectedSource: juliangSource, selectedTitle: juliangTitle,
        variants: [fallbackTitle()], autoBest: true, probe: probe,
        resumeHistory: history, initialPosition: 83, initialEpisode: 1,
        qualityMode: CinemaPlaybackQuality.fullHD);
    await tester.pumpAndSettle();
    expect(backends.single.opened!.uri, endsWith('/2.mp4'));
    expect(backends.single.opened!.start, const Duration(seconds: 83));
    expect(probe.calls, isNot(contains('https://fixture.invalid/1.mp4')));
    await unmount(tester);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('Android HD race choosing a numbered episode leaves automatic selection on', (tester) async {
    await enableMacSources(tester);
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final probe = _Probe()..immediate = (url) =>
        url.endsWith('/2.mp4') || url.endsWith('/juliang.mp4') ? androidHD : androidLow;
    addTearDown(() => probe.transport.dio.close(force: true));
    await mount(tester, {}, selectedSource: juliangSource, selectedTitle: juliangTitle,
        variants: [fallbackTitle()], autoBest: true, probe: probe,
        renderToolbar: true, qualityMode: CinemaPlaybackQuality.fullHD);
    await tester.pumpAndSettle();
    expect(backends.single.opened!.uri, endsWith('/juliang.mp4'));
    await tester.tap(find.byTooltip('线路 / 选集').hitTestable());
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(OutlinedButton, '第2集').hitTestable().last);
    await tester.pumpAndSettle();
    expect(backends.last.opened!.uri, endsWith('/2.mp4'));
    await unmount(tester);
    debugDefaultTargetPlatformOverride = null;
  });

  for (final tv in [true, false]) {
    for (final transient in [true, false]) {
      testWidgets('Android HD parity TV=$tv verifies a provisional master, failed=$transient', (tester) async {
        await enableMacSources(tester);
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        NakuDevice.isTV = tv;
        addTearDown(() => NakuDevice.isTV = false);
        const master = 'https://fixture.invalid/late.m3u8';
        final title = juliangTitle.copyWith(routes: [
          juliangTitle.routes.first,
          const CinemaRoute(name: 'hls', episodes: [
            CinemaEpisode(name: '第1集', url: master),
          ]),
        ]);
        var reads = 0;
        final probe = _Probe()..immediate = (url) {
          if (url != master) return androidLow;
          if (++reads > 1) return androidHD;
          if (transient) {
            return const CinemaMediaProbeResult(ok: false, elapsedMs: 40, reason: 'HTTP 503');
          }
          return CinemaMediaProbeResult(
            ok: true, elapsedMs: 30, mbps: 30, width: 1152, height: 650,
            hlsVariants: [Uri.parse('https://fixture.invalid/first.m3u8')],
            qualityEvidence: CinemaQualityEvidence.videoHeader,
          );
        };
        addTearDown(() => probe.transport.dio.close(force: true));
        await mount(tester, {}, selectedTitle: title, selectedSource: juliangSource,
            autoBest: true, probe: probe, qualityMode: CinemaPlaybackQuality.fullHD);
        await tester.pumpAndSettle();
        expect(reads, 2);
        expect(backends.single.opened?.uri, master);
        await unmount(tester);
        debugDefaultTargetPlatformOverride = null;
      });
    }
    testWidgets('Android HD parity TV=$tv waits past a quick 650p while HD is being read', (tester) async {
      await enableMacSources(tester);
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      NakuDevice.isTV = tv;
      addTearDown(() => NakuDevice.isTV = false);
      final probe = _Probe();
      addTearDown(() => probe.transport.dio.close(force: true));
      await mount(tester, {}, selectedSource: juliangSource,
          selectedTitle: juliangTitle, autoBest: true, probe: probe,
          qualityMode: CinemaPlaybackQuality.fullHD);
      await waitForProbe(tester, probe);
      probe.requests.values.first.complete(const CinemaMediaProbeResult(
        ok: true, elapsedMs: 15, mbps: 50, width: 1152, height: 650,
        qualityEvidence: CinemaQualityEvidence.videoHeader,
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1850));
      expect(backends, isEmpty);
      probe.requests.values.last.complete(androidHD);
      await tester.pumpAndSettle();
      expect(backends.single.opened?.uri, probe.requests.keys.last);
      await unmount(tester);
      debugDefaultTargetPlatformOverride = null;
    });
    for (final scenario in ['low HLS variant', 'expired segment', 'outage']) {
      testWidgets('Android HD parity TV=$tv buffered HD recheck is bounded after $scenario', (tester) async {
        await enableMacSources(tester);
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        NakuDevice.isTV = tv;
        addTearDown(() => NakuDevice.isTV = false);
        final show = juliangTitle.copyWith(routes: [
          juliangTitle.routes.first,
          const CinemaRoute(name: 'hls', episodes: [
            CinemaEpisode(name: '第1集', url: 'https://fixture.invalid/adaptive.m3u8'),
          ]),
        ]);
        var now = Duration.zero;
        var rechecks = 0;
        const failure = CinemaMediaProbeResult(ok: false, elapsedMs: 400);
        final probe = _Probe()..immediate = (url) {
          if (!url.endsWith('.m3u8')) return androidLow;
          if (now == Duration.zero) {
            return scenario == 'low HLS variant'
                ? const CinemaMediaProbeResult(
                    ok: true, elapsedMs: 120, mbps: 16, bitrate: 3000000,
                    sampleBytes: 262144, width: 1156, height: 650,
                    qualityEvidence: CinemaQualityEvidence.videoHeader,
                    sampledRange: (start: 0, end: 2))
                : failure;
          }
          // Do not count regular monitoring after a successful handoff.
          if (backends.length > 1) return androidHD;
          rechecks++;
          if (scenario == 'outage') return failure;
          return CinemaMediaProbeResult(
            ok: true, elapsedMs: 140, mbps: 18, bitrate: 5000000,
            sampleBytes: 262144, width: 1920, height: 1080,
            qualityEvidence: CinemaQualityEvidence.videoHeader,
            sampledRange: (start: 0, end: scenario == 'expired segment' && rechecks == 1 ? 1.0 : 60.0),
          );
        };
        addTearDown(() => probe.transport.dio.close(force: true));
        await mount(tester, {'privateMode': false, 'autoPlay': true},
            selectedSource: juliangSource, selectedTitle: show,
            autoBest: true, probe: probe, backgroundClock: () => now,
            qualityMode: CinemaPlaybackQuality.fullHD);
        await tester.pumpAndSettle();
        final first = backends.single;
        expect(first.opened!.uri, endsWith('/juliang.mp4'));
        for (var i = 0; i < 46; i++) {
          final active = backends.last;
          now += const Duration(seconds: 1);
          active.reportBuffer(active.state.position + const Duration(seconds: 40));
          await active.seek(active.state.position + const Duration(seconds: 1));
          await tester.pump(const Duration(seconds: 1));
        }
        await tester.pumpAndSettle();
        expect(rechecks, scenario == 'low HLS variant' ? 1 : 2);
        if (scenario == 'outage') {
          expect(backends.single, same(first));
        } else {
          expect(backends, hasLength(2));
          expect(backends.last.opened!.uri, endsWith('/adaptive.m3u8'));
          expect(backends.last.opened!.start, first.state.position);
        }
        await unmount(tester);
        debugDefaultTargetPlatformOverride = null;
      });
    }
  }

  testWidgets('Android HD race starts a measured fallback then upgrades a late full raster once', (tester) async {
    await enableMacSources(tester);
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final probe = _Probe();
    addTearDown(() => probe.transport.dio.close(force: true));
    var now = Duration.zero;
    await mount(tester, {'privateMode':false, 'autoPlay':true}, selectedSource: juliangSource,
        selectedTitle: juliangTitle, autoBest: true, probe: probe,
        backgroundClock: () => now,
        qualityMode: CinemaPlaybackQuality.fullHD,
        playerFactory: (config) {
          final backend = _Backend(config);
          backends.add(backend);
          return _Player(backend);
        });
    await waitForProbe(tester, probe);
    probe.requests.values.first.complete(androidLow);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1700));
    await tester.pumpAndSettle();
    final current = backends.single;
    expect(current.opened!.uri, probe.requests.keys.first);
    probe.requests.values.last.complete(androidHD);
    for (var i = 0; i < 28; i++) {
      final active = backends.last;
      now += const Duration(seconds: 1);
      active.reportBuffer(active.state.position + const Duration(seconds: 40));
      await active.seek(active.state.position + const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
    }
    await tester.pumpAndSettle();
    expect(backends, hasLength(2));
    expect(backends.last.opened!.uri, probe.requests.keys.last);
    expect(backends.last.opened!.start, current.state.position);
    await unmount(tester);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('Android TV HD race gives line 14 a chance behind two hung routes', (tester) async {
    await enableMacSources(tester);
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final oldTV = NakuDevice.isTV;
    NakuDevice.isTV = true;
    addTearDown(() => NakuDevice.isTV = oldTV);
    final title = juliangTitle.copyWith(routes: [
      for (var i = 1; i <= 14; i++)
        CinemaRoute(name: 'route $i', episodes: [
          CinemaEpisode(name: '第1集', url: 'https://cdn$i.invalid/e1.mp4'),
          CinemaEpisode(name: '第2集', url: 'https://cdn$i.invalid/e2.mp4'),
        ]),
    ]);
    final probe = _Probe();
    addTearDown(() => probe.transport.dio.close(force: true));
    await mount(tester, {}, selectedSource: juliangSource, selectedTitle: title,
        autoBest: true, probe: probe, qualityMode: CinemaPlaybackQuality.fullHD);
    await tester.pump(const Duration(milliseconds: 140));
    const winner = 'https://cdn14.invalid/e1.mp4';
    for (final e in probe.requests.entries) {
      if (e.key != winner && !e.key.contains('cdn1.') && !e.key.contains('cdn2.')) {
        e.value.complete(androidLow);
      }
    }
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 30));
    probe.requests[winner]?.complete(androidHD);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 260));
    expect(backends, isEmpty); // One HD sample still has competition.
    await tester.pump(const Duration(milliseconds: 440));
    expect(probe.calls, hasLength(14));
    expect(probe.calls.every((url) => url.endsWith('e1.mp4')), isTrue);
    expect(backends.single.opened!.uri, winner);
    expect(probe.tokens.every((token) => token.isCancelled), isTrue);
    await unmount(tester);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a stalled variety clip switches to the same segment before retrying the stalled route', (tester) async {
    await enableMacSources(tester);
    final show=CinemaTitle(id:'s4',sourceId:_source.id,title:'旅行节目第四季',category:'大陆综艺',routes:const [
      CinemaRoute(name:'首选',episodes:[CinemaEpisode(name:'20261121第7期上纯享·辨方向',url:'https://fixture.invalid/stall.mp4')]),
      CinemaRoute(name:'备用',episodes:[
        CinemaEpisode(name:'20261121上纯享·猜地名',url:'https://fixture.invalid/wrong.mp4'),
        CinemaEpisode(name:'20261121上纯享·辨方向',url:'https://fixture.invalid/right.mp4')]),
    ]);
    final probe=_Probe()..immediate=(url)=>CinemaMediaProbeResult(ok:true,elapsedMs:10,mbps:url.contains('stall')?80:40,width:1920,height:1080);
    addTearDown(()=>probe.transport.dio.close(force:true));
    await mount(tester,{},selectedTitle:show,autoBest:true,probe:probe,stallFirst:true,
      measuredQuality:const CinemaMediaProbeResult(ok:true,elapsedMs:10,mbps:80,width:1920,height:1080));
    await tester.pump(const Duration(milliseconds:300));
    expect(backends.single.opened?.uri,endsWith('/stall.mp4'));
    await tester.pump(const Duration(seconds:12));
    for(var i=0;i<15 && backends.length<2;i++){await tester.pump(const Duration(milliseconds:150));}
    expect(backends.map((b)=>b.opened?.uri),['https://fixture.invalid/stall.mp4','https://fixture.invalid/right.mp4']);
    expect(probe.calls.any((url)=>url.endsWith('wrong.mp4')),false);
    await unmount(tester);
    debugDefaultTargetPlatformOverride=null;
  });
  testWidgets('Mac compares every known line on entry and starts the fastest', (
    tester,
  ) async {
    await enableMacSources(tester);
    final probe = _Probe();
    addTearDown(() => probe.transport.dio.close(force: true));
    await mount(
      tester,
      {},
      autoBest: null,
      probe: probe,
      selectedSource: juliangSource,
      selectedTitle: juliangTitle,
    );
    await waitForProbe(tester, probe);
    expect(
      probe.calls,
      containsAll([
        'https://fixture.invalid/juliang.mp4',
        'https://fixture.invalid/juliang-backup.mp4',
      ]),
    );
    probe.complete();
    await tester.pumpAndSettle();
    expect(
      backends.first.opened!.uri,
      'https://fixture.invalid/juliang-backup.mp4',
    );
    await unmount(tester);
    debugDefaultTargetPlatformOverride = null;
  });
  testWidgets(
    'ordinary playback starts while original discovery is slow and keeps playing when a match arrives',
    (tester) async {
      await enableMacSources(tester);
      final replies = Completer<Object?>();
      final search = CinemaOriginalSearch(
        identity: (_) async => [],
        get: (_) => replies.future,
      );
      final selected = CinemaTitle(
        id: 'film',
        sourceId: store.enabledSources.first.id,
        title: 'Quiet River',
        year: '2025',
        category: '电影',
        routes: const [
          CinemaRoute(
            name: '正片',
            episodes: [
              CinemaEpisode(name: '正片', url: 'https://a.invalid/ordinary.mp4'),
            ],
          ),
        ],
      );
      final engine = _OriginalFixture();
      await mount(
        tester,
        {},
        selectedTitle: selected,
        selectedSource: store.enabledSources.first,
        autoBest: true,
        originalSearch: search,
        originalEngine: engine,
        stallFirst: true,
        playerFactory: (c) {
          final b = _Backend(c, videoWidth: 3840, videoHeight: 2160);
          backends.add(b);
          return _Player(b);
        },
      );
      await tester.pump(const Duration(milliseconds: 400));
      expect(backends.single.opened?.uri, 'https://a.invalid/ordinary.mp4');
      expect(engine.attempts, isEmpty);
      replies.complete({
        'hits': [],
        'torrents': [
          {
            'name': 'Quiet.River.2025.2160p.WEB',
            'seeders': 2,
            'size_bytes': 20000,
            'infohash': 'a' * 40,
          },
        ],
      });
      await tester.pumpAndSettle();
      expect(engine.attempts, isEmpty);
      expect(backends.single.opened!.uri, 'https://a.invalid/ordinary.mp4');
      await unmount(tester);
      debugDefaultTargetPlatformOverride = null;
    },
  );
  for (final manual in [false, true]) {
    testWidgets(
      'ordinary startup keeps the original as a separate option, manual=$manual',
      (tester) async {
        await enableMacSources(tester);
        const edition = OriginalEdition(
          hash: 'available',
          name: 'Online Original',
          size: 100,
          seeds: 1,
          pack: false,
          magnet: '',
        );
        final matches = OriginalMatches(
          OriginalWork(
            names: ['Series'],
            years: {'2023'},
            season: 1,
            episode: 1,
          ),
          [edition],
        );
        final engine = _OriginalFixture();
        await mount(
          tester,
          {},
          autoBest: true,
          manualRouteSelection: manual,
          originalSearch: _OriginalIndexFixture(matches),
          originalEngine: engine,
          playerFactory: (c) {
            final b = _Backend(c, videoWidth: 3840, videoHeight: 2160);
            backends.add(b);
            return _Player(b);
          },
        );
        await tester.pumpAndSettle();
        expect(engine.attempts, isEmpty);
        expect(
          backends.first.opened!.uri,
          startsWith('https://fixture.invalid/'),
        );
        await unmount(tester);
        debugDefaultTargetPlatformOverride = null;
      },
    );
    testWidgets('Original opening failure respects manual choice: $manual', (
      tester,
    ) async {
      await enableMacSources(tester);
      const first = OriginalEdition(
        hash: 'first',
        name: 'First',
        size: 10,
        seeds: 2,
        pack: false,
        magnet: '',
      );
      const second = OriginalEdition(
        hash: 'second',
        name: 'Second',
        size: 12,
        seeds: 1,
        pack: false,
        magnet: '',
      );
      final matches = OriginalMatches(
        OriginalWork(names: ['Series'], years: {'2023'}, season: 1, episode: 1),
        [first, second],
      );
      final engine = _OriginalFixture(failAll: manual);
      await mount(
        tester,
        {},
        autoBest: true,
        manualRouteSelection: manual,
        initialOriginal: (matches: matches, edition: first),
        probe: fullHDProbe(),
        originalEngine: engine,
        originalSearch: _OriginalIndexFixture(matches),
        playerFactory: (c) {
          final b = _Backend(
            c,
            videoWidth: manual ? 1920 : 3840,
            videoHeight: manual ? 1080 : 2160,
          );
          backends.add(b);
          return _Player(b);
        },
      );
      await tester.pumpAndSettle();
      expect(engine.attempts, ['first', 'second']);
      if (manual) {
        expect(
          backends.last.opened!.uri,
          _title.routes.first.episodes.first.url,
        );
      } else {
        expect(backends.last.opened!.uri, 'http://127.0.0.1:7777/video');
      }
      await unmount(tester);
      expect(engine.released, manual ? isEmpty : ['second']);
      debugDefaultTargetPlatformOverride = null;
    });
  }
  for (final adopted in [true, false]) {
    testWidgets('TV Mini Quark keeps pending film through route transition, adopted=$adopted', (tester) async {
      final index = _PairedIndex('cold');
      final search = CinemaOriginalSearch(identity: (_) async => [], get: (_) async => null);
      const movie = CinemaTitle(id: 'film', sourceId: 'provider', title: 'Coastal Lights',
          category: '电影', year: '2024');
      final lookup = search.findForMini(movie, '正片', index);
      void detail() {}
      lookup.addListener(detail);
      await tester.pump();
      expect(lookup.cloudBusy, isTrue);
      expect(lookup.samePendingTVMovie('正片', 'HD'), isTrue);
      expect(lookup.samePendingTVMovie('正片', '第3集'), isFalse);
      lookup.handoffTVCloud();
      lookup.removeListener(detail);
      lookup.stopUnusedCloudWork();
      await tester.pump(const Duration(seconds: 1));
      expect(lookup.cloudBusy, isTrue);
      if (adopted) {
        lookup.attachTVCloud(index);
        final ready = lookup.firstTVCloud(skip: Completer<void>().future);
        index.release.complete();
        await tester.pump();
        expect((await ready)?.edition.online?.miniTicket, isNotNull);
      } else {
        await tester.pump(const Duration(seconds: 4));
        expect(lookup.cloudBusy, isFalse);
        index.release.complete();
        await tester.pump();
        expect(lookup.tvCloudSelection, isNull);
      }
      expect(index.coordinates, [null]);
      lookup.dispose();
    });
  }
  const yiYiRegularUrl = 'https://fixture.invalid/yi-yi.mp4';
  const yiYi = CinemaTitle(
    id: '1292434',
    sourceId: 'fixture',
    title: '一一',
    year: '2000',
    category: '电影',
    doubanId: '1292434',
    imdbId: 'tt0244316',
    routes: [
      CinemaRoute(name: 'mp4', episodes: [
        CinemaEpisode(name: '正片', url: yiYiRegularUrl),
      ]),
    ],
  );
  Future<Finder> showYiYiOriginal(WidgetTester tester) async {
    expect(find.byType(CinemaTVControlSurface), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'TV sources');
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.text('播放线路'), findsOneWidget);
    final originals = find.widgetWithText(ExpansionTile, '原画');
    await tester.tap(find.descendant(of: originals, matching: find.text('原画')));
    await tester.pumpAndSettle();
    final edition = find.descendant(
      of: originals,
      matching: find.widgetWithText(ListTile, '夸克 · 9.0 GB'),
    );
    expect(edition, findsOneWidget);
    await tester.ensureVisible(edition);
    await tester.pumpAndSettle();
    return edition;
  }

  for (final manual in [false, true]) {
    testWidgets('TV Mini next episode keeps a rendered original, manual=$manual',
        (tester) async {
      final wasTV = NakuDevice.isTV;
      NakuDevice.isTV = true;
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final mini = _PairedMini('next-retry');
      addTearDown(() {
        debugDefaultTargetPlatformOverride = null;
        NakuDevice.isTV = wasTV;
        mini.dispose();
      });
      final engine = _OriginalFixture();
      final search = CinemaOriginalSearch(identity: (_) async => [], get: (_) async => null);
      await mount(tester, {'autoPlay': true}, autoBest: !manual,
        viewport: const Size(1280, 720),
        initialEpisode: 0,
        selectedTitle: CinemaTitle(
          id: _title.id, sourceId: _title.sourceId, routes: _title.routes,
          title: 'Coastal Lights 第一季', category: '欧美剧', year: '2024',
        ),
        miniClient: mini, originalSearch: search, originalEngine: engine,
        probe: fullHDProbe(),
        playerFactory: (config) {
          final uhd = !manual || backends.isNotEmpty;
          final backend = _Backend(config, videoWidth: uhd ? 3840 : 1920,
              videoHeight: uhd ? 2160 : 1080);
          backends.add(backend);
          return _Player(backend);
        },
      );
      await tester.pumpAndSettle();
      if (manual) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump();
        expect(FocusManager.instance.primaryFocus?.debugLabel, 'TV episodes');
        final file = await showYiYiOriginal(tester);
        await tester.tap(file);
        await tester.pumpAndSettle();
      }
      expect(mini.opened, [1]);
      expect(backends.last.opened?.uri, 'http://127.0.0.1:9812/drive.mp4');
      await tester.sendKeyEvent(LogicalKeyboardKey.mediaTrackNext);
      for (int i = 0; i < 50; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await unmount(tester);
      debugDefaultTargetPlatformOverride = null;
      expect(mini.index.coordinates, [1, 2, 2]);
      expect(mini.opened, [1, 2]);
      expect(mini.requests.last.position, Duration.zero);
      expect(engine.attempts, isEmpty);
      expect(backends.last.opened?.uri, 'http://127.0.0.1:9812/drive.mp4');
    });
  }

  for (final output in ['remux', 'direct', 'hevc', 'hd']) {
    final forced = output == 'hevc' || output == 'hd';
    for (final action in [
      'clock-reset',
      if (!forced) ...[
        'failed', 'expired', 'far', 'near', 'superseded', 'cancel', 'first-frame-failed',
        'hd-only', 'paused', 'late-renew',
      ],
      if (output == 'direct') ...['3901', 'caption-resume'],
    ]) {
      testWidgets('TV Mini timeline Yi Yi $output $action', (tester) async {
        final wasTV = NakuDevice.isTV;
        NakuDevice.isTV = true;
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        final mini = _PairedMini('seek-$action')..timelineMode = output;
        final refresh = action == 'expired' || action == 'late-renew';
        mini.index.includeOtherEditionOnRefresh = refresh;
        const channel = MethodChannel('test/tv-mini-timeline');
        final events = StreamController<dynamic>.broadcast();
        final calls = <MethodCall>[];
        Iterable<Map> native(String method) => calls
            .where((call) => call.method == method)
            .map((call) => call.arguments as Map);
        messenger.setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          if (call.method == 'captionProbe' && action == 'caption-resume') {
            final sequence = native('captionProbe').length;
            if (sequence == 1) return null;
            return {'score': 92, 'bilingual': true, 'top': .86, 'fingerprint': sequence};
          }
          if (call.method == 'pause' || call.method == 'play') {
            events.add({'id': call.arguments['id'], 'playing': call.method == 'play'});
          }
          return null;
        });
        addTearDown(() async {
          NakuDevice.isTV = wasTV;
          debugDefaultTargetPlatformOverride = null;
          messenger.setMockMethodCallHandler(channel, null);
          await events.close();
          mini.dispose();
        });

        const resume = Duration(minutes: 37, seconds: 17);
        const far = Duration(hours: 1, minutes: 45);
        const latest = Duration(hours: 2, minutes: 20);
        const length = Duration(minutes: 173);
        final window = output != 'direct';
        if (forced) {
          await tester.runAsync(() => store.setExtra('miniPlaybackMode', output));
        }
        final probe = fullHDProbe();
        final players = <CinemaTVNativePlayer>[];
        Future<void> pump([int count = 6]) async {
          for (var i = 0; i < count; i++) {
            await tester.runAsync(() => Future<void>.delayed(Duration.zero));
            await tester.pump(const Duration(milliseconds: 50));
          }
        }

        CinemaTVTimeline timeline() =>
            tester.widget<CinemaTVTimeline>(find.byType(CinemaTVTimeline));
        Future<void> frame(
          Duration target, {
          bool regular = false,
          bool zeroFrame = false,
          bool playing = true,
        }) async {
          final open = native('open').last;
          final serverWindow = !regular && mini.timelineMode != 'direct';
          final local = serverWindow ? Duration.zero : target;
          if (!regular) {
            expect(open['url'], contains('/${target.inSeconds}/'));
            expect(open['positionMs'], local.inMilliseconds);
            expect(open['play'], playing);
            // Media3 can report zero while opening, before the first frame.
            events.add({'id': open['id'], 'positionMs': 0, 'buffering': true});
            await tester.pump();
          }
          events.add({
            'id': open['id'],
            'width': regular || output == 'hd' ? 1920 : 3840,
            'height': regular || output == 'hd' ? 1080 : 2160,
            'durationMs': serverWindow ? 30000 : length.inMilliseconds,
            'positionMs': zeroFrame ? 0 : local.inMilliseconds,
            'bufferMs': zeroFrame ? 0 : local.inMilliseconds + 20000,
            'firstFrame': true,
            'buffering': false,
            'playing': playing,
          });
          await pump();
          expect(players.last.state.playing, playing);
          if (!zeroFrame) {
            expect(timeline().position, target);
            expect(timeline().duration, length);
          }
        }

        await mount(
          tester,
          {'autoPlay': true},
          viewport: const Size(1280, 720),
          autoBest: false,
          selectedTitle: yiYi,
          miniClient: mini,
          originalEngine: _OriginalFixture(),
          originalSearch: CinemaOriginalSearch(
            identity: (_) async => [],
            get: (_) async => null,
          ),
          probe: probe,
          playerFactory: (config) {
            final player = CinemaTVNativePlayer(
              configuration: config,
              channel: channel,
              events: events.stream,
            );
            players.add(player);
            return player;
          },
          originalFrameSignal: (p) =>
              (p as CinemaTVNativePlayer).waitUntilFirstFrameRendered,
        );
        await pump();
        expect(native('open').single['url'], yiYiRegularUrl);
        await frame(resume, regular: true);
        final edition = await showYiYiOriginal(tester);
        final before = probe.calls.toList();
        if (action == 'clock-reset') mini.prepareGate = Completer<void>();
        await tester.tap(edition);
        if (action == 'clock-reset') {
          await pump();
          expect(mini.requests.single.position, resume);
          events.add({'id': players.single.id, 'positionMs': 0, 'buffering': true});
          await tester.pump();
          mini.prepareGate!.complete();
        }
        await pump(12);
        expect(mini.requests.single.position, resume);
        expect(native('open'), hasLength(2));
        await frame(resume, zeroFrame: action == '3901');
        final active = players.last;
        if (action == 'caption-resume') {
          final ext = cinemaExternalSubtitleState(active);
          ext.select('1\n00:37:17,000 --> 00:37:28,000\n自动字幕\n', 'auto.srt', 'auto', 0);
          ext.origin = 'automatic';
          // Position advances independently of the startup stopwatch after a
          // direct handoff. A busy surface at first must not disable later cues.
          for (final sec in [1, 2, 3]) {
            events.add({'id': active.id, 'playing': true,
              'positionMs': resume.inMilliseconds + 1000 * sec});
            await pump(2);
          }
          expect(native('captionProbe'), hasLength(3));
          expect(active.frameCaptions.hidden, isTrue);
          expect(native('captionMask').last['hidden'], isTrue);
        } else if (action == '3901') {
          // Media3 can advance through the opening seconds before it decides
          // the direct file is unseekable and asks for a server window.
          await tester.pump(const Duration(milliseconds: 1300));
          events.add({'id': active.id, 'positionMs': 1600, 'playing': true});
          await tester.pump();
          mini.timelineMode = 'remux';
          events.add({'id': active.id, 'error': '原画无法定位到指定进度（3901）'});
          await pump(12);
          expect(mini.requests.map((r) => r.position), [resume, resume]);
          expect(native('open'), hasLength(3));
          await frame(resume);
        } else if (action != 'clock-reset') {
          if (action == 'paused') {
            await active.pause();
            await pump();
            expect(active.state.playing, isFalse);
          }
          final bar = timeline();
          const near = Duration(minutes: 37, seconds: 27);
          final cancel = action == 'cancel';
          final superseded = action == 'superseded';
          final local = action == 'near' || cancel;
          if (superseded || cancel) mini.prepareGate = Completer<void>();
          // Skip the long key repeat, then use the TV's actual final step and OK.
          bar.focusNode.requestFocus();
          await tester.pump();
          if (action != 'near') {
            bar.preview.preview(resume, length, (far - resume).inSeconds - 10);
          }
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
          await tester.pump();
          expect(bar.preview.target, action == 'near' ? near : far);
          expect(mini.requests, hasLength(1));
          await tester.sendKeyEvent(LogicalKeyboardKey.select);
          await pump(12);
          if (action == 'late-renew') {
            await tester.pump(const Duration(seconds: 9));
            expect(players.last, same(active));
            expect(mini.closedWindows, isNot(contains(resume)));
            await tester.pump(const Duration(seconds: 3));
            await pump(15);
          }
          if (superseded || cancel) {
            expect(mini.requests.last.position, far);
            final token = mini.prepareToken!;
            final gate = mini.prepareGate!;
            expect(token.isCancelled, isFalse);
            mini.prepareGate = null;
            bar.onCommit(cancel ? near : latest);
            await pump(12);
            expect(token.isCancelled, isTrue);
            gate.complete();
            await pump();
            expect(mini.closedWindows, contains(far));
          }
          expect(mini.requests.map((r) => r.position), [
            resume,
            if (action != 'near') far,
            if (refresh) far,
            if (superseded) latest,
          ]);
          if (refresh) {
            expect(mini.requests.map((r) => r.ticket), [
              'opaque-1', 'opaque-1', 'opaque-2',
            ]);
          }
          if (local || action == 'failed' || action == 'hd-only') {
            expect(native('open'), hasLength(2));
            expect(players.last, same(active));
            expect(mini.closedWindows, isNot(contains(resume)));
            for (final method in ['stop', 'dispose']) {
              expect(native(method).where((m) => m['id'] == active.id), isEmpty);
            }
            expect(active.state.playing, isTrue);
            if (local) {
              final ms = (window ? near - resume : near).inMilliseconds;
              expect(native('seek').last['positionMs'], ms);
              events.add({'id': active.id, 'positionMs': ms});
              await pump();
            }
            expect(timeline().position, local ? near : resume);
          } else {
            expect(native('open'), hasLength(3));
            expect(mini.closedWindows, isNot(contains(resume)));
            if (action == 'first-frame-failed') {
              final attempt = native('open').last;
              expect(attempt['url'], contains('/${far.inSeconds}/'));
              events.add({'id': attempt['id'], 'positionMs': 0, 'buffering': true});
              await tester.pump();
              events.add({'id': attempt['id'], 'error': '原画无法定位到指定进度（3901）'});
              await pump(12);
              expect(mini.requests, hasLength(2));
              expect(native('open'), hasLength(4));
              expect(native('open').last['url'], native('open').elementAt(1)['url']);
              await frame(resume);
              expect(mini.closedWindows, [far]);
            } else {
              await frame(superseded ? latest : far, playing: action != 'paused');
              expect(mini.closedWindows, contains(resume));
            }
          }
        }
        expect(probe.calls, before, reason: 'must not retest the HD route');
        expect(mini.requests.map((r) => r.hash).toSet(), hasLength(1));
        expect(mini.outputModes, everyElement(forced ? output : 'remux'));
        await unmount(tester);
        debugDefaultTargetPlatformOverride = null;
      });
    }
  }

  for (final mode in [
    'paired', 'renew', 'reordered', 'expired', 'denied', 'cancel', 'advancing', 'window-advancing',
    'alternate', 'late-renew', 'panel-late-sibling', 'cancel-late-sibling',
    'read-closed', 'read-twice', 'read-host-exhausted', 'expired-missing',
  ]) {
    testWidgets('TV Mini manual source picker switches Yi Yi: $mode', (tester) async {
      final wasTV = NakuDevice.isTV;
      NakuDevice.isTV = true;
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final cancelWaiting = mode == 'cancel-late-sibling';
      final mini = _PairedMini(switch (mode) {
        'reordered' => 'renew',
        'cancel-late-sibling' => 'panel-late-sibling',
        _ => mode,
      });
      mini.index.includeOtherEditionOnRefresh = mode == 'reordered' || mode == 'late-renew';
      final window = mode == 'window-advancing';
      if (window) mini.timelineMode = 'hevc';
      if (mode == 'cancel' || mode == 'advancing' || window) mini.prepareGate = Completer<void>();
      addTearDown(() {
        NakuDevice.isTV = wasTV;
        debugDefaultTargetPlatformOverride = null;
        mini.dispose();
      });
      final probe = fullHDProbe();
      final engine = _OriginalFixture();
      final search = CinemaOriginalSearch(
        identity: (_) async => [],
        get: (_) async => null,
      );
      await mount(
        tester,
        {'autoPlay': true},
        viewport: const Size(1280, 720),
        autoBest: false,
        selectedTitle: yiYi,
        miniClient: mini,
        originalEngine: engine,
        originalSearch: search,
        probe: probe,
        playerFactory: (config) {
          final backend = _Backend(
            config,
            videoWidth: backends.isEmpty ? 1920 : 3840,
            videoHeight: backends.isEmpty ? 1080 : 2160,
          );
          backends.add(backend);
          return _Player(backend);
        },
      );
      await tester.pumpAndSettle();
      final regular = backends.single;
      final media = regular.opened!;
      expect(media.uri, yiYiRegularUrl);
      expect(regular.state.playing, isTrue);
      expect(mini.requests, isEmpty);
      const position = Duration(seconds: 137);
      await regular.seek(position);
      await tester.pump();

      final edition = await showYiYiOriginal(tester);
      final before = probe.calls.toList();
      await tester.tap(edition);
      const advanced = Duration(seconds: 141);
      if (mode == 'advancing' || window) {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(regular.disposed, isFalse);
        await tester.tap(edition);
        await tester.pump();
        expect(mini.requests, hasLength(1));
        expect(regular.state.playing, isTrue);
        await regular.seek(advanced);
        await tester.pump();
        mini.prepareGate!.complete();
      }
      if (mode == 'cancel') {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(mini.prepareToken?.isCancelled, isFalse);
        expect(find.text('播放线路'), findsOneWidget);
        expect(regular.disposed, isFalse);
        expect(regular.state.playing, isTrue);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(mini.prepareToken?.isCancelled, isTrue);
        mini.prepareGate!.complete();
      }
      for (var tick = 0; tick < 50; tick++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      final renewed = mode == 'renew' || mode == 'reordered' ||
          mode == 'expired' || mode == 'late-renew';
      if (mode == 'late-renew' || mode == 'panel-late-sibling' || cancelWaiting) {
        expect(backends.single, same(regular));
        expect(regular.disposed, isFalse);
        if (cancelWaiting) {
          expect(find.text('播放线路'), findsOneWidget);
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pump();
        }
        for (var i = 0; i < 100; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
      }
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
      expect(mini.index.coordinates, renewed || mode == 'expired-missing' ? [null, null] : [null]);
      if (mode.startsWith('read-')) expect(mini.quickStarts, everyElement(true));
      expect(mini.requests.map((r) => r.ticket), [
        if (mode == 'panel-late-sibling' || cancelWaiting) 'first-ticket',
        if (!cancelWaiting) 'opaque-1',
        if (window || mode == 'read-closed' || mode == 'read-twice') 'opaque-1',
        if (renewed) 'opaque-2',
        if (mode == 'alternate') 'other-ticket',
      ]);
      expect(mini.requests.map((r) => r.hash).toSet(), hasLength(mode == 'alternate' || mode == 'panel-late-sibling' ? 2 : 1));
      expect(mini.requests.map((r) => r.position),
          window ? orderedEquals([position, advanced]) : everyElement(position));
      expect(mini.lastSelection?.matches.work.imdbId, 'tt0244316');
      expect(engine.attempts, isEmpty);
      expect(probe.calls, before, reason: 'never re-probe the playing HD route');
      final resume = mode == 'advancing' || window ? advanced : position;
      if (window || mode == 'read-closed' || ['paired', 'renew', 'reordered', 'advancing', 'alternate', 'late-renew', 'panel-late-sibling'].contains(mode)) {
        expect(find.text('播放线路'), findsNothing);
        expect(backends, hasLength(2));
        expect(regular.disposed, isTrue);
        expect(backends.last.opened?.uri, window
            ? 'http://127.0.0.1:9812/141/index.m3u8'
            : 'http://127.0.0.1:9812/drive.mp4');
        if (window) expect(mini.closedWindows, [position]);
        expect(backends.last.opened?.start, resume);
      } else {
        expect(find.text('播放线路'), mode == 'cancel' || cancelWaiting ? findsNothing : findsOneWidget);
        expect(backends.single, same(regular));
        expect(regular.disposed, isFalse);
        expect(regular.opened, same(media));
      }
      expect(backends.last.state.playing, isTrue);
      expect(backends.last.state.position, resume);
      await unmount(tester);
      debugDefaultTargetPlatformOverride = null;
    });
  }

  for (final scenario in [
    'discovery', 'handoff-transient', 'late', 'late-sibling', 'reading-sibling-open',
    'idle-sibling-open', 'missing', 'denied', 'skip', 'late-renew', 'bounded-retry',
  ]) {
    testWidgets('TV Mini default watch from detail: $scenario', (tester) async {
      final wasTV = NakuDevice.isTV;
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      NakuDevice.isTV = true;
      final mini = _PairedMini(scenario);
      addTearDown(() {
        debugDefaultTargetPlatformOverride = null;
        NakuDevice.isTV = wasTV;
        mini.dispose();
      });
      final search = CinemaOriginalSearch(identity: (_) async => [], get: (_) async => null);
      const movie = CinemaTitle(
        id: 'feature', sourceId: 'fixture', title: 'Coastal Lights',
        category: '电影', year: '2024', imdbId: 'tt1234567',
        routes: [CinemaRoute(name: 'mp4', episodes: [
          CinemaEpisode(name: '正片', url: 'https://fixture.invalid/1.mp4'),
        ])],
      );
      final lookup = search.findForMini(movie, '正片', mini.index);
      await tester.pump();
      lookup.handoffTVCloud();
      lookup.stopUnusedCloudWork();
      final fallback = const {
        'idle-sibling-open', 'denied', 'missing', 'skip', 'bounded-retry',
      }.contains(scenario);
      final reserve = fullHDProbe();
      if (scenario == 'bounded-retry' || scenario == 'skip') {
        reserve.immediate = (_) => CinemaMediaProbeResult(
          ok: true, elapsedMs: 20, mbps: 20, width: 1920, height: 1080,
          qualityEvidence: CinemaQualityEvidence.videoHeader,
          sampledAt: monotonic.clock.now(),
        );
      }
      await mount(tester, {}, autoBest: true, selectedTitle: movie,
        qualityMode: CinemaPlaybackQuality.fullHD, miniClient: mini,
        initialOriginalLookup: lookup, originalSearch: search,
        originalEngine: _OriginalFixture(), probe: reserve,
        playerFactory: (config) {
          final backend = _Backend(config, videoWidth: fallback ? 1920 : 3840,
              videoHeight: fallback ? 1080 : 2160);
          backends.add(backend);
          return _Player(backend);
        });
      final ticks = scenario == 'bounded-retry' ? 280 : 145;
      for (var i = 0; i < ticks; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        if (i == 29 && scenario == 'discovery') mini.pairTV();
        if (i == 4 && scenario == 'skip') {
          await tester.tap(find.text('优先 1080p'));
        }
        if (i == 119 && (scenario == 'late' || scenario == 'skip')) {
          mini.index.release.complete();
        }
        if (scenario == 'bounded-retry' && (i == 100 || i == 140 || i == 245)) {
          expect(backends, isEmpty); // Refresh never takes priority from Mini.
          expect(reserve.calls, hasLength(i == 100 ? 1 : i == 140 ? 2 : 3));
        }
        if (i == 140 && scenario == 'skip') expect(reserve.calls, hasLength(1));
        if (i == 265 && scenario == 'bounded-retry') mini.index.release.complete();
      }
      final opened = backends.map((b) => b.opened?.uri).toList();
      await unmount(tester);
      debugDefaultTargetPlatformOverride = null;
      expect(opened, [fallback ? 'https://fixture.invalid/1.mp4'
          : 'http://127.0.0.1:9812/drive.mp4']);
      final retry = const {'handoff-transient', 'late-renew', 'bounded-retry'}.contains(scenario);
      expect(mini.index.coordinates, retry ? [null, null] : [null]);
      if (scenario == 'late-renew') {
        expect(mini.requests.map((r) => r.ticket), ['opaque-1', 'opaque-2']);
      }
      if (scenario == 'bounded-retry') expect(mini.requests, isEmpty);
      if (scenario.endsWith('sibling') || scenario.endsWith('sibling-open')) {
        expect(mini.requests, hasLength(2));
        expect(mini.requests.map((r) => r.hash).toSet(), hasLength(2));
      }
      if (scenario.endsWith('-sibling-open')) {
        expect(mini.requests.map((r) => r.ticket), ['opaque-1', 'other-ticket']);
      }
      if (scenario == 'denied') expect(mini.requests, hasLength(1));
      if (scenario == 'skip' || scenario == 'missing') expect(mini.requests, isEmpty);
    });
  }

  for (final mode in ['converted', 'socket', 'offline', 'output', 'broken', 'below',
      'late-second', 'detail-error', 'handoff-transient', 'catalogue-4k', 'catalogue-false']) {
    testWidgets('TV Mini film keeps source and output separate: $mode', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final wasTV = NakuDevice.isTV;
      NakuDevice.isTV = true;
      final mini = _PairedMini(mode);
      addTearDown(() {
        NakuDevice.isTV = wasTV;
        mini.dispose();
        debugDefaultTargetPlatformOverride = null;
      });
      final engine = _OriginalFixture();
      final catalogue = mode.startsWith('catalogue');
      final movie = CinemaTitle(
        id: '1292434', sourceId: 'fixture', title: '一一',
        year: '2000', category: '电影', doubanId: '1292434', imdbId: 'tt0244316',
        routes: [
          const CinemaRoute(name: 'mp4', episodes: [
            CinemaEpisode(name: '正片', url: 'https://fixture.invalid/1.mp4'),
          ]),
          if (catalogue) const CinemaRoute(name: '4K', episodes: [
            CinemaEpisode(name: '正片', url: 'https://fixture.invalid/uhd.mp4'),
          ]),
        ],
      );
      final hd = {'converted', 'below', 'offline', 'broken', 'catalogue-false'}.contains(mode);
      final probe = fullHDProbe();
      final sampled = <String>[];
      if (catalogue) {
        probe.transport.dio.interceptors.add(InterceptorsWrapper(onRequest: (req, handler) {
          sampled.add(req.uri.path);
          final body = <int>[
            ...metadataMp4(width: hd ? 1920 : 3840, height: hd ? 1080 : 2160, codec: 'hvc1'),
            ...Uint8List(300000),
          ];
          handler.resolve(Response<ResponseBody>(
            data: ResponseBody.fromBytes(body, 200), requestOptions: req,
            statusCode: 200, headers: Headers.fromMap({
              'content-type': ['video/mp4'], 'content-length': ['${body.length}'],
            }),
          ));
        }));
      }
      final search = CinemaOriginalSearch(identity: (_) async => [], get: (_) async => null);
      final handoff = search.findForMini(movie, '正片', mini.index);
      await tester.pump();
      if (mode == 'detail-error') {
        expect(handoff.cloudErrors, isNotEmpty);
      } else if (mode == 'handoff-transient') {
        expect(handoff.cloudBusy, isTrue);
      } else if (!catalogue) {
        expect(handoff.tvCloudSelection, isNotNull);
      }
      await mount(tester, {}, autoBest: true, selectedTitle: movie,
        qualityMode: CinemaPlaybackQuality.ultraHD, miniClient: mini,
        originalEngine: engine, initialOriginalLookup: handoff,
        initialOriginal: handoff.tvCloudSelection, originalSearch: search,
        probe: probe, playerFactory: (config) {
          final backend = _Backend(config, videoWidth: hd ? 1920 : 3840, videoHeight: hd ? 1080 : 2160);
          backends.add(backend);
          return _Player(backend);
        });
      for (int i = 0; i < 65; i++) {
        // The media probe inspects the actual MP4 header on another isolate.
        if (catalogue && backends.isEmpty) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 8)));
        }
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(mini.index.coordinates, everyElement(isNull));
      expect(engine.attempts, isEmpty);
      final fallback = {'offline', 'broken', 'below', 'catalogue-false'}.contains(mode);
      if (catalogue) {
        expect(sampled, contains('/uhd.mp4'));
        expect(mini.opened, isEmpty);
      }
      expect(backends.last.opened?.uri, fallback
          ? 'https://fixture.invalid/1.mp4'
          : catalogue ? 'https://fixture.invalid/uhd.mp4' : 'http://127.0.0.1:9812/drive.mp4');
      if (mode == 'converted' || mode == 'output') {
        final last = mini.lastSelection!;
        expect(engine.measured(last.matches, last.edition), isNull);
        expect(engine.preferred(last.matches), isNotNull);
      }
      if (mode == 'late-second') {
        expect(mini.index.coordinates, [null]);
        expect(mini.opened, [null, null]);
        expect(backends, hasLength(1));
      }
      if (mode == 'detail-error' || mode == 'handoff-transient') {
        expect(mini.index.coordinates, [null, null]);
        expect(mini.opened, [null]);
      }
      if (mode == 'socket' || mode == 'offline') {
        expect(mini.index.coordinates, [null, null]);
        expect(mini.opened, [null, null]);
      }
      if (mode == 'output') expect(mini.outputModes.last, 'hevc');
      if (mode == 'broken') {
        expect(mini.outputModes.last, 'hd');
        expect(mini.outputModes.length, lessThanOrEqualTo(3));
      }
      await unmount(tester);
      debugDefaultTargetPlatformOverride = null;
    });
  }
  for (final scenario in ['paired','manual','missing','denied','skip','cold','late','local',
    'discovery','chip-discovery','chip-discoverySkip','chip-renew','chip-expired','chip-paired','chip-missing','chip-denied','chip-skip','chip-cold']) {
    final chip = scenario.startsWith('chip-');
    final mode = scenario.replaceFirst('chip-', '');
    testWidgets('TV Mini Quark starts exact episode or preserves HD when $scenario',(tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final wasTV = NakuDevice.isTV;
      NakuDevice.isTV=true;
      final mini=_PairedMini(mode);
      addTearDown(() {NakuDevice.isTV=wasTV;mini.dispose();});
      if(mode=='local') await tester.runAsync(() => store.setExtra('miniPlaybackMode','local'));
      final engine=_OriginalFixture();
      final search=CinemaOriginalSearch(identity:(_)async=>[],get:(_)async=>null);
      // A detail-page quality button can have a swarm result before
      // the paired Mini has returned its same-episode drive ticket.
      const torrent = OriginalEdition(hash: 'swarm', name: 'Coastal Lights S01E02 2160p',
        size: 10000000000, seeds: 800, pack: false, magnet: '');
      final cached = OriginalMatches(OriginalWork(names: ['Coastal Lights'],
        years: {'2024'}, season: 1, episode: 2), [torrent]);
      final success = mode=='paired' || mode=='cold' || mode=='renew' || mode=='discovery';
      await mount(tester,{},autoBest:true,initialEpisode:1,
        initialOriginal: chip ? (matches: cached, edition: torrent) : null,
        qualityMode: chip ? CinemaPlaybackQuality.ultraHD : null,
        selectedTitle:CinemaTitle(id:_title.id,sourceId:_title.sourceId,routes:_title.routes,title:'Coastal Lights 第一季',category:'欧美剧',year:'2024'),
        manualRouteSelection:mode=='manual',miniClient:mini,originalEngine:engine,originalSearch:search,
        probe: fullHDProbe(),playerFactory:(config){
          final backend=_Backend(config,videoWidth:success?3840:1920,videoHeight:success?2160:1080);
          backends.add(backend);
          return _Player(backend);
        });
      for (int i=0;i<10;i++) {await tester.pump(const Duration(milliseconds:100));}
      if (mode.startsWith('discovery')) {
        expect(backends, isEmpty);
        expect(mini.index.coordinates, isEmpty);
        expect(find.text('优先 1080p'), findsOneWidget);
        if (mode == 'discoverySkip') {
          await tester.tap(find.text('优先 1080p'));
          await tester.pump();
        } else if (chip) {
          await tester.pump(const Duration(seconds: 3));
        }
        mini.pairTV();
      }
      if(mode=='skip'||mode=='late'||mode=='cold'){
        expect(backends,isEmpty);
        expect(find.text('优先 1080p'),findsOneWidget);
        if(mode=='skip') {
          await tester.tap(find.text('优先 1080p'));
        } else {
          await tester.pump(Duration(seconds: mode == 'late' ? 12 : chip ? 16 : 5));
        }
        await tester.pump(const Duration(milliseconds:200));
        if (mode=='cold') expect(backends, isEmpty);
        mini.index.release.complete();
      }
      for(int i=0;i<40;i++){await tester.pump(const Duration(milliseconds:100));}
      expect(engine.attempts,isEmpty);
      if(mode!='manual'&&mode!='local'&&mode!='discoverySkip') expect(mini.index.coordinates.toSet(),{2});
      expect(mini.opened, mode=='renew'||mode=='expired' ? [2,2] :
          (success||mode=='denied')?[2]:isEmpty);
      if (success) expect(mini.quickStarts, everyElement(isTrue));
      expect(backends.last.opened?.uri,success?'http://127.0.0.1:9812/drive.mp4':'https://fixture.invalid/2.mp4');
      await unmount(tester);
      debugDefaultTargetPlatformOverride = null;
    });
  }
  for (final hasFile in [true, false]) {
    testWidgets('Mac Quark requests wait for the drive and fall back to the same episode, file=$hasFile', (tester) async {
      await enableMacSources(tester);
      final index = _QuarkIndex();
      final engine = _OriginalFixture(failHashes: {});
      final file = OriginalEdition.fromOnline(
        'Series S01E02 2160p',
        OriginalOnline(OriginalTransport.cloud, Uri.parse('naku-cloud:drive')),
        size: 12 << 30,
      );
      await mount(
        tester, {}, autoBest: true, initialEpisode: 1,
        qualityMode: CinemaPlaybackQuality.ultraHD,
        originalSearch: index, originalEngine: engine, probe: fullHDProbe(),
        playerFactory: (config) {
          final backend = _Backend(config,
              videoWidth: hasFile ? 3840 : 1920, videoHeight: hasFile ? 2160 : 1080);
          backends.add(backend);
          return _Player(backend);
        },
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(engine.attempts, isEmpty);
      expect(backends, isEmpty);
      index.lookup.deliver(OriginalMatches(
        OriginalWork(names: ['Series'], years: {'2022'}, season: 1, episode: 2),
        [if (hasFile) file],
      ));
      await tester.pumpAndSettle();
      expect(engine.attempts, hasFile ? [file.hash] : isEmpty);
      expect(backends.last.opened!.uri, hasFile
          ? 'http://127.0.0.1:7777/video' : _title.routes.first.episodes[1].url);
      await unmount(tester);
      debugDefaultTargetPlatformOverride = null;
    }, skip: !Platform.isMacOS);
  }
  for (final recovers in [true, false]) {
    testWidgets(
      'Mac slow cloud decoder keeps a late frame or resumes on HD, recovers=$recovers',
      (tester) async {
        await enableMacSources(tester);
        final file = OriginalEdition.fromOnline(
          'Series S01E02 2160p',
          OriginalOnline(OriginalTransport.cloud, Uri.parse('naku-cloud:cold')),
          size: 12 << 30,
        );
        final matches = OriginalMatches(
          OriginalWork(
            names: ['Series'],
            years: {'2022'},
            season: 1,
            episode: 2,
          ),
          [file],
        );
        var received = 0;
        final frame = Completer<void>();
        final engine = _OriginalFixture()
          ..fileDuration = const Duration(minutes: 100)
          ..activity = (_) => (
            requests: 1,
            bytes: received,
            pending: 1,
            idle: Duration.zero,
          );
        await mount(
          tester,
          {},
          autoBest: false,
          stallFirst: true,
          initialPosition: 134,
          initialEpisode: 1,
          manualRouteSelection: true,
          initialOriginal: (matches: matches, edition: file),
          originalSearch: _OriginalIndexFixture(matches),
          originalFrameSignal: (_) => frame.future,
          probe: fullHDProbe(),
          originalEngine: engine,
          playerFactory: (c) {
            final b = _Backend(
              c,
              videoWidth: backends.isEmpty ? 3840 : 1920,
              videoHeight: backends.isEmpty ? 2160 : 1080,
            );
            backends.add(b);
            return _Player(b);
          },
        );
        for (var s = 0; s < 12; s++) {
          received += 90000;
          await tester.pump(const Duration(seconds: 1));
        }
        expect(backends, hasLength(1));
        if (recovers) {
          received += 4 << 20;
          await tester.pump(const Duration(seconds: 1));
          frame.complete();
        }
        for (var s = 0; s < 8; s++) {
          received += 90000;
          await tester.pump(const Duration(seconds: 1));
        }
        expect(engine.attempts, [file.hash]);
        expect(backends, hasLength(recovers ? 1 : 2));
        expect(
          backends.last.opened?.uri,
          recovers
              ? 'http://127.0.0.1:7777/video'
              : _title.routes[0].episodes[1].url,
        );
        expect(backends.last.opened?.start, const Duration(seconds: 134));
        await unmount(tester);
        debugDefaultTargetPlatformOverride = null;
      },
    );
  }
  for (final exhaust in [true, false]) {
    testWidgets(
      'Mac manual cloud starts first, then same-episode recovery, exhausted=$exhaust',
      (tester) async {
        await enableMacSources(tester);
        OriginalEdition file(String id) => OriginalEdition.fromOnline(
          'Series S01E02 2160p $id',
          OriginalOnline(OriginalTransport.cloud, Uri.parse('naku-cloud:$id')),
          size: 12 << 30,
        );
        final first = file('manual'), other = file('other');
        final matches = OriginalMatches(
          OriginalWork(
            names: ['Series'],
            years: {'2022'},
            season: 1,
            episode: 2,
          ),
          [other, first],
        );
        final engine = _OriginalFixture(
          failHashes: {first.hash, if (exhaust) other.hash},
        );
        await mount(
          tester,
          {},
          autoBest: false,
          initialPosition: 134,
          initialEpisode: 1,
          manualRouteSelection: true,
          initialOriginal: (matches: matches, edition: first),
          originalSearch: _OriginalIndexFixture(matches),
          probe: fullHDProbe(),
          originalEngine: engine,
          playerFactory: (c) {
            final b = _Backend(
              c,
              videoWidth: exhaust ? 1920 : 3840,
              videoHeight: exhaust ? 1080 : 2160,
            );
            backends.add(b);
            return _Player(b);
          },
        );
        await tester.pumpAndSettle();
        expect(engine.attempts, [first.hash, other.hash]);
        expect(
          backends.last.opened?.uri,
          exhaust
              ? _title.routes[0].episodes[1].url
              : 'http://127.0.0.1:7777/video',
        );
        expect(backends.last.opened?.start, const Duration(seconds: 134));
        await unmount(tester);
        debugDefaultTargetPlatformOverride = null;
      },
    );
  }
  for (final exhaust in [false, true]) {
    testWidgets(
      'all same-episode originals precede ordinary playback, exhausted=$exhaust',
      (tester) async {
        await enableMacSources(tester);
        final hashes = List.generate(6, (i) => (i + 1).toString() * 40);
        final all = OriginalMatches(
          OriginalWork(
            names: ['Series'],
            years: {'2022'},
            season: 1,
            episode: 2,
          ),
          [
            for (final h in hashes)
              OriginalEdition(
                hash: h,
                name: h,
                size: 100,
                seeds: 1,
                pack: false,
                magnet: '',
              ),
          ],
        );
        final engine = _OriginalFixture(
          failHashes: hashes.take(exhaust ? 6 : 4).toSet(),
        );
        await mount(
          tester,
          {},
          autoBest: true,
          initialPosition: 134,
          initialEpisode: 1,
          manualRouteSelection: true,
          initialOriginal: (matches: all, edition: all.editions.first),
          originalSearch: _OriginalIndexFixture(all),
          probe: fullHDProbe(),
          originalEngine: engine,
          playerFactory: (c) {
            final b = _Backend(
              c,
              videoWidth: exhaust ? 1920 : 3840,
              videoHeight: exhaust ? 1080 : 2160,
            );
            backends.add(b);
            return _Player(b);
          },
        );
        await tester.pumpAndSettle();
        // The sixth edition is the retained parallel reserve in the success case.
        expect(engine.attempts, hashes);
        expect(
          backends.where(
            (b) => b.opened?.uri.startsWith('http://127.') ?? false,
          ),
          hasLength(exhaust ? 0 : 1),
        );
        expect(
          backends.last.opened?.uri,
          exhaust
              ? _title.routes[0].episodes[1].url
              : 'http://127.0.0.1:7777/video',
        );
        expect(backends.last.opened?.start, const Duration(seconds: 134));
        await unmount(tester);
        debugDefaultTargetPlatformOverride = null;
      },
    );
  }
  testWidgets(
    'a library original-only anchor discovers ordinary routes for the same episode',
    (tester) async {
      await enableMacSources(tester);
      final normal = CinemaTitle(
        id: 'listed',
        sourceId: juliangSource.id,
        title: '长街 第一季',
        year: '2022',
        category: '电视剧',
        doubanId: '12345',
        routes: [
          const CinemaRoute(
            name: '线路',
            episodes: [
              CinemaEpisode(name: '第三集', url: 'https://a.invalid/3.mp4'),
              CinemaEpisode(name: '第二集', url: 'https://a.invalid/2.mp4'),
            ],
          ),
        ],
      );
      final edition = OriginalEdition(
        hash: 'e' * 40,
        name: '版',
        size: 100,
        seeds: 1,
        pack: true,
        magnet: '',
      );
      final matches = OriginalMatches(
        OriginalWork(
          names: ['长街', 'Long Street'],
          years: {'2022'},
          season: 1,
          episode: 2,
          episodeCount: 3,
          doubanId: '12345',
        ),
        [edition],
      );
      final anchor = originalCatalogAnchor(normal, matches)!;
      final engine = _OriginalFixture(failAll: true);
      await mount(
        tester,
        {},
        autoBest: true,
        manualRouteSelection: true,
        initialEpisode: 1,
        initialPosition: 88,
        selectedTitle: anchor,
        selectedSource: originalCatalogSource,
        variants: [normal],
        initialOriginal: (matches: matches, edition: edition),
        originalSearch: _OriginalIndexFixture(matches),
        probe: fullHDProbe(),
        originalEngine: engine,
        playerFactory: (config) {
          final backend = _Backend(
            config,
            videoWidth: 1920,
            videoHeight: 1080,
          );
          backends.add(backend);
          return _Player(backend);
        },
      );
      await tester.pumpAndSettle();
      expect(engine.attempts, [edition.hash]);
      expect(backends.last.opened?.uri, 'https://a.invalid/2.mp4');
      expect(backends.last.opened?.start, const Duration(seconds: 88));
      await unmount(tester);
      debugDefaultTargetPlatformOverride = null;
    },
  );
  for (final (platform, television) in [
    (TargetPlatform.macOS, false),
    (TargetPlatform.android, false),
    (TargetPlatform.android, true),
  ]) {
    testWidgets('full HD starts before the remaining probes complete on $platform / TV=$television', (tester) async {
      await enableMacSources(tester);
      debugDefaultTargetPlatformOverride = platform;
      final wasTV = NakuDevice.isTV;
      NakuDevice.isTV = television;
      addTearDown(() => NakuDevice.isTV = wasTV);
      final probe = _Probe();
      addTearDown(() => probe.transport.dio.close(force: true));
      await mount(
        tester,
        {},
        selectedTitle: juliangTitle,
        selectedSource: juliangSource,
        variants: [fallbackTitle()],
        autoBest: true,
        qualityMode: CinemaPlaybackQuality.fullHD,
        probe: probe,
      );
      const winning = 'https://fixture.invalid/1.mp4';
      for (var i = 0; i < 25 && !probe.requests.containsKey(winning); i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      final slow = probe.requests.entries
          .firstWhere((entry) => entry.key.endsWith('/juliang.mp4'));
      expect(slow.value.isCompleted, isFalse);
      expect(backends, isEmpty);
      await tester.pump(const Duration(milliseconds: 200));
      expect(probe.calls, unorderedEquals(probe.requests.keys));
      final startupTokens = probe.tokens.toSet();
      probe.requests[winning]!.complete(const CinemaMediaProbeResult(
        ok: true,
        elapsedMs: 25,
        mbps: 24,
        bitrate: 8000000,
        width: 1920,
        height: 1080,
        qualityEvidence: CinemaQualityEvidence.videoHeader,
      ));
      for (var i = 0; i < 25 && (backends.isEmpty || backends.last.opened == null); i++) {
        await tester.pump(const Duration(milliseconds: 40));
      }
      expect(backends.last.opened?.uri, winning);
      expect(startupTokens, isNotEmpty);
      expect(startupTokens.every((token) => token.isCancelled), isTrue);
      expect(slow.value.isCompleted, isFalse);
      await unmount(tester);
      debugDefaultTargetPlatformOverride = null;
    });
  }

  for (final lateHeader in [true, false]) {
    testWidgets('TV HLS expands a partial sample only for a late header: $lateHeader',
        (tester) async {
      await enableMacSources(tester);
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final wasTV = NakuDevice.isTV;
      NakuDevice.isTV = true;
      addTearDown(() => NakuDevice.isTV = wasTV);
      const target = 'https://fixture.invalid/episode.m3u8';
      final title = juliangTitle.copyWith(routes: const [
        CinemaRoute(name: 'hls', episodes: [
          CinemaEpisode(name: '第1集', url: target),
        ]),
      ]);
      final probe = _Probe();
      addTearDown(() => probe.transport.dio.close(force: true));
      probe.immediate = (url) {
        final first = probe.calls.length == 1;
        return CinemaMediaProbeResult(
          ok: true, elapsedMs: 100, mbps: 21, bitrate: 6000000,
          width: 1920, height: 1080, sampleBytes: first ? 262144 : 1572864,
          segmentBytes: 2097152,
          qualityEvidence: first && lateHeader
              ? CinemaQualityEvidence.manifest
              : CinemaQualityEvidence.videoHeader,
        );
      };
      await mount(
        tester, {}, selectedTitle: title, selectedSource: juliangSource,
        autoBest: true, probe: probe,
      );
      for (var i = 0; i < 25 && (backends.isEmpty || backends.last.opened == null); i++) {
        await tester.pump(const Duration(milliseconds: 40));
      }
      expect(probe.calls, [target, if (lateHeader) target]);
      expect(backends.single.opened?.uri, target);
      await unmount(tester);
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('TV expands marginal HD before a stalled peer finishes',
      (tester) async {
    await enableMacSources(tester);
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final wasTV = NakuDevice.isTV;
    NakuDevice.isTV = true;
    addTearDown(() => NakuDevice.isTV = wasTV);
    const target = 'https://fixture.invalid/episode.m3u8';
    final title = juliangTitle.copyWith(routes: const [
      CinemaRoute(name: 'hls', episodes: [
        CinemaEpisode(name: '第1集', url: target),
      ]),
    ]);
    final probe = _Probe();
    addTearDown(() => probe.transport.dio.close(force: true));
    await mount(
      tester, {}, selectedTitle: title, selectedSource: juliangSource,
      variants: [fallbackTitle()], autoBest: true, probe: probe,
    );
    const pending = 'https://fixture.invalid/1.mp4';
    for (var i = 0; i < 25 && !probe.requests.containsKey(pending); i++) {
      await tester.pump(const Duration(milliseconds: 40));
    }
    probe.immediate = (_) => const CinemaMediaProbeResult(
      ok: true, elapsedMs: 200, mbps: 22, bitrate: 6000000,
      width: 1920, height: 1080, sampleBytes: 1572864,
      qualityEvidence: CinemaQualityEvidence.videoHeader,
    );
    probe.requests[target]!.complete(const CinemaMediaProbeResult(
      ok: true, elapsedMs: 950, mbps: 2.11, bitrate: 800000,
      width: 1920, height: 1080, sampleBytes: 262144,
      qualityEvidence: CinemaQualityEvidence.videoHeader,
    ));
    for (var i = 0; i < 25 && (backends.isEmpty || backends.last.opened == null); i++) {
      await tester.pump(const Duration(milliseconds: 40));
    }
    expect(probe.requests[pending]!.isCompleted, isFalse);
    expect(probe.calls.where((url) => url == target), hasLength(2));
    expect(backends.single.opened?.uri, target);
    expect(probe.tokens.every((token) => token.isCancelled), isTrue);
    await unmount(tester);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('TV deadline tries an unmeasured same-episode peer over a rejected anchor',
      (tester) async {
    await enableMacSources(tester);
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final wasTV = NakuDevice.isTV;
    NakuDevice.isTV = true;
    addTearDown(() => NakuDevice.isTV = wasTV);
    final probe = _Probe();
    addTearDown(() => probe.transport.dio.close(force: true));
    await mount(tester, {}, autoBest: true, probe: probe, initialPosition: 77);
    await waitForProbe(tester, probe);
    probe.requests['https://fixture.invalid/1.mp4']!.complete(
      const CinemaMediaProbeResult(
        ok: false, elapsedMs: 93, stage: CinemaMediaStage.playlist, reason: 'HTTP 444',
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 7));
    for (var i = 0; i < 10 && (backends.isEmpty || backends.last.opened == null); i++) {
      await tester.pump(const Duration(milliseconds: 40));
    }
    expect(backends.single.opened?.uri, 'https://fixture.invalid/backup.mp4');
    expect(backends.single.opened?.start, const Duration(seconds: 77));
    expect(probe.calls, hasLength(2));
    expect(probe.tokens.every((token) => token.isCancelled), isTrue);
    await unmount(tester);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('TV history waits for stable HD after a marginal scope sample',
      (tester) async {
    await enableMacSources(tester);
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final wasTV = NakuDevice.isTV;
    NakuDevice.isTV = true;
    addTearDown(() => NakuDevice.isTV = wasTV);
    final probe = _Probe();
    addTearDown(() => probe.transport.dio.close(force: true));
    await tester.runAsync(() => store.recordProgress(
      title: juliangTitle, routeIndex: 0, episodeIndex: 0,
      positionSeconds: 90, durationSeconds: 1200,
    ));
    await mount(
      tester, {}, selectedTitle: juliangTitle, selectedSource: juliangSource,
      variants: [fallbackTitle()], autoBest: true, probe: probe,
      resumeHistory: store.historyFor(juliangTitle), initialPosition: 90,
    );
    const saved = 'https://fixture.invalid/juliang.mp4';
    const winning = 'https://fixture.invalid/1.mp4';
    for (var i = 0; i < 25 && !probe.requests.containsKey(winning); i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    probe.requests[saved]!.complete(const CinemaMediaProbeResult(
      ok: true, elapsedMs: 5034, mbps: 2.11, bitrate: 800000,
      width: 1920, height: 800, sampleBytes: 262144,
      qualityEvidence: CinemaQualityEvidence.videoHeader,
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(backends, isEmpty);
    expect(probe.calls.any((s) => s.endsWith('2.mp4')), isFalse);
    probe.requests[winning]!.complete(const CinemaMediaProbeResult(
      ok: true, elapsedMs: 500, mbps: 22, bitrate: 6000000,
      width: 1920, height: 1080, sampleBytes: 262144,
      qualityEvidence: CinemaQualityEvidence.videoHeader,
    ));
    for (var i = 0; i < 25 && (backends.isEmpty || backends.last.opened == null); i++) {
      await tester.pump(const Duration(milliseconds: 40));
    }
    expect(backends.single.opened?.uri, winning);
    expect(backends.single.opened?.start, const Duration(seconds: 90));
    await unmount(tester);
    debugDefaultTargetPlatformOverride = null;
  });

  for (final fromOriginal in [false, true]) {
    testWidgets(
      'automatic full HD waits for a faster peer after a confirmed full HD (from original: $fromOriginal)',
      (tester) async {
        await enableMacSources(tester);
        const slow = CinemaMediaProbeResult(
          ok: true,
          elapsedMs: 15,
          firstByteMs: 8,
          mbps: 6,
          width: 1920,
          height: 1080,
          qualityEvidence: CinemaQualityEvidence.videoHeader,
        );
        const fast = CinemaMediaProbeResult(
          ok: true,
          elapsedMs: 25,
          firstByteMs: 12,
          mbps: 60,
          width: 1920,
          height: 1080,
          qualityEvidence: CinemaQualityEvidence.videoHeader,
        );
        const low = CinemaMediaProbeResult(
          ok: true,
          elapsedMs: 2,
          firstByteMs: 1,
          mbps: 240,
          width: 1280,
          height: 720,
          qualityEvidence: CinemaQualityEvidence.videoHeader,
        );
        final edition = OriginalEdition(
          hash: 'a' * 40,
          name: '2160p',
          seeds: 10,
          size: 800,
          pack: false,
          magnet: '',
        );
        final matches = OriginalMatches(
          OriginalWork(
            names: [juliangTitle.title],
            years: {juliangTitle.year},
            season: 1,
            episode: 1,
          ),
          [edition],
        );
        final probe = _Probe();
        addTearDown(() => probe.transport.dio.close(force: true));
        await mount(
          tester,
          {},
          selectedTitle: juliangTitle,
          selectedSource: juliangSource,
          variants: [fallbackTitle()],
          autoBest: true,
          qualityMode: fromOriginal
              ? CinemaPlaybackQuality.ultraHD
              : CinemaPlaybackQuality.fullHD,
          measuredQuality: fromOriginal ? null : slow,
          originalEngine: fromOriginal ? _OriginalFixture(failAll: true) : null,
          originalSearch: fromOriginal ? _OriginalIndexFixture(matches) : null,
          initialOriginal: fromOriginal
              ? (matches: matches, edition: edition)
              : null,
          initialPosition: 50,
          probe: probe,
          playerFactory: (config) {
            final backend = _Backend(
              config,
              videoWidth: 1920,
              videoHeight: 1080,
            );
            backends.add(backend);
            return _Player(backend);
          },
        );
        for (
          var i = 0;
          i < 40 && !probe.requests.keys.any((url) => url.endsWith('/1.mp4'));
          i++
        ) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(probe.requests.keys, contains('https://fixture.invalid/1.mp4'));
        if (!fromOriginal) {
          expect(probe.requests.keys.any((url) => url.endsWith('/juliang.mp4')), isTrue,
              reason: 'The quick detail probe must also enter the full startup race.');
        }
        for (final entry in probe.requests.entries) {
          if (!entry.key.endsWith('/1.mp4')) {
            entry.value.complete(
              entry.key.endsWith('/juliang.mp4') ? slow : low,
            );
          }
        }
        await tester.pump(const Duration(milliseconds: 300));
        expect(backends.where((backend) => backend.opened != null), isEmpty);
        probe.requests['https://fixture.invalid/1.mp4']!.complete(fast);
        for (
          var i = 0;
          i < 25 && (backends.isEmpty || backends.last.opened == null);
          i++
        ) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(backends.last.opened?.uri, 'https://fixture.invalid/1.mp4');
        expect(backends.last.opened?.start, const Duration(seconds: 50));
        await unmount(tester);
        debugDefaultTargetPlatformOverride = null;
      },
    );
  }

  testWidgets(
    'failed original reselects the same episode by real 1080p instead of reopening its fast 720p anchor',
    (tester) async {
      await enableMacSources(tester);
      final hd = fallbackTitle();
      final edition = OriginalEdition(
        hash: 'e' * 40,
        name: '2160p',
        seeds: 5,
        size: 500,
        pack: false,
        magnet: '',
      );
      final matches = OriginalMatches(
        OriginalWork(
          names: [juliangTitle.title],
          years: {juliangTitle.year},
          season: 1,
          episode: 1,
        ),
        [edition],
      );
      final engine = _OriginalFixture(failAll: true);
      final probe = _Probe()
        ..immediate = (url) {
          final regular = !url.contains('juliang');
          return CinemaMediaProbeResult(
            ok: true,
            elapsedMs: 12,
            mbps: regular ? 10 : 160,
            width: regular ? 1920 : 1280,
            height: regular ? 1080 : 720,
            qualityEvidence: CinemaQualityEvidence.videoHeader,
          );
        };
      addTearDown(() => probe.transport.dio.close(force: true));
      await mount(
        tester,
        {},
        selectedTitle: juliangTitle,
        selectedSource: juliangSource,
        variants: [hd],
        initialOriginal: (matches: matches, edition: edition),
        originalSearch: _OriginalIndexFixture(matches),
        originalEngine: engine,
        qualityMode: CinemaPlaybackQuality.ultraHD,
        initialPosition: 88,
        probe: probe,
      );
      for (
        var i = 0;
        i < 80 && !(backends.isNotEmpty && backends.last.opened != null);
        i++
      ) {
        await tester.pump(const Duration(milliseconds: 150));
      }
      expect(engine.attempts, contains(edition.hash));
      expect(
        backends.last.opened?.uri,
        anyOf(
          'https://fixture.invalid/1.mp4',
          'https://fixture.invalid/backup.mp4',
        ),
      );
      expect(backends.last.opened?.start, const Duration(seconds: 88));
      await unmount(tester);
      debugDefaultTargetPlatformOverride = null;
    },
  );
  for (final early in [true, false]) {
    testWidgets(
      'original EOF at ${early ? "a truncated position" : "the end"} preserves episode navigation',
      (tester) async {
        await enableMacSources(tester);
        final edition = OriginalEdition(
          hash: 'a' * 40,
          name: 'Fixture.S01E01.2160p',
          seeds: 8,
          size: 1000,
          pack: false,
          magnet: '',
        );
        final matches = OriginalMatches(
          OriginalWork(
            names: [juliangTitle.title],
            years: {},
            season: 1,
            episode: 1,
          ),
          [edition],
        );
        final probe = fullHDProbe();
        addTearDown(() => probe.transport.dio.close(force: true));
        await mount(
          tester,
          {'autoPlayNext': true},
          autoBest: true,
          selectedTitle: juliangTitle,
          selectedSource: juliangSource,
          variants: [fallbackTitle()],
          initialOriginal: (matches: matches, edition: edition),
          originalSearch: _OriginalIndexFixture(matches),
          originalEngine: _OriginalFixture(failHashes: {}),
          originalFrameSignal: (_) async {},
          qualityMode: CinemaPlaybackQuality.ultraHD,
          probe: probe,
          playerFactory: (config) {
            final backend = _Backend(
              config,
              videoWidth: backends.isEmpty ? 3840 : 1920,
              videoHeight: backends.isEmpty ? 2160 : 1080,
            );
            backends.add(backend);
            return _Player(backend);
          },
        );
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(backends.single.opened?.uri, startsWith('http://127.0.0.1'));
        final first = backends.single;
        await first.seek(Duration(seconds: early ? 47 : 1199));
        await tester.pump();
        first.resetTimelineAtEnd(
          reportedDuration: early ? const Duration(seconds: 47) : null,
        );
        await tester.pump();
        first.complete();
        for (
          var i = 0;
          i < 50 && (backends.length < 2 || backends.last.opened == null);
          i++
        ) {
          await tester.pump(const Duration(milliseconds: 150));
        }
        if (early) {
          expect(backends.last.opened?.start, const Duration(seconds: 47));
          expect(
            backends.last.opened?.uri,
            anyOf(
              'https://fixture.invalid/1.mp4',
              'https://fixture.invalid/backup.mp4',
              'https://fixture.invalid/juliang.mp4',
              'https://fixture.invalid/juliang-backup.mp4',
            ),
          );
        } else {
          expect(backends.last.opened?.start, Duration.zero);
          expect(backends.last.opened?.uri, contains('2.mp4'));
        }
        await unmount(tester);
        debugDefaultTargetPlatformOverride = null;
      },
    );
  }

  testWidgets('original recovery does not automatically start measured 720p', (
    tester,
  ) async {
    await enableMacSources(tester);
    const edition = OriginalEdition(
      hash: 'original',
      name: '2160p',
      size: 1000,
      seeds: 3,
      pack: false,
      magnet: '',
    );
    final matches = OriginalMatches(
      OriginalWork(names: [_title.title], years: {}, season: 1, episode: 1),
      [edition],
    );
    final probe = _Probe()
      ..immediate = (_) => const CinemaMediaProbeResult(
        ok: true,
        elapsedMs: 10,
        mbps: 200,
        width: 1280,
        height: 720,
        qualityEvidence: CinemaQualityEvidence.videoHeader,
      );
    addTearDown(() => probe.transport.dio.close(force: true));
    await mount(
      tester,
      {},
      initialOriginal: (matches: matches, edition: edition),
      originalSearch: _OriginalIndexFixture(matches),
      originalEngine: _OriginalFixture(failAll: true),
      probe: probe,
    );
    await tester.pumpAndSettle();
    expect(backends, isEmpty);
    expect(find.textContaining('暂未找到同集可播放的实测 1080p'), findsWidgets);
    await unmount(tester);
    debugDefaultTargetPlatformOverride = null;
  });

  for (final decoder in [true, false]) {
    testWidgets(
      decoder
          ? 'original decoder restart retains current bytes and same episode backup'
          : 'post-frame network failure takes warm original without a second engine open',
      (tester) async {
        await enableMacSources(tester);
        const channel = MethodChannel('test/original-post-frame-recovery');
        final events = StreamController<dynamic>.broadcast();
        final opens = <MethodCall>[];
        messenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'open') {
            opens.add(call);
            events.add({
              'id': call.arguments['id'], 'width': 3840, 'height': 2160,
              'durationMs': 1200000, 'positionMs': call.arguments['positionMs'],
              'playing': true, 'buffering': false, 'firstFrame': true,
            });
          }
          return null;
        });
        addTearDown(() async {
          await events.close();
          messenger.setMockMethodCallHandler(channel, null);
          debugDefaultTargetPlatformOverride = null;
        });
        OriginalEdition edition(String hash, int seeds) => OriginalEdition(
          hash: hash, name: 'Fixture.S01E01.2160p', seeds: seeds,
          size: 1000, pack: false, magnet: '',
        );
        final main = edition('a' * 40, 20), spare = edition('b' * 40, 10);
        final matches = OriginalMatches(
          OriginalWork(names: [_title.title], years: {}, season: 1, episode: 1),
          [main, spare],
        );
        final engine = _OriginalFixture(failHashes: {});
        await mount(tester, {'autoPlay': true, 'playerDisableAnimations': true},
          stallFirst: true, initialPosition: 47,
          initialOriginal: (matches: matches, edition: main),
          originalEngine: engine,
          originalSearch: _OriginalIndexFixture(matches),
          originalFrameSignal: (_) async {},
          playerFactory: (config) => CinemaTVNativePlayer(
            configuration: config, channel: channel, events: events.stream,
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(opens, hasLength(1));
        expect(engine.attempts, [main.hash, spare.hash]);
        final first = opens.single.arguments['id'];
        events.add({'id': first, 'positionMs': 51000, 'playing': true});
        await tester.pump();
        events.add({'id': first, 'error': 'Android TV 播放错误（${decoder ? 4003 : 2001}）'});
        await tester.pump();
        for (var i = 0; i < 40 && opens.length < 2; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
          await tester.pump(const Duration(milliseconds: 125));
        }
        expect(opens, hasLength(2));
        expect(opens.last.arguments['positionMs'], 51000);
        expect(engine.attempts, [main.hash, spare.hash]);
        expect(engine.released, decoder ? isEmpty : [main.hash]);
        await unmount(tester);
        expect(engine.released, unorderedEquals([main.hash, spare.hash]));
        debugDefaultTargetPlatformOverride = null;
      },
    );
  }

  for (final firstStalls in [false, true]) {
    testWidgets(
      firstStalls
          ? 'a stagnant original uses the prepared backup after confirmation'
          : 'metadata alone does not release the backup before a rendered frame',
      (tester) async {
        await enableMacSources(tester);
        OriginalEdition edition(String hash, int seeds) => OriginalEdition(
          hash: hash,
          name: 'Fixture.S01E01.2160p',
          seeds: seeds,
          size: 1000,
          pack: false,
          magnet: '',
        );
        final main = edition('a' * 40, 20);
        final backup = edition('b' * 40, 10);
        final matches = OriginalMatches(
          OriginalWork(
            names: [_title.title],
            years: {},
            season: 1,
            episode: 1,
          ),
          [main, backup],
        );
        final engine = _OriginalFixture(failHashes: {});
        final frames = <Player, Completer<void>>{};
        await mount(
          tester,
          {},
          stallFirst: true,
          initialOriginal: (matches: matches, edition: main),
          originalEngine: engine,
          originalSearch: _OriginalIndexFixture(matches),
          originalFrameSignal: (player) => frames[player]!.future,
          initialPosition: 47,
          playerFactory: (config) {
            final backend = _Backend(
              config,
              videoWidth: 3840,
              videoHeight: 2160,
              emitVideo: !firstStalls || backends.isNotEmpty,
            );
            backends.add(backend);
            final player = _Player(backend);
            frames[player] = Completer();
            return player;
          },
        );
        await tester.pump();
        await tester.pump(const Duration(seconds: 3));
        expect(backends, hasLength(1));
        expect(engine.attempts, [main.hash, backup.hash]);
        expect(engine.released, isEmpty);
        if (firstStalls) {
          await tester.pump(const Duration(seconds: 10));
          await tester.pump();
          expect(backends, hasLength(2));
          expect(engine.attempts, [main.hash, backup.hash]);
          expect(engine.released, [main.hash]);
          expect(backends.last.opened?.start, const Duration(seconds: 47));
        }
        frames.values.last.complete();
        await tester.pump();
        expect(engine.released, firstStalls ? [main.hash] : isEmpty);
        if (!firstStalls) {
          // A single frame cannot prove that the next segments will arrive.
          for (var i = 1; i <= 5; i++) {
            await backends.single.seek(Duration(seconds: 47 + i * 2));
            backends.single.reportBuffer(Duration(seconds: 57 + i * 2));
            await tester.pump(const Duration(seconds: 2));
          }
          expect(engine.released, [backup.hash]);
        }
        await unmount(tester);
        expect(engine.released, unorderedEquals([main.hash, backup.hash]));
        debugDefaultTargetPlatformOverride = null;
      },
    );
  }

  testWidgets('an original receiving video survives the old deadlines', (
    tester,
  ) async {
    await enableMacSources(tester);
    OriginalEdition edition(String hash, int seeds) => OriginalEdition(
      hash: hash,
      name: 'Fixture.S01E01.2160p',
      seeds: seeds,
      size: 1000,
      pack: false,
      magnet: '',
    );
    final first = edition('a' * 40, 20), backup = edition('b' * 40, 10);
    final matches = OriginalMatches(
      OriginalWork(names: [_title.title], years: {}, season: 1, episode: 1),
      [first, backup],
    );
    var count = 0;
    final engine = _OriginalFixture(failHashes: {})
      ..activity = (hash) => hash != first.hash ? null : (
        requests: 2,
        bytes: count,
        pending: 1,
        idle: const Duration(milliseconds: 87),
      );
    final frame = Completer<void>();
    await mount(
      tester,
      {},
      stallFirst: true,
      initialOriginal: (matches: matches, edition: first),
      originalEngine: engine,
      originalSearch: _OriginalIndexFixture(matches),
      originalFrameSignal: (_) => frame.future,
      playerFactory: (config) {
        final backend = _Backend(
          config,
          videoWidth: 3840,
          videoHeight: 2160,
          emitVideo: false,
        );
        backends.add(backend);
        return _Player(backend);
      },
    );
    for (var i = 0; i < 27; i++) {
      count += 180 * 1024;
      await tester.pump(const Duration(seconds: 1));
    }
    expect(engine.attempts, [first.hash, backup.hash]);
    expect(backends, hasLength(1));
    expect(engine.released, isEmpty);
    backends.single.emitVideoDimensions();
    frame.complete();
    await tester.pump();
    expect(engine.released, isEmpty);
    await tester.pump(const Duration(seconds: 25));
    expect(engine.released, [backup.hash]);
    expect(backends, hasLength(1));
    await unmount(tester);
    expect(engine.released, [backup.hash, first.hash]);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('late same-episode version is tried before the ordinary route', (
    tester,
  ) async {
    await enableMacSources(tester);
    final later = Completer<Object?>();
    final a = 'a' * 40, b = 'b' * 40;
    final identity = CinemaTitle(
      id: '1',
      sourceId: 'fixture',
      title: 'Long Street Season 1',
      year: '2022',
      category: '剧集',
      routes: _title.routes,
    );
    Map row(String h) => {
      'name': 'Long.Street.S01E02.2160p',
      'infohash': h,
      'size_bytes': 1000,
    };
    final search = CinemaOriginalSearch(
      identity: (_) async => [],
      get: (u) async {
        if (u.host == 'api.knaben.org') return later.future;
        return {
          'torrents': [row(a)],
        };
      },
    );
    final engine = _OriginalFixture(failHashes: {a});
    final selected = OriginalEdition(
      hash: a,
      name: 'Long.Street.S01E02.2160p',
      size: 1000,
      seeds: 1,
      pack: false,
      magnet: '',
    );
    final options = OriginalMatches(
      OriginalWork(
        names: ['Long Street'],
        years: {'2022'},
        season: 1,
        episode: 2,
      ),
      [selected],
    );
    await mount(
      tester,
      {},
      autoBest: true,
      initialEpisode: 1,
      initialOriginal: (matches: options, edition: selected),
      selectedTitle: identity,
      stallFirst: true,
      originalSearch: search,
      originalEngine: engine,
      playerFactory: (c) {
        final b = _Backend(c, videoWidth: 3840, videoHeight: 2160);
        backends.add(b);
        return _Player(b);
      },
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1450));
    expect(engine.attempts, [a]);
    expect(backends, isEmpty);
    later.complete({
      'hits': [
        {
          'title': 'Long.Street.S01E02.2160p',
          'hash': b,
          'bytes': 1000,
          'category': 'TV / HD',
        },
      ],
    });
    await tester.pumpAndSettle();
    expect(engine.attempts, [a, b]);
    expect(backends.single.opened?.uri, 'http://127.0.0.1:7777/video');
    await unmount(tester);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets(
    '4K starts the best subtitled swarms in parallel before opening a decoder',
    (tester) async {
      await enableMacSources(tester);
      OriginalEdition edition(String hash, int seeds, bool chinese) =>
          OriginalEdition(
            hash: hash,
            name: hash,
            size: 50 << 20,
            seeds: seeds,
            pack: false,
            magnet: '',
            subtitleHint: chinese,
          );
      final unknown = edition('unknown', 800, false);
      final lower = edition('lower', 5, true);
      final best = edition('best', 80, true);
      final matches = OriginalMatches(
        OriginalWork(names: ['Series'], years: {'2023'}, season: 1, episode: 1),
        [unknown, lower, best],
      );
      final engine = _OriginalFixture(failHashes: {})
        ..openGate = Completer<void>();
      final probe = _Probe();
      addTearDown(() => probe.transport.dio.close(force: true));
      await mount(
        tester,
        {},
        autoBest: true,
        qualityMode: CinemaPlaybackQuality.ultraHD,
        initialOriginal: (matches: matches, edition: unknown),
        originalEngine: engine,
        originalSearch: _OriginalIndexFixture(matches),
        probe: probe,
        selectedSource: juliangSource,
        selectedTitle: juliangTitle,
        initialPosition: 25,
        playerFactory: (configuration) {
          final backend = _Backend(
            configuration,
            videoWidth: 3840,
            videoHeight: 2160,
          );
          backends.add(backend);
          return _Player(backend);
        },
      );
      await tester.pump();
      expect(engine.attempts, ['best', 'lower']);
      expect(backends, isEmpty);
      expect(probe.calls, isEmpty);
      engine.openGate!.complete();
      await tester.pumpAndSettle();
      expect(engine.attempts, ['best', 'lower']);
      expect(backends.single.opened!.start, const Duration(seconds: 25));
      expect(probe.calls, isEmpty);
      await unmount(tester);
      debugDefaultTargetPlatformOverride = null;
    },
  );

  testWidgets(
    'manual original tries the selected file first and recovers on another edition',
    (tester) async {
      const first = OriginalEdition(
        hash: 'first',
        name: 'Explicit failing file',
        size: 10,
        seeds: 1,
        pack: false,
        magnet: '',
      );
      const second = OriginalEdition(
        hash: 'second',
        name: 'Other file',
        size: 20,
        seeds: 2,
        pack: false,
        magnet: '',
      );
      final matches = OriginalMatches(
        OriginalWork(names: ['Series'], years: {'2023'}, season: 1, episode: 1),
        [first, second],
      );
      final engine = _OriginalFixture();
      await mount(
        tester,
        {},
        autoBest: false,
        originalEngine: engine,
        originalSearch: _OriginalIndexFixture(matches),
        manualRouteSelection: true,
        playerFactory: (configuration) {
          final backend = _Backend(
            configuration,
            videoWidth: 3840,
            videoHeight: 2160,
          );
          backends.add(backend);
          return _Player(backend);
        },
      );
      await tester.pumpAndSettle();
      expect(engine.attempts, isEmpty);
      final tile = find.widgetWithText(ExpansionTile, '原画');
      await tester.ensureVisible(tile);
      await tester.tap(find.text('原画').first);
      await tester.pumpAndSettle();
      final version = find.text('Explicit failing file');
      await tester.ensureVisible(version);
      await tester.tap(version);
      await tester.pumpAndSettle();
      expect(engine.attempts, ['first', 'second']);
      await unmount(tester);
    },
  );
  testWidgets(
    'Mac uses the fastest same-episode route on first open and retains resume time',
    (tester) async {
      await enableMacSources(tester);
      final probe = _Probe();
      addTearDown(() => probe.transport.dio.close(force: true));
      await mount(
        tester,
        {},
        autoBest: null,
        probe: probe,
        selectedTitle: fallbackTitle(),
        variants: [juliangTitle],
        initialPosition: 83,
      );
      await waitForProbe(tester, probe, simultaneous: 4);
      await finishUnifiedProbe(tester, probe);
      expect(backends.first.opened!.uri, 'https://fixture.invalid/backup.mp4');
      expect(backends, hasLength(1));
      expect(backends.last.opened!.start, const Duration(seconds: 83));
      await unmount(tester);
      debugDefaultTargetPlatformOverride = null;
    },
  );
  testWidgets(
    'Mac immediately opens the measured detail winner and recovers on the same episode',
    (tester) async {
      await enableMacSources(tester, automatic: false);
      final probe = _Probe();
      addTearDown(() => probe.transport.dio.close(force: true));
      final attempts = <String>[];
      await mount(
        tester,
        {},
        autoBest: true,
        initialEpisode: 1,
        initialPosition: 73,
        measuredQuality: const CinemaMediaProbeResult(
          ok: true,
          elapsedMs: 60,
          mbps: 50,
          width: 1920,
          height: 1080,
          qualityEvidence: CinemaQualityEvidence.videoHeader,
        ),
        probe: probe,
        selectedSource: juliangSource,
        selectedTitle: juliangTitle,
        variants: [fallbackTitle()],
        playerFactory: (config) {
          final backend = _Backend(
            config,
            rejectOpen: (media) {
              attempts.add(media.uri);
              return media.uri.contains('juliang');
            },
          );
          backends.add(backend);
          return _Player(backend);
        },
      );
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        await finishUnifiedProbe(tester, probe);
        if (backends.last.opened?.uri.endsWith('/2.mp4') == true) break;
      }
      expect(attempts.first, 'https://fixture.invalid/juliang-2.mp4');
      expect(attempts.last, 'https://fixture.invalid/2.mp4');
      expect(backends.last.opened!.start, const Duration(seconds: 73));
      expect(find.text('本次最佳线路'), findsNothing);
      await unmount(tester);
      debugDefaultTargetPlatformOverride = null;
    },
  );

  testWidgets(
    'Mac failed probes never veto the already playable user-first stream',
    (tester) async {
      await enableMacSources(tester);
      final probe = _Probe();
      addTearDown(() => probe.transport.dio.close(force: true));
      await mount(
        tester,
        {},
        autoBest: null,
        probe: probe,
        selectedSource: juliangSource,
        selectedTitle: juliangTitle,
        variants: [fallbackTitle()],
      );
      await waitForProbe(tester, probe, simultaneous: 4);
      await finishUnifiedProbe(tester, probe, allFail: true);
      expect(backends, hasLength(1));
      expect(backends.single.opened!.uri, 'https://fixture.invalid/1.mp4');
      expect(backends.single.state.playing, true);
      await unmount(tester);
      debugDefaultTargetPlatformOverride = null;
    },
  );
  testWidgets(
    'Mac unified respects a saved opt-out and explicit manual selection',
    (tester) async {
      await enableMacSources(tester, automatic: false);
      final probe = _Probe();
      addTearDown(() => probe.transport.dio.close(force: true));
      await mount(
        tester,
        {},
        autoBest: null,
        probe: probe,
        selectedTitle: fallbackTitle(),
        variants: [juliangTitle],
      );
      await tester.pumpAndSettle();
      expect(backends.single.opened!.uri, 'https://fixture.invalid/1.mp4');
      expect(probe.calls, isEmpty);
      await unmount(tester);
      debugDefaultTargetPlatformOverride = null;
    },
  );
  testWidgets(
    'Mac explicit route choice stays selected on entry and episode changes',
    (tester) async {
      await enableMacSources(tester);
      final probe = _Probe();
      addTearDown(() => probe.transport.dio.close(force: true));
      await mount(
        tester,
        {'autoPlay': true},
        autoBest: null,
        probe: probe,
        viewport: const Size(900, 900),
        renderToolbar: true,
        manualRouteSelection: true,
        selectedTitle: fallbackTitle(),
        variants: [juliangTitle],
      );
      await tester.pumpAndSettle();
      expect(backends.single.opened!.uri, 'https://fixture.invalid/1.mp4');
      await tester.ensureVisible(find.byTooltip('下一集'));
      await tester.tap(find.byTooltip('下一集'));
      await tester.pumpAndSettle();
      expect(backends.last.opened!.uri, 'https://fixture.invalid/2.mp4');
      expect(probe.calls, isEmpty);
      await unmount(tester);
      debugDefaultTargetPlatformOverride = null;
    },
  );
  for (final completed in [false, true]) {
    testWidgets(
      'Mac unified ${completed ? 'completed' : 'toolbar'} next episode compares the available routes for the correct episode',
      (tester) async {
        await enableMacSources(tester);
        final probe = _Probe();
        addTearDown(() => probe.transport.dio.close(force: true));
        await mount(
          tester,
          {'autoPlay': true, 'autoPlayNext': true},
          autoBest: null,
          probe: probe,
          viewport: const Size(900, 900),
          renderToolbar: true,
          selectedSource: juliangSource,
          selectedTitle: juliangTitle,
          variants: [fallbackTitle()],
        );
        await waitForProbe(tester, probe, simultaneous: 4);
        await finishUnifiedProbe(tester, probe);
        expect(
          backends.single.opened!.uri,
          'https://fixture.invalid/backup.mp4',
        );
        if (completed) {
          backends.last.complete();
          await tester.pump();
        } else {
          await tester.ensureVisible(find.byTooltip('下一集'));
          await tester.tap(find.byTooltip('下一集'));
        }
        await finishUnifiedProbe(tester, probe);
        expect(backends.last.opened!.uri, 'https://fixture.invalid/2.mp4');
        expect(backends.last.opened!.start, Duration.zero);
        await unmount(tester);
        debugDefaultTargetPlatformOverride = null;
      },
    );
  }
  testWidgets(
    'Mac unified actual opening failures advance normally through ordered resources',
    (tester) async {
      await enableMacSources(tester, automatic: false);
      final probe = _Probe(), attempts = <String>[];
      addTearDown(() => probe.transport.dio.close(force: true));
      await mount(
        tester,
        {},
        autoBest: false,
        probe: probe,
        initialPosition: 73,
        selectedSource: juliangSource,
        selectedTitle: juliangTitle,
        variants: [fallbackTitle()],
        playerFactory: (config) {
          final backend = _Backend(
            config,
            rejectOpen: (media) {
              attempts.add(media.uri);
              return media.uri.contains('juliang');
            },
          );
          backends.add(backend);
          return _Player(backend);
        },
      );
      await tester.pumpAndSettle();
      expect(attempts, [
        'https://fixture.invalid/juliang.mp4',
        'https://fixture.invalid/1.mp4',
      ]);
      expect(backends.last.opened!.start, const Duration(seconds: 73));
      expect(probe.calls, isEmpty);
      await unmount(tester);
      debugDefaultTargetPlatformOverride = null;
    },
  );

  testWidgets(
    'opening a title automatically chooses measured best line once, retaining progress and pause state',
    (tester) async {
      final probe = _Probe();
      addTearDown(() => probe.transport.dio.close(force: true));
      await mount(
        tester,
        {},
        autoBest: true,
        probe: probe,
        initialPosition: 77,
      );
      await waitForProbe(tester, probe);
      expect(find.text('正在寻找最优线路'), findsWidgets);
      await backends.single.seek(const Duration(seconds: 88));
      await backends.single.pause();
      await tester.pump();
      probe.complete();
      await tester.pumpAndSettle();
      expect(backends.length, 2);
      expect(backends.last.opened!.uri, 'https://fixture.invalid/backup.mp4');
      expect(backends.last.opened!.start, const Duration(seconds: 88));
      expect(backends.last.state.playing, isFalse);
      expect(find.text('本次最佳线路'), findsWidgets);
      expect(find.textContaining('40.0Mbps'), findsWidgets);
      expect(find.textContaining('已自动选择本次最佳线路'), findsWidgets);
      await snapshotRecommendation(tester, 'recommended-route-wide');
      await unmount(tester);
    },
  );

  testWidgets(
    'manual episode selection cancels automatic recommendation without reopening old episode',
    (tester) async {
      final probe = _Probe();
      addTearDown(() => probe.transport.dio.close(force: true));
      await mount(tester, {}, autoBest: true, probe: probe);
      await waitForProbe(tester, probe);
      final episode = find.widgetWithText(OutlinedButton, '第2集');
      await tester.ensureVisible(episode);
      await tester.tap(episode);
      await tester.pump();
      probe.complete();
      await tester.pumpAndSettle();
      expect(backends.last.opened!.uri, 'https://fixture.invalid/2.mp4');
      expect(
        backends.where((b) => b.opened?.uri.contains('backup') ?? false),
        isEmpty,
      );
      expect(find.text('本次最佳线路'), findsNothing);
      await unmount(tester);
    },
  );
  testWidgets(
    'explicitly keeping the current route cancels the pending automatic switch',
    (tester) async {
      final probe = _Probe();
      addTearDown(() => probe.transport.dio.close(force: true));
      await mount(tester, {}, autoBest: true, probe: probe);
      await waitForProbe(tester, probe);
      final route = find.byKey(ValueKey('playback-route:${_title.key}:0'));
      await tester.ensureVisible(route);
      await tester.tap(route);
      await tester.pump();
      probe.complete();
      await tester.pumpAndSettle();
      expect(backends.length, 1);
      expect(backends.single.opened!.uri, 'https://fixture.invalid/1.mp4');
      expect(find.text('已手动选择，取消自动切换'), findsWidgets);
      await unmount(tester);
    },
  );
  testWidgets('recommended route remains readable in a narrow window', (
    tester,
  ) async {
    final probe = _Probe();
    addTearDown(() => probe.transport.dio.close(force: true));
    await mount(
      tester,
      {},
      autoBest: true,
      probe: probe,
      viewport: const Size(720, 900),
    );
    await waitForProbe(tester, probe);
    probe.complete();
    await tester.pumpAndSettle();
    final recommendation = find.byKey(
      const ValueKey('route-recommendation-main'),
    );
    await tester.ensureVisible(recommendation);
    expect(find.text('本次最佳线路'), findsWidgets);
    expect(find.text('40.0 Mbps'), findsWidgets);
    expect(tester.takeException(), isNull);
    await snapshotRecommendation(tester, 'recommended-route-narrow');
    await unmount(tester);
  });

  testWidgets(
    'expired history refreshes once and resumes the same reordered episode',
    (tester) async {
      await tester.runAsync(
        () => store.recordProgress(
          title: _title,
          routeIndex: 0,
          episodeIndex: 0,
          positionSeconds: 90,
          durationSeconds: 1200,
        ),
      );
      final repository = _RotatedHistoryRepository();
      await mount(
        tester,
        {'playerDisableAnimations': true},
        resumeHistory: store.historyFor(_title),
        initialPosition: 90,
        repository: repository,
        playerFactory: (config) {
          final backend = _Backend(
            config,
            rejectOpen: (media) => media.uri.endsWith('/1.mp4'),
          );
          backends.add(backend);
          return _Player(backend);
        },
      );
      await tester.pumpAndSettle();
      expect(repository.calls, 1);
      expect(backends.last.opened?.uri, 'https://fixture.invalid/new-1.mp4');
      expect(backends.last.opened?.start, const Duration(seconds: 90));
      await unmount(tester);
    },
  );

  testWidgets('TV handoff refreshes an expired link before opening and preserves the selected route', (tester) async {
    final stale = _title.copyWith(routes: [
      const CinemaRoute(name: 'mp4', episodes: [
        CinemaEpisode(name: '第1集', url: 'https://fixture.invalid/stale.mp4?Expires=1500000000'),
      ]),
      _title.routes[1],
    ]);
    final repository = _RotatedHistoryRepository();
    await mount(tester, {'playerDisableAnimations': true},
      selectedTitle: stale, initialPosition: 120, repository: repository,
      castHandoff: true, manualRouteSelection: true,
    );
    await tester.pumpAndSettle();
    expect(repository.calls, 1);
    expect(backends.single.opened?.uri, 'https://fixture.invalid/new-1.mp4');
    expect(backends.single.opened?.start, const Duration(seconds: 120));
    await unmount(tester);
  });

  testWidgets('opaque cast URL rejected at open refreshes once before any other source', (tester) async {
    final repository = _RotatedHistoryRepository();
    final attempts = <String>[];
    await mount(tester, {'playerDisableAnimations': true},
      initialPosition: 123, castHandoff: true, manualRouteSelection: true, repository: repository,
      playerFactory: (config) {
        final backend = _Backend(config, rejectOpen: (media) {
          attempts.add(media.uri);
          return true;
        });
        backends.add(backend);
        return _Player(backend);
      },
    );
    await tester.pumpAndSettle();
    expect(repository.calls, 1);
    expect(attempts, ['https://fixture.invalid/1.mp4', 'https://fixture.invalid/new-1.mp4']);
    await unmount(tester);
  });

  testWidgets('TV confirms only the refreshed cast when decoded frames and media time advance', (tester) async {
    final wasTV = NakuDevice.isTV;
    NakuDevice.isTV = true;
    addTearDown(() => NakuDevice.isTV = wasTV);
    const channel = MethodChannel('test/tv-rotated-cast');
    final events = StreamController<dynamic>.broadcast();
    final opens = <MethodCall>[];
    final repo = _RotatedHistoryRepository();
    final frames = CinemaLanCast.instance.frames;
    bool? rendered;
    unawaited(frames.start(_title).then((value) { rendered = value; }));
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'open') {
        opens.add(call);
        if (opens.length == 1) throw PlatformException(code: 'io', message: 'HTTP error 403');
        events.add({
          'id':call.arguments['id'], 'width':1920, 'height':1080,
          'durationMs':1200000, 'positionMs':call.arguments['positionMs'],
          'playing':true, 'buffering':false,
        });
      }
      return null;
    });
    addTearDown(() async {
      frames.cancel();
      await events.close();
      messenger.setMockMethodCallHandler(channel,null);
    });
    await mount(tester, {'playerDisableAnimations':true},
      viewport: const Size(1280,720), stallFirst: true, castHandoff: true,
      manualRouteSelection:true, initialPosition:91, repository:repo,
      playerFactory: (config) => CinemaTVNativePlayer(configuration:config,channel:channel,events:events.stream),
    );
    for (var i=0;i<50 && opens.length<2;i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds:10)));
      await tester.pump(const Duration(milliseconds:50));
    }
    expect(repo.calls, 1);
    expect(opens, hasLength(2));
    expect(opens.last.arguments['positionMs'], 91000);
    expect(opens.last.arguments['url'], 'https://fixture.invalid/new-1.mp4');
    events.add({'id': opens.first.arguments['id'], 'firstFrame':true});
    // The active TV decoder may signal an initial adaptive rendition before
    // the display receives any video. Controls must stay behind the loader.
    events.add({'id': opens.last.arguments['id'], 'width': 1280, 'height': 720});
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byIcon(Icons.hourglass_top_rounded), findsOneWidget);
    expect(find.byType(CinemaTVControlSurface), findsNothing);
    expect(rendered, isNull);
    events.add({'id': opens.last.arguments['id'], 'firstFrame':true,
      'width': 1920, 'height': 800});
    await tester.pump();
    await tester.pump();
    expect(find.byIcon(Icons.hourglass_top_rounded), findsNothing);
    expect(opens, hasLength(2));
    expect(rendered, isNull);
    // Audio and position continue while the video freezes on frame two.
    for (var step=1;step<=15;step++) {
      await tester.pump(const Duration(milliseconds:200));
      events.add({
        'id':opens.last.arguments['id'],
        'positionMs':91000+200*step,
        'playing':true,
        if(step==1 || step%5==0)
          'tvDiagnostics':{'segment':1,'phase':'playing','time':200*step,
            'rendered':step<=5?2:step==10?15:39},
      });
      await tester.pump();
      if(step<15)expect(rendered,isNull);
    }
    expect(rendered, isTrue);
    await unmount(tester);
  });

  for (final autoPlay in [true, false]) {
    testWidgets(
      'cold-launch history resume keeps first Play and Space usable (autoPlay=$autoPlay)',
      (tester) async {
        await tester.runAsync(() async {
          await store.recordProgress(
            title: _title,
            routeIndex: 0,
            episodeIndex: 0,
            positionSeconds: 90,
            durationSeconds: 1200,
          );
          store.dispose();
          store = CinemaStore(
            file: File('${directory.path}/library.json'),
            defaults: [_source],
          );
          await store.load();
        });
        // Recreate the library and window bridge as on a fresh application
        // launch. A temporarily unordered native window is tested in the
        // production Swift controller check, before it is first shown.
        await mount(tester, {
          'autoPlay': autoPlay,
          'playResume': true,
          'playerDisableAnimations': true,
        }, renderToolbar: true);
        final player = backends.single;
        expect(player.opened!.start, const Duration(seconds: 90));
        expect(windowControls.blocksPlayback, isFalse);
        expect(player.state.playing, autoPlay);
        if (autoPlay) {
          await tester.sendKeyEvent(LogicalKeyboardKey.space);
          await tester.pumpAndSettle();
          expect(player.state.playing, isFalse);
        }
        await tester.tap(find.byTooltip('播放'));
        await tester.pumpAndSettle();
        expect(player.state.playing, isTrue);
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pumpAndSettle();
        expect(player.state.playing, isFalse);
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pumpAndSettle();
        expect(player.state.playing, isTrue);
        expect(backends.length, 1);
        expect(visibilityCalls, isNot(contains('hide')));
        expect(visibilityCalls, isNot(contains('show')));
        expect(tester.takeException(), isNull);
        await unmount(tester);
      },
    );
  }

  testWidgets(
    'first Space and toolbar Play recover after a missed window restore notification',
    (tester) async {
      await mount(tester, {
        'autoPlay': false,
        'playerDisableAnimations': true,
      }, renderToolbar: true);
      final player = backends.single;
      Future<void> missedRestore() async {
        // Reproduce the cache left by a missing native restore notification;
        // native event dispatch/deduplication is covered in the bridge tests.
        windowControls.hidden = true;
        await player.pause();
        await tester.pump();
        expect(windowControls.blocksPlayback, isTrue);
        expect(player.state.playing, isFalse);
        nativeWindowState['hidden'] = false;
      }

      await missedRestore();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(visibilityCalls, contains('state'));
      expect(windowControls.blocksPlayback, isFalse);
      expect(player.state.playing, isTrue);
      await missedRestore();
      await tester.tap(find.byTooltip('播放'));
      await tester.pumpAndSettle();
      expect(windowControls.blocksPlayback, isFalse);
      expect(player.state.playing, isTrue);
      expect(
        backends.length,
        1,
        reason: 'Recovery must keep the existing decoder and episode.',
      );
      await unmount(tester);
    },
  );

  testWidgets(
    'fullscreen waits for an in-flight PiP entry and restores level first',
    (tester) async {
      final sizing = Completer<void>();
      var top = false, full = false, blocked = false;
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        if (call.method == 'isFullScreen') return full;
        if (call.method == 'isAlwaysOnTop') return top;
        if (call.method == 'getBounds') {
          return {'x': 80.0, 'y': 50.0, 'width': 1200.0, 'height': 900.0};
        }
        if (call.method == 'setAlwaysOnTop') {
          top = (call.arguments as Map)['isAlwaysOnTop'] as bool;
        }
        if (call.method == 'setBounds' && top && !blocked) {
          blocked = true;
          await sizing.future;
        }
        if (call.method == 'setFullScreen') {
          expect(
            top,
            isFalse,
            reason:
                'AppKit must not receive fullscreen on a floating PiP window',
          );
          full = (call.arguments as Map)['isFullScreen'] as bool;
          messenger.handlePlatformMessage(
            channel.name,
            const StandardMethodCodec().encodeMethodCall(
              MethodCall('onEvent', {
                'eventName': full ? 'enter-full-screen' : 'leave-full-screen',
              }),
            ),
            (_) {},
          );
        }
        return null;
      });
      await mount(tester, {'autoPlay': true}, renderToolbar: true);
      await tester.tap(find.byTooltip('画中画'));
      await tester.pump();
      expect(blocked, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.pump();
      expect(calls, isNot(contains('setFullScreen')));
      sizing.complete();
      await tester.pumpAndSettle();
      expect(full, isTrue);
      expect(top, isFalse);
      expect(backends.single.state.playing, isTrue);
      await unmount(tester);
    },
  );

  testWidgets('failed PiP geometry rolls back the floating window level', (
    tester,
  ) async {
    var top = false, fail = true;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'isFullScreen') return false;
      if (call.method == 'isAlwaysOnTop') return top;
      if (call.method == 'getBounds') {
        return {'x': 80.0, 'y': 50.0, 'width': 1200.0, 'height': 900.0};
      }
      if (call.method == 'setAlwaysOnTop') {
        top = (call.arguments as Map)['isAlwaysOnTop'] as bool;
      }
      if (call.method == 'setBounds' && top && fail) {
        fail = false;
        throw PlatformException(code: 'fixture-size-failure');
      }
      return null;
    });
    await mount(tester, {'autoPlay': true}, renderToolbar: true);
    await tester.tap(find.byTooltip('画中画'));
    await tester.pumpAndSettle();
    expect(fail, isFalse);
    expect(top, isFalse);
    expect(find.byTooltip('画中画'), findsWidgets);
    await unmount(tester);
  });

  testWidgets(
    'native fullscreen entry clears PiP controls without reloading playback',
    (tester) async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'isFullScreen' || call.method == 'isAlwaysOnTop') {
          return false;
        }
        if (call.method == 'getBounds') {
          return {'x': 80.0, 'y': 50.0, 'width': 1200.0, 'height': 900.0};
        }
        return null;
      });
      await mount(tester, {'autoPlay': true}, renderToolbar: true);
      await tester.tap(find.byTooltip('画中画'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('退出画中画'), findsWidgets);
      messenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('onEvent', {'eventName': 'enter-full-screen'}),
        ),
        (_) {},
      );
      await tester.pumpAndSettle();
      expect(find.byTooltip('退出画中画'), findsNothing);
      expect(
        find.byType(CinemaRatingsPanel),
        findsNothing,
        reason: 'Fullscreen hides the details panel independently of PiP.',
      );
      messenger.handlePlatformMessage(
        channel.name,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('onEvent', {'eventName': 'leave-full-screen'}),
        ),
        (_) {},
      );
      await tester.pumpAndSettle();
      expect(find.byType(CinemaRatingsPanel), findsOneWidget);
      expect(backends.length, 1);
      expect(backends.single.state.playing, isTrue);
      await unmount(tester);
    },
  );

  testWidgets('in-player PiP preserves playback and restores details', (
    tester,
  ) async {
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == 'isFullScreen' || call.method == 'isAlwaysOnTop') {
        return false;
      }
      if (call.method == 'getBounds') {
        return {'x': 80.0, 'y': 50.0, 'width': 1200.0, 'height': 900.0};
      }
      return null;
    });
    await mount(tester, {'autoPlay': true}, renderToolbar: true);
    expect(find.byType(CinemaRatingsPanel), findsOneWidget);
    await tester.tap(find.byTooltip('画中画'));
    await tester.pumpAndSettle();
    expect(
      find.byType(CinemaRatingsPanel),
      findsNothing,
      reason: calls.join(','),
    );
    expect(
      calls,
      containsAll([
        'getBounds',
        'setAlwaysOnTop',
        'setAspectRatio',
        'setBounds',
      ]),
    );
    expect(backends.single.state.playing, isTrue);
    await tester.tap(find.byTooltip('退出画中画'));
    await tester.pumpAndSettle();
    expect(find.byType(CinemaRatingsPanel), findsOneWidget);
    expect(backends.single.state.playing, isTrue);
    await unmount(tester);
  });

  testWidgets(
    'duration alone is not ready; repeated TLS failure advances before the startup deadline',
    (tester) async {
      await mount(tester, {'autoPlay': true}, stallFirst: true);
      expect(find.text('正在加载视频'), findsOneWidget);
      final first = backends.single;
      const failure = PlayerLog(
        prefix: 'tls',
        level: 'error',
        text: 'mbedtls_ssl_handshake returned -0x4e',
      );
      first.reportLog(failure);
      first.reportLog(failure);
      await tester.pump();
      final started = tester.binding.clock.now();
      await tester.pump(const Duration(seconds: 7));
      await tester.pumpAndSettle();
      expect(
        tester.binding.clock.now().difference(started).inSeconds,
        lessThan(15),
      );
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      expect(backends.length, 2);
      expect(backends.last.opened!.uri, endsWith('/backup.mp4'));
      expect(first.disposed, isTrue);
      await unmount(tester);
    },
  );

  testWidgets(
    'toolbar speed selection and next/previous actually reach the active player',
    (tester) async {
      await mount(tester, {'autoPlay': true}, renderToolbar: true);
      await tester.ensureVisible(find.byTooltip('倍速'));
      await tester.tap(find.byTooltip('倍速'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('1.5×').last);
      await tester.pumpAndSettle();
      expect(backends.last.state.rate, 1.5);
      await tester.ensureVisible(find.byTooltip('下一集'));
      await tester.tap(find.byTooltip('下一集'));
      await tester.pumpAndSettle();
      expect(backends.last.opened!.uri, 'https://fixture.invalid/2.mp4');
      expect(backends.last.state.rate, 1.5);
      await tester.ensureVisible(find.byTooltip('上一集'));
      await tester.tap(find.byTooltip('上一集'));
      await tester.pumpAndSettle();
      expect(backends.last.opened!.uri, 'https://fixture.invalid/1.mp4');
      expect(backends.last.state.rate, 1.5);
      expect(
        tester
            .widget<IconButton>(
              find.widgetWithIcon(IconButton, Icons.skip_previous_rounded),
            )
            .onPressed,
        isNull,
      );
      await unmount(tester);
    },
  );

  for (final (section, first, second) in [('正片', 0, 2), ('加更', 1, 3)]) {
    testWidgets('variety $section keeps its play order after switching routes', (
      tester,
    ) async {
      const episodes = [
        CinemaEpisode(name: '第1期上', url: 'https://fixture.invalid/main1.mp4'),
        CinemaEpisode(name: '第1期加更', url: 'https://fixture.invalid/extra1.mp4'),
        CinemaEpisode(name: '第2期上', url: 'https://fixture.invalid/main2.mp4'),
        CinemaEpisode(name: '第2期加更', url: 'https://fixture.invalid/extra2.mp4'),
      ];
      final show = CinemaTitle(
        id: _title.id,
        sourceId: _source.id,
        title: '旅行节目',
        category: '大陆综艺',
        routes: [
          const CinemaRoute(name: 'mp4', episodes: episodes),
          CinemaRoute(
            name: 'backup mp4',
            episodes: [
              CinemaEpisode(
                name: episodes[first].name,
                url: 'https://fixture.invalid/backup.mp4',
              ),
              const CinemaEpisode(
                name: '第1期花絮',
                url: 'https://fixture.invalid/special.mp4',
              ),
            ],
          ),
        ],
      );
      final rows = CinemaShowGuide().build([show], (_) => _source);
      final selected = rows.singleWhere(
        (row) => row.candidate.episode == episodes[first],
      );
      await mount(
        tester,
        {'autoPlayNext': true},
        initialEpisode: first,
        selectedTitle: show,
        showPlaylist: CinemaShowPlaylist.select(rows, selected),
        failFirst: true,
        renderToolbar: true,
      );
      expect(backends.last.opened!.uri, 'https://fixture.invalid/backup.mp4');
      final next = find.widgetWithIcon(IconButton, Icons.skip_next_rounded);
      final previous = find.widgetWithIcon(
        IconButton,
        Icons.skip_previous_rounded,
      );
      expect(tester.widget<IconButton>(previous).onPressed, isNull);
      await tester.ensureVisible(next);
      await tester.tap(next);
      await tester.pumpAndSettle();
      expect(backends.last.opened!.uri, episodes[second].url);
      expect(tester.widget<IconButton>(next).onPressed, isNull);
      await tester.ensureVisible(previous);
      await tester.tap(previous);
      await tester.pumpAndSettle();
      expect(backends.last.opened!.uri, episodes[first].url);
      backends.last.complete();
      await tester.pumpAndSettle();
      expect(backends.last.opened!.uri, episodes[second].url);
      final lastPlayer = backends.last;
      lastPlayer.complete();
      await tester.pumpAndSettle();
      expect(backends.last, same(lastPlayer));
      await unmount(tester);
    });
  }

  testWidgets(
    'narrow player keeps episodes and extra controls reachable without overflow',
    (tester) async {
      await mount(
        tester,
        {'autoPlay': true},
        renderToolbar: true,
        viewport: const Size(440, 820),
      );
      expect(find.byTooltip('下一集'), findsOneWidget);
      expect(find.byTooltip('线路 / 选集'), findsOneWidget);
      expect(find.byTooltip('更多选项'), findsNothing);
      for (final label in ['下载选集', 'NAS 用户配对', '超分辨率']) {
        expect(find.text(label), findsWidgets);
      }
      expect(find.byTooltip('画中画'), findsWidgets);
      expect(find.byTooltip('倍速'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await unmount(tester);
    },
  );

  for (final fullscreen in [false, true]) {
    testWidgets(
      'next episode is available in fullscreen=$fullscreen and disabled at end',
      (tester) async {
        await mount(tester, {'autoPlay': true}, renderToolbar: true);
        if (fullscreen) {
          final done = Completer<void>();
          messenger.handlePlatformMessage(
            channel.name,
            const StandardMethodCodec().encodeMethodCall(
              const MethodCall('onEvent', {'eventName': 'enter-full-screen'}),
            ),
            (_) => done.complete(),
          );
          await done.future;
          await tester.pumpAndSettle();
        }
        final next = find.widgetWithIcon(IconButton, Icons.skip_next_rounded);
        expect(next, findsOneWidget);
        await tester.ensureVisible(next);
        await tester.tap(next);
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pumpAndSettle();
        expect(backends.last.opened!.uri, 'https://fixture.invalid/2.mp4');
        expect(backends.last.state.playing, isTrue);
        expect(tester.widget<IconButton>(next).onPressed, isNull);
        await unmount(tester);
      },
    );
  }
  testWidgets(
    'offline media opens local file and shares original online history identity',
    (tester) async {
      final local = File('${directory.path}/offline.mp4');
      await tester.runAsync(() async {
        await local.writeAsBytes([0, 1, 2, 3]);
        await store.recordProgress(
          title: _title,
          routeIndex: 0,
          episodeIndex: 0,
          positionSeconds: 42,
          durationSeconds: 1200,
        );
      });
      await mount(
        tester,
        {'autoPlay': true, 'privateMode': false},
        offlinePaths: {'https://fixture.invalid/1.mp4': local.path},
      );
      expect(
        backends.single.opened!.uri.replaceAll('\\', '/'),
        local.path.replaceAll('\\', '/'),
      );
      expect(backends.single.state.position.inSeconds, 42);
      expect(find.text('离线播放'), findsOneWidget);
      await unmount(tester);
      expect(store.historyFor(_title)!.title.key, _title.key);
    },
  );

  testWidgets(
    'Windows fullscreen toggles immediately without AppKit events or reload',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() {
        debugDefaultTargetPlatformOverride = null;
        messenger.setMockMethodCallHandler(DesktopFullscreen.channel, null);
      });
      var full = false;
      final transitions = <bool>[];
      messenger.setMockMethodCallHandler(DesktopFullscreen.channel, (
        call,
      ) async {
        if (call.method == 'isFullscreen') return full;
        if (call.method == 'setFullscreen') {
          full = (call.arguments as Map)['isFullScreen'] as bool;
          transitions.add(full);
          return null; // No window_manager enter/leave animation events on Win32.
        }
        throw StateError('Unexpected native call');
      });
      await mount(tester, {'autoPlay': true});
      final player = backends.single;
      final originalSurface = tester.element(find.text('fake video'));
      await player.seek(const Duration(seconds: 90));
      for (var i = 0; i < 4; i++) {
        // Each pair starts after Flutter's double-click cooldown.
        await tester.pump(const Duration(milliseconds: 350));
        final surface = tester.getCenter(find.byType(CinemaVideoGestures));
        await tester.tapAt(surface);
        await tester.pump(const Duration(milliseconds: 80));
        await tester.tapAt(surface);
        await tester.pump(const Duration(milliseconds: 250));
        expect(transitions.length, i + 1);
        expect(player.state.playing, isTrue);
        expect(player.state.position.inSeconds, 90);
        expect(player.pauses, 0);
        expect(backends.length, 1);
        expect(
          identical(tester.element(find.text('fake video')), originalSurface),
          isTrue,
        );
      }
      expect(transitions, [true, false, true, false]);
      await unmount(tester);
      debugDefaultTargetPlatformOverride = null;
    },
  );

  for (final initiallyPlaying in [true, false]) {
    testWidgets(
      'fullscreen entry and exit preserve playing=$initiallyPlaying without reloading',
      (tester) async {
        var fullScreen = false;
        final transitions = <bool>[];
        await mount(tester, {
          'autoPlay': initiallyPlaying,
          'backgroundPlayback': false,
        });
        messenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'isFullScreen') return fullScreen;
          if (call.method == 'setFullScreen') {
            fullScreen = (call.arguments as Map)['isFullScreen'] as bool;
            transitions.add(fullScreen);
            tester.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.hidden,
            );
            tester.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.paused,
            );
            final done = Completer<void>();
            messenger.handlePlatformMessage(
              channel.name,
              const StandardMethodCodec().encodeMethodCall(
                MethodCall('onEvent', {
                  'eventName': fullScreen
                      ? 'enter-full-screen'
                      : 'leave-full-screen',
                }),
              ),
              (_) => done.complete(),
            );
            await done.future;
            tester.binding.handleAppLifecycleStateChanged(
              AppLifecycleState.resumed,
            );
          }
          return null;
        });
        final player = backends.single;
        await player.seek(const Duration(seconds: 90));
        for (var i = 0; i < 2; i++) {
          final surface = tester.getCenter(find.byType(CinemaVideoGestures));
          await tester.tapAt(surface);
          await tester.pump(const Duration(milliseconds: 80));
          await tester.tapAt(surface);
          await tester.pumpAndSettle();
          expect(player.state.playing, initiallyPlaying);
          expect(player.pauses, 0);
          expect(backends.length, 1);
          expect(player.state.position.inSeconds, 90);
        }
        expect(transitions, [true, false]);
        await unmount(tester);
      },
    );
  }

  testWidgets(
    'shared defaults reach playback; custom seeking and speed keys run actual actions',
    (tester) async {
      await mount(tester, {
        'defaultPlaySpeed': 1.75,
        'defaultVolume': 37.0,
        'arrowKeySkipTime': 7,
        'buttonSkipTime': 45,
        'autoPlay': false,
        'playerControllerLayerDisappearTime': 5500,
        'playerDisableAnimations': true,
      });
      final player = backends.single;
      expect(player.state.rate, 1.75);
      expect(player.state.volume, 37);
      expect(player.state.playing, isFalse);
      final controls = tester.widget<MaterialDesktopVideoControlsTheme>(
        find.byType(MaterialDesktopVideoControlsTheme),
      );
      expect(
        controls.normal.controlsHoverDuration,
        const Duration(milliseconds: 5500),
      );
      expect(controls.normal.controlsTransitionDuration, Duration.zero);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
      await tester.pump();
      expect(player.state.position.inSeconds, 7);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(player.state.position.inSeconds, 7);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
      await tester.pump();
      expect(player.state.position.inSeconds, 52);
      await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
      await tester.pump();
      expect(player.state.rate, 2);
      // The unbound arrow key can move focus into a control. Return focus to
      // the video before asserting the player's Space shortcut.
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      FocusScope.of(tester.element(find.text('fake video'))).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(player.state.playing, isTrue);
      await unmount(tester);
      expect(player.disposed, isTrue);
    },
  );

  for (final width in [720.0, 1200.0]) {
    testWidgets('Mac volume is directly reachable at width $width', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      await mount(tester, {'defaultVolume': 80.0}, renderToolbar: true,
          viewport: Size(width, 800));
      final volume = find.byKey(const ValueKey('cinema-fixed-volume'));
      expect(volume.hitTestable(), findsOneWidget);
      final previous = backends.last.state.volume;
      await tester.tap(find.byTooltip('静音').hitTestable());
      await tester.pumpAndSettle();
      expect(backends.last.state.volume, 0);
      await tester.tap(find.byTooltip('取消静音').hitTestable());
      await tester.pumpAndSettle();
      expect(backends.last.state.volume, previous);
      await unmount(tester);
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets(
    'Mac cinema fills the first viewport and waits for real video dimensions',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      const soundChannel = MethodChannel('naku/desktop-controls');
      final soundCalls = <MethodCall>[];
      messenger.setMockMethodCallHandler(soundChannel, (call) async {
        soundCalls.add(call);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(soundChannel, null));
      await mount(tester, {}, stallFirst: true, renderToolbar: true);
      final viewport = find.byKey(const ValueKey('cinema-mac-player-viewport'));
      expect(tester.getRect(viewport), const Rect.fromLTWH(0, 0, 1200, 900));
      expect(find.byType(AppBar), findsNothing);
      expect(
        find.byKey(ValueKey('playback-route:${_title.key}:0')),
        findsNothing,
      );
      final entrance = tester.state<CinemaPlayerEntranceState>(
        find.byType(CinemaPlayerEntrance),
      );
      await tester.pump(const Duration(milliseconds: 600));
      expect(entrance.debugPhase, 'waiting');
      expect(entrance.debugIsBreathing, isTrue);
      final frames = entrance.debugFrameCount;
      final waitingExtent = entrance.debugLampExtent;
      await tester.pump(const Duration(seconds: 3));
      expect(entrance.debugFrameCount, greaterThan(frames));
      expect(entrance.debugLampExtent, waitingExtent);
      expect(
        soundCalls.where((c) => c.method == 'playCinemaStartupSound'),
        isEmpty,
      );
      expect(find.byType(CircularProgressIndicator), findsNothing);
      final loadStatus = find.byKey(const ValueKey('cinema-startup-status'));
      expect(tester.widget<Text>(loadStatus).data, '正在加载视频');
      expect(find.text('启用视频直连并重试'), findsNothing);
      expect(find.text('取消'), findsNothing);
      expect(find.byTooltip('取消加载'), findsNothing);
      expect(find.byTooltip('返回片库').hitTestable(), findsOneWidget);
      expect(entrance.debugLoadStage, CinemaPlayerLoadStage.opening);
      final openingExtent = entrance.debugLampExtent;
      backends.single.reportBuffering(true);
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(entrance.debugLampExtent, openingExtent);
      backends.single.reportBuffering(false);
      await tester.pump();
      final backend = backends.single;
      final scroll = tester
          .widget<SingleChildScrollView>(
            find.byKey(const ValueKey('cinema-mac-page-scroll')),
          )
          .controller!;
      scroll.jumpTo(600);
      await tester.pump();
      expect(backends, [backend]);
      expect(backend.disposed, isFalse);
      scroll.jumpTo(0);
      backend.emitVideoDimensions();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(entrance.debugPhase, 'lighting');
      expect(find.byKey(const ValueKey('cinema-startup-status')), findsNothing);
      expect(
        soundCalls.where((c) => c.method == 'playCinemaStartupSound'),
        hasLength(1),
      );
      await tester.pump(const Duration(milliseconds: 1700));
      await tester.pump();
      expect(entrance.debugPhase, 'complete');
      expect(backends, [backend]);
      final chooser = find.byKey(const ValueKey('cinema-mac-episode-chooser'));
      expect(tester.getTopLeft(chooser).dy, greaterThanOrEqualTo(900));
      expect(chooser.hitTestable(), findsNothing);
      expect(find.text('在线搜索字幕'), findsNothing);
      expect(find.text('保存截图'), findsNothing);
      expect(find.text('NAS 用户配对'), findsNothing);
      expect(find.byTooltip('选集').hitTestable(), findsOneWidget);
      await tester.tap(find.byTooltip('片源').hitTestable());
      await tester.pumpAndSettle();
      for (var route = 0; route < 3; route++) {
        expect(
          find.byKey(ValueKey('playback-route:${_title.key}:$route')),
          findsOneWidget,
        );
      }
      expect(find.text('第1集'), findsNothing);
      expect(find.text('第2集'), findsNothing);
      expect(find.text('重新测速'), findsOneWidget);
      await tester.tap(find.byType(CloseButton).last);
      await tester.pumpAndSettle();
      expect(backends, [backend]);
      await tester.tap(find.byTooltip('播放选项'));
      await tester.pumpAndSettle();
      expect(find.text('播放速度'), findsOneWidget);
      await tester.tap(find.byTooltip('加快'));
      await tester.pumpAndSettle();
      expect(backend.state.rate, 1.25);
      await tester.tap(find.byTooltip('减慢'));
      await tester.pumpAndSettle();
      expect(backend.state.rate, 1.0);
      expect(find.text('保存截图'), findsNothing);
      await tester.tap(find.text('更多工具'));
      await tester.pumpAndSettle();
      expect(find.text('在线搜索字幕'), findsOneWidget);
      expect(find.text('保存截图'), findsOneWidget);
      expect(find.text('NAS 用户配对'), findsOneWidget);
      expect(find.text('超分辨率'), findsOneWidget);
      expect(find.text('播放线路测速'), findsOneWidget);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      await tester.ensureVisible(chooser);
      await tester.pumpAndSettle();
      expect(chooser.hitTestable(), findsOneWidget);
      await tester.tap(chooser);
      await tester.pumpAndSettle();
      expect(
        find.byKey(ValueKey('playback-route:${_title.key}:2')),
        findsNothing,
      );
      expect(find.text('重新测速'), findsNothing);
      expect(find.text('第2集'), findsOneWidget);
      await tester.tap(find.byType(CloseButton).last);
      await tester.pumpAndSettle();
      expect(backends, [backend]);
      expect(backend.disposed, isFalse);
      await unmount(tester);
      expect(backend.disposed, isTrue);
      debugDefaultTargetPlatformOverride = null;
    },
  );

  for (final fullscreen in [false, true]) {
    testWidgets('Mac pickers isolate episode and source at 440px, fullscreen=$fullscreen', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      await mount(
        tester, {}, viewport: const Size(440, 820), renderToolbar: true,
      );
      if (fullscreen) {
        final done = Completer<void>();
        messenger.handlePlatformMessage(
          channel.name,
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('onEvent', {'eventName': 'enter-full-screen'}),
          ),
          (_) => done.complete(),
        );
        await done.future;
        await tester.pumpAndSettle();
      }

      await tester.tap(find.byTooltip('片源').hitTestable());
      await tester.pumpAndSettle();
      final unmatched = find.byKey(ValueKey('playback-route:${_title.key}:2'));
      expect(tester.widget<ChoiceChip>(unmatched).onSelected, isNull);
      expect(find.text('第2集'), findsNothing);
      await backends.single.seek(const Duration(seconds: 87));
      await backends.single.pause();
      await tester.pump();
      await tester.tap(find.byKey(ValueKey('playback-route:${_title.key}:1')));
      await tester.pumpAndSettle();
      expect(find.byType(CloseButton), findsNothing);
      expect(backends.last.opened!.uri, endsWith('/backup.mp4'));
      expect(backends.last.opened!.start, const Duration(seconds: 87));
      expect(find.byTooltip('选集').hitTestable(), findsOneWidget);
      expect(backends.last.state.playing, isFalse);

      await tester.tap(find.byTooltip('片源').hitTestable());
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('playback-route:${_title.key}:0')));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('选集').hitTestable());
      await tester.pumpAndSettle();
      expect(find.text('重新测速'), findsNothing);
      expect(unmatched, findsNothing);
      await tester.tap(find.widgetWithText(OutlinedButton, '第2集'));
      await tester.pumpAndSettle();
      expect(find.byType(CloseButton), findsNothing);
      expect(backends.last.opened!.uri, endsWith('/2.mp4'));
      expect(tester.takeException(), isNull);
      await unmount(tester);
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('Mac lists movie editions under sources and keeps split films under episodes', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final movie = _title.copyWith(category: '剧情片', routes: [
      CinemaRoute(name: '普通线路', episodes: [
        for (final version in ['HD', '4K', 'TC'])
          CinemaEpisode(name: version, url: 'https://fixture.invalid/$version.mp4'),
      ]),
    ]);
    await mount(tester, {}, selectedTitle: movie, renderToolbar: true);
    expect(find.byTooltip('选集'), findsNothing);
    await backends.single.seek(const Duration(seconds: 92));
    await tester.tap(find.byTooltip('片源'));
    await tester.pumpAndSettle();
    final version = find.byKey(ValueKey('playback-version:${movie.key}:0:1'));
    expect(find.text('Fixture · 普通线路 · TC'), findsOneWidget);
    await tester.tap(version);
    await tester.pumpAndSettle();
    expect(backends.last.opened!.uri, endsWith('/4K.mp4'));
    expect(backends.last.opened!.start, const Duration(seconds: 92));
    final playingEdition = backends.last;
    await tester.tap(find.byTooltip('片源'));
    await tester.pumpAndSettle();
    await tester.tap(version);
    await tester.pumpAndSettle();
    expect(backends.last, same(playingEdition));
    expect(find.byType(CloseButton), findsNothing);
    await unmount(tester);

    final multipart = movie.copyWith(routes: [
      CinemaRoute(name: '上下集', episodes: [
        for (final (index, part) in ['上集', '下集'].indexed)
          CinemaEpisode(name: part, url: 'https://fixture.invalid/part-$index.mp4'),
      ]),
    ]);
    await mount(tester, {}, selectedTitle: multipart, renderToolbar: true);
    await tester.tap(find.byTooltip('选集'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(OutlinedButton, '下集'));
    await tester.pumpAndSettle();
    final secondPart = backends.last;
    expect(secondPart.opened!.uri, endsWith('/part-1.mp4'));
    await tester.tap(find.byTooltip('选集'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(OutlinedButton, '下集'));
    await tester.pumpAndSettle();
    expect(backends.last, same(secondPart));
    expect(find.byType(CloseButton), findsNothing);
    await unmount(tester);
    debugDefaultTargetPlatformOverride = null;
  });

  for (final tv in [false, true]) {
    testWidgets(
      'Android programme follows playback and keeps editions separate, TV=$tv',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        NakuDevice.isTV = tv;
        addTearDown(() {
          NakuDevice.isTV = false;
          debugDefaultTargetPlatformOverride = null;
        });
        final show = CinemaTitle(
          id: _title.id,
          sourceId: _source.id,
          title: '后会友期',
          category: '大陆综艺',
          year: '2026',
          routes: [
            const CinemaRoute(
              name: 'date',
              episodes: [
                CinemaEpisode(
                  name: '第20261217期下',
                  url: 'https://fixture.invalid/current.mp4',
                ),
                CinemaEpisode(
                  name: '20261218沉浸版下',
                  url: 'https://fixture.invalid/immersive.mp4',
                ),
                CinemaEpisode(
                  name: '第10期下加更版',
                  url: 'https://fixture.invalid/bonus.mp4',
                ),
                CinemaEpisode(
                  name: '第10期下抢鲜版',
                  url: 'https://fixture.invalid/advance.mp4',
                ),
              ],
            ),
            CinemaRoute(
              name: 'numbers',
              episodes: [
                for (var i = 1; i <= 10; i++)
                  for (final part in ['上', '下'])
                    CinemaEpisode(
                      name: '第$i期$part',
                      url: 'https://fixture.invalid/$i-$part.mp4',
                    ),
              ],
            ),
          ],
        );
        await mount(
          tester,
          {},
          selectedTitle: show,
          viewport: tv ? const Size(960, 540) : const Size(390, 844),
          mobileControls: !tv,
          renderToolbar: !tv,
        );
        String? heading() => tester
            .widget<Text>(
              find.byKey(
                ValueKey(tv ? 'tv-now-playing' : 'mobile-now-playing'),
              ),
            )
            .data;
        if (tv) {
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
          await tester.pump();
          expect(FocusManager.instance.primaryFocus?.debugLabel, 'TV episodes');
          await tester.sendKeyEvent(LogicalKeyboardKey.select);
        } else {
          await tester.tap(find.byIcon(Icons.swap_horiz).first);
          await tester.pump(const Duration(milliseconds: 380));
        }
        await tester.pumpAndSettle();
        CinemaShowCalendar.register(show, {
          'rows': [
            for (final part in ['上', '下'])
              {'issue': 10, 'date': '20261217', 'half': part, 'edition': '正片'},
            {'issue': 10, 'date': '20261218', 'half': '下', 'edition': '沉浸'},
          ],
        });
        await tester.pumpAndSettle();
        if (tv) {
          final picker = tester.widget<CinemaTVEpisodePicker>(
            find.byType(CinemaTVEpisodePicker),
          );
          expect(picker.labels, hasLength(20));
          expect(picker.labels[picker.current], '第10期下');
          expect(find.text('第10期下').hitTestable(), findsOneWidget);
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
          await tester.pumpAndSettle();
          expect(
            FocusManager.instance.primaryFocus?.debugLabel,
            'TV programme 正片',
          );
          for (var i = 0; i < 2; i++) {
            await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
            await tester.pumpAndSettle();
          }
          expect(
            FocusManager.instance.primaryFocus?.debugLabel,
            'TV programme 沉浸',
          );
          await tester.sendKeyEvent(LogicalKeyboardKey.select);
          await tester.pumpAndSettle();
          expect(
            tester
                .widget<CinemaTVEpisodePicker>(
                  find.byType(CinemaTVEpisodePicker),
                )
                .labels,
            ['第10期下 · 沉浸版'],
          );
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
          await tester.pumpAndSettle();
          await tester.sendKeyEvent(LogicalKeyboardKey.select);
        } else {
          final active = find.widgetWithText(ListTile, '第10期下').hitTestable();
          expect(tester.widget<ListTile>(active).selected, isTrue);
          expect(find.text('20 项').hitTestable(), findsOneWidget);
          await tester.tap(find.widgetWithText(ChoiceChip, '沉浸').hitTestable());
          await tester.pumpAndSettle();
          expect(find.text('1 项').hitTestable(), findsOneWidget);
          await tester.tap(
            find.widgetWithText(ListTile, '第10期下 · 沉浸版').hitTestable(),
          );
          await tester.pump(const Duration(milliseconds: 380));
        }
        await tester.pumpAndSettle();
        expect(backends.last.opened!.uri, endsWith('immersive.mp4'));
        expect(heading(), contains('第10期下 · 沉浸版'));
        expect(backends.length, 2);
        await unmount(tester);
        NakuDevice.isTV = false;
        debugDefaultTargetPlatformOverride = null;
      },
    );
  }

  testWidgets(
    'Mac live episode name, selected row, visible count and raw date search agree',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final show = CinemaTitle(
        id: _title.id,
        sourceId: _source.id,
        title: '后会友期',
        category: '大陆综艺',
        year: '2026',
        routes: [
          const CinemaRoute(
            name: 'date',
            episodes: [
              CinemaEpisode(
                name: '第20261217期下',
                url: 'https://fixture.invalid/actual.mp4',
              ),
              CinemaEpisode(
                name: '20261218沉浸版下',
                url: 'https://fixture.invalid/extra.mp4',
              ),
            ],
          ),
          CinemaRoute(
            name: 'numbers',
            episodes: [
              for (var n = 1; n <= 10; n++)
                for (final part in n < 3 ? [''] : ['上', '下'])
                  CinemaEpisode(
                    name: '第$n期$part',
                    url:
                        'https://fixture.invalid/$n-${part == '上' ? 'up' : 'other'}.mp4',
                  ),
            ],
          ),
        ],
      );
      CinemaShowCalendar.register(show, {
        'rows': [
          for (final part in ['上', '下'])
            {'issue': 10, 'date': '20261217', 'half': part, 'edition': '正片'},
          {'issue': 10, 'date': '20261218', 'half': '下', 'edition': '沉浸'},
        ],
      });
      await mount(tester, {}, selectedTitle: show, renderToolbar: true);
      String? text(String key) =>
          tester.widget<Text>(find.byKey(ValueKey(key))).data;
      expect(backends.single.opened!.uri, endsWith('actual.mp4'));
      expect(text('mac-now-playing'), '后会友期 · 第10期下');
      await tester.tap(find.byTooltip('选集'));
      await tester.pumpAndSettle();
      expect(text('playlist-visible-count'), '18 项');
      final selected = find.widgetWithText(ListTile, '第10期下');
      expect(selected.hitTestable(), findsOneWidget);
      expect(tester.widget<ListTile>(selected).selected, isTrue);
      await tester.tap(find.widgetWithText(ChoiceChip, '沉浸'));
      await tester.pumpAndSettle();
      expect(text('playlist-visible-count'), '1 项');
      expect(find.widgetWithText(ListTile, '第10期下 · 沉浸版'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '第20261217期下');
      await tester.pumpAndSettle();
      expect(text('playlist-visible-count'), '1 项');
      expect(tester.widget<ListTile>(selected).selected, isTrue);
      await tester.tap(find.byType(CloseButton).last);
      await tester.pumpAndSettle();
      expect(backends.length, 1);
      await unmount(tester);
      debugDefaultTargetPlatformOverride = null;
    },
  );

  testWidgets(
    'Mac late calendar updates a narrow title, the open picker and navigation',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final show = CinemaTitle(
        id: _title.id,
        sourceId: _source.id,
        title: '名字很长的周末户外旅行节目第十一季',
        category: '综艺',
        routes: const [
          CinemaRoute(
            name: 'A',
            episodes: [
              CinemaEpisode(
                name: '第20261218期',
                url: 'https://fixture.invalid/dated.mp4',
              ),
              CinemaEpisode(
                name: '第10期加更版',
                url: 'https://fixture.invalid/nextbonus.mp4',
              ),
              CinemaEpisode(
                name: '第11期下',
                url: 'https://fixture.invalid/nextmain.mp4',
              ),
            ],
          ),
        ],
      );
      await mount(
        tester,
        {},
        viewport: const Size(440, 820),
        selectedTitle: show,
        renderToolbar: true,
      );
      await tester.tap(find.byTooltip('选集'));
      await tester.pumpAndSettle();
      CinemaShowCalendar.register(show, {
        'rows': [
          {
            'issue': 9,
            'date': '20261218',
            'half': '',
            'edition': '加更',
            'seconds': 2400,
          },
          {
            'issue': 10,
            'date': '20261225',
            'half': '',
            'edition': '加更',
            'seconds': 2340,
          },
          {
            'issue': 11,
            'date': '20261224',
            'half': '下',
            'edition': '正片',
            'seconds': 4000,
          },
        ],
      });
      CinemaShowCalendar.of(show)!
          .recordDuration(show.routes.first.episodes.first.url, 2400);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '加更'))
            .selected,
        isTrue,
      );
      expect(
        tester
            .widget<ListTile>(find.widgetWithText(ListTile, '第9期 · 加更版'))
            .selected,
        isTrue,
      );
      await tester.tap(find.byType(CloseButton).last);
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('mac-now-playing'))).data,
        '第9期 · 加更版',
      );
      await tester.tap(find.byTooltip('下一集'));
      await tester.pumpAndSettle();
      expect(backends.last.opened!.uri, endsWith('nextbonus.mp4'));
      await unmount(tester);
      debugDefaultTargetPlatformOverride = null;
    },
  );

  testWidgets(
    'Mac heading and selection follow actual broadcast through route switches and autoplay',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final show = CinemaTitle(
        id: _title.id,
        sourceId: _source.id,
        title: '旅行节目第六季',
        category: '大陆综艺',
        routes: const [
          CinemaRoute(
            name: 'A',
            episodes: [
              CinemaEpisode(
                name: '第 15 集 第9期上：重逢',
                url: 'https://fixture.invalid/a-up.mp4',
              ),
              CinemaEpisode(
                name: '第 16 集 第九期（下）：回到海边',
                url: 'https://fixture.invalid/a-down.mp4',
              ),
              CinemaEpisode(
                name: '第 17 集 第10期上',
                url: 'https://fixture.invalid/a-next.mp4',
              ),
            ],
          ),
          CinemaRoute(
            name: 'B',
            episodes: [
              CinemaEpisode(
                name: '第20261210期下',
                url: 'https://fixture.invalid/b-down.mp4',
              ),
              CinemaEpisode(
                name: '第9期加更',
                url: 'https://fixture.invalid/b-extra.mp4',
              ),
              CinemaEpisode(
                name: '第20261210期上',
                url: 'https://fixture.invalid/b-up.mp4',
              ),
              CinemaEpisode(
                name: '第10期上',
                url: 'https://fixture.invalid/b-next.mp4',
              ),
            ],
          ),
        ],
      );
      CinemaShowCalendar.register(show, {
        'rows': [
          for (final part in ['上', '下'])
            {'issue': 9, 'date': '20261210', 'half': part, 'edition': '正片'},
          {'issue': 10, 'date': '20261217', 'half': '上', 'edition': '正片'},
        ],
      });
      await mount(
        tester,
        {'autoPlayNext': true},
        selectedTitle: show,
        renderToolbar: true,
      );
      String? heading() => tester
          .widget<Text>(find.byKey(const ValueKey('mac-now-playing')))
          .data;
      expect(heading(), '旅行节目第六季 · 第9期上 · 重逢');
      await tester.tap(find.byTooltip('下一集'));
      await tester.pumpAndSettle();
      expect(backends.last.opened!.uri, endsWith('/a-down.mp4'));
      expect(heading(), '旅行节目第六季 · 第9期下 · 回到海边');
      await tester.tap(find.byTooltip('片源'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('playback-route:${show.key}:1')));
      await tester.pumpAndSettle();
      expect(backends.last.opened!.uri, endsWith('/b-down.mp4'));
      expect(heading(), '旅行节目第六季 · 第9期下 · 回到海边');
      await tester.tap(find.byTooltip('选集'));
      await tester.pumpAndSettle();
      final selected = find.widgetWithText(ListTile, '第9期下 · 回到海边');
      expect(tester.widget<ListTile>(selected).selected, isTrue);
      final count = backends.length;
      await tester.tap(selected);
      await tester.pumpAndSettle();
      expect(backends.length, count);
      backends.last.complete();
      await tester.pumpAndSettle();
      expect(backends.last.opened!.uri, endsWith('/b-next.mp4'));
      expect(heading(), '旅行节目第六季 · 第10期上');
      await unmount(tester);
      debugDefaultTargetPlatformOverride = null;
    },
  );

  testWidgets('Mac bonus autoplay stays within the playing edition', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final show = CinemaTitle(
      id: _title.id,
      sourceId: _source.id,
      title: '郊游实录',
      category: '综艺',
      routes: const [
        CinemaRoute(
          name: 'mp4',
          episodes: [
            CinemaEpisode(name: '第1期', url: 'https://fixture.invalid/main.mp4'),
            CinemaEpisode(
              name: '加更版第1期',
              url: 'https://fixture.invalid/plus.mp4',
            ),
            CinemaEpisode(
              name: '沉浸版第1期',
              url: 'https://fixture.invalid/long.mp4',
            ),
            CinemaEpisode(
              name: '抢鲜版第1期',
              url: 'https://fixture.invalid/short.mp4',
            ),
            CinemaEpisode(
              name: '沉浸版第2期',
              url: 'https://fixture.invalid/next.mp4',
            ),
          ],
        ),
      ],
    );
    await mount(
      tester,
      {'autoPlayNext': true},
      selectedTitle: show,
      renderToolbar: true,
      initialEpisode: 2,
    );
    await tester.tap(find.byTooltip('选集'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '沉浸')).selected,
      isTrue,
    );
    expect(find.widgetWithText(ListTile, '第1期 · 抢鲜版'), findsNothing);
    await tester.tap(find.byType(CloseButton).last);
    await tester.pumpAndSettle();
    backends.last.complete();
    await tester.pumpAndSettle();
    expect(backends.last.opened!.uri, endsWith('/next.mp4'));
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('mac-now-playing'))).data,
      '郊游实录 · 第2期 · 沉浸版',
    );
    await unmount(tester);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('Mac variety pickers keep extras and source navigation independent', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final show = _title.copyWith(category: '大陆综艺', routes: [
      for (final source in ['A', 'B'])
        CinemaRoute(name: source, episodes: [
          for (var issue = 1; issue <= 2; issue++)
            for (final section in ['正片', '加更'])
              CinemaEpisode(
                name: '第$issue期$section',
                url: 'https://fixture.invalid/$source/$issue-${section == '正片' ? 'main' : 'extra'}.mp4',
              ),
        ]),
      const CinemaRoute(name: '正片', episodes: [
        CinemaEpisode(name: '第1期正片', url: 'https://fixture.invalid/1.mp4'),
      ]),
    ]);
    await mount(tester, {}, selectedTitle: show, renderToolbar: true);
    await tester.tap(find.byTooltip('选集'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, '加更'));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(
      of: find.byType(CinemaShowPicker), matching: find.byType(ListTile),
    ).first);
    await tester.pumpAndSettle();
    expect(backends.last.opened!.uri, endsWith('/A/1-extra.mp4'));

    await tester.tap(find.byTooltip('片源'));
    await tester.pumpAndSettle();
    expect(find.byType(CinemaShowPicker), findsNothing);
    final mainOnly = find.byKey(ValueKey('playback-route:${show.key}:2'));
    expect(tester.widget<ChoiceChip>(mainOnly).onSelected, isNull);
    await tester.tap(find.byKey(ValueKey('playback-route:${show.key}:1')));
    await tester.pumpAndSettle();
    expect(backends.last.opened!.uri, endsWith('/B/1-extra.mp4'));
    await tester.tap(find.byTooltip('下一集'));
    await tester.pumpAndSettle();
    expect(backends.last.opened!.uri, endsWith('/B/2-extra.mp4'));
    await tester.tap(find.byTooltip('选集'));
    await tester.pumpAndSettle();
    expect(tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '加更')).selected, isTrue);
    await tester.tap(find.byType(CloseButton).last);
    await tester.pumpAndSettle();
    await unmount(tester);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets(
    'Mac return closes the television before one pop and saves history',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      const soundChannel = MethodChannel('naku/desktop-controls');
      final soundCalls = <String>[];
      messenger.setMockMethodCallHandler(soundChannel, (call) async {
        soundCalls.add(call.method);
        return call.method == 'playCinemaStartupSound' ? true : null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(soundChannel, null));
      final observer = _PopObserver();
      await mount(
        tester,
        {'privateMode': false},
        initialPosition: 120,
        renderToolbar: true,
        withLibraryRoute: true,
        navigatorObserver: observer,
      );
      final backend = backends.single;
      final entrance = tester.state<CinemaPlayerEntranceState>(
        find.byType(CinemaPlayerEntrance),
      );
      soundCalls.clear();
      final back = tester
          .widget<IconButton>(
            find.byWidgetPredicate(
              (widget) => widget is IconButton && widget.tooltip == '返回',
            ),
          )
          .onPressed!;
      back();
      back();
      await tester.pump();
      await tester.pump();
      expect(entrance.debugPhase, 'exiting');
      expect(backend.state.playing, isFalse);
      expect(backend.disposed, isFalse);
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byType(CinemaPlayerPage), findsOneWidget);
      expect(observer.pops, 0);
      expect(entrance.debugPhase, 'exiting');
      backend.emitVideoDimensions();
      await tester.pump();
      expect(entrance.debugPhase, 'exiting');
      await tester.pump(const Duration(milliseconds: 300));
      for (
        var i = 0;
        i < 40 && find.byType(CinemaPlayerPage).evaluate().isNotEmpty;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await tester.pump();
      }
      expect(find.byType(CinemaPlayerPage), findsNothing);
      expect(find.text('测试片库'), findsOneWidget);
      expect(observer.pops, 1);
      expect(backends, [backend]);
      expect(backend.disposed, isTrue);
      expect(store.history.single.positionSeconds, 120);
      expect(
        soundCalls.where((method) => method == 'playCinemaStartupSound'),
        isEmpty,
      );
      await unmount(tester);
      debugDefaultTargetPlatformOverride = null;
    },
  );

  for (final scenario in [
    'loading',
    'narrow loading',
    'fullscreen loading',
    'reduced',
  ]) {
    testWidgets(
      'Mac return during $scenario closes playback in one action',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        final observer = _PopObserver();
        final loading = scenario != 'reduced';
        var fullscreen = false;
        void fullscreenEvent(bool value) {
          fullscreen = value;
          unawaited(messenger.handlePlatformMessage(
            channel.name,
            const StandardMethodCodec().encodeMethodCall(
              MethodCall('onEvent', {
                'eventName': value ? 'enter-full-screen' : 'leave-full-screen',
              }),
            ),
            (_) {},
          ));
        }
        if (scenario == 'fullscreen loading') {
          messenger.setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'isFullScreen') return fullscreen;
            if (call.method == 'setFullScreen') {
              fullscreenEvent((call.arguments as Map)['isFullScreen'] as bool);
            }
            return null;
          });
        }
        await mount(
          tester,
          {if (scenario == 'reduced') 'playerDisableAnimations': true},
          renderToolbar: true,
          withLibraryRoute: true,
          navigatorObserver: observer,
          stallFirst: loading,
          viewport: Size(scenario == 'narrow loading' ? 720 : 1200, 900),
        );
        if (scenario == 'fullscreen loading') {
          fullscreenEvent(true);
          await tester.pump();
          expect(find.byType(CinemaRatingsPanel), findsNothing);
        }
        if (loading) {
          final back = find.byTooltip('返回片库').hitTestable();
          expect(back, findsOneWidget);
          expect(find.byTooltip('取消加载'), findsNothing);
          expect(find.text('取消'), findsNothing);
          await tester.tap(back);
        } else {
          unawaited(
            tester.state<NavigatorState>(find.byType(Navigator)).maybePop(),
          );
        }
        await tester.pump();
        for (
          var i = 0;
          i < 40 && find.byType(CinemaPlayerPage).evaluate().isNotEmpty;
          i++
        ) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)),
          );
          await tester.pump();
        }
        expect(find.text('测试片库'), findsOneWidget);
        expect(find.byType(CinemaPlayerPage), findsNothing);
        expect(observer.pops, 1);
        expect(backends.single.disposed, isTrue);
        expect(fullscreen, isFalse);
        await unmount(tester);
        debugDefaultTargetPlatformOverride = null;
      },
    );
  }

  testWidgets('desktop bottom bar has one subtitle/audio entry', (
    tester,
  ) async {
    await mount(tester, {}, renderToolbar: true);
    expect(find.byTooltip('字幕与音轨'), findsOneWidget);
    expect(
      find.ancestor(
        of: find.byIcon(Icons.closed_caption_outlined),
        matching: find.byType(IconButton),
      ),
      findsNothing,
    );
    await unmount(tester);
  });

  testWidgets(
    'long press uses shared rate and releases back to the session rate',
    (tester) async {
      await mount(tester, {
        'defaultPlaySpeed': 1.5,
        'defaultShortcutForwardPlaySpeed': 2.5,
      });
      final player = backends.single;
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyL);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.keyL);
      await tester.pump();
      expect(player.state.rate, 2.5);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyL);
      await tester.pump();
      expect(player.state.rate, 1.5);
      expect(player.state.position, Duration.zero);
      await unmount(tester);
    },
  );

  testWidgets(
    'timed arrow holds need no repeat, restore on focus loss, and do not leak into next episode',
    (tester) async {
      await mount(tester, {'defaultPlaySpeed': 1.5, 'autoPlay': true});
      final first = backends.single;
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyL);
      await tester.pump(const Duration(milliseconds: 400));
      expect(first.state.rate, 2);
      expect(find.text('2.0× 快进'), findsOneWidget);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(first.state.rate, 1.5);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyL);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump(const Duration(milliseconds: 400));
      expect(first.state.playing, false);
      expect(find.text('2× 回退'), findsOneWidget);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      expect(first.state.playing, true);
      expect(first.state.rate, 1.5);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyL);
      await tester.pump(const Duration(milliseconds: 400));
      expect(first.state.rate, 2);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
      await tester.pumpAndSettle();
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyL);
      await tester.pump();
      expect(backends, hasLength(2));
      expect(backends.last.state.rate, 1.5);
      expect(backends.last.state.position, Duration.zero);
      await unmount(tester);
    },
  );
  for (final enabled in [false, true]) {
    testWidgets(
      'background playback $enabled keeps ordinary focus changes harmless',
      (tester) async {
        await mount(tester, {'backgroundPlayback': enabled});
        final player = backends.single;
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        await tester.pump();
        expect(player.state.playing, isTrue);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        await tester.pump();
        expect(player.state.playing, enabled);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();
        expect(
          player.state.playing,
          enabled,
          reason: 'Returning never unexpectedly starts a paused video.',
        );
        expect(
          store.history,
          isEmpty,
          reason: 'Shared private mode suppresses cinema history too.',
        );
        await unmount(tester);
      },
    );
    testWidgets('automatic continuation $enabled respects the setting', (
      tester,
    ) async {
      await mount(tester, {'autoPlayNext': enabled, 'defaultPlaySpeed': 1.25});
      backends.single.complete();
      await tester.pumpAndSettle();
      expect(backends.length, enabled ? 2 : 1);
      if (enabled) {
        expect(backends.last.opened!.uri, 'https://fixture.invalid/2.mp4');
        expect(backends.last.state.rate, 1.25);
      }
      await unmount(tester);
    });
  }

  testWidgets(
    'failed source still changes automatically and retains session preferences',
    (tester) async {
      await mount(tester, {
        'defaultPlaySpeed': 1.5,
        'defaultVolume': 31.0,
      }, failFirst: true);
      expect(backends.length, 2);
      expect(backends.last.opened!.uri, 'https://fixture.invalid/backup.mp4');
      expect(backends.last.state.rate, 1.5);
      expect(backends.last.state.volume, 31);
      await unmount(tester);
    },
  );

  testWidgets(
    'turning resume off ignores stored history but does not erase it',
    (tester) async {
      await tester.runAsync(
        () => store.recordProgress(
          title: _title,
          routeIndex: 0,
          episodeIndex: 0,
          positionSeconds: 90,
          durationSeconds: 1200,
        ),
      );
      await mount(tester, {'playResume': false});
      expect(backends.single.opened!.start, Duration.zero);
      expect(store.history.single.positionSeconds, 90);
      await unmount(tester);
      expect(store.history.single.positionSeconds, 90);
    },
  );

  Future<void> advanceStablePlayback(
    WidgetTester tester,
    _Backend backend,
    int from,
  ) async {
    for (var position = from; position <= from + 9; position++) {
      await tester.pump(const Duration(seconds: 1));
      await backend.seek(Duration(seconds: position));
      await tester.pump();
    }
  }

  testWidgets(
    'buffering cancels next-episode traffic and stable playback can retry',
    (tester) async {
      final cache = _Cache();
      addTearDown(cache.finish);
      final start = tester.binding.clock.now();
      await mount(
        tester,
        {},
        cache: cache,
        backgroundClock: () => tester.binding.clock.now().difference(start),
      );
      final backend = backends.single;
      backend.reportBuffer(const Duration(seconds: 30));
      await backend.seek(const Duration(seconds: 20));
      await tester.pump();
      expect(cache.warmups, isEmpty, reason: 'Playback needs buffer headroom.');

      backend.reportBuffer(const Duration(seconds: 65));
      await advanceStablePlayback(tester, backend, 21);
      expect(cache.warmups.single.url, 'https://fixture.invalid/2.mp4');
      final first = cache.warmups.single;
      backend.reportBuffering(true);
      await tester.pump();
      expect(first.cancel.isCancelled, isTrue);

      await backend.seek(const Duration(seconds: 31));
      await tester.pump();
      expect(cache.warmups, hasLength(1));
      backend.reportBuffering(false);
      backend.reportBuffer(const Duration(seconds: 75));
      await advanceStablePlayback(tester, backend, 32);
      expect(cache.warmups, hasLength(2));
      final resumed = cache.warmups.last;
      expect(resumed.cancel.isCancelled, isFalse);

      // Cancellation can finish late. It must not clear the resumed request.
      first.finished.complete();
      await tester.pump();
      await backend.seek(const Duration(seconds: 42));
      await tester.pump();
      expect(cache.warmups, hasLength(2));
      await unmount(tester);
      expect(resumed.cancel.isCancelled, isTrue);
      cache.finish();
      await tester.pump();
    },
  );

  for (final autoplay in [true, false]) {
    testWidgets(
      'manual episode navigation preserves the explicit play intent with global autoplay=$autoplay',
      (tester) async {
        await mount(tester, {'autoPlay': autoplay}, renderToolbar: true);
        await tester.ensureVisible(find.byTooltip(autoplay ? '暂停' : '播放'));
        await tester.tap(find.byTooltip(autoplay ? '暂停' : '播放'));
        await tester.pumpAndSettle();
        expect(backends.last.state.playing, !autoplay);
        await tester.ensureVisible(find.byTooltip('下一集'));
        await tester.tap(find.byTooltip('下一集'));
        await tester.pumpAndSettle();
        expect(backends.last.opened!.uri, 'https://fixture.invalid/2.mp4');
        expect(backends.last.state.playing, !autoplay);
        await tester.ensureVisible(find.byTooltip('上一集'));
        await tester.tap(find.byTooltip('上一集'));
        await tester.pumpAndSettle();
        expect(backends.last.state.playing, !autoplay);
        await unmount(tester);
      },
    );
  }
  testWidgets(
    'automatic next episode continues an explicit Play even with global autoplay disabled',
    (tester) async {
      await mount(tester, {
        'autoPlay': false,
        'autoPlayNext': true,
      }, renderToolbar: true);
      await tester.ensureVisible(find.byTooltip('播放'));
      await tester.tap(find.byTooltip('播放'));
      await tester.pumpAndSettle();
      backends.last.complete();
      await tester.pumpAndSettle();
      expect(backends.last.opened!.uri, 'https://fixture.invalid/2.mp4');
      expect(backends.last.state.playing, isTrue);
      await unmount(tester);
    },
  );

  testWidgets(
    'network recovery retries the same episode twice and then falls back with progress and rate intact',
    (tester) async {
      await mount(tester, {'autoPlay': false, 'defaultPlaySpeed': 1.5});
      for (var attempt = 0; attempt < 3; attempt++) {
        final backend = backends.last;
        await backend.seek(const Duration(seconds: 42));
        backend.reportBuffering(true);
        backend.reportLog(
          const PlayerLog(
            prefix: 'ffmpeg',
            level: 'error',
            text: 'Connection reset by peer',
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(seconds: 6));
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();
        expect(
          backends.last.opened!.uri,
          attempt < 2
              ? 'https://fixture.invalid/1.mp4'
              : 'https://fixture.invalid/backup.mp4',
        );
        expect(backends.last.state.position.inSeconds, 42);
        expect(backends.last.state.rate, 1.5);
        expect(backends.last.state.playing, isFalse);
      }
      expect(backends, hasLength(4));
      await unmount(tester);
    },
  );

  testWidgets(
    'manual next episode cancels a pending retry and cannot reopen the old episode',
    (tester) async {
      await mount(tester, {'autoPlay': true});
      final backend = backends.single;
      backend.reportBuffering(true);
      backend.reportLog(
        const PlayerLog(
          prefix: 'ffmpeg',
          level: 'error',
          text: 'HTTP error 503',
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 6));
      expect(backends, hasLength(1));
      await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 3));
      expect(backends, hasLength(2));
      expect(backends.last.opened!.uri, 'https://fixture.invalid/2.mp4');
      await unmount(tester);
    },
  );

  testWidgets(
    'a recovered stream cancels the pending reconnect before replacement',
    (tester) async {
      await mount(tester, {'autoPlay': true});
      final backend = backends.single;
      backend.reportBuffering(true);
      backend.reportLog(
        const PlayerLog(
          prefix: 'ffmpeg',
          level: 'error',
          text: 'HTTP error 503',
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 6));
      backend.reportBuffering(false);
      await backend.seek(const Duration(seconds: 1));
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      expect(backends, hasLength(1));
      expect(backend.state.playing, isTrue);
      await unmount(tester);
    },
  );

  testWidgets(
    'double speed cancels speculative next-episode traffic until real playback headroom recovers',
    (tester) async {
      final cache = _Cache();
      addTearDown(cache.finish);
      final start = tester.binding.clock.now();
      await mount(
        tester,
        {},
        cache: cache,
        backgroundClock: () => tester.binding.clock.now().difference(start),
      );
      final backend = backends.single;
      backend.reportBuffer(const Duration(seconds: 65));
      await advanceStablePlayback(tester, backend, 21);
      final first = cache.warmups.single;
      await tester.sendKeyEvent(LogicalKeyboardKey.digit2);
      await tester.pump();
      expect(backend.state.rate, 2);
      expect(first.cancel.isCancelled, isTrue);
      backend.reportBuffer(const Duration(seconds: 110));
      await advanceStablePlayback(tester, backend, 31);
      expect(cache.warmups, hasLength(2));
      expect(cache.warmups.last.cancel.isCancelled, isFalse);
      first.finished.complete();
      await tester.pump();
      expect(cache.warmups.last.cancel.isCancelled, isFalse);
      await unmount(tester);
      cache.finish();
      await tester.pump();
    },
  );

  testWidgets(
    'changing episodes cancels old warmup without disturbing the new selection',
    (tester) async {
      final cache = _Cache();
      addTearDown(cache.finish);
      final title = _title.copyWith(
        routes: const [
          CinemaRoute(
            name: 'mp4',
            episodes: [
              CinemaEpisode(name: '第1集', url: 'https://fixture.invalid/1.mp4'),
              CinemaEpisode(name: '第2集', url: 'https://fixture.invalid/2.mp4'),
              CinemaEpisode(name: '第3集', url: 'https://fixture.invalid/3.mp4'),
            ],
          ),
        ],
      );
      final start = tester.binding.clock.now();
      await mount(
        tester,
        {},
        cache: cache,
        selectedTitle: title,
        backgroundClock: () => tester.binding.clock.now().difference(start),
      );
      backends.single.reportBuffer(const Duration(seconds: 65));
      await advanceStablePlayback(tester, backends.single, 20);
      final old = cache.warmups.single;
      await tester.sendKeyEvent(LogicalKeyboardKey.keyN);
      await tester.pumpAndSettle();
      expect(backends, hasLength(2));
      expect(old.cancel.isCancelled, isTrue);
      expect(backends.last.opened!.uri, 'https://fixture.invalid/2.mp4');

      backends.last.reportBuffer(const Duration(seconds: 65));
      await advanceStablePlayback(tester, backends.last, 20);
      expect(cache.warmups, hasLength(2));
      final current = cache.warmups.last;
      expect(current.url, 'https://fixture.invalid/3.mp4');
      old.finished.complete();
      await tester.pump();
      await backends.last.seek(const Duration(seconds: 30));
      await tester.pump();
      expect(cache.warmups, hasLength(2));
      expect(current.cancel.isCancelled, isFalse);
      await unmount(tester);
      expect(current.cancel.isCancelled, isTrue);
      cache.finish();
      await tester.pump();
    },
  );

  testWidgets(
    'private playback preserves in-session progress through manual route selection',
    (tester) async {
      await mount(tester, {'privateMode': true});
      await backends.single.seek(const Duration(seconds: 64));
      await tester.pump();
      final manualRoute = find.byKey(
        ValueKey('playback-route:${_title.key}:2'),
      );
      await tester.ensureVisible(manualRoute);
      await tester.tap(manualRoute);
      await tester.pumpAndSettle();
      expect(backends.length, 1);
      final originalRoute = find.byKey(
        ValueKey('playback-route:${_title.key}:0'),
      );
      await tester.ensureVisible(originalRoute);
      await tester.tap(originalRoute);
      await tester.pumpAndSettle();
      final episode = find.widgetWithText(OutlinedButton, '第1集');
      await tester.ensureVisible(episode);
      await tester.tap(episode);
      await tester.pumpAndSettle();
      expect(backends.last.opened!.start, const Duration(seconds: 64));
      expect(store.history, isEmpty);
      expect(find.text('隐身模式已开启，本次不会保存观看记录。'), findsOneWidget);
      await unmount(tester);
    },
  );
  testWidgets(
    'TV incompatible NAS original changes to a compatible stream without losing pause or position',
    (tester) async {
      final wasTV = NakuDevice.isTV;
      NakuDevice.isTV = true;
      addTearDown(() => NakuDevice.isTV = wasTV);
      final nas = _TVNAS();
      const channel = MethodChannel('test/tv-compatibility-player');
      final events = StreamController<dynamic>.broadcast();
      final players = <CinemaTVNativePlayer>[];
      final opens = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'open') {
          opens.add(call);
          scheduleMicrotask(
            () => events.add({
              'id': call.arguments['id'],
              'positionMs': call.arguments['positionMs'],
              'durationMs': 1200000,
              'bufferMs': call.arguments['positionMs'],
              'playing': call.arguments['play'],
              'buffering': false,
              'firstFrame': true,
              'width': 1920,
              'height': 1080,
            }),
          );
        }
        if (call.method == 'pause') {
          events.add({'id': call.arguments['id'], 'playing': false});
        }
        return null;
      });
      addTearDown(() async {
        await events.close();
        messenger.setMockMethodCallHandler(channel, null);
        messenger.setMockMethodCallHandler(screenChannel, null);
      });
      messenger.setMockMethodCallHandler(CinemaNASClient.channel, (call) async {
        if (call.method == 'ensure') return {'namespace': 'a' * 64};
        if (call.method == 'asset') return 'http://192.168.1.9/dv5.mkv';
        throw StateError('Unexpected original call: ${call.method}');
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(CinemaNASClient.channel, null),
      );
      final reference = nasMediaReference(
        namespace: 'a' * 64,
        id: 72,
        library: 3,
        path: '/dv5.mkv',
      );
      final title = CinemaTitle(
        id: 'nas-tv-dv5',
        sourceId: cinemaNASSource.id,
        title: 'NAS color fixture',
        routes: [
          CinemaRoute(
            name: 'NAS',
            episodes: [CinemaEpisode(name: '电影', url: reference)],
          ),
        ],
      );
      await mount(
        tester,
        {'autoPlay': false},
        viewport: const Size(1280, 720),
        selectedTitle: title,
        selectedSource: cinemaNASSource,
        initialPosition: 123,
        nasPlayback: CinemaNASPlaybackClient(client: nas),
        playerFactory: (configuration) {
          final player = CinemaTVNativePlayer(
            configuration: configuration,
            channel: channel,
            events: events.stream,
          );
          players.add(player);
          return player;
        },
        resolveNASRatings: (value) async => value,
      );
      for (var i = 0; i < 20 && opens.isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(opens.single.arguments['url'], 'http://192.168.1.9/dv5.mkv');
      expect(nas.starts, isEmpty);
      await tester.pumpAndSettle();
      await tester.tap(find.text('暂停'));
      await tester.pumpAndSettle();
      expect(find.text('播放'), findsOneWidget);
      events.add({'id': players.single.id, 'error': '电视不支持原片的色彩格式（4005）'});
      for (var i = 0; i < 60 && opens.length < 2; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(nas.starts.single['resolution'], '1920x1080');
      expect(opens.last.arguments['url'], contains('stream.m3u8'));
      expect(opens.last.arguments['positionMs'], 123000);
      expect(opens.last.arguments['play'], false);
      expect(players, hasLength(2));
      expect(find.text('画质'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      expect(nas.calls, contains('closePlayback'));
    },
  );

  testWidgets(
    'TV NAS prefers original direct movie despite available transcodes and shows flat loading',
    (tester) async {
      final wasTV = NakuDevice.isTV;
      NakuDevice.isTV = true;
      addTearDown(() => NakuDevice.isTV = wasTV);
      final nas = _NAS();
      final nativeCalls = <MethodCall>[];
      final original = Completer<String>();
      messenger.setMockMethodCallHandler(CinemaNASClient.channel, (call) async {
        nativeCalls.add(call);
        if (call.method == 'ensure') return {'namespace': 'a' * 64};
        if (call.method == 'asset') return original.future;
        throw StateError('Unexpected original NAS call: ${call.method}');
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(CinemaNASClient.channel, null),
      );
      final reference = nasMediaReference(
        namespace: 'a' * 64,
        id: 1,
        library: 1,
        path: '/original-dolby-movie.mkv',
      );
      final title = CinemaTitle(
        id: 'tv-original',
        sourceId: cinemaNASSource.id,
        title: 'TV 原画直连',
        routes: [
          CinemaRoute(
            name: 'NAS',
            episodes: [CinemaEpisode(name: '电影', url: reference)],
          ),
        ],
      );
      await mount(
        tester,
        {'autoPlay': false},
        viewport: const Size(1280, 720),
        stallFirst: true,
        selectedTitle: title,
        selectedSource: cinemaNASSource,
        initialPosition: 123,
        nasPlayback: CinemaNASPlaybackClient(client: nas),
        resolveNASRatings: (value) async => value,
      );
      for (
        var i = 0;
        i < 8 && !nativeCalls.any((c) => c.method == 'asset');
        i++
      ) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(nas.calls, contains('playbackOptions'));
      expect(
        nativeCalls.map((c) => c.method),
        containsAllInOrder(['ensure', 'asset']),
      );
      expect(nativeCalls.last.arguments['path'], '/original-dolby-movie.mkv');
      expect(
        nas.starts,
        isEmpty,
        reason: 'available NAS transcodes must not replace original playback',
      );
      expect(find.byIcon(Icons.hourglass_top_rounded), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      final entrance = tester.widget<CinemaPlayerEntrance>(
        find.byType(CinemaPlayerEntrance),
      );
      expect(entrance.enabled, false);
      expect(find.text('画质'), findsNothing);
      original.complete('http://192.168.1.9/original.mkv');
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(backends.single.opened!.uri, 'http://192.168.1.9/original.mkv');
      expect(backends.single.opened!.start, const Duration(seconds: 123));
      expect(
        backends.single.state.playing,
        true,
        reason: 'explicit TV entry must honor play intent',
      );
      expect(nas.starts, isEmpty);
      backends.single.emitVideoDimensions();
      // Deliver the asynchronous dimension events before checking the HUD.
      await tester.pump();
      await tester.pump();
      expect(find.byIcon(Icons.hourglass_top_rounded), findsNothing);
      await unmount(tester);
    },
  );
  testWidgets(
    'TV episode switch retires old native decoder before next player opens',
    (tester) async {
      final wasTV = NakuDevice.isTV;
      NakuDevice.isTV = true;
      addTearDown(() => NakuDevice.isTV = wasTV);
      const nativeChannel = MethodChannel('test/tv-retirement');
      final events = StreamController<dynamic>.broadcast();
      final calls = <MethodCall>[];
      final releaseOldStop = Completer<void>();
      int? firstId;
      messenger.setMockMethodCallHandler(nativeChannel, (call) async {
        calls.add(call);
        final args = call.arguments as Map;
        final id = args['id'] as int;
        if (call.method == 'create') firstId ??= id;
        if (call.method == 'stop' && id == firstId) {
          await releaseOldStop.future;
        }
        if (call.method == 'open') {
          events.add({
            'id': id,
            'width': 1920,
            'height': 1080,
            'durationMs': 1200000,
            'positionMs': args['positionMs'],
            'playing': args['play'],
            'buffering': false,
            'completed': false,
            'firstFrame': true,
          });
        }
        return null;
      });
      addTearDown(() async {
        if (!releaseOldStop.isCompleted) releaseOldStop.complete();
        await events.close();
        messenger.setMockMethodCallHandler(nativeChannel, null);
      });
      await mount(
        tester,
        {'autoPlay': true},
        viewport: const Size(1280, 720),
        playerFactory: (configuration) => CinemaTVNativePlayer(
          configuration: configuration,
          channel: nativeChannel,
          events: events.stream,
        ),
      );
      expect(calls.where((c) => c.method == 'open'), hasLength(1));
      await tester.tap(find.text('选集'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('第2集').last);
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(calls.where((c) => c.method == 'stop'), hasLength(1));
      expect(
        calls.where((c) => c.method == 'open'),
        hasLength(1),
        reason:
            'second episode must wait for exclusive hardware decoder retirement',
      );
      releaseOldStop.complete();
      for (
        var i = 0;
        i < 20 && calls.where((c) => c.method == 'open').length < 2;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(
        calls.where((c) => c.method == 'open'),
        hasLength(2),
        reason: calls.map((c) => c.method).join(','),
      );
      final retiredAt = calls.indexWhere(
        (c) => c.method == 'dispose' && c.arguments['id'] == firstId,
      );
      final nextOpenAt = calls.indexWhere(
        (c) => c.method == 'open' && c.arguments['id'] != firstId,
      );
      expect(retiredAt, greaterThanOrEqualTo(0));
      expect(nextOpenAt, greaterThan(retiredAt));
      expect(
        calls[nextOpenAt].arguments['url'],
        'https://fixture.invalid/2.mp4',
      );
      await unmount(tester);
    },
  );
  for (final size in [const Size(960, 540), const Size(720, 405)]) {
    testWidgets('TV 4K remote wakes controls after the startup shortcut detaches at $size', (tester) async {
      NakuDevice.isTV = true;
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      const channel = MethodChannel('test/tv-4k-hud');
      final events = StreamController<dynamic>.broadcast();
      final opened = <int>[];
      final frame = Completer<void>();
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        if (call.method == 'open') opened.add(call.arguments['id'] as int);
        return null;
      });
      addTearDown(() async {
        NakuDevice.isTV = false;
        debugDefaultTargetPlatformOverride = null;
        await events.close();
        messenger.setMockMethodCallHandler(channel, null);
      });
      final edition = OriginalEdition(hash: 'a' * 40, name: 'Fixture.S01E01.2160p',
        size: 1000, seeds: 10, pack: false, magnet: '');
      final matches = OriginalMatches(
        OriginalWork(names: [_title.title], years: {'2023'}, season: 1, episode: 1),
        [edition],
      );
      await mount(tester, {'autoPlay': true}, viewport: size, stallFirst: true,
        initialOriginal: (matches: matches, edition: edition),
        originalEngine: _OriginalFixture(), originalSearch: _OriginalIndexFixture(matches),
        originalFrameSignal: (_) => frame.future,
        playerFactory: (config) => CinemaTVNativePlayer(
          configuration: config, channel: channel, events: events.stream,
        ),
      );
      for (var i = 0; i < 30 && opened.isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(opened, hasLength(1));
      final id = opened.single;
      events.add({'id': id, 'width': 3840, 'height': 1608, 'playing': true,
        'durationMs': 7200000, 'buffering': false});
      await tester.pump();
      final hud = find.byType(CinemaTVControlSurface);
      expect(find.text('优先 1080p'), findsOneWidget);
      expect(hud, findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump(const Duration(seconds: 5));
      expect(FocusManager.instance.primaryFocus?.debugLabel, isNot('TV play'));
      frame.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('优先 1080p'), findsNothing);
      expect(hud, findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      expect(hud, findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(hud, findsOneWidget, reason: 'The retired 1080p shortcut must not take arrows');
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'TV play');
      await snapshotRecommendation(
        tester,
        'tv-4k-actions-${size.width.toInt()}',
        target: hud,
      );
      final nodes = tester.widget<CinemaTVControlNavigation>(find.byType(CinemaTVControlNavigation)).actions;
      expect(nodes, hasLength(8));
      final y = nodes.first.rect.center.dy;
      for (final node in nodes) {
        expect(node.rect.center.dy, closeTo(y, 1), reason: node.debugLabel);
        expect(node.rect.left, greaterThanOrEqualTo(0));
        expect(node.rect.right, lessThanOrEqualTo(size.width));
      }
      for (final node in nodes.skip(1)) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump();
        expect(FocusManager.instance.primaryFocus, node);
      }
      expect(calls, isNot(contains('seek')));
      events.add({'id': id, 'buffering': true});
      await tester.pump();
      await tester.pump(const Duration(seconds: 5));
      expect(hud, findsOneWidget);
      events.add({'id': id, 'buffering': false});
      await tester.pump();
      await tester.pump(const Duration(seconds: 5));
      expect(hud, findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(hud, findsOneWidget);
      expect(FocusManager.instance.primaryFocus, nodes.last,
        reason: 'Wake-up restores the last visible action, including after buffering');
      await tester.pump(const Duration(seconds: 5));
      expect(hud, findsNothing);
      final pauses = calls.where((call)=>call=='pause').length;
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(hud, findsOneWidget);
      expect(calls.where((call)=>call=='pause').length, pauses);
      expect(FocusManager.instance.primaryFocus, nodes.last);
      await tester.sendKeyEvent(LogicalKeyboardKey.mediaPause);
      await tester.pump();
      expect(calls.where((call)=>call=='pause').length, pauses+1);
      await unmount(tester);
      debugDefaultTargetPlatformOverride = null;
    });
  }

  for (final size in [const Size(960, 540), const Size(1280, 720)]) {
    testWidgets(
      'TV production controls stay compact and remote opens the panels at $size',
      (tester) async {
        NakuDevice.isTV = true;
        addTearDown(() => NakuDevice.isTV = false);
        await mount(tester, {'autoPlay': true}, viewport: size);
        final surface = find.byType(CinemaTVControlSurface);
        expect(tester.getSize(surface).height, lessThan(160));
        final overlay = tester.widget<CinemaExternalSubtitleOverlay>(
          find.byType(CinemaExternalSubtitleOverlay),
        );
        expect(overlay.controlsClearance, CinemaTVControlSurface.subtitleClearance);
        expect(
          overlay.appearance.tvBottomInset(
            size.height,
            controlsClearance: overlay.controlsClearance,
          ),
          CinemaTVControlSurface.subtitleClearance,
        );
        expect(FocusManager.instance.primaryFocus?.debugLabel, 'TV play');
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump();
        expect(FocusManager.instance.primaryFocus?.debugLabel, 'TV sources');
        await tester.sendKeyEvent(LogicalKeyboardKey.select);
        await tester.pumpAndSettle();
        expect(find.text('重新测速'), findsOneWidget);
        final playing = find.byKey(ValueKey('playback-route:${_title.key}:0'));
        final extra = find.byKey(ValueKey('playback-route:${_title.key}:2'));
        expect(tester.widget<CinemaTVAuxiliaryAction>(playing).selected, isTrue);
        expect(tester.widget<CinemaTVAuxiliaryAction>(extra).onPressed, isNull);
        expect(
          tester
              .getRect(playing)
              .contains(FocusManager.instance.primaryFocus!.rect.center),
          isTrue,
        );
        expect(find.text('第2集'), findsNothing);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(FocusManager.instance.primaryFocus?.debugLabel, 'TV sources');
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump();
        expect(FocusManager.instance.primaryFocus?.debugLabel, 'TV audio tracks');
        await tester.sendKeyEvent(LogicalKeyboardKey.select);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('tv-audio-auto')), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(FocusManager.instance.primaryFocus?.debugLabel, 'TV audio tracks');
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump();
        expect(FocusManager.instance.primaryFocus?.debugLabel, 'TV subtitles');
        await tester.sendKeyEvent(LogicalKeyboardKey.select);
        await tester.pumpAndSettle();
        expect(find.byType(CinemaTracksPanel), findsOneWidget);
        expect(surface, findsNothing);
        final panel = find.byKey(const ValueKey('cinema-tv-panel-surface'));
        expect(tester.widget<Material>(panel).color?.a, 1);
        final whileOpen = find.byType(CinemaExternalSubtitleOverlay);
        expect(
          tester.getRect(whileOpen).right,
          lessThanOrEqualTo(tester.getRect(panel).left),
        );
        expect(
          tester.widget<CinemaExternalSubtitleOverlay>(whileOpen).controlsClearance,
          0,
        );
        expect(
          tester.getSize(find.byType(CinemaTracksPanel)).width,
          lessThanOrEqualTo(size.width * .42),
        );
        expect(
          backends.single.state.playing,
          true,
          reason: 'opening a display panel preserves the playback intent',
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(FocusManager.instance.primaryFocus?.debugLabel, 'TV subtitles');
        expect(surface, findsOneWidget);
        expect(tester.getRect(whileOpen).right, size.width);
        expect(backends.single.state.playing, true);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump();
        expect(FocusManager.instance.primaryFocus?.debugLabel, 'TV danmaku');
        await tester.sendKeyEvent(LogicalKeyboardKey.gameButtonA);
        await tester.pumpAndSettle();
        expect(find.byType(CinemaDanmakuStylePanel), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(FocusManager.instance.primaryFocus?.debugLabel, 'TV danmaku');
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.sendKeyEvent(LogicalKeyboardKey.gameButtonA);
        await tester.pump();
        expect(backends.single.state.position, const Duration(seconds: 10));
        await tester.pump(const Duration(seconds: 4));
        expect(surface, findsOneWidget);
        await tester.pump(const Duration(seconds: 1));
        expect(surface, findsNothing);
        expect(
          tester
              .widget<CinemaExternalSubtitleOverlay>(
                find.byType(CinemaExternalSubtitleOverlay),
              )
              .appearance
              .bottom,
          24,
        );
        expect(tester.takeException(), isNull);
        await unmount(tester);
      },
    );
  }
  testWidgets(
    'TV media keys have only one transport with a custom step',
    (tester) async {
      final wasTV = NakuDevice.isTV;
      NakuDevice.isTV = true;
      addTearDown(() => NakuDevice.isTV = wasTV);
      await tester.runAsync(
        () => store.setExtra('tvPlaybackControlsV1', {'step': 15}),
      );
      await mount(tester, {'autoPlay': true}, initialPosition: 120);
      // The desktop binding also subscribes to the early key event queue.
      // It previously dispatched its own skip even after the TV handled it.
      expect(find.byType(PlayerKeyboardShortcuts), findsNothing);
      final player = backends.single;
      final positions = <Duration>[];
      final sub = player.stream.position.listen(positions.add);
      addTearDown(sub.cancel);
      for (final key in [
        LogicalKeyboardKey.mediaFastForward,
        LogicalKeyboardKey.mediaRewind,
      ]) {
        await tester.sendKeyEvent(key);
        await tester.pump(const Duration(milliseconds: 500));
      }
      expect(positions, [const Duration(seconds: 135), const Duration(seconds: 120)]);
      await tester.sendKeyEvent(LogicalKeyboardKey.mediaPlayPause);
      await tester.pump(const Duration(milliseconds: 500));
      expect(player.state.playing, isFalse);
      await unmount(tester);
    },
  );
  testWidgets(
    'TV remote holds preview locally and commit once on release',
    (tester) async {
      final wasTV = NakuDevice.isTV;
      NakuDevice.isTV = true;
      addTearDown(() => NakuDevice.isTV = wasTV);
      await tester.runAsync(
        () => store.setExtra('tvPlaybackControlsV1', {'step': 15}),
      );
      var builds = 0;
      await mount(
        tester,
        {'autoPlay': true},
        viewport: const Size(720, 405),
        initialPosition: 120,
        onSurfaceBuild: () => builds++,
      );
      final player = backends.single;
      final positions = <Duration>[];
      final sub = player.stream.position.listen(positions.add);
      addTearDown(sub.cancel);
      final bar = find.byType(CinemaTVControlSurface);
      final height = tester.getSize(bar).height;
      expect(height, lessThan(160));
      await snapshotRecommendation(tester, 'tv-actions', target: bar);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      final selected = FocusManager.instance.primaryFocus;
      expect(selected?.debugLabel, 'TV episodes');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(find.text('跳至 2:15'), findsOneWidget);
      expect(tester.getSize(bar).height, height);
      expect(find.byKey(const ValueKey('tv-timeline-thumb')), findsOneWidget);
      await snapshotRecommendation(tester, 'tv-timeline', target: bar);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(FocusManager.instance.primaryFocus, selected);
      expect(positions, isEmpty);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.mediaFastForward);
      await tester.pump();
      final firstPreview = builds;
      for (var index = 0; index < 8; index++) {
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.mediaFastForward);
        await tester.pump();
      }
      expect(builds, firstPreview);
      expect(positions, isEmpty);
      expect(find.text('+6:15'), findsOneWidget);
      expect(find.text('8:15'), findsOneWidget);
      expect(find.byType(CinemaTVQuickSeekFeedback), findsOneWidget);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.mediaFastForward);
      await tester.pump();
      expect(positions, [const Duration(seconds: 495)]);
      expect(FocusManager.instance.primaryFocus, selected);
      expect(player.state.playing, isTrue);
      expect(find.byType(CinemaTVQuickSeekFeedback), findsNothing);
      await unmount(tester);
    },
  );

  testWidgets(
    'TV remote Back and losing foreground cancel a held seek and stale repeats',
    (tester) async {
      final wasTV = NakuDevice.isTV;
      NakuDevice.isTV = true;
      addTearDown(() => NakuDevice.isTV = wasTV);
      await mount(
        tester,
        {'autoPlay': true},
        viewport: const Size(720, 405),
        initialPosition: 50,
      );
      await tester.pump(const Duration(seconds: 6));
      final feedback = find.byType(CinemaTVQuickSeekFeedback);
      for (final key in [
        LogicalKeyboardKey.arrowLeft,
        LogicalKeyboardKey.mediaRewind,
      ]) {
        await tester.sendKeyDownEvent(key);
        await tester.pump();
        expect(feedback, findsOneWidget);
        expect(find.text('−0:10'), findsOneWidget);
        await snapshotRecommendation(tester, 'tv-quick-seek', target: feedback);
        if (key == LogicalKeyboardKey.arrowLeft) {
          await tester.binding.handlePopRoute();
        } else {
          tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
          tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        }
        await tester.pump();
        await tester.sendKeyRepeatEvent(key);
        await tester.sendKeyUpEvent(key);
        await tester.pump();
        expect(feedback, findsNothing);
        expect(find.byType(CinemaTVControlSurface), findsNothing);
        expect(backends.single.state.position, const Duration(seconds: 50));
      }
      await unmount(tester);
    },
  );

  testWidgets(
    'TV hidden controls accept immediate seek and pause without manual source UI',
    (tester) async {
      final wasTV = NakuDevice.isTV;
      NakuDevice.isTV = true;
      addTearDown(() => NakuDevice.isTV = wasTV);
      await mount(tester, {'autoPlay': true}, initialPosition: 20);
      expect(CinemaTVPlaybackActivity.instance.isWatching, true);
      expect(find.text('画质'), findsNothing);
      expect(find.text('选集 / 线路'), findsNothing);
      await tester.pump(const Duration(seconds: 6));
      expect(find.text('音轨'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(backends.single.state.position, const Duration(seconds: 30));
      expect(backends.single.state.playing, true);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(backends.single.state.playing, false);
      expect(backends.single.state.position, const Duration(seconds: 30));
      expect(CinemaTVPlaybackActivity.instance.isWatching, false);
      await unmount(tester);
      expect(CinemaTVPlaybackActivity.instance.isWatching, false);
    },
  );
  testWidgets('TV Back first hides controls then returns directly to library', (
    tester,
  ) async {
    final wasTV = NakuDevice.isTV;
    NakuDevice.isTV = true;
    addTearDown(() => NakuDevice.isTV = wasTV);
    await mount(tester, {'autoPlay': true}, withLibraryRoute: true);
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.text('测试片库'), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 550));
    for (
      var i = 0;
      i < 40 && find.byType(CinemaPlayerPage).evaluate().isNotEmpty;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump();
    }
    expect(find.text('测试片库'), findsOneWidget);
    expect(CinemaTVPlaybackActivity.instance.isWatching, false);
    await unmount(tester);
  });
  const tvMeasuredHD = CinemaMediaProbeResult(
    ok: true, elapsedMs: 100, mbps: 16, width: 1920, height: 1080,
    qualityEvidence: CinemaQualityEvidence.videoHeader,
  );
  for (final tv in [true, false]) {
  testWidgets('${tv ? 'TV' : 'Mac'} 1080p shortcut closes every original and resumes the same episode',
      (tester) async {
    debugDefaultTargetPlatformOverride = tv ? TargetPlatform.android : TargetPlatform.macOS;
    final wasTV = NakuDevice.isTV;
    NakuDevice.isTV = tv;
    addTearDown(() => NakuDevice.isTV = wasTV);
    final matches = OriginalMatches(
      OriginalWork(names: [_title.title], years: {'2023'}, season: 1, episode: 1),
      [
        for (final key in ['a', 'b', 'c'])
          OriginalEdition(hash: key * 40, name: '2160p $key',
              size: 100, seeds: 10, pack: false, magnet: ''),
      ],
    );
    final engine = _OriginalFixture()..openGate = Completer<void>();
    final probe = fullHDProbe()
      ..immediate = (url) => url.contains('backup')
          ? tvMeasuredHD
          : const CinemaMediaProbeResult(
              ok: true, elapsedMs: 15, mbps: 80, width: 1280, height: 720,
              qualityEvidence: CinemaQualityEvidence.videoHeader,
            );
    await mount(
      tester, {}, initialPosition: 77, manualRouteSelection: true,
      initialOriginal: (matches: matches, edition: matches.editions.first),
      originalSearch: _OriginalIndexFixture(matches), originalEngine: engine,
      probe: probe,
    );
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(engine.attempts, hasLength(2));
    expect(find.text('优先 1080p'), findsOneWidget);
    if (tv) {
      expect(find.text('返回'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(Focus.of(tester.element(find.text('返回'))).hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(Focus.of(tester.element(find.text('优先 1080p'))).hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    } else {
      await tester.tap(find.text('优先 1080p'));
    }
    await tester.pump();
    expect(engine.attemptTokens.every((token) => token.isCancelled), isTrue);
    engine.openGate!.complete();
    for (var i = 0; i < 25; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(engine.attempts, hasLength(2));
    expect(find.text('优先 1080p'), findsNothing);
    expect(backends.single.opened?.uri, 'https://fixture.invalid/backup.mp4');
    expect(backends.single.opened?.start, const Duration(seconds: 77));
    expect(backends.single.state.playing, isTrue);
    expect(probe.calls.any((url) => url.contains('extra') || url.endsWith('2.mp4')), isFalse);
    await unmount(tester);
    debugDefaultTargetPlatformOverride = null;
  });

  }

  testWidgets('TV More retains focus across nested remote menus', (tester) async {
    final wasTV = NakuDevice.isTV;
    NakuDevice.isTV = true;
    addTearDown(() => NakuDevice.isTV = wasTV);
    await mount(tester, {'autoPlay': true}, viewport: const Size(960, 540),
        selectedTitle: yiYi, autoBest: false);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('tv-more')));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.text('正常速度'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('正常速度'), findsNothing);
    expect(Focus.of(tester.element(find.text('播放速度'))).hasFocus, isTrue);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('播放速度'), findsNothing);
    expect(Focus.of(tester.element(find.text('更多'))).hasFocus, isTrue);
    await unmount(tester);
  });

  testWidgets('TV original looks up the matching 1080p route without probing Mini',
      (tester) async {
    final wasTV = NakuDevice.isTV;
    NakuDevice.isTV = true;
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final mini = _PairedMini('paired');
    final probe = _Probe()..immediate = (_) => tvMeasuredHD;
    addTearDown(() {
      NakuDevice.isTV = wasTV;
      debugDefaultTargetPlatformOverride = null;
      mini.dispose();
      probe.transport.dio.close(force: true);
    });
    await mount(
      tester, {'autoPlay': true}, viewport: const Size(1280, 720),
      autoBest: false, selectedTitle: yiYi, miniClient: mini,
      originalEngine: _OriginalFixture(),
      originalSearch: CinemaOriginalSearch(
        identity: (_) async => [], get: (_) async => null,
      ),
      probe: probe,
      playerFactory: (config) {
        final b = _Backend(config,
            videoWidth: backends.isEmpty ? 1920 : 3840,
            videoHeight: backends.isEmpty ? 1080 : 2160);
        backends.add(b);
        return _Player(b);
      },
    );
    await tester.pumpAndSettle();
    final edition = await showYiYiOriginal(tester);
    await tester.tap(edition);
    await tester.pumpAndSettle();
    await tester.tap(find.text('画质与片源'));
    await tester.pumpAndSettle();
    probe.calls.clear();
    await tester.tap(find.text('查找 1080p'));
    await tester.pumpAndSettle();
    expect(probe.calls, [yiYiRegularUrl]);
    expect(find.textContaining('1920 × 1080'), findsOneWidget);
    expect(backends.last.opened!.uri, contains('127.0.0.1'));
    await unmount(tester);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('TV manual regular failure never retries a stale original mode',
      (tester) async {
    final wasTV = NakuDevice.isTV;
    NakuDevice.isTV = true;
    addTearDown(() => NakuDevice.isTV = wasTV);
    final engine = _OriginalFixture();
    final opened = <String>[];
    final matches = OriginalMatches(
      OriginalWork(names: ['Series'], years: {'2023'}, season: 1, episode: 1),
      const [
        OriginalEdition(hash: 'stale', name: '2160p', size: 100,
            seeds: 10, pack: false, magnet: ''),
      ],
    );
    await mount(
      tester, {}, manualRouteSelection: true,
      qualityMode: CinemaPlaybackQuality.ultraHD,
      probe: fullHDProbe(), originalEngine: engine,
      originalSearch: _OriginalIndexFixture(matches),
      playerFactory: (config) {
        final backend = _Backend(config, rejectOpen: (media) {
          opened.add(media.uri);
          return media.uri.endsWith('/1.mp4');
        });
        backends.add(backend);
        return _Player(backend);
      },
    );
    for (var i = 0; i < 40 && opened.length < 2; i++) {
      await tester.pump(const Duration(milliseconds: 150));
    }
    expect(engine.attempts, isEmpty);
    expect(opened, ['https://fixture.invalid/1.mp4', 'https://fixture.invalid/backup.mp4']);
    await unmount(tester);
  });

  testWidgets('TV re-enabling automatic routes leaves manual mode and prefers measured HD',
      (tester) async {
    final wasTV = NakuDevice.isTV;
    NakuDevice.isTV = true;
    addTearDown(() => NakuDevice.isTV = wasTV);
    var now = Duration.zero;
    const low = CinemaMediaProbeResult(
      ok: true, elapsedMs: 15, mbps: 80, width: 1280, height: 720,
      qualityEvidence: CinemaQualityEvidence.videoHeader,
    );
    final probe = _Probe()
      ..immediate = (url) => url.contains('backup') ? tvMeasuredHD : low;
    addTearDown(() => probe.transport.dio.close(force: true));
    await mount(
      tester, {'autoPlay': true}, manualRouteSelection: true,
      probe: probe, backgroundClock: () => now,
      playerFactory: (config) {
        final backend = _Backend(
          config,
          videoWidth: backends.isEmpty ? 1280 : 1920,
          videoHeight: backends.isEmpty ? 720 : 800,
        );
        backends.add(backend);
        return _Player(backend);
      },
    );
    await tester.pumpAndSettle();
    expect(backends.single.opened?.uri, 'https://fixture.invalid/1.mp4');
    expect(probe.calls, isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    await tester.tap(find.text('打开影片时自动选线'));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    final current = backends.single;
    for (var i = 0; i < 24 && backends.length == 1; i++) {
      now += const Duration(seconds: 1);
      current.reportBuffer(current.state.position + const Duration(seconds: 40));
      await current.seek(current.state.position + const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
    }
    await tester.pumpAndSettle();
    expect(backends, hasLength(2));
    expect(backends.last.opened?.uri, 'https://fixture.invalid/backup.mp4');
    expect(backends.last.opened?.start, current.state.position);
    await unmount(tester);
  });

  testWidgets(
    'TV startup with a measured route protects its tiny buffer and pause cancels optional probes',
    (tester) async {
      final wasTV = NakuDevice.isTV;
      NakuDevice.isTV = true;
      addTearDown(() => NakuDevice.isTV = wasTV);
      var now = Duration.zero;
      final probe = _Probe();
      addTearDown(() => probe.transport.dio.close(force: true));
      final cache = _Cache();
      addTearDown(cache.finish);
      await mount(
        tester,
        {'autoPlay': false},
        autoBest: true,
        measuredQuality: tvMeasuredHD,
        probe: probe,
        cache: cache,
        initialPosition: 77,
        backgroundClock: () => now,
      );
      // Only the untested alternate joins the short foreground comparison.
      await tester.pump(const Duration(milliseconds: 300));
      expect(backends, isEmpty); // One HD sample still has competition.
      await tester.pump(const Duration(milliseconds: 400));
      expect(probe.calls, ['https://fixture.invalid/backup.mp4']);
      expect(probe.tokens.every((token) => token.isCancelled), isTrue);
      probe.calls.clear();
      probe.requests.clear();
      probe.tokens.clear();
      final backend = backends.single;
      expect(backend.state.playing, true);
      for (var tick = 0; tick < 14; tick++) {
        now += const Duration(seconds: 1);
        backend.reportBuffer(
          backend.state.position + const Duration(seconds: 2),
        );
        await backend.seek(backend.state.position + const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 1));
      }
      expect(
        probe.calls,
        isEmpty,
        reason:
            'Startup and the old12s diagnostics timer must yield bandwidth.',
      );
      expect(cache.warmups, isEmpty);
      for (var tick = 0; tick < 9; tick++) {
        now += const Duration(seconds: 1);
        backend.reportBuffer(
          backend.state.position + const Duration(seconds: 65),
        );
        await backend.seek(backend.state.position + const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 1));
      }
      expect(probe.requests.keys, ['https://fixture.invalid/1.mp4']);
      expect(cache.warmups, isEmpty, reason: 'Optional jobs do not overlap.');
      final position = backend.state.position;
      await backend.pause();
      await tester.pump();
      expect(probe.tokens.every((token) => token.isCancelled), true);
      probe.complete();
      await tester.pumpAndSettle();
      expect(backends, hasLength(1));
      expect(backend.state.position, position);
      expect(backend.state.playing, false);
      await unmount(tester);
    },
  );

  testWidgets(
    'TV buffering and user seek cancel current-route checks without extra media fetch',
    (tester) async {
      NakuDevice.isTV = true;
      addTearDown(() => NakuDevice.isTV = false);
      var now = Duration.zero;
      final probe = _Probe();
      addTearDown(() => probe.transport.dio.close(force: true));
      await mount(
        tester,
        {},
        autoBest: true,
        measuredQuality: tvMeasuredHD,
        probe: probe,
        backgroundClock: () => now,
      );
      // Only the untested alternate joins the short foreground comparison.
      await tester.pump(const Duration(milliseconds: 300));
      expect(backends, isEmpty); // One HD sample still has competition.
      await tester.pump(const Duration(milliseconds: 400));
      expect(probe.calls, ['https://fixture.invalid/backup.mp4']);
      expect(probe.tokens.every((token) => token.isCancelled), isTrue);
      probe.calls.clear();
      probe.requests.clear();
      probe.tokens.clear();
      final backend = backends.single;
      for (var tick = 0; tick < 9; tick++) {
        now += const Duration(seconds: 1);
        backend.reportBuffer(
          backend.state.position + const Duration(seconds: 65),
        );
        await backend.seek(backend.state.position + const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 1));
      }
      expect(probe.requests.keys, ['https://fixture.invalid/1.mp4']);
      backend.reportBuffering(true);
      await tester.pump();
      expect(probe.tokens.every((token) => token.isCancelled), true);
      final calls = probe.calls.length;
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(backend.state.position.inSeconds, 19);
      for (var tick = 0; tick < 12; tick++) {
        now += const Duration(seconds: 1);
        await backend.seek(backend.state.position + const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 1));
      }
      expect(probe.calls.length, calls);
      expect(backends, hasLength(1));
      expect(backend.state.playing, true);
      probe.complete();
      await unmount(tester);
    },
  );

  testWidgets(
    'hidden TV probe progress keeps the video surface mounted without rebuilding',
    (tester) async {
      NakuDevice.isTV = true;
      addTearDown(() => NakuDevice.isTV = false);
      var now = Duration.zero;
      var surfaces = 0;
      final probe = _Probe();
      addTearDown(() => probe.transport.dio.close(force: true));
      await mount(
        tester,
        {},
        probe: probe,
        backgroundClock: () => now,
        onSurfaceBuild: () => surfaces++,
      );
      final backend = backends.single;
      for (var tick = 0; tick < 9; tick++) {
        now += const Duration(seconds: 1);
        backend.reportBuffer(
          backend.state.position + const Duration(seconds: 65),
        );
        await backend.seek(backend.state.position + const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 1));
      }
      expect(find.text('暂停'), findsNothing);
      expect(probe.requests.length, 1);
      final before = surfaces;
      probe.complete();
      await tester.pumpAndSettle();
      expect(surfaces, before);
      expect(backends, hasLength(1));
      await unmount(tester);
    },
  );
  for (final manual in [false, true]) {
    testWidgets('TV late HD uses the rendered size and preserves progress once, manual=$manual', (tester) async {
      NakuDevice.isTV = true;
      addTearDown(() => NakuDevice.isTV = false);
      var now = Duration.zero;
      final probe = _Probe();
      addTearDown(() => probe.transport.dio.close(force: true));
      const low = CinemaMediaProbeResult(
        ok: true, elapsedMs: 10, mbps: 40, width: 1280, height: 720,
        qualityEvidence: CinemaQualityEvidence.videoHeader,
      );
      // The original master changed after the winning detail measurement.
      // The decoder now reports 720p; the alternate serves HD for this episode.
      await mount(
        tester,
        {},
        autoBest: true,
        manualRouteSelection: manual,
        measuredQuality: tvMeasuredHD,
        probe: probe,
        backgroundClock: () => now,
        playerFactory: (config) {
          final backend = _Backend(
            config,
            videoWidth: backends.isEmpty ? 1280 : 1920,
            videoHeight: backends.isEmpty ? 720 : 1080,
          );
          backends.add(backend);
          return _Player(backend);
        },
      );
      await tester.pump(const Duration(milliseconds: 700));
      expect(backends.first.opened!.uri, endsWith('/1.mp4'));
      probe.immediate = (url) => url.contains('backup') ? tvMeasuredHD : low;
      expect(backends, hasLength(1));
      final main = backends.first;
      for (var tick = 0; tick < 24; tick++) {
        now += const Duration(seconds: 1);
        final backend = backends.last;
        backend.reportBuffer(backend.state.position +
            Duration(seconds: tick < 5 ? 2 : 40));
        await backend.seek(backend.state.position + const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 1));
        if (tick < 12) expect(backends, hasLength(1));
      }
      expect(backends, hasLength(manual ? 1 : 2));
      if (!manual) {
        expect(backends.last.opened?.uri, 'https://fixture.invalid/backup.mp4');
        expect(backends.last.opened?.start, main.state.position);
      }
      expect(probe.calls.any((url) => url.contains('extra')), false);
      await unmount(tester);
    });
  }

  testWidgets(
    'TV automatic comparison chooses same-episode measured HD before opening and does not reopen',
    (tester) async {
      NakuDevice.isTV = true;
      addTearDown(() => NakuDevice.isTV = false);
      var now = Duration.zero;
      final probe = _Probe();
      addTearDown(() => probe.transport.dio.close(force: true));
      await mount(
        tester,
        {},
        autoBest: true,
        probe: probe,
        initialPosition: 77,
        backgroundClock: () => now,
      );
      for (var i = 0; i < 30 && probe.requests.length < 2; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      const main = 'https://fixture.invalid/1.mp4';
      const backup = 'https://fixture.invalid/backup.mp4';
      expect(probe.requests.keys, unorderedEquals([main, backup]));
      expect(backends, isEmpty);
      probe.requests[main]!.complete(const CinemaMediaProbeResult(
        ok: true, elapsedMs: 15, mbps: 80, width: 1280, height: 720,
        qualityEvidence: CinemaQualityEvidence.videoHeader,
      ));
      await tester.pump(const Duration(milliseconds: 100));
      expect(backends, isEmpty);
      probe.requests[backup]!.complete(tvMeasuredHD);
      for (var i = 0; i < 40 && backends.isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      final backend = backends.single;
      expect(backend.opened!.uri, backup);
      expect(backend.opened!.start, const Duration(seconds: 77));
      for (var tick = 0; tick < 9; tick++) {
        now += const Duration(seconds: 1);
        backend.reportBuffer(
          backend.state.position + const Duration(seconds: 65),
        );
        await backend.seek(backend.state.position + const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 1));
      }
      expect(probe.requests.length, 2);
      probe.complete();
      await tester.pumpAndSettle();
      expect(backends, hasLength(1));
      expect(backend.state.position, const Duration(seconds: 86));
      expect(backends.last.state.playing, true);
      await unmount(tester);
    },
  );

  for (final userPaused in [false, true]) {
    testWidgets(
      'TV native IDLE network retry preserves explicit paused=$userPaused intent',
      (tester) async {
        NakuDevice.isTV = true;
        addTearDown(() => NakuDevice.isTV = false);
        const nativeChannel = MethodChannel('test/tv-idle-retry');
        final events = StreamController<dynamic>.broadcast();
        final opens = <Map<String, dynamic>>[];
        int? activeId;
        messenger.setMockMethodCallHandler(nativeChannel, (call) async {
          final args = Map<String, dynamic>.from(call.arguments as Map);
          final id = args['id'] as int;
          if (call.method == 'open') {
            activeId = id;
            opens.add(args);
            events.add({
              'id': id,
              'width': 1920,
              'height': 1080,
              'durationMs': 1200000,
              'positionMs': args['positionMs'],
              'bufferMs': 160000,
              'playing': args['play'],
              'buffering': false,
              'completed': false,
              'firstFrame': true,
            });
          } else if (call.method == 'pause' || call.method == 'play') {
            events.add({'id': id, 'playing': call.method == 'play'});
          }
          return null;
        });
        addTearDown(() async {
          await events.close();
          messenger.setMockMethodCallHandler(nativeChannel, null);
        });
        await mount(
          tester,
          {'autoPlay': false},
          initialPosition: 123,
          viewport: const Size(1280, 720),
          playerFactory: (configuration) => CinemaTVNativePlayer(
            configuration: configuration,
            channel: nativeChannel,
            events: events.stream,
          ),
        );
        expect(opens.single['play'], true);
        events.add({'id': activeId, 'positionMs': 133000});
        await tester.pump();
        if (userPaused) {
          await tester.tap(find.text('暂停'));
          await tester.pumpAndSettle();
          expect(find.text('播放'), findsOneWidget);
        }
        // Mirror Media3: terminal IDLE/playing=false arrives before its error.
        events.add({'id': activeId, 'playing': false, 'buffering': false});
        await tester.pump();
        events.add({'id': activeId, 'error': '视频连接失败（2001）'});
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        for (var i = 0; i < 30 && opens.length < 2; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)),
          );
          await tester.pump(const Duration(milliseconds: 20));
        }
        expect(opens, hasLength(2));
        expect(opens.last['positionMs'], 133000);
        expect(
          opens.last['play'],
          !userPaused,
          reason:
              'Terminal IDLE must not erase the explicit play or pause command.',
        );
        await unmount(tester);
      },
    );
  }
}
