import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:kazumi/modules/collect/collect_module.dart';
import 'package:kazumi/modules/history/history_sync.dart';
import 'package:kazumi/services/storage/history_storage_coordinator.dart';
import 'package:kazumi/services/storage/storage.dart';
import 'cinema_nas_media.dart';
import 'cinema_nas_sync_model.dart';
import 'cinema_store.dart';

/// Owned by the home page, so syncing continues outside the NAS browser.
class CinemaNASSync extends ChangeNotifier with WidgetsBindingObserver {
  CinemaNASSync(this.store, {CinemaNASClient? client, File? file})
    : client = client ?? CinemaNASClient(),
      _file = file;
  final CinemaStore store;
  final CinemaNASClient client;
  File? _file;
  CinemaNASSyncState? _state;
  Map<String, dynamic>? _pending;
  String _published = '';
  int _sequence = 0;
  bool _closed = false, _paused = false, _enabled = true;
  Completer<void>? _flight;
  bool _observing = false, _flushQueued = false;
  bool _captureNeedsSave = false, _readFailed = false, _checkpointSeen = false;
  bool _recoveryPull = false, _recoveryRebase = false;
  String? _boundNamespace;
  Timer? _timer, _debounce;
  // A generation represents the last successful, fully observed sync. Store
  // and Hive notifications invalidate it even while debounced or in flight.
  int _localGeneration = 0;
  int? _cleanGeneration;
  bool _watchingBothBoxes = false;
  String? _pullRevision;
  List<String> _pullSnapshots = const [];
  DateTime? _retryPollAfter;
  final List<StreamSubscription<dynamic>> _subscriptions = [];
  String status = '登录 NAS 后可同步全部历史与收藏';
  String? path;
  DateTime? lastSuccess;
  bool get busy => _flight != null;
  bool get canSyncNow =>
      !_closed &&
      ((!_paused && _state != null) ||
          (_readFailed && _boundNamespace != null));
  bool get paused => _paused;
  bool get enabled => _enabled;
  String? get account => _state?.account;
  bool get accountConnected =>
      _boundNamespace != null || (_state != null && !_paused);
  bool get needsAttention =>
      _readFailed ||
      (_boundNamespace != null && _paused) ||
      (_retryPollAfter != null && accountConnected);

  final _equal = const DeepCollectionEqualityForSync();
  Future<void>? _starting;
  Future<void> _saveTail = Future.value();

  static List<String>? _snapshotTokens(Object? value) {
    if (value is! List ||
        value.length > 100 ||
        value.toSet().length != value.length ||
        !value.every(
          (token) =>
              token is String && RegExp(r'^[a-f0-9]{32}$').hasMatch(token),
        )) {
      return null;
    }
    return List<String>.from(value);
  }

  Future<void> start() => _starting ??= _start();
  Future<void> _start() async {
    var failure = '本地片库读取失败，已暂停同步';
    try {
      await store.load();
      failure = '本机同步文件暂时无法读取，请重试';
      _file ??= File(
        '${(await getApplicationSupportDirectory()).path}/cinema/nas-sync-v1.json',
      );
      await _loadCheckpoint();
      if (_closed) return;
      if (!_observing) {
        store.addListener(_changed);
        try {
          for (final events in [
            GStorage.histories.watch(),
            GStorage.collectibles.watch(),
          ]) {
            _subscriptions.add(
              events.listen(
                (_) => _changed(),
                onError: (Object _) => _watchingBothBoxes = false,
                onDone: () => _watchingBothBoxes = false,
              ),
            );
          }
          _watchingBothBoxes = true;
        } catch (_) {
          /* Standalone cinema builds may not initialize anime boxes. */
        }
        WidgetsBinding.instance.addObserver(this);
        _observing = true;
        _schedulePoll(WidgetsBinding.instance.lifecycleState);
      }
      _readFailed = false;
      if (_state != null && _boundNamespace == null) unawaited(sync());
    } catch (error) {
      _readFailed = true;
      _starting = null;
      _paused = true;
      status = error is _CheckpointBlocked ? error.message : failure;
      _notify();
    }
  }

  Future<void> _loadCheckpoint() async {
    final primary = await _SyncCheckpointFile.read(_file!);
    final committed = _checkCheckpoint(primary?.data);
    if (primary != null) {
      _checkpointSeen = true;
      if (committed == null) primary.checkVersion();
    }

    final temporary = await _SyncCheckpointFile.read(
      File('${_file!.path}.tmp'),
    );
    final staged = _checkCheckpoint(temporary?.data);
    if (committed != null) {
      final namespace = committed.state.account;
      if (staged != null &&
          (_boundNamespace == null || _boundNamespace == namespace) &&
          staged.state.account == namespace &&
          staged.state.device == committed.state.device &&
          staged.sequence > committed.sequence &&
          staged.pending != null) {
        // The staged writer allocated a new immutable revision before an
        // interrupted rename. Retain it and verify the cloud before retry.
        await primary!.backup();
        await temporary!.backup();
        _restoreCheckpoint(staged);
        _recoveryPull = true;
        _pullRevision = null;
        _pullSnapshots = const [];
      } else {
        await temporary?.backup();
        _restoreCheckpoint(committed);
      }
      return;
    }
    if (primary == null && temporary == null) {
      if (_checkpointSeen) {
        throw const _CheckpointBlocked('等待恢复本机同步记录');
      }
      return;
    }
    _checkpointSeen = true;
    final namespace = _boundNamespace;
    if (namespace == null) {
      throw const _CheckpointBlocked('登录原 NAS 账号后可恢复本机同步');
    }
    primary?.checkAccount(namespace);
    temporary?.checkAccount(namespace);
    temporary?.checkVersion();
    if (primary?.provesAccount(namespace) != true &&
        staged?.state.account != namespace) {
      throw const _CheckpointBlocked('无法确认本机同步记录所属账号，已保留原文件');
    }

    final checked =
        staged ?? await _rebuildCheckpoint(namespace, primary?.data);
    // Preserve both candidates before a save can reuse the temporary filename.
    await primary?.backup();
    await temporary?.backup();
    if (_closed || _boundNamespace != namespace) {
      throw const _CheckpointBlocked('NAS 账号已切换，等待重新同步');
    }
    _restoreCheckpoint(checked);
    _recoveryPull = true;
    _recoveryRebase = staged == null || checked.raw['recoveryRebase'] == true;
    _pullRevision = null;
    _pullSnapshots = const [];
  }

  Future<_CheckedSyncCheckpoint> _rebuildCheckpoint(
    String namespace,
    Map<String, dynamic>? raw,
  ) async {
    final pending = _validPending(raw, namespace);
    final state = CinemaNASSyncState(
      namespace,
      pending == null
          ? HistorySyncDevice.generateDeviceId()
          : raw!['device'] as String,
    );
    // The library is an independent, validated store. Seed without a missing
    // baseline so recovering old local records never invents deletion clocks.
    final current = await _capture();
    state.observe(current);
    final saved = _validSnapshot(state, raw?['document']);
    if (saved != null) {
      // If the readable snapshot and library agree on a deletion, retain its
      // exact register. The missing baseline cannot create any new deletes.
      state.merge({
        for (final entry in saved.entries)
          if (entry.value['deleted'] == true && !current.containsKey(entry.key))
            entry.key: entry.value,
      });
    }
    if (pending != null) {
      state.merge(state.decode(pending['document'] as String));
    }
    return (
      state: state,
      sequence: pending == null ? 0 : pending['sequence'] as int,
      pending: pending,
      raw: raw ?? const {},
      resetPublished: true,
    );
  }

  static _CheckedSyncCheckpoint? _checkCheckpoint(Map<String, dynamic>? raw) {
    if (raw == null) return null;
    final account = raw['account'],
        device = raw['device'],
        sequence = raw['sequence'];
    if (raw['version'] != 1 ||
        account is! String ||
        !_SyncCheckpointFile.accountPattern.hasMatch(account) ||
        device is! String ||
        !_SyncCheckpointFile.devicePattern.hasMatch(device) ||
        sequence is! int ||
        sequence < 0 ||
        sequence >= 1000000000000) {
      return null;
    }
    try {
      final state = CinemaNASSyncState(account, device);
      state.merge(state.decode(raw['document'] as String));
      final baseline = Map<String, dynamic>.from(raw['baseline'] as Map);
      for (final entry in baseline.entries) {
        CinemaNASSyncState.validateRecord(entry.key, entry.value);
      }
      state.baseline = baseline;
      state.initialized = raw['initialized'] != false;
      final pending = _validPending(raw, account);
      if ((raw['pending'] != null && pending == null) ||
          (raw['published'] != null && raw['published'] is! String) ||
          (raw['lastSuccess'] != null && raw['lastSuccess'] is! String)) {
        return null;
      }
      return (
        state: state,
        sequence: sequence,
        pending: pending,
        raw: raw,
        resetPublished: false,
      );
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    } on ArgumentError {
      return null;
    }
  }

  static Map<String, dynamic>? _validPending(
    Map<String, dynamic>? raw,
    String account,
  ) {
    final pending = raw?['pending'], device = raw?['device'];
    if (device is! String ||
        !_SyncCheckpointFile.devicePattern.hasMatch(device) ||
        pending is! Map<String, dynamic> ||
        pending['sequence'] is! int ||
        pending['sequence'] != raw?['sequence'] ||
        (pending['sequence'] as int) < 1 ||
        (pending['sequence'] as int) >= 1000000000000 ||
        pending['document'] is! String) {
      return null;
    }
    return _validSnapshot(
              CinemaNASSyncState(account, device),
              pending['document'],
            ) ==
            null
        ? null
        : pending;
  }

  static Map<String, Map<String, dynamic>>? _validSnapshot(
    CinemaNASSyncState state,
    Object? value,
  ) {
    if (value is! String) return null;
    try {
      return state.decode(value);
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    } on ArgumentError {
      return null;
    }
  }

  void _restoreCheckpoint(_CheckedSyncCheckpoint checked) {
    final raw = checked.raw;
    _state = checked.state;
    _pending = checked.pending;
    _sequence = checked.sequence;
    _enabled = raw['enabled'] != false;
    _recoveryPull = raw['recoveryPull'] == true;
    _recoveryRebase = _recoveryPull && raw['recoveryRebase'] == true;
    if (!_enabled) status = '自动同步已关闭，可立即同步';
    if (checked.resetPublished) {
      _published = '';
      _pullRevision = null;
      _pullSnapshots = const [];
      lastSuccess = null;
      return;
    }
    _published = raw['published'] as String? ?? '';
    final revision = raw['pullRevision'];
    final snapshots = _snapshotTokens(raw['pullSnapshots']);
    _pullRevision =
        revision is String && revision.length <= 128 && snapshots != null
        ? revision
        : null;
    _pullSnapshots = _pullRevision == null ? const [] : snapshots!;
    final last = raw['lastSuccess'] as String?;
    lastSuccess = last == null ? null : DateTime.tryParse(last);
  }

  void _schedulePoll(AppLifecycleState? lifecycle) {
    _timer?.cancel();
    final visible =
        lifecycle == null ||
        lifecycle == AppLifecycleState.resumed ||
        lifecycle == AppLifecycleState.inactive;
    _timer = Timer.periodic(Duration(seconds: visible ? 8 : 60), (_) {
      if (_retryPollAfter?.isAfter(DateTime.now()) != true) unawaited(sync());
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _schedulePoll(state);
    if (state == AppLifecycleState.resumed) unawaited(refresh());
  }

  Future<void> refresh() async {
    final recent = lastSuccess;
    if (recent != null &&
        DateTime.now().difference(recent) < const Duration(seconds: 3)) {
      return;
    }
    await sync();
  }

  Future<void> bind(String namespace) async {
    if (_closed || !RegExp(r'^[a-f0-9]{64}$').hasMatch(namespace)) return;
    _boundNamespace = namespace;
    _cleanGeneration = null;
    await start();
    if (_closed || _boundNamespace != namespace || _readFailed) return;
    if (_state != null && _state!.account != namespace) {
      _paused = true;
      status = '当前片库已绑定另一个 NAS 账号，已暂停同步以避免混入数据';
      _notify();
      return;
    }
    _state ??= CinemaNASSyncState(
      namespace,
      HistorySyncDevice.generateDeviceId(),
    );
    try {
      await _save();
    } catch (_) {
      _readFailed = true;
      _starting = null;
      _paused = true;
      status = '本机同步文件暂时无法保存，请重试';
      _notify();
      return;
    }
    if (_closed || _boundNamespace != namespace) return;
    _paused = false;
    unawaited(sync());
  }

  void pause() {
    _boundNamespace = null;
    _paused = true;
    status = '已退出 NAS，自动同步暂停；本地资料已保留';
    _debounce?.cancel();
    _notify();
  }

  Future<void> setEnabled(bool value) async {
    _enabled = value;
    await _save();
    if (value) {
      await sync();
    } else {
      status = '自动同步已关闭，本地资料已保留';
      _notify();
    }
  }

  void _changed() {
    _localGeneration++;
    if (_closed ||
        !_enabled ||
        _paused ||
        _state == null ||
        _debounce?.isActive == true) {
      return;
    }
    _debounce = Timer(const Duration(seconds: 1), () {
      _debounce = null;
      if (busy) {
        _flushQueued = true;
      } else {
        unawaited(sync());
      }
    });
  }

  Future<Map<String, dynamic>> _capture() async {
    final result = await store.accountSyncRecords();
    // Initialization is all-or-nothing for the app's anime storage.
    for (final h in GStorage.histories.values) {
      result['ah:${h.key}'] = HistorySyncCodec.historyToJson(h);
    }
    for (final f in GStorage.collectibles.values) {
      result['af:${f.key}'] = _favorite(f);
    }
    return result;
  }

  Map<String, dynamic>? _favorite(CollectedBangumi? f) => f == null
      ? null
      : {
          'subject': HistorySyncCodec.bangumiItemToJson(f.bangumiItem),
          'time': f.time.millisecondsSinceEpoch,
          'type': f.type,
        };

  Future<Set<String>> _apply(
    Map<String, dynamic> expected,
    Map<String, dynamic> desired,
  ) async {
    final skipped = await store.applyAccountSync(expected, desired);
    await HistoryStorageCoordinator().run(() async {
      for (final k in {
        ...expected.keys,
        ...desired.keys,
      }.where((k) => k.startsWith('ah:'))) {
        if (_equal.equals(expected[k], desired[k])) continue;
        final key = k.substring(3), old = GStorage.histories.get(key);
        if (!_equal.equals(
          old == null ? null : HistorySyncCodec.historyToJson(old),
          expected[k],
        )) {
          skipped.add(k);
          continue;
        }
        final v = desired[k];
        if (v == null) {
          await GStorage.histories.delete(key);
        } else {
          await GStorage.histories.put(
            key,
            HistorySyncCodec.historyFromJson(Map<String, dynamic>.from(v)),
          );
        }
      }
      await GStorage.histories.flush();
    });
    for (final k in {
      ...expected.keys,
      ...desired.keys,
    }.where((k) => k.startsWith('af:'))) {
      if (_equal.equals(expected[k], desired[k])) continue;
      final id = int.parse(k.substring(3)), v = desired[k];
      final f = v == null
          ? null
          : CollectedBangumi(
              HistorySyncCodec.bangumiItemFromJson(
                Map<String, dynamic>.from(v['subject']),
              ),
              DateTime.fromMillisecondsSinceEpoch(v['time'] as int),
              v['type'] as int,
            );
      final applied = await GStorage.applyCollectibleIfUnchanged(
        id: id,
        matches: (old) => _equal.equals(_favorite(old), expected[k]),
        value: f,
      );
      if (!applied) skipped.add(k);
    }
    return skipped;
  }

  Future<void> sync() => _sync(manual: false);

  /// A single user-initiated round never changes the automatic sync setting.
  Future<void> syncNow() async {
    final namespace = _boundNamespace;
    if (_readFailed && namespace != null) {
      status = '正在重新读取本机同步记录…';
      _notify();
      await bind(namespace);
    }
    await _sync(manual: true);
  }

  Future<void> _sync({required bool manual}) async {
    if (_closed || _paused || _state == null || (!manual && !_enabled)) return;
    final inFlight = _flight;
    if (inFlight != null) return inFlight.future;
    final completed = _flight = Completer<void>();
    status = '正在同步全部历史和收藏…';
    _notify();
    final state = _state!;
    bool active() =>
        !_closed &&
        !_paused &&
        (manual || _enabled) &&
        (_boundNamespace == null || _boundNamespace == state.account) &&
        identical(state, _state);
    var succeeded = false;
    var stage = '读取本机记录';
    final generation = _localGeneration;
    final clean =
        !manual &&
        generation == _cleanGeneration &&
        _watchingBothBoxes &&
        _pullRevision != null &&
        _pending == null &&
        !_captureNeedsSave &&
        !_recoveryPull &&
        state.initialized;
    // Failures, interrupted writes and recovery always require a new capture.
    _cleanGeneration = null;
    try {
      final initialized = state.initialized;
      if (clean) await store.settleForAccountSync();
      final reuse =
          clean &&
          _localGeneration == generation &&
          _watchingBothBoxes &&
          GStorage.histories.isOpen &&
          GStorage.collectibles.isOpen;
      final localChanged = !reuse && state.observe(await _capture());
      _captureNeedsSave |= localChanged || !initialized;
      if (_captureNeedsSave || _pending != null) {
        await _save(); // Durable local mutations precede any network request.
        _captureNeedsSave = false;
      }
      if (!active()) return;
      if (_pending != null && !_recoveryPull) {
        stage = '上传待同步记录';
        await _pushPending(state);
      }
      if (!active()) return;
      // A clean poll still pulls every time. If the NAS has changes, the
      // merge below re-captures local edits before applying anything.
      final beforePull = reuse ? _published : state.encode();
      var needsPublication =
          state.entries.isNotEmpty && beforePull != _published;
      stage = '读取 NAS 同步文件';
      final remote = await client.call('syncPull', {
        'namespace': state.account,
        if (manual) 'forceScan': true,
        if (!_recoveryPull && _pullRevision != null) 'revision': _pullRevision,
        'snapshots': _recoveryPull ? const <String>[] : _pullSnapshots,
      });
      if (!active()) return;
      stage = '校验 NAS 同步文件';
      final revision = remote['revision'];
      final unchanged = remote['notModified'] == true;
      var snapshots = _pullSnapshots;
      if (unchanged) {
        if (_recoveryPull ||
            _pullRevision == null ||
            revision != _pullRevision) {
          throw const FormatException('NAS 同步版本无效');
        }
      } else {
        final documents = remote['documents'];
        if (documents is! List || documents.any((v) => v is! String)) {
          throw const FormatException('NAS 同步响应无效');
        }
        final tokens = remote['snapshots'];
        if (tokens == null) {
          snapshots = const [];
        } else {
          final checked = _snapshotTokens(tokens);
          if (checked == null ||
              checked
                      .where((token) => !_pullSnapshots.contains(token))
                      .length !=
                  documents.length) {
            throw const FormatException('NAS 同步文件版本不完整');
          }
          snapshots = checked;
        }
        // Validate all documents before applying any remote values, and
        // version edits that arrived while the NAS request was in flight.
        final incoming = documents
            .map((v) => state.decode(v as String))
            .toList();
        stage = '合并本机记录';
        final current = await _capture();
        if (!active()) return;
        final recoveryCloud = _recoveryRebase
            ? CinemaNASSyncState(state.account, state.device)
            : null;
        if (recoveryCloud != null) {
          for (final document in incoming) {
            recoveryCloud.merge(document);
          }
          final cloudKeys = recoveryCloud.entries.keys.toSet();
          final pending = _pending;
          final trusted = pending == null
              ? const <String>{}
              : state.decode(pending['document'] as String).keys.toSet();
          final edited = {
            for (final key in {...state.baseline.keys, ...current.keys})
              if (!_equal.equals(state.baseline[key], current[key])) key,
          };
          // Even an older clock from the NAS is authoritative over a
          // re-seeded local copy with uncertain publication history.
          for (final key in cloudKeys.difference(trusted).difference(edited)) {
            if (state.entries[key]?['deleted'] != true) {
              state.entries.remove(key);
            }
          }
        }
        needsPublication = state.observe(current) || needsPublication;
        for (final document in incoming) {
          state.merge(document);
        }
        if (recoveryCloud != null) {
          needsPublication = state.entries.entries.any(
            (entry) =>
                !_equal.equals(recoveryCloud.entries[entry.key], entry.value),
          );
        }
        if (!active()) return;
        final expected = Map<String, dynamic>.from(state.baseline);
        final desired = state.visible;
        if (!_equal.equals(expected, desired)) {
          final skipped = await _apply(expected, desired);
          state.baseline = {
            for (final item in desired.entries)
              if (!skipped.contains(item.key)) item.key: item.value,
            for (final k in skipped)
              if (expected.containsKey(k)) k: expected[k],
          };
          final actual = await _capture();
          if (_recoveryRebase) {
            // The local display history can be capped and normalized.
            // Those absent cloud entries are not local user deletions.
            state.baseline.removeWhere(
              (key, _) => !skipped.contains(key) && !actual.containsKey(key),
            );
          }
          needsPublication = state.observe(actual) || needsPublication;
        }
        // Data pulled from another writer is already on the NAS. Do not
        // upload it back unless this client also has an unpublished edit.
        if (!needsPublication) _published = state.encode();
        await _save();
      }
      if (!active()) return;
      if (_recoveryPull && _pending != null) {
        stage = '上传待同步记录';
        await _pushPending(state);
        if (!active()) return;
      }
      final document = unchanged ? beforePull : state.encode();
      final needsPush = document != _published;
      if (needsPush) {
        stage = '上传本机记录';
        _sequence++;
        _pending = {'sequence': _sequence, 'document': document};
        await _save();
        await _pushPending(state);
      }
      if (!active()) return;
      stage = '保存同步进度';
      final previousSuccess = lastSuccess;
      lastSuccess = DateTime.now();
      final previousRevision = _pullRevision;
      final previousSnapshots = _pullSnapshots;
      final wasRecovering = _recoveryPull, wasRebasing = _recoveryRebase;
      _recoveryPull = false;
      _recoveryRebase = false;
      _pullRevision = revision is String && revision.length <= 128
          ? revision
          : null;
      _pullSnapshots = snapshots;
      try {
        if (!unchanged || localChanged || needsPush) await _save();
      } catch (_) {
        _pullRevision = previousRevision;
        _pullSnapshots = previousSnapshots;
        _recoveryPull = wasRecovering;
        _recoveryRebase = wasRebasing;
        lastSuccess = previousSuccess;
        rethrow;
      }
      if (!active()) return;
      path = remote['path'] as String?;
      status = '全部历史和收藏已同步至 NAS';
      _retryPollAfter = null;
      if (generation == _localGeneration) _cleanGeneration = generation;
      succeeded = true;
    } catch (error) {
      if (active()) {
        _retryPollAfter = DateTime.now().add(const Duration(seconds: 30));
        status = error is FormatException
            ? '同步数据校验失败（$stage），本地资料已保留'
            : '待同步：$stage失败${error is PlatformException && error.message != null ? ' · ${error.message}' : ''}';
      }
    } finally {
      final again = _flushQueued;
      _flushQueued = false;
      _flight = null;
      completed.complete();
      _notify();
      if (succeeded && again) _changed();
    }
  }

  Future<void> _pushPending(CinemaNASSyncState state) async {
    final pending = _pending!;
    await client.call('syncPush', {
      'namespace': state.account,
      'device': state.device,
      'sequence': pending['sequence'],
      'document': pending['document'],
    });
    _published = pending['document'] as String;
    _pending = null;
    await _save();
  }

  Future<void> _save() async {
    if (_state == null || _file == null) return;
    final encoded = jsonEncode({
      'version': 1,
      'account': _state!.account,
      'device': _state!.device,
      'document': _state!.encode(),
      'baseline': _state!.baseline,
      'initialized': _state!.initialized,
      if (_recoveryPull) 'recoveryPull': true,
      if (_recoveryRebase) 'recoveryRebase': true,
      'pending': _pending,
      'sequence': _sequence,
      'published': _published,
      'pullRevision': _pullRevision,
      'pullSnapshots': _pullSnapshots,
      'enabled': _enabled,
      'lastSuccess': lastSuccess?.toIso8601String(),
    });
    final next = _saveTail.catchError((Object _) {}).then((_) async {
      await _file!.parent.create(recursive: true);
      final temp = File('${_file!.path}.tmp');
      await temp.writeAsString(encoded, flush: true);
      await temp.rename(_file!.path);
    });
    _saveTail = next;
    await next;
  }

  void _notify() {
    if (!_closed) notifyListeners();
  }

  @override
  void dispose() {
    _closed = true;
    if (_observing) WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _debounce?.cancel();
    store.removeListener(_changed);
    for (final sub in _subscriptions) {
      unawaited(sub.cancel());
    }
    super.dispose();
  }
}

// The document and the local checkpoint have separate version and account
// envelopes. A torn JSON can still prove ownership through its writer prefix.
typedef _CheckedSyncCheckpoint = ({
  CinemaNASSyncState state,
  int sequence,
  Map<String, dynamic>? pending,
  Map<String, dynamic> raw,
  bool resetPublished,
});

class _CheckpointBlocked implements Exception {
  const _CheckpointBlocked(this.message);
  final String message;
}

class _SyncCheckpointFile {
  _SyncCheckpointFile(this.file, this.bytes);
  final File file;
  final List<int> bytes;
  static final accountPattern = RegExp(r'^[a-f0-9]{64}$');
  static final devicePattern = RegExp(r'^[a-f0-9-]{36}$');
  static final _versionPrefix = RegExp(
    r'^\s*\{\s*"version"\s*:\s*(\d+)\s*[,}]',
  );
  static final _accountPrefix = RegExp(
    r'^\s*\{\s*"version"\s*:\s*1\s*,\s*"account"\s*:\s*"([a-f0-9]{64})"\s*[,}]',
  );

  late final String _text = utf8.decode(bytes, allowMalformed: true);
  late final Map<String, dynamic>? data = _readData();
  late final List<Map<String, dynamic>> _documents = [
    ?_decodeMap(data?['document']),
    if (data?['pending'] case final Map<String, dynamic> pending)
      ?_decodeMap(pending['document']),
  ];
  late final Set<String> accounts = {
    if (data?['account'] case final String account)
      if (accountPattern.hasMatch(account)) account,
    ?_accountPrefix.firstMatch(_text)?.group(1),
    for (final doc in _documents)
      if (doc['format'] == 'NAKU-Account-Sync' && doc['version'] == 1)
        if (doc['account'] case final String account)
          if (accountPattern.hasMatch(account)) account,
  };

  Object? get _version =>
      data?['version'] ??
      int.tryParse(_versionPrefix.firstMatch(_text)?.group(1) ?? '');
  bool get supported => _version == 1;
  bool provesAccount(String account) => supported && accounts.contains(account);

  Map<String, dynamic>? _readData() {
    try {
      return _decodeMap(utf8.decode(bytes));
    } on FormatException {
      return null;
    }
  }

  static Map<String, dynamic>? _decodeMap(Object? input) {
    if (input is! String) return null;
    try {
      final parsed = jsonDecode(input);
      return parsed is Map<String, dynamic> ? parsed : null;
    } on FormatException {
      return null;
    }
  }

  void checkVersion() {
    final version = _version;
    if (version != null && version != 1 ||
        _documents.any(
          (doc) =>
              doc['format'] == 'NAKU-Account-Sync' &&
              doc['version'] != null &&
              doc['version'] != 1,
        )) {
      throw const _CheckpointBlocked('本机同步记录版本不兼容，请升级播放器');
    }
  }

  void checkAccount(String expected) {
    if (accounts.any((value) => value != expected)) {
      throw const _CheckpointBlocked('当前片库已绑定另一个 NAS 账号，已暂停同步以避免混入数据');
    }
  }

  static Future<_SyncCheckpointFile?> read(File file) async {
    try {
      return _SyncCheckpointFile(file, await file.readAsBytes());
    } on FileSystemException catch (error) {
      final code = error.osError?.errorCode;
      if (code == 2 || (Platform.isWindows && code == 3)) return null;
      rethrow;
    }
  }

  Future<void> backup() async {
    final digest = sha256.convert(bytes);
    final path = File('${file.path}.recovery-$digest.bak');
    // The original remains in place until the backup has been flushed. An
    // interrupted backup write can be repeated from the still-intact file.
    if (await path.exists()) {
      final saved = await path.readAsBytes();
      if (sha256.convert(saved) == digest) return;
    }
    await path.writeAsBytes(bytes, flush: true);
  }
}
