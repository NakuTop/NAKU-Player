import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'cinema_home_cache.dart';
import 'cinema_show_calendar.dart';
import 'package:flutter/widgets.dart';
import 'package:dio/dio.dart';
import 'cinema_catalog_categories.dart';
import 'cinema_models.dart';
import 'cinema_variety_episode.dart';

class CinemaProgramme {
  CinemaProgramme._();
  static final instance = CinemaProgramme._();
  final _client = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 5),
      receiveTimeout: const Duration(seconds: 8),
    ),
  );
  final _cache =
      <
        (String, String),
        ({DateTime fetched, CinemaShowEpisode? latest, bool partial})
      >{};
  final _pending = <(String, String, bool), Future<CinemaShowEpisode?>>{};
  final _archiveTimes = <(String, String), DateTime>{};

  String _storageKey(CinemaTitle title) {
    final key = CinemaShowCalendar.key(title);
    return 'programme-v1/${jsonEncode([key.$1, key.$2])}';
  }

  CinemaShowEpisode? _knownMain(CinemaTitle title) {
    final slot = CinemaShowCalendar.of(title)?.latestMain;
    if (slot == null) return null;
    return CinemaShowEpisode(
      '第${slot.issue}期${slot.part}',
      broadcastDate: slot.day,
    );
  }

  CinemaShowEpisode? restore(CinemaTitle title) {
    if (!accepts(title)) return null;
    if (CinemaShowCalendar.of(title) == null) {
      final saved = CinemaHomeCache.instance.get(
        'resource',
        _storageKey(title),
      );
      if (saved?['version'] == 1) CinemaShowCalendar.register(title, saved!);
    }
    return cached(title);
  }

  bool accepts(CinemaTitle title) =>
      cinemaVarietyCategory(title.category) &&
      (title.sourceId.startsWith('maccms-') ||
          title.sourceId == 'douban-discovery');
  CinemaShowEpisode? cached(CinemaTitle title) {
    final row = _cache[CinemaShowCalendar.key(title)];
    return row != null &&
            DateTime.now().difference(row.fetched) < const Duration(minutes: 10)
        ? row.latest ?? _knownMain(title)
        : _knownMain(title);
  }

  String? badge(CinemaTitle title) {
    final info = cached(title);
    return info == null ? null : '正片至第${info.issue}期${info.part}';
  }

  bool needsRetry(CinemaTitle title) =>
      _cache[CinemaShowCalendar.key(title)]?.partial ?? true;

  Future<CinemaShowEpisode?> read(
    CinemaTitle title, {
    bool archive = false,
  }) async {
    if (!accepts(title)) return null;
    if (archive) restore(title);
    final key = CinemaShowCalendar.key(title);
    final recent = _cache[key];
    if (recent != null &&
        (!archive ||
            CinemaShowCalendar.of(title) != null &&
                _archiveTimes[key]?.isAfter(DateTime.now()) == true) &&
        DateTime.now().difference(recent.fetched) <
            (recent.partial
                ? const Duration(seconds: 15)
                : const Duration(minutes: 5))) {
      return recent.latest ?? _knownMain(title);
    }
    final request = (key.$1, key.$2, archive);
    return _pending.putIfAbsent(request, () async {
      try {
        final response = await _client.getUri<Object?>(
          Uri.https('naku-mobile.pages.dev', '/api/programme', {
            'q': title.title,
            'year': title.year,
            if (archive) 'history': '1',
          }),
        );
        final result = response.data;
        if (result is! Map || result['rows'] is! List) return cached(title);
        if (archive) {
          final rows = List.of(result['rows'] as List);
          var page = result['nextPage'];
          var lastPage = 1;
          while (page != null) {
            if (page is! int || page <= lastPage || page > 99) {
              result['partial'] = true;
              break;
            }
            try {
              final extra = (await _client.getUri<Object?>(
                Uri.https('naku-mobile.pages.dev', '/api/programme', {
                  'q': title.title,
                  'year': title.year,
                  'history': '$page',
                }),
              )).data;
              if (extra is! Map || extra['rows'] is! List) {
                result['partial'] = true;
                break;
              }
              rows.addAll(extra['rows'] as List);
              if (extra['partial'] == true) result['partial'] = true;
              lastPage = page;
              page = extra['nextPage'];
            } on DioException {
              result['partial'] = true;
              break;
            }
          }
          final prior = CinemaShowCalendar.of(title);
          CinemaShowCalendar.register(title, {...result, 'rows': rows});
          final current = CinemaShowCalendar.of(title);
          if (current != null && !identical(prior, current)) {
            unawaited(
              CinemaHomeCache.instance.put(
                'resource',
                _storageKey(title),
                current.toJson(),
              ),
            );
          }
          if (_archiveTimes.length >= 128 && !_archiveTimes.containsKey(key))
            _archiveTimes.remove(_archiveTimes.keys.first);
          _archiveTimes[key] = DateTime.now().add(
            Duration(seconds: result['partial'] == true ? 15 : 300),
          );
        }
        if (!archive && _archiveTimes[key]?.isAfter(DateTime.now()) == true) {
          return cached(title);
        }
        final raw = result['latest'];
        CinemaShowEpisode? latest;
        if (raw is Map &&
            raw['edition'] == '正片' &&
            raw['issue'] is int &&
            (raw['issue'] as int) > 0 &&
            const {'', '上', '中', '下'}.contains(raw['half'])) {
          latest = CinemaShowEpisode(
            '第${raw['issue']}期${raw['half']}',
            broadcastDate: textValue(raw['date']),
          );
        }
        final partial = result['partial'] == true;
        if (archive) latest = _knownMain(title) ?? latest;
        if (partial) latest ??= cached(title);
        if (_cache.length >= 128 && !_cache.containsKey(key)) {
          _cache.remove(_cache.keys.first);
        }
        _cache[key] = (
          fetched: DateTime.now(),
          latest: latest,
          partial: partial,
        );
        return latest;
      } on DioException {
        return cached(title);
      } finally {
        _pending.remove(request);
      }
    });
  }

  Future<double?> duration(String address, CancelToken cancel) async {
    final deadline = Timer(const Duration(seconds: 5), () => cancel.cancel());
    try {
      var url = Uri.tryParse(address);
      for (
        var hop = 0;
        hop < 3 && url != null && {'https', 'http'}.contains(url.scheme);
        hop++
      ) {
        final response = await _client.getUri<ResponseBody>(
          url,
          cancelToken: cancel,
          options: Options(responseType: ResponseType.stream),
        );
        final body = response.data;
        if (body == null) return null;
        final bytes = BytesBuilder(copy: false);
        await for (final chunk in body.stream) {
          bytes.add(chunk);
          if (bytes.length > 2 * 1024 * 1024) return null;
        }
        final manifest = utf8
            .decode(bytes.takeBytes(), allowMalformed: true)
            .trimLeft();
        if (!manifest.startsWith('#EXTM3U')) return null;
        if (RegExp(
          r'^#EXT-X-ENDLIST\s*$',
          multiLine: true,
        ).hasMatch(manifest)) {
          final durations = RegExp(
            r'^#EXTINF:([\d.]+),',
            multiLine: true,
          ).allMatches(manifest);
          return durations.fold<double>(
            0,
            (sum, m) => sum + (double.tryParse(m[1]!) ?? 0),
          );
        }
        final variant = RegExp(
          r'^#EXT-X-STREAM-INF:[^\r\n]+\r?\n([^#\r\n]+)',
          multiLine: true,
        ).firstMatch(manifest);
        if (variant == null) return null;
        url = response.realUri.resolve(variant[1]!.trim());
      }
    } on Exception {
      return null;
    } finally {
      deadline.cancel();
      if (!cancel.isCancelled) cancel.cancel();
    }
    return null;
  }
}

// Visible catalogue tiles share two low-priority reads. A tile scrolled out
// before its turn never starts a request. Opening a detail bypasses this queue.
class CinemaProgrammeBadge extends StatefulWidget {
  const CinemaProgrammeBadge({
    super.key,
    required this.title,
    required this.builder,
  });
  final CinemaTitle title;
  final Widget Function(String caption) builder;
  @override
  State<CinemaProgrammeBadge> createState() => _CinemaProgrammeBadgeState();
}

class _CinemaProgrammeBadgeState extends State<CinemaProgrammeBadge> {
  static final _lanes = [Future<void>.value(), Future<void>.value()];
  static int _lane = 0;
  Timer? _timer;
  @override
  void initState() {
    super.initState();
    _schedule();
  }

  @override
  void didUpdateWidget(CinemaProgrammeBadge old) {
    super.didUpdateWidget(old);
    if (old.title.key != widget.title.key ||
        old.title.title != widget.title.title ||
        old.title.year != widget.title.year) {
      _schedule();
    }
  }

  void _schedule([int retries = 1]) {
    _timer?.cancel();
    final title = widget.title;
    _timer = Timer(
      retries > 0
          ? const Duration(milliseconds: 300)
          : const Duration(seconds: 16),
      () {
        final lane = _lane++ % _lanes.length;
        bool current() =>
            mounted &&
            widget.title.key == title.key &&
            widget.title.title == title.title &&
            widget.title.year == title.year;
        _lanes[lane] = _lanes[lane]
            .then((_) async {
              if (!current()) return;
              await CinemaProgramme.instance.read(title);
              if (!current()) return;
              setState(() {});
              if (retries > 0 && CinemaProgramme.instance.needsRetry(title)) {
                _schedule(0);
              }
            })
            .catchError((Object _) {});
      },
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(
    CinemaProgramme.instance.badge(widget.title) ?? widget.title.remarks,
  );
}
