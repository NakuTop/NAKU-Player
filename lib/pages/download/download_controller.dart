import 'package:kazumi/services/platform/naku_device.dart';
import 'package:kazumi/utils/async_serial_queue.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:kazumi/features/cinema/cinema_offline_danmaku.dart';
import 'package:kazumi/features/cinema/cinema_downloads.dart';
import 'package:kazumi/features/cinema/cinema_logvar_client.dart';
import 'package:kazumi/features/cinema/cinema_multi_source_danmaku.dart';
import 'package:kazumi/features/cinema/cinema_models.dart';
import 'package:kazumi/features/cinema/cinema_nas_media.dart';
import 'package:kazumi/features/cinema/cinema_media_source.dart';
import 'package:kazumi/modules/download/download_module.dart';
import 'package:kazumi/modules/danmaku/danmaku_module.dart';
import 'package:kazumi/plugins/plugins.dart';
import 'package:kazumi/plugins/plugins_controller.dart';
import 'package:kazumi/repositories/download_repository.dart';
import 'package:kazumi/services/download/background_download_service.dart';
import 'package:kazumi/services/download/download_sleep_guard.dart';
import 'package:kazumi/services/download/download_manager.dart';
import 'package:kazumi/services/download/download_catalog.dart';
import 'package:kazumi/services/download/download_library.dart';
import 'package:kazumi/utils/format.dart';
import 'package:kazumi/services/logging/logger.dart';
import 'package:kazumi/services/storage/storage.dart';
import 'package:kazumi/services/video_source/services.dart';
import 'package:kazumi/request/apis/danmaku_api.dart';
import 'package:mobx/mobx.dart';

part 'download_controller.g.dart';

class DownloadSelection {
  const DownloadSelection({
    required this.number,
    required this.name,
    required this.road,
    required this.url,
  });
  final int number;
  final String name;
  final int road;
  final String url;
}

class DownloadController = _DownloadController with _$DownloadController;

abstract class _DownloadController with Store {
  _DownloadController(
    this._repository,
    this._downloadManager,
    this._pluginsController, {
    VideoSourceResolverPool? resolverPool,
    DownloadSleepGuard? sleepGuard,
  }) : _resolverPool = resolverPool ?? VideoSourceResolverPool(),
       _sleepGuard = sleepGuard ?? DownloadSleepGuard.instance;

  final IDownloadRepository _repository;
  final IDownloadManager _downloadManager;
  final PluginsController _pluginsController;
  final _backgroundService = BackgroundDownloadService();
  final DownloadSleepGuard _sleepGuard;
  final VideoSourceResolverPool _resolverPool;
  final _batchWrites = AsyncSerialQueue();
  final _offlineDanmaku = CinemaOfflineDanmakuQueue();

  @observable
  ObservableList<DownloadRecord> records = ObservableList<DownloadRecord>();
  final ObservableList<String> recordKeys = ObservableList<String>();
  final ObservableMap<String, DownloadRecord> recordByKey =
      ObservableMap<String, DownloadRecord>();

  final List<_ResolveRequest> _resolveQueue = [];
  final Map<String, VideoSourceResolverLease> _activeResolveLeases = {};
  bool _isBackgroundServiceInitialized = false;

  Future<void> init() async {
    _replaceRecords(_repository.getAllRecords());
    if (_repository case DownloadRecordRecovery recovery) {
      try {
        await recovery.recoverLocalRecords();
      } catch (e) {
        KazumiLogger().w(
          'Download recovery unavailable; existing records retained',
          error: e,
        );
      }
    }
    await _sleepGuard.update(
      enabled: GStorage.getSetting(SettingsKeys.downloadPreventSleep),
    );
    _replaceRecords(_repository.getAllRecords());

    // Reset any incomplete states to 'paused' on startup
    // This includes 'pending' because the in-memory queue is lost on restart
    var resetIncompleteRecords = false;
    for (final record in records) {
      bool changed = false;
      for (final entry in record.episodes.entries) {
        if (entry.value.status == DownloadStatus.downloading ||
            entry.value.status == DownloadStatus.resolving ||
            entry.value.status == DownloadStatus.pending) {
          entry.value.status = DownloadStatus.paused;
          changed = true;
        }
      }
      if (changed) {
        resetIncompleteRecords = true;
        await _repository.putRecord(record);
      }
    }
    if (resetIncompleteRecords) {
      _replaceRecords(_repository.getAllRecords());
    }

    // 将旧 Hive danmakuData 迁移到独立文件，防止 Hive compact 时 OOM
    await _migrateDanmakuDataToFiles();

    _downloadManager.onProgress = _onDownloadProgress;
    await _initBackgroundService();
  }

  /// 启动时将所有旧 Hive danmakuData 迁移到独立文件并清空 Hive 字段
  Future<void> _migrateDanmakuDataToFiles() async {
    int migratedCount = 0;
    for (final record in records) {
      bool recordChanged = false;
      for (final entry in record.episodes.entries) {
        final episode = entry.value;
        if (episode.danmakuData.isEmpty || episode.downloadDirectory.isEmpty) {
          continue;
        }
        try {
          // danmakuData 已经是弹幕数组的 JSON 字符串，直接拼接成新格式写入
          // 避免 jsonDecode → DanmakuEntry.fromJson × N → toJson × N → jsonEncode 的开销
          final file = File(_danmakuFilePath(episode.downloadDirectory));
          await file.writeAsString(
            '{"danDanBangumiID":${episode.danDanBangumiID},"danmakus":${episode.danmakuData}}',
          );
          episode.danmakuData = '';
          recordChanged = true;
          migratedCount++;
        } catch (e) {
          KazumiLogger().w(
            'DownloadController: danmaku migration failed for episode ${entry.key}',
            error: e,
          );
        }
      }
      if (recordChanged) {
        await _repository.putRecord(record);
      }
    }
    if (migratedCount > 0) {
      KazumiLogger().i(
        'DownloadController: migrated danmaku data for $migratedCount episodes',
      );
    }
  }

  Future<void> _initBackgroundService() async {
    if (!_backgroundService.isSupported) return;
    if (_isBackgroundServiceInitialized) return;

    await _backgroundService.init();
    _backgroundService.onPauseAll = pauseAllDownloads;
    _backgroundService.addTaskDataCallback(_onTaskData);
    _isBackgroundServiceInitialized = true;
  }

  void _onTaskData(Object data) {
    if (data is Map) {
      final action = data['action'];
      if (action == 'button_pressed') {
        _backgroundService.handleNotificationAction(data['id'] as String);
      } else if (action == 'navigate_to_download') {
        _backgroundService.handleNavigateToDownload();
      }
    }
  }

  final Map<String, double> _speeds = {};
  final _backgroundNotificationUpdater = _LatestAsyncRunner();
  DateTime _lastUiUpdateTime = DateTime.now();
  static const _uiUpdateInterval = Duration(milliseconds: 500);

  void _onDownloadProgress(
    String recordKey,
    int episodeNumber,
    DownloadEpisode episode,
    double speed,
  ) {
    final record = _repository.getRecord(recordKey);
    if (record == null || !record.episodes.containsKey(episodeNumber)) {
      return;
    }
    _repository.updateEpisode(recordKey, episodeNumber, episode);
    _captureCinemaDanmaku(record, episode);

    final key = '${recordKey}_$episodeNumber';

    final isFinalState =
        episode.status == DownloadStatus.completed ||
        episode.status == DownloadStatus.failed ||
        episode.status == DownloadStatus.paused;
    if (isFinalState) {
      _speeds.remove(key);
    } else {
      _speeds[key] = speed;
    }

    final now = DateTime.now();
    if (isFinalState ||
        now.difference(_lastUiUpdateTime) >= _uiUpdateInterval) {
      _lastUiUpdateTime = now;
      _refreshRecord(recordKey);
      _queueBackgroundNotificationUpdate();
    }
  }

  void _queueBackgroundNotificationUpdate() {
    _backgroundNotificationUpdater.schedule(() async {
      try {
        await _updateBackgroundNotification();
      } catch (e) {
        KazumiLogger().w(
          'DownloadController: background notification update failed',
          error: e,
        );
      }
    });
  }

  Future<void> _updateBackgroundNotification() async {
    if (!_backgroundService.isRunning) return;

    final stats = _getDownloadStats();
    if (!stats.hasWork) {
      await _backgroundService.stopService();
      return;
    }

    var totalSpeed = 0.0;
    for (final key in stats.activeKeys) {
      totalSpeed += _speeds[key] ?? 0;
    }

    await _backgroundService.updateProgress(
      activeCount: stats.activeCount,
      totalCount: stats.totalCount,
      overallProgress: stats.overallProgress,
      speedText: formatSpeed(totalSpeed),
    );
  }

  Future<void> _startBackgroundServiceIfNeeded() async {
    if (!_backgroundService.isSupported || _backgroundService.isRunning) return;

    final started = await _backgroundService.startService();
    if (started) {
      KazumiLogger().i('DownloadController: background service started');
    }
  }

  _DownloadStats _getDownloadStats() {
    var activeCount = 0;
    var pendingCount = 0;
    var totalCount = 0;
    var totalProgress = 0.0;
    final activeKeys = <String>{};

    for (final record in _repository.getAllRecords()) {
      for (final entry in record.episodes.entries) {
        final episode = entry.value;
        if (episode.status == DownloadStatus.downloading) {
          activeCount++;
          totalCount++;
          totalProgress += episode.progressPercent;
          activeKeys.add('${record.key}_${entry.key}');
        } else if (episode.status == DownloadStatus.resolving ||
            episode.status == DownloadStatus.pending) {
          pendingCount++;
          totalCount++;
        }
      }
    }

    return _DownloadStats(
      activeCount: activeCount,
      pendingCount: pendingCount,
      totalCount: totalCount,
      overallProgress: totalCount > 0 ? totalProgress / totalCount : 0.0,
      activeKeys: activeKeys,
    );
  }

  double getSpeed(int bangumiId, String pluginName, int episodeNumber) {
    final key = '${pluginName}_${bangumiId}_$episodeNumber';
    return _speeds[key] ?? 0.0;
  }

  @action
  void refreshRecords() {
    _replaceRecords(_repository.getAllRecords());
  }

  void _updateDownloadPower() {
    unawaited(
      _sleepGuard.update(
        hasWork: records.any(
          (record) => record.episodes.values.any(
            (episode) => {
              DownloadStatus.pending,
              DownloadStatus.resolving,
              DownloadStatus.downloading,
            }.contains(episode.status),
          ),
        ),
      ),
    );
  }

  void _replaceRecords(List<DownloadRecord> nextRecords) {
    runInAction(() {
      records
        ..clear()
        ..addAll(nextRecords.map(_cloneRecord));

      recordKeys
        ..clear()
        ..addAll(nextRecords.map((record) => record.key));

      recordByKey
        ..clear()
        ..addEntries(
          nextRecords.map(
            (record) => MapEntry(record.key, _cloneRecord(record)),
          ),
        );
    });
    _updateDownloadPower();
  }

  void _refreshRecord(String recordKey) {
    final record = _repository.getRecord(recordKey);
    runInAction(() {
      if (record == null || record.episodes.isEmpty) {
        recordByKey.remove(recordKey);
        recordKeys.remove(recordKey);
        records.removeWhere((item) => item.key == recordKey);
        return;
      }

      final snapshot = _cloneRecord(record);
      recordByKey[recordKey] = snapshot;
      final keyIndex = recordKeys.indexOf(recordKey);
      if (keyIndex == -1) {
        recordKeys.add(recordKey);
      }

      final recordIndex = records.indexWhere((item) => item.key == recordKey);
      if (recordIndex == -1) {
        records.add(_cloneRecord(record));
      } else {
        records[recordIndex] = _cloneRecord(record);
      }
    });
    _updateDownloadPower();
  }

  DownloadRecord? getRecordSnapshot(String recordKey) => recordByKey[recordKey];

  DownloadRecord _cloneRecord(DownloadRecord record) {
    return DownloadRecord(
      record.bangumiId,
      record.bangumiName,
      record.bangumiCover,
      record.pluginName,
      record.episodes.map(
        (episodeNumber, episode) =>
            MapEntry(episodeNumber, _cloneEpisode(episode)),
      ),
      record.createdAt,
      mediaMetadata: record.mediaMetadata,
      sourceLabel: record.sourceLabel,
    );
  }

  DownloadEpisode _cloneEpisode(DownloadEpisode episode) {
    return DownloadEpisode(
      episode.episodeNumber,
      episode.episodeName,
      episode.road,
      episode.status,
      episode.progressPercent,
      episode.totalSegments,
      episode.downloadedSegments,
      episode.localM3u8Path,
      episode.downloadDirectory,
      episode.networkM3u8Url,
      episode.completedAt,
      episode.errorMessage,
      episode.totalBytes,
      episode.episodePageUrl,
      danmakuData: episode.danmakuData,
      danDanBangumiID: episode.danDanBangumiID,
      requestHeadersJson: episode.requestHeadersJson,
    );
  }

  Plugin? _findPlugin(String pluginName) {
    for (final plugin in _pluginsController.pluginList) {
      if (plugin.name == pluginName) return plugin;
    }
    return null;
  }

  Map<String, String> _resumeHeaders(Plugin plugin, DownloadEpisode episode) {
    if (episode.requestHeadersJson.isNotEmpty) {
      try {
        return Map<String, String>.from(jsonDecode(episode.requestHeadersJson));
      } catch (_) {
        // Legacy records can resume with the source's current headers.
      }
    }
    return plugin.buildHttpHeaders();
  }

  DownloadRecord? getRecord(int bangumiId, String pluginName) {
    return _repository.getRecordByBangumiId(bangumiId, pluginName);
  }

  DownloadEpisode? getEpisode(
    int bangumiId,
    String pluginName,
    int episodeNumber,
  ) {
    return _repository.getEpisode(bangumiId, pluginName, episodeNumber);
  }

  DownloadEpisode? getEpisodeByUrl(
    int bangumiId,
    String pluginName,
    String episodePageUrl,
  ) {
    return _repository.getEpisodeByUrl(bangumiId, pluginName, episodePageUrl);
  }

  String? getLocalVideoPath(
    int bangumiId,
    String pluginName,
    int episodeNumber,
  ) {
    final episode = _repository.getEpisode(
      bangumiId,
      pluginName,
      episodeNumber,
    );
    return _downloadManager.getLocalVideoPath(episode);
  }

  List<DownloadEpisode> getCompletedEpisodes(int bangumiId, String pluginName) {
    return _repository.getCompletedEpisodes(bangumiId, pluginName);
  }

  /// 弹幕文件路径
  String _danmakuFilePath(String downloadDirectory) {
    return '$downloadDirectory/danmaku.json';
  }

  /// 从文件读取弹幕数据
  /// 支持新格式 (带 danDanBangumiID 的 wrapper) 和旧格式 (纯数组)
  Future<({List<DanmakuEntry> danmakus, int danDanBangumiID})?>
  _readDanmakuFromFile(String downloadDirectory) async {
    if (downloadDirectory.isEmpty) return null;
    final file = File(_danmakuFilePath(downloadDirectory));
    if (!await file.exists()) return null;
    try {
      final content = await file.readAsString();
      final decoded = jsonDecode(content);
      if (decoded is List) {
        // 旧格式：纯弹幕数组
        final danmakus = decoded
            .map((json) => DanmakuEntry.fromJson(json))
            .toList();
        return (danmakus: danmakus, danDanBangumiID: 0);
      } else if (decoded is Map<String, dynamic>) {
        // 新格式：带 danDanBangumiID 的 wrapper
        final danDanBangumiID = decoded['danDanBangumiID'] as int? ?? 0;
        final List<dynamic> jsonList = decoded['danmakus'] as List? ?? [];
        final danmakus = jsonList
            .map((json) => DanmakuEntry.fromJson(json))
            .toList();
        return (danmakus: danmakus, danDanBangumiID: danDanBangumiID);
      }
      return null;
    } catch (e) {
      KazumiLogger().w(
        'DownloadController: failed to read danmaku file',
        error: e,
      );
      return null;
    }
  }

  /// 写入弹幕数据到文件 (新格式，包含 danDanBangumiID)
  Future<void> _writeDanmakuToFile(
    String downloadDirectory,
    List<DanmakuEntry> danmakus,
    int danDanBangumiID,
  ) async {
    if (downloadDirectory.isEmpty) return;
    final file = File(_danmakuFilePath(downloadDirectory));
    final wrapper = {
      'danDanBangumiID': danDanBangumiID,
      'danmakus': danmakus.map((d) => d.toJson()).toList(),
    };
    await file.writeAsString(jsonEncode(wrapper));
  }

  Future<List<DanmakuEntry>?> getCachedDanmakus(
    int bangumiId,
    String pluginName,
    int episodeNumber,
  ) async {
    final episode = _repository.getEpisode(
      bangumiId,
      pluginName,
      episodeNumber,
    );
    if (episode == null) return null;

    // 从文件读取
    final fromFile = await _readDanmakuFromFile(episode.downloadDirectory);
    if (fromFile != null && fromFile.danmakus.isNotEmpty) {
      return fromFile.danmakus;
    }

    return null;
  }

  Future<void> updateCachedDanmakus(
    int bangumiId,
    String pluginName,
    int episodeNumber,
    List<DanmakuEntry> danmakus,
    int danDanBangumiID,
  ) async {
    final recordKey = '${pluginName}_$bangumiId';
    final record = _repository.getRecord(recordKey);
    if (record == null) return;
    final episode = record.episodes[episodeNumber];
    if (episode == null) return;

    try {
      // 写入独立文件而非 Hive
      await _writeDanmakuToFile(
        episode.downloadDirectory,
        danmakus,
        danDanBangumiID,
      );
      // 确保 Hive 中不存储弹幕大数据
      if (episode.danmakuData.isNotEmpty) {
        episode.danmakuData = '';
        await _repository.updateEpisode(recordKey, episodeNumber, episode);
      }
      KazumiLogger().i(
        'DownloadController: updated cached danmakus for episode $episodeNumber',
      );
    } catch (e) {
      KazumiLogger().w(
        'DownloadController: failed to update cached danmaku',
        error: e,
      );
    }
  }

  /// Persist the complete selection before starting workers. This avoids
  /// competing per-episode writes losing episodes in a newly created season.
  Future<int> startEpisodeDownloads({
    required DownloadRecord media,
    required List<DownloadSelection> selections,
  }) => _batchWrites.run(
    () => _startEpisodeDownloads(media: media, selections: selections),
  );

  Future<int> _startEpisodeDownloads({
    required DownloadRecord media,
    required List<DownloadSelection> selections,
  }) async {
    if (!NakuDevice.canDownload) throw StateError('电视版不支持下载，请在手机上下载。');
    final record = _repository.getRecord(media.key) ?? media;
    final added = <DownloadEpisode>[];
    final seen = <String>{};
    final numbers = <int, String>{};
    // Validate all identities before modifying the durable record.
    for (final selection in selections) {
      if (selection.number < 1 || selection.url.isEmpty) {
        throw const FormatException('无效的下载集数');
      }
      if (numbers.containsKey(selection.number) &&
          numbers[selection.number] != selection.url) {
        throw const FormatException('重复的集数编号');
      }
      numbers[selection.number] = selection.url;
      final previous = record.episodes[selection.number];
      if (previous != null && previous.episodePageUrl != selection.url) {
        throw StateError('该集已有其他线路的下载任务');
      }
    }
    for (final selection in selections) {
      if (!seen.add(selection.url)) continue;
      final previous = record.episodes[selection.number];
      if (previous != null &&
          {
            DownloadStatus.completed,
            DownloadStatus.pending,
            DownloadStatus.downloading,
            DownloadStatus.resolving,
          }.contains(previous.status)) {
        continue;
      }
      final episode =
          previous ??
          DownloadEpisode(
            selection.number,
            selection.name,
            selection.road,
            DownloadStatus.pending,
            0,
            0,
            0,
            '',
            '',
            '',
            null,
            '',
            0,
            selection.url,
          );
      episode.status = DownloadStatus.pending;
      episode.errorMessage = '';
      record.episodes[selection.number] = episode;
      added.add(episode);
    }
    if (added.isEmpty) return 0;
    CinemaOriginalDownload.rememberSelections(record, media, added);
    await _repository.putRecord(record);
    _refreshRecord(record.key);
    for (final episode in added) {
      _resolveQueue.add(
        _ResolveRequest(
          recordKey: record.key,
          bangumiId: record.bangumiId,
          pluginName: record.pluginName,
          episodeNumber: episode.episodeNumber,
          episodePageUrl: episode.episodePageUrl,
        ),
      );
    }
    _processResolveQueue();
    return added.length;
  }

  Future<void> startDownload({
    required int bangumiId,
    required String bangumiName,
    required String bangumiCover,
    required String pluginName,
    required int episodeNumber,
    required String episodeName,
    required int road,
    required String episodePageUrl,
  }) async {
    await startEpisodeDownloads(
      media: DownloadRecord(
        bangumiId,
        bangumiName,
        bangumiCover,
        pluginName,
        {},
        DateTime.now(),
      ),
      selections: [
        DownloadSelection(
          number: episodeNumber,
          name: episodeName,
          road: road,
          url: episodePageUrl,
        ),
      ],
    );
  }

  /// Queue already-resolved film, series or direct media in the same durable
  /// library as anime. This path never looks up an anime plugin.
  Future<void> startDirectDownload({
    required DownloadRecord media,
    required int episodeNumber,
    required String episodeName,
    required int road,
    required String episodePageUrl,
    required String mediaUrl,
    required Map<String, String> headers,
  }) async {
    if (!NakuDevice.canDownload) throw StateError('电视版不支持下载。');
    final uri = Uri.tryParse(mediaUrl);
    if (uri == null ||
        !['http', 'https'].contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      throw const FormatException('下载仅支持 HTTP / HTTPS 视频');
    }
    final record = _repository.getRecord(media.key) ?? media;
    final previous = record.episodes[episodeNumber];
    if (previous != null && previous.episodePageUrl != episodePageUrl) {
      throw StateError('该集下载身份发生变化，请删除旧任务后重新下载');
    }
    if (previous != null &&
        [
          DownloadStatus.completed,
          DownloadStatus.pending,
          DownloadStatus.downloading,
          DownloadStatus.resolving,
        ].contains(previous.status)) {
      return;
    }
    final episode =
        previous ??
        DownloadEpisode(
          episodeNumber,
          episodeName,
          road,
          DownloadStatus.pending,
          0,
          0,
          0,
          '',
          '',
          mediaUrl,
          null,
          '',
          0,
          episodePageUrl,
        );
    episode.networkM3u8Url = mediaUrl;
    episode.requestHeadersJson = jsonEncode(headers);
    episode.status = DownloadStatus.pending;
    episode.errorMessage = '';
    record.episodes[episodeNumber] = episode;
    await _repository.putRecord(record);
    _refreshRecord(record.key);
    await _enqueueDirect(record, episode);
  }

  Future<void> _enqueueDirect(
    DownloadRecord record,
    DownloadEpisode episode, {
    bool priority = false,
    bool Function()? isCurrent,
  }) async {
    if (isCurrent?.call() == false) return;
    final headers = episode.requestHeadersJson.isEmpty
        ? <String, String>{}
        : Map<String, String>.from(jsonDecode(episode.requestHeadersJson));
    episode.status = DownloadStatus.pending;
    episode.errorMessage = '';
    await _repository.updateEpisode(record.key, episode.episodeNumber, episode);
    _refreshRecord(record.key);
    await _startBackgroundServiceIfNeeded();
    final current = _repository
        .getRecord(record.key)
        ?.episodes[episode.episodeNumber];
    if (isCurrent?.call() == false ||
        current == null ||
        current.status != DownloadStatus.pending ||
        current.episodePageUrl != episode.episodePageUrl) {
      return;
    }
    String mediaUrl;
    try {
      mediaUrl = isNASMediaReference(episode.episodePageUrl)
          ? await CinemaNASClient().resolveReference(episode.episodePageUrl)
          : episode.networkM3u8Url;
    } catch (_) {
      if (isCurrent?.call() != false &&
          _repository
                  .getRecord(record.key)
                  ?.episodes[episode.episodeNumber]
                  ?.status ==
              DownloadStatus.pending) {
        _failEpisode(
          record.key,
          episode.episodeNumber,
          '请先连接对应 NAS 的影视中心，再重试下载。',
        );
      }
      return;
    }
    if (isCurrent?.call() == false) return;
    final latest = _repository
        .getRecord(record.key)
        ?.episodes[episode.episodeNumber];
    if (latest == null || latest.status != DownloadStatus.pending) return;
    final request = DownloadRequest(
      recordKey: record.key,
      bangumiId: record.bangumiId,
      pluginName: record.pluginName,
      episodeNumber: episode.episodeNumber,
      original: CinemaOriginalDownload.fromRecord(record, episode),
      m3u8Url: mediaUrl,
      httpHeaders: headers,
      adBlockerEnabled: false,
      episode: episode,
    );
    if (priority) {
      await _downloadManager.enqueuePriority(request);
    } else {
      await _downloadManager.enqueue(request);
    }
  }

  void _captureCinemaDanmaku(DownloadRecord record, DownloadEpisode episode) {
    if (!record.isCinema ||
        episode.downloadDirectory.isEmpty ||
        !{
          DownloadStatus.downloading,
          DownloadStatus.completed,
        }.contains(episode.status)) {
      return;
    }
    final key = '${record.key}_${episode.episodeNumber}';
    final directory = episode.downloadDirectory;
    final url = episode.episodePageUrl;
    _offlineDanmaku.schedule(key, (cancel) async {
      final metadata = jsonDecode(record.mediaMetadata) as Map;
      final title = CinemaTitle.fromJson(
        Map<String, dynamic>.from(metadata['title'] as Map),
      );
      await CinemaOfflineDanmaku.capture(
        episodeDirectory: directory,
        identity: '${title.key}|$url',
        query: CinemaLogvarQuery.parse(
          title.title,
          category: title.category,
          episodeName: episode.episodeName,
          fallbackEpisode: episode.episodeNumber,
          year: title.year,
          aliases: title.aliases,
        ),
        client: CinemaMultiSourceDanmakuClient(),
        cancelToken: cancel,
        isCurrent: () {
          final current = _repository
              .getRecord(record.key)
              ?.episodes[episode.episodeNumber];
          return current != null &&
              current.episodePageUrl == url &&
              current.downloadDirectory == directory;
        },
      );
    });
  }

  void _processResolveQueue() {
    if (_resolveQueue.isEmpty) return;

    _resolverPool.resize(
      GStorage.getSetting(SettingsKeys.downloadParallelEpisodes),
    );

    var index = 0;
    while (index < _resolveQueue.length) {
      final request = _resolveQueue[index];
      final key = _resolveTaskKey(request.recordKey, request.episodeNumber);

      if (_activeResolveLeases.containsKey(key)) {
        index++;
        continue;
      }

      final lease = _resolverPool.tryAcquire(key);
      if (lease == null) return;

      _resolveQueue.removeAt(index);
      _activeResolveLeases[key] = lease;
      unawaited(_resolveAndEnqueue(request, lease));
    }
  }

  Future<void> _resolveAndEnqueue(
    _ResolveRequest request,
    VideoSourceResolverLease lease,
  ) async {
    final key = _resolveTaskKey(request.recordKey, request.episodeNumber);
    var wasCancelled = false;

    try {
      final cinemaRecord = _repository.getRecord(request.recordKey);
      final queued = cinemaRecord?.episodes[request.episodeNumber];
      if (queued == null ||
          lease.isCancelled ||
          queued.episodePageUrl != request.episodePageUrl ||
          !{
            DownloadStatus.pending,
            DownloadStatus.resolving,
          }.contains(queued.status)) {
        return;
      }
      queued.status = DownloadStatus.resolving;
      await _repository.updateEpisode(
        request.recordKey,
        request.episodeNumber,
        queued,
      );
      _refreshRecord(request.recordKey);
      if (lease.isCancelled) return;
      if (cinemaRecord?.isCinema == true) {
        await _resolveCinemaAndEnqueue(cinemaRecord!, request, lease);
        return;
      }
      final plugin = _findPlugin(request.pluginName);
      if (plugin == null) {
        _failEpisode(
          request.recordKey,
          request.episodeNumber,
          '找不到插件 ${request.pluginName}',
        );
        return;
      }

      final record = _repository.getRecord(request.recordKey);
      if (record == null) return;
      final episode = record.episodes[request.episodeNumber];
      if (episode == null) return;

      if (episode.status != DownloadStatus.resolving) return;

      final fullUrl = plugin.buildFullUrl(request.episodePageUrl);

      KazumiLogger().i(
        'DownloadController: resolving video URL for episode ${request.episodeNumber} from $fullUrl',
      );

      String? m3u8Url;
      try {
        if (lease.isCancelled) {
          throw const VideoSourceCancelledException();
        }
        final source =
            CinemaEpisode(name: episode.episodeName, url: fullUrl).isDirect
            ? VideoSource(url: fullUrl, offset: 0, type: VideoSourceType.online)
            : await lease.resolve(
                fullUrl,
                useLegacyParser: plugin.useLegacyParser,
                timeout: const Duration(seconds: 30),
              );
        m3u8Url = source.url;
      } on VideoSourceTimeoutException {
        if (lease.isCancelled) {
          wasCancelled = true;
        } else {
          KazumiLogger().w('DownloadController: WebView resolution timed out');
        }
      } on VideoSourceCancelledException {
        wasCancelled = true;
        KazumiLogger().i('DownloadController: WebView resolution cancelled');
      } catch (e) {
        if (lease.isCancelled) {
          wasCancelled = true;
        } else {
          lease.retire();
          KazumiLogger().e(
            'DownloadController: WebView resolution failed',
            error: e,
          );
        }
      }

      if (wasCancelled || lease.isCancelled) {
        return;
      }

      if (m3u8Url == null || m3u8Url.isEmpty) {
        _failEpisode(request.recordKey, request.episodeNumber, '解析视频源超时');
        return;
      }

      KazumiLogger().i(
        'DownloadController: resolved M3U8 URL for episode ${request.episodeNumber}: $m3u8Url',
      );

      final freshRecord = _repository.getRecord(request.recordKey);
      if (freshRecord == null) return;
      final freshEpisode = freshRecord.episodes[request.episodeNumber];
      if (freshEpisode == null) return;

      if (freshEpisode.status != DownloadStatus.resolving) return;

      final httpHeaders = plugin.buildHttpHeaders();
      freshEpisode.networkM3u8Url = m3u8Url;
      freshEpisode.requestHeadersJson = jsonEncode(httpHeaders);
      freshEpisode.status = DownloadStatus.pending;
      await _repository.updateEpisode(
        request.recordKey,
        request.episodeNumber,
        freshEpisode,
      );
      _refreshRecord(request.recordKey);

      await _startBackgroundServiceIfNeeded();
      if (lease.isCancelled ||
          freshEpisode.status != DownloadStatus.pending ||
          _repository
                  .getRecord(request.recordKey)
                  ?.episodes[request.episodeNumber]
                  ?.episodePageUrl !=
              request.episodePageUrl) {
        return;
      }

      bool adBlockerEnabled =
          _repository.getForceAdBlocker() || plugin.adBlocker;

      await _downloadManager.enqueue(
        DownloadRequest(
          recordKey: request.recordKey,
          bangumiId: request.bangumiId,
          pluginName: request.pluginName,
          episodeNumber: request.episodeNumber,
          m3u8Url: m3u8Url,
          httpHeaders: httpHeaders,
          adBlockerEnabled: adBlockerEnabled,
          episode: freshEpisode,
        ),
      );

      final bool downloadDanmaku = GStorage.getSetting(
        SettingsKeys.downloadDanmaku,
      );
      if (downloadDanmaku) {
        _fetchAndCacheDanmakuAsync(
          request.recordKey,
          request.bangumiId,
          request.episodeNumber,
        );
      }
    } catch (_) {
      if (!lease.isCancelled) {
        _failEpisode(
          request.recordKey,
          request.episodeNumber,
          '无法添加下载，请重试或更换下载线路',
        );
      }
    } finally {
      _releaseResolveLease(key, lease);
    }
  }

  Future<void> _resolveCinemaAndEnqueue(
    DownloadRecord record,
    _ResolveRequest request,
    VideoSourceResolverLease lease,
  ) async {
    final episode = record.episodes[request.episodeNumber];
    if (episode == null ||
        episode.status != DownloadStatus.resolving ||
        lease.isCancelled) {
      return;
    }
    try {
      if (isNASMediaReference(episode.episodePageUrl) ||
          CinemaOriginalDownload.fromRecord(record, episode) != null) {
        episode.networkM3u8Url = episode.episodePageUrl;
        episode.requestHeadersJson = '{}';
        await _enqueueDirect(
          record,
          episode,
          isCurrent: () => !lease.isCancelled,
        );
        return;
      }
      final metadata = jsonDecode(record.mediaMetadata) as Map<String, dynamic>;
      final title = CinemaTitle.fromJson(
        Map<String, dynamic>.from(metadata['title']),
      );
      final source = CinemaSource.fromJson(
        Map<String, dynamic>.from(metadata['source']),
      );
      final route = title.routes[metadata['routeIndex'] as int];
      final resolved = await resolveCinemaMedia(
        forDownload: true,
        source: source,
        route: route,
        episode: CinemaEpisode(
          name: episode.episodeName,
          url: episode.episodePageUrl,
        ),
        resolve: (url, legacy) => lease.resolve(
          url,
          useLegacyParser: legacy,
          timeout: const Duration(seconds: 25),
        ),
      );
      if (lease.isCancelled) return;
      final fresh = _repository.getRecord(record.key);
      final current = fresh?.episodes[request.episodeNumber];
      if (fresh == null ||
          current == null ||
          current.status != DownloadStatus.resolving ||
          current.episodePageUrl != request.episodePageUrl) {
        return;
      }
      current.networkM3u8Url = resolved.url;
      current.requestHeadersJson = jsonEncode(resolved.headers);
      await _enqueueDirect(fresh, current, isCurrent: () => !lease.isCancelled);
    } on VideoSourceCancelledException {
      // Pause/delete owns the durable status; a late resolver must not revive it.
    } catch (_) {
      if (!lease.isCancelled) {
        _failEpisode(record.key, request.episodeNumber, '无法解析视频，请重试或更换下载线路');
      }
    }
  }

  Future<void> _retryCinema(
    DownloadRecord record,
    DownloadEpisode episode, {
    bool priority = false,
  }) async {
    _cancelResolve(record.key, episode.episodeNumber);
    // A paused resolved task can resume, but a failed URL may have expired.
    if (episode.status != DownloadStatus.failed &&
        episode.networkM3u8Url.isNotEmpty) {
      await _enqueueDirect(record, episode, priority: priority);
      return;
    }
    episode.status = DownloadStatus.pending;
    episode.errorMessage = '';
    await _repository.updateEpisode(record.key, episode.episodeNumber, episode);
    _refreshRecord(record.key);
    final request = _ResolveRequest(
      recordKey: record.key,
      bangumiId: record.bangumiId,
      pluginName: record.pluginName,
      episodeNumber: episode.episodeNumber,
      episodePageUrl: episode.episodePageUrl,
    );
    if (priority) {
      _resolveQueue.insert(0, request);
    } else {
      _resolveQueue.add(request);
    }
    _processResolveQueue();
  }

  void _releaseResolveLease(String key, VideoSourceResolverLease lease) {
    if (_activeResolveLeases[key] == lease) {
      _activeResolveLeases.remove(key);
    }
    _resolverPool.release(lease);
    _processResolveQueue();
  }

  String _resolveTaskKey(String recordKey, int episodeNumber) =>
      '${recordKey.length}:$recordKey:$episodeNumber';

  bool _resolveTaskKeyBelongsToRecord(String key, String recordKey) =>
      key.startsWith('${recordKey.length}:$recordKey:');

  void _cancelResolve(String recordKey, int episodeNumber) {
    final key = _resolveTaskKey(recordKey, episodeNumber);
    _resolveQueue.removeWhere(
      (r) => r.recordKey == recordKey && r.episodeNumber == episodeNumber,
    );
    _activeResolveLeases.remove(key)?.cancel();
    _resolverPool.cancel(key);
  }

  void _cancelResolveRecord(String recordKey) {
    _resolveQueue.removeWhere((r) => r.recordKey == recordKey);
    final activeKeys = _activeResolveLeases.keys
        .where((key) => _resolveTaskKeyBelongsToRecord(key, recordKey))
        .toList();
    for (final key in activeKeys) {
      _activeResolveLeases.remove(key)?.cancel();
      _resolverPool.cancel(key);
    }
  }

  void _cancelAllResolves() {
    _resolveQueue.clear();
    for (final lease in _activeResolveLeases.values.toList()) {
      lease.cancel();
    }
    _activeResolveLeases.clear();
    _resolverPool.cancelAll();
  }

  void _fetchAndCacheDanmakuAsync(
    String recordKey,
    int bangumiId,
    int episodeNumber,
  ) {
    Future(() async {
      try {
        KazumiLogger().i(
          'DownloadController: fetching danmaku for episode $episodeNumber (async)',
        );

        // 获取 DanDan 番剧 ID
        final danDanBangumiID =
            await DanmakuApi.getDanDanBangumiIDByBgmBangumiID(bangumiId);
        if (danDanBangumiID == 0) {
          KazumiLogger().w(
            'DownloadController: failed to get DanDan bangumiID for $bangumiId',
          );
          return;
        }

        // 获取弹幕列表
        final danmakus = await DanmakuApi.getDanDanmaku(
          danDanBangumiID,
          episodeNumber,
        );
        if (danmakus.isEmpty) {
          KazumiLogger().i(
            'DownloadController: no danmaku found for episode $episodeNumber',
          );
          return;
        }

        // 等待 downloadDirectory 就绪（下载管理器处理任务后才设置）
        String downloadDirectory = '';
        for (int i = 0; i < 10; i++) {
          final record = _repository.getRecord(recordKey);
          final episode = record?.episodes[episodeNumber];
          if (episode == null) return;
          if (episode.status == DownloadStatus.failed ||
              episode.status == DownloadStatus.paused) {
            return;
          }
          if (episode.downloadDirectory.isNotEmpty) {
            downloadDirectory = episode.downloadDirectory;
            break;
          }
          await Future.delayed(const Duration(seconds: 3));
        }
        if (downloadDirectory.isEmpty) {
          KazumiLogger().w(
            'DownloadController: downloadDirectory not ready for episode $episodeNumber, skipping danmaku cache',
          );
          return;
        }

        // 写入独立文件
        await _writeDanmakuToFile(downloadDirectory, danmakus, danDanBangumiID);

        KazumiLogger().i(
          'DownloadController: cached ${danmakus.length} danmakus for episode $episodeNumber',
        );
      } catch (e) {
        // 弹幕获取失败不影响下载
        KazumiLogger().w(
          'DownloadController: failed to fetch danmaku',
          error: e,
        );
      }
    });
  }

  void _failEpisode(String recordKey, int episodeNumber, String message) {
    final record = _repository.getRecord(recordKey);
    if (record == null) return;
    final episode = record.episodes[episodeNumber];
    if (episode == null) return;
    episode.status = DownloadStatus.failed;
    episode.errorMessage = message;
    _repository.updateEpisode(recordKey, episodeNumber, episode);
    _refreshRecord(recordKey);
    KazumiLogger().w(
      'DownloadController: episode $episodeNumber failed: $message',
    );
  }

  Future<void> pauseDownload(
    int bangumiId,
    String pluginName,
    int episodeNumber,
  ) async {
    final recordKey = '${pluginName}_$bangumiId';
    _downloadManager.pause(recordKey, episodeNumber);
    _cancelResolve(recordKey, episodeNumber);

    final record = _repository.getRecord(recordKey);
    if (record != null) {
      final episode = record.episodes[episodeNumber];
      if (episode != null) {
        episode.status = DownloadStatus.paused;
        await _repository.updateEpisode(recordKey, episodeNumber, episode);
        _refreshRecord(recordKey);
        _queueBackgroundNotificationUpdate();
      }
    }
  }

  Future<void> pauseAllDownloads() async {
    KazumiLogger().i('DownloadController: pausing all downloads');

    _cancelAllResolves();

    for (final record in records) {
      for (final entry in record.episodes.entries) {
        final episode = entry.value;
        if (episode.status == DownloadStatus.downloading ||
            episode.status == DownloadStatus.resolving ||
            episode.status == DownloadStatus.pending) {
          final recordKey = '${record.pluginName}_${record.bangumiId}';
          _downloadManager.pause(recordKey, entry.key);
          episode.status = DownloadStatus.paused;
          await _repository.updateEpisode(recordKey, entry.key, episode);
        }
      }
    }

    refreshRecords();

    await _backgroundService.stopService();
  }

  Future<void> retryDownload({
    required int bangumiId,
    required String pluginName,
    required int episodeNumber,
  }) async {
    final recordKey = '${pluginName}_$bangumiId';
    final record = _repository.getRecord(recordKey);
    if (record == null) return;
    final episode = record.episodes[episodeNumber];
    if (episode == null) return;
    // Repeated clicks and a work-wide resume must not restart live workers.
    if (!downloadCanResume(episode.status)) return;

    if (record.isCinema) {
      await _retryCinema(record, episode);
      return;
    }

    final plugin = _findPlugin(pluginName);
    if (plugin == null) {
      _failEpisode(recordKey, episodeNumber, '找不到插件 $pluginName');
      return;
    }

    _cancelResolve(recordKey, episodeNumber);
    if (episode.status == DownloadStatus.paused &&
        episode.networkM3u8Url.isNotEmpty) {
      episode.status = DownloadStatus.pending;
      episode.errorMessage = '';
      await _repository.updateEpisode(recordKey, episodeNumber, episode);
      _refreshRecord(recordKey);

      await _startBackgroundServiceIfNeeded();
      if (_repository.getRecord(recordKey)?.episodes[episodeNumber]?.status !=
          DownloadStatus.pending) {
        return;
      }

      final httpHeaders = _resumeHeaders(plugin, episode);
      bool adBlockerEnabled =
          _repository.getForceAdBlocker() || plugin.adBlocker;

      await _downloadManager.enqueue(
        DownloadRequest(
          recordKey: recordKey,
          bangumiId: bangumiId,
          pluginName: pluginName,
          episodeNumber: episodeNumber,
          m3u8Url: episode.networkM3u8Url,
          httpHeaders: httpHeaders,
          adBlockerEnabled: adBlockerEnabled,
          episode: episode,
        ),
      );
    } else {
      episode.status = DownloadStatus.pending;
      episode.errorMessage = '';
      // A failure may mean an expired URL or an advertisement captured by the
      // parser. Re-resolve the original episode; the manager validates partials.
      episode.networkM3u8Url = '';
      episode.requestHeadersJson = '';
      await _repository.updateEpisode(recordKey, episodeNumber, episode);
      _refreshRecord(recordKey);

      _resolveQueue.add(
        _ResolveRequest(
          recordKey: recordKey,
          bangumiId: bangumiId,
          pluginName: pluginName,
          episodeNumber: episodeNumber,
          episodePageUrl: episode.episodePageUrl,
        ),
      );
      _processResolveQueue();
    }
  }

  Future<void> cancelDownload(
    int bangumiId,
    String pluginName,
    int episodeNumber,
  ) async {
    final recordKey = '${pluginName}_$bangumiId';
    final episode = _repository.getEpisode(
      bangumiId,
      pluginName,
      episodeNumber,
    );
    _downloadManager.cancel(recordKey, episodeNumber);
    _cancelResolve(recordKey, episodeNumber);
    await _offlineDanmaku.cancel('${recordKey}_$episodeNumber');
    await _downloadManager.deleteEpisodeFiles(
      bangumiId,
      pluginName,
      episodeNumber,
      episode: episode,
    );
    await _repository.deleteEpisode(recordKey, episodeNumber);
    _refreshRecord(recordKey);
    _queueBackgroundNotificationUpdate();
  }

  Future<void> deleteRecord(int bangumiId, String pluginName) async {
    final recordKey = '${pluginName}_$bangumiId';
    final record = _repository.getRecord(recordKey);
    if (record != null) {
      for (final ep in record.episodes.keys) {
        await _offlineDanmaku.cancel('${recordKey}_$ep');
        _downloadManager.cancel(recordKey, ep);
        _speeds.remove('${recordKey}_$ep');
      }
    }
    _cancelResolveRecord(recordKey);
    await _downloadManager.deleteRecordFiles(
      bangumiId,
      pluginName,
      record: record,
    );
    await _repository.deleteRecord(recordKey);
    _refreshRecord(recordKey);
    _queueBackgroundNotificationUpdate();
  }

  Future<void> deleteEpisode(
    int bangumiId,
    String pluginName,
    int episodeNumber,
  ) async {
    final recordKey = '${pluginName}_$bangumiId';
    _downloadManager.cancel(recordKey, episodeNumber);
    _speeds.remove('${recordKey}_$episodeNumber');
    _cancelResolve(recordKey, episodeNumber);
    final episode = _repository.getEpisode(
      bangumiId,
      pluginName,
      episodeNumber,
    );
    await _offlineDanmaku.cancel('${recordKey}_$episodeNumber');
    await _downloadManager.deleteEpisodeFiles(
      bangumiId,
      pluginName,
      episodeNumber,
      episode: episode,
    );
    await _repository.deleteEpisode(recordKey, episodeNumber);
    _refreshRecord(recordKey);
    _queueBackgroundNotificationUpdate();
  }

  Future<void> priorityDownload({
    required int bangumiId,
    required String pluginName,
    required int episodeNumber,
  }) async {
    final recordKey = '${pluginName}_$bangumiId';
    final record = _repository.getRecord(recordKey);
    if (record == null) return;
    final episode = record.episodes[episodeNumber];
    if (episode == null) return;

    if (record.isCinema) {
      await _retryCinema(record, episode, priority: true);
      return;
    }

    final plugin = _findPlugin(pluginName);
    if (plugin == null) {
      _failEpisode(recordKey, episodeNumber, '找不到插件 $pluginName');
      return;
    }

    _cancelResolve(recordKey, episodeNumber);

    if (episode.networkM3u8Url.isNotEmpty) {
      episode.status = DownloadStatus.downloading;
      episode.errorMessage = '';
      await _repository.updateEpisode(recordKey, episodeNumber, episode);
      _refreshRecord(recordKey);

      await _startBackgroundServiceIfNeeded();

      final httpHeaders = plugin.buildHttpHeaders();
      bool adBlockerEnabled =
          _repository.getForceAdBlocker() || plugin.adBlocker;

      await _downloadManager.enqueuePriority(
        DownloadRequest(
          recordKey: recordKey,
          bangumiId: bangumiId,
          pluginName: pluginName,
          episodeNumber: episodeNumber,
          m3u8Url: episode.networkM3u8Url,
          httpHeaders: httpHeaders,
          adBlockerEnabled: adBlockerEnabled,
          episode: episode,
        ),
      );
    } else {
      episode.status = DownloadStatus.pending;
      episode.errorMessage = '';
      await _repository.updateEpisode(recordKey, episodeNumber, episode);
      _refreshRecord(recordKey);

      _resolveQueue.insert(
        0,
        _ResolveRequest(
          recordKey: recordKey,
          bangumiId: bangumiId,
          pluginName: pluginName,
          episodeNumber: episodeNumber,
          episodePageUrl: episode.episodePageUrl,
        ),
      );
      _processResolveQueue();
    }
  }

  Future<void> resumeAllDownloads(int bangumiId, String pluginName) async {
    if (!NakuDevice.canDownload) return;
    final recordKey = '${pluginName}_$bangumiId';
    final record = _repository.getRecord(recordKey);
    if (record == null) return;

    final incompleteEpisodes =
        record.episodes.entries
            .where(
              (e) =>
                  e.value.status == DownloadStatus.paused ||
                  e.value.status == DownloadStatus.failed,
            )
            .toList()
          ..sort((a, b) => a.key.compareTo(b.key));

    for (final entry in incompleteEpisodes) {
      await retryDownload(
        bangumiId: bangumiId,
        pluginName: pluginName,
        episodeNumber: entry.key,
      );
    }

    if (incompleteEpisodes.isNotEmpty) {
      KazumiLogger().i(
        'DownloadController: resumed ${incompleteEpisodes.length} downloads for $recordKey',
      );
    }
  }

  int completedCount(DownloadRecord record) {
    return record.episodes.values
        .where((e) => e.status == DownloadStatus.completed)
        .length;
  }

  Future<void> pauseEntries(Iterable<DownloadEntry> entries) async {
    for (final entry in entries.toList()) {
      final current = _repository
          .getRecord(entry.record.key)
          ?.episodes[entry.episode.episodeNumber];
      if (current == null || !downloadIsActive(current.status)) continue;
      await pauseDownload(
        entry.record.bangumiId,
        entry.record.pluginName,
        current.episodeNumber,
      );
    }
  }

  Future<void> resumeEntries(Iterable<DownloadEntry> entries) async {
    for (final entry in entries.toList()) {
      final current = _repository
          .getRecord(entry.record.key)
          ?.episodes[entry.episode.episodeNumber];
      if (current == null || !downloadCanResume(current.status)) continue;
      await retryDownload(
        bangumiId: entry.record.bangumiId,
        pluginName: entry.record.pluginName,
        episodeNumber: current.episodeNumber,
      );
    }
  }

  Future<void> deleteEntries(Iterable<DownloadEntry> entries) async {
    final selected = {for (final e in entries) e.key: e};
    // Cancel the entire selection first, before any filesystem operation awaits.
    for (final e in selected.values) {
      _cancelResolve(e.record.key, e.episode.episodeNumber);
      _downloadManager.cancel(e.record.key, e.episode.episodeNumber);
    }
    final byRecord = <String, List<DownloadEntry>>{};
    for (final e in selected.values) {
      byRecord.putIfAbsent(e.record.key, () => []).add(e);
    }
    for (final group in byRecord.values) {
      final record = _repository.getRecord(group.first.record.key);
      if (record == null) continue;
      if (record.episodes.keys.every(
        (n) => selected.containsKey((record.key, n)),
      )) {
        await deleteRecord(record.bangumiId, record.pluginName);
      } else {
        for (final e in group) {
          await deleteEpisode(
            record.bangumiId,
            record.pluginName,
            e.episode.episodeNumber,
          );
        }
      }
    }
  }
}

class _ResolveRequest {
  final String recordKey;
  final int bangumiId;
  final String pluginName;
  final int episodeNumber;
  final String episodePageUrl;

  _ResolveRequest({
    required this.recordKey,
    required this.bangumiId,
    required this.pluginName,
    required this.episodeNumber,
    required this.episodePageUrl,
  });
}

class _DownloadStats {
  final int activeCount;
  final int pendingCount;
  final int totalCount;
  final double overallProgress;
  final Set<String> activeKeys;

  const _DownloadStats({
    required this.activeCount,
    required this.pendingCount,
    required this.totalCount,
    required this.overallProgress,
    required this.activeKeys,
  });

  bool get hasWork => activeCount > 0 || pendingCount > 0;
}

class _LatestAsyncRunner {
  bool _isRunning = false;
  bool _needsRun = false;

  void schedule(Future<void> Function() task) {
    if (_isRunning) {
      _needsRun = true;
      return;
    }
    unawaited(_run(task));
  }

  Future<void> _run(Future<void> Function() task) async {
    _isRunning = true;
    try {
      do {
        _needsRun = false;
        await task();
      } while (_needsRun);
    } finally {
      _isRunning = false;
    }
  }
}
