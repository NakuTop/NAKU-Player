import 'cinema_bluray.dart';
import 'cinema_cloud_read_hints.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';
import 'package:xml/xml.dart';

import 'cinema_cloud_origin.dart';
import 'cinema_cloud_match.dart';
import 'cinema_cloud_quark.dart';
import 'cinema_pan_search.dart';
import 'cinema_original_match.dart';
import 'package:kazumi/services/storage/storage.dart';
import 'cinema_detail_cloud_warmup.dart';

part 'cinema_cloud_season_library.dart';

/// Paths are machine-local. Access tokens and share codes never enter the
/// library, playback history, sync or the preferences file.
class CinemaCloudConfig {
  const CinemaCloudConfig({
    this.bundled = false,
    this.quark = false,
    this.quarkLimitGB = CinemaQuarkDrive.defaultLimitGB,
    this.pan,
    this.openList,
    this.root = '/',
    this.dav,
    this.panToken = '',
    this.openToken = '',
    this.davAuth = '',
  });
  final bool bundled, quark;
  final int quarkLimitGB;
  final Uri? pan, openList, dav;
  final String root, panToken, openToken, davAuth;
  bool get enabled => bundled || pan != null || openList != null || dav != null;

  static Uri? endpoint(String value) =>
      value.trim().isEmpty ? null : cloudService(value);

  static String folder(String raw) {
    final parts = raw.trim().split('/').where((s) => s.isNotEmpty);
    if (!parts.every(_component)) throw const FormatException('目录格式无效');
    return '/${parts.join('/')}';
  }

  static Future<File> _file() async => File(
    '${(await getApplicationSupportDirectory()).path}/naku_cloud_services.json',
  );

  static Future<CinemaCloudConfig> load() async {
    try {
      final data = jsonDecode(await (await _file()).readAsString()) as Map;
      return CinemaCloudConfig(
        bundled: data['bundled'] == true,
        quark: data['quark'] == true,
        quarkLimitGB: switch (data['quarkLimitGB']) {
          int gb when CinemaQuarkDrive.limitsGB.contains(gb) => gb,
          _ => CinemaQuarkDrive.defaultLimitGB,
        },
        pan: endpoint(data['pan'] ?? ''),
        openList: endpoint(data['open'] ?? ''),
        root: folder(data['root'] ?? '/'),
        dav: endpoint(data['dav'] ?? ''),
      );
    } catch (_) {
      return const CinemaCloudConfig();
    }
  }

  Future<void> save() async {
    final dest = await _file();
    await dest.parent.create(recursive: true);
    final draft = File('${dest.path}.new');
    await draft.writeAsString(
      jsonEncode({
        'bundled': bundled,
        'quark': quark,
        'quarkLimitGB': quarkLimitGB,
        'pan': pan?.toString(),
        'open': openList?.toString(),
        'root': root,
        'dav': dav?.toString(),
      }),
      flush: true,
    );
    await draft.rename(dest.path);
    CinemaCloudIndex.instance.configure(this);
  }
}

bool _component(String part) =>
    part.isNotEmpty &&
    part != '.' &&
    part != '..' &&
    !part.contains(RegExp(r'[/\\\x00-\x1f]'));

class CloudShare {
  CloudShare(
    this.provider,
    this.title,
    this.link,
    this.code, {
    this.level = 3,
    this.rank = 0,
    this.localWork,
  });
  final int level, rank;
  final OriginalWork? localWork;
  QuarkFile? lower;
  int? smallestSkipped;
  bool inspected = false;
  bool failed = false;
  final files = <QuarkFile>[];
  final seasonEpisodes = <int>{};
  final mediaIds = <Uri>{};
  bool fromSeasonLibrary = false;
  bool played = false;
  String episodeRange(int? season) {
    if (season == null || seasonEpisodes.length < 2) return '';
    final sorted = seasonEpisodes.toList()..sort();
    final ranges = <String>[];
    for (var i = 0; i < sorted.length; i++) {
      final start = sorted[i];
      while (i+1 < sorted.length && sorted[i+1] == sorted[i]+1) { i++; }
      ranges.add(start == sorted[i] ? '$start' : '$start–${sorted[i]}');
    }
    final text = ranges.length <= 3 ? '${ranges.join("、")} 集' : '共 ${sorted.length} 集';
    return '第 $season 季 · 目录 $text';
  }
  final String provider, title, code;
  final Uri link;

  static final _bytesLabel = RegExp(
    r'(?<![\d.a-z])(\d{1,3}(?:\.\d{1,3})?)\s*(gi?b|g)(?![a-z\d])',
    caseSensitive: false,
  );

  // A catalogue size can be stale, rounded, or the sum of many files.
  // Rank a single labelled movie earlier, but only inspect() enforces size.
  int inspectionPriority(OriginalWork work, int limitGB) {
    if (work.show != null) return rank;
    if (work.series) {
      return rank + (cloudSeasonDirectory(localWork ?? work, title) ? 60 : 0);
    }
    if (level == 0) return rank + (originalQualityLabel(title) ? 21 : 0);
    if (level != 3 || originalLowerResolution(title)) return rank;
    final size = _bytesLabel.allMatches(title).singleOrNull;
    if (size == null) return rank;
    final amount = double.tryParse(size[1]!);
    if (amount == null || amount < 1) return rank;
    final gigabyte = size[2]!.toLowerCase() == 'gib' ? 1 << 30 : 1000000000;
    return rank + (CinemaQuarkDrive.acceptsSize(
      (amount * gigabyte).round(), limitGB: limitGB,
    ) ? 6 : -12);
  }

  static const _hosts = {
    'pan.quark.cn': '夸克',
    'drive.uc.cn': 'UC',
    'pan.baidu.com': '百度网盘',
    'alipan.com': '阿里云盘',
    'aliyundrive.com': '阿里云盘',
    'pan.xunlei.com': '迅雷',
    'cloud.189.cn': '天翼云盘',
    '123pan.com': '123云盘',
    '123865.com': '123云盘',
    '123684.com': '123云盘',
    '115.com': '115',
    '115cdn.com': '115',
    'pan.wo.cn': '联通云盘',
    'guangyapan.com': '光鸭云盘',
    'pan.xunlei.com.cn': '迅雷',
    'drive.google.com': 'Google Drive',
    'dropbox.com': 'Dropbox',
    'disk.yandex.com': 'Yandex Disk',
    'yadi.sk': 'Yandex Disk',
  };

  static CloudShare? parse(
    OriginalWork work,
    Map row, {
    bool supplemental = false,
  }) {
    final link = Uri.tryParse(row['url'].toString().trim());
    if (link == null ||
        link.scheme != 'https' ||
        link.userInfo.isNotEmpty ||
        link.port != 443 ||
        link.pathSegments.isEmpty) {
      return null;
    }
    final provider = _hosts[link.host.replaceFirst(RegExp(r'^www\.'), '')];
    if (provider == null) return null;
    if (link.toString().length > 2048) return null;
    final quark = link.host == 'pan.quark.cn';
    if (quark &&
        (link.pathSegments.length < 2 ||
            link.pathSegments.first != 's' ||
            !RegExp(r'^[\w-]{5,64}$').hasMatch(link.pathSegments[1]))) {
      return null;
    }
    if (supplemental) {
      if (!quark || work.show != null) return null;
      final note = (row['note'] ?? '').toString().trim().split('\n').first;
      if (note.length > 500) return null;
      final name = cloudSupplementalIdentity(note);
      if (RegExp(
        r'(?<![a-z])(?:pdf|epub|mobi|cbz|cbr)(?![a-z])|漫画合集|漫畫合集|有声书',
        caseSensitive: false,
      ).hasMatch(name)) {
        return null;
      }
      final year = row['year']?.toString();
      final datedTitle =
          !work.series &&
          year != null &&
          work.years.contains(year) &&
          work.keys.contains(originalNameKey(name));
      row = {...row, 'note': datedTitle ? '$name ($year)' : name};
    }
    final hint =
        cloudFilmHint(work, row, quark: quark) ??
        (supplemental ? cloudSupplementalHint(work, row) : null);
    if (hint == null) return null;
    final code = (row['password'] ?? '').toString().trim();
    return CloudShare(
      provider,
      hint.title,
      link,
      RegExp(r'^[a-zA-Z0-9_-]{1,32}$').hasMatch(code) ? code : '',
      level: hint.level,
      localWork: cloudLocalAliases(work, row, hint),
      rank: hint.level * 10 + (row['source'] == 'aipan' ? 12 : 0),
    );
  }
}

String _hash(String key) => sha256.convert(utf8.encode(key)).toString();
String _join(String folder, String name) =>
    folder == '/' ? '/$name' : '$folder/$name';
Uri _api(Uri service, String method) =>
    service.replace(path: '${service.path}/api/$method');

Future<String> _body(HttpClientRequest req) async {
  final response = await req.close().timeout(
    const Duration(seconds: 6),
    onTimeout: () {
      req.abort();
      throw TimeoutException('网盘请求超时');
    },
  );
  if (response.statusCode != 200 && response.statusCode != 207) {
    await response.listen((_) {}).cancel();
    throw const HttpException('网盘服务暂不可用');
  }
  final data = BytesBuilder(copy: false);
  await for (final chunk in response.timeout(const Duration(seconds: 5))) {
    if (data.length + chunk.length > 4 << 20) {
      throw const FormatException('网盘目录过大');
    }
    data.add(chunk);
  }
  return utf8.decode(data.takeBytes());
}

Future<Map> _post(HttpClient client, Uri target, String token, Map body) async {
  final request = await client.postUrl(target);
  request.followRedirects = false;
  request.headers.set("accept-encoding", "identity");
  request.headers.contentType = ContentType.json;
  if (token.isNotEmpty) request.headers.set('authorization', token);
  request.add(utf8.encode(jsonEncode(body)));
  final result = jsonDecode(await _body(request));
  if (result is! Map ||
      !const {0, 200}.contains(result['code']) ||
      result['data'] is! Map) {
    throw const FormatException('网盘服务未返回有效结果');
  }
  return result['data'] as Map;
}

/// Briefly remember only public, code-free directory links. A later search
/// must verify the identity, resolution and current read grant from scratch.
class CloudDirectoryHints {
  final _recent = <String, ({DateTime at, List<CloudShare> values})>{};
  String _key(OriginalWork work, {bool pack = false}) => jsonEncode([
    if (pack) ...[
      'season',
      work.keys.toList()..sort(),
      work.years.toList()..sort(),
      work.season,
    ] else
      work.key,
    work.doubanId,
    work.imdbId,
  ]);
  CloudShare _copy(CloudShare hit, OriginalWork target) {
    final local = hit.localWork;
    // Preserve the listing's corroborated aliases, never its old coordinate.
    final scoped = local != null && target.series && target.show == null
        ? OriginalWork(
            names: local.names,
            years: target.years,
            season: target.season,
            episode: target.episode,
            episodeCount: target.episodeCount,
            doubanId: target.doubanId,
            imdbId: target.imdbId,
          )
        : local;
    return CloudShare(
      hit.provider,
      hit.title,
      hit.link,
      '',
      level: hit.level,
      rank: hit.rank,
      localWork: scoped,
    );
  }
  void clear() => _recent.clear();
  void remember(OriginalWork work, CloudShare hit, DateTime now, {bool exact = false}) {
    if (hit.link.scheme != 'https' ||
        hit.link.port != 443 ||
        hit.link.userInfo.isNotEmpty ||
        hit.link.host != 'pan.quark.cn' ||
        hit.link.hasQuery ||
        hit.link.hasFragment ||
        hit.code.isNotEmpty ||
        hit.link.pathSegments.length != 2 ||
        !hit.files.any((f) => f.resolve != null)) {
      return;
    }
    final key = _key(
      work,
      pack: !exact && ((work.series && work.show == null && hit.seasonEpisodes.length > 1) ||
          cloudSeasonDirectory(hit.localWork ?? work, hit.title)),
    );
    _expire(now);
    final previous = _recent[key]?.values ?? const <CloudShare>[];
    _recent.remove(key);
    if (_recent.length >= 12) _recent.remove(_recent.keys.first);
    _recent[key] = (
      at: now,
      values: [
        _copy(hit, work),
        ...previous.where((p) => p.link != hit.link).take(1),
      ],
    );
  }

  void _expire(DateTime now) {
    _recent.removeWhere(
      (_, e) => now.difference(e.at) >= const Duration(minutes: 10),
    );
  }

  List<CloudShare> recall(OriginalWork work, DateTime now) {
    _expire(now);
    final links = <Uri>{};
    final entries = [
      ...?_recent[_key(work)]?.values,
      if (work.series && work.show == null && work.episode != null)
        ...?_recent[_key(work, pack: true)]?.values,
    ];
    return [
      for (final hit in entries.where((h) => links.add(h.link)).take(2))
        _copy(hit, work),
    ];
  }
}

class CinemaCloudIndex {
  CinemaCloudIndex([this._config, this.worker = const CinemaPanSearch()])
    : quarkOnly = false, _library = null;
  CinemaCloudIndex.quark([this._config, this.worker = const CinemaPanSearch(), this._library])
    : quarkOnly = true;
  final bool quarkOnly;
  final CinemaPanSearch worker;
  final _hints = CloudDirectoryHints();
  final _supplementalHints = CloudDirectoryHints();
  // Probe results often arrive after the best version starts playing. They
  // must not evict the directory that actually reached the first frame.
  final _displayed = CloudDirectoryHints();

  static bool get privateSession {
    try {
      return GStorage.getSetting(SettingsKeys.privateMode);
    } catch (_) {
      // Never speculate or save watch-derived hints before settings load.
      return true;
    }
  }

  bool get _private => Platform.isMacOS && !const bool.fromEnvironment('NAKU_MINI') &&
      identical(this, instance) && privateSession;

  void rememberDisplayed(OriginalWork work, OriginalEdition edition, Iterable<CloudShare> shares) {
    final file = edition.online?.cloud;
    if (file == null || !quarkOnly || _config?.quark != true || _private ||
        work.show != null || file.service != CinemaQuarkDrive.service ||
        file.manualOnly || file.supplemental || file.verifiedSize.isEmpty ||
        !CinemaQuarkDrive.acceptsMedia(file)) {
      return;
    }
    final hit = shares.where((h) => h.mediaIds.contains(file.id)).firstOrNull;
    if (hit == null) return;
    final now = DateTime.now();
    _displayed.remember(work, hit, now, exact: true);
    unawaited(_library?.markDisplayed(work, hit, now));
  }
  final CloudSeasonLibrary? _library;
  static final instance = CinemaCloudIndex.quark(null, const CinemaPanSearch(),
      Platform.isMacOS ? CloudSeasonLibrary(CloudSeasonLibrary.localFile) : null);
  CinemaCloudConfig? _config;
  Future<CinemaCloudConfig>? _loading;
  int revision = 0;
  int get quarkLimitGB =>
      _config?.quarkLimitGB ?? CinemaQuarkDrive.defaultLimitGB;
  Future<CinemaCloudConfig> get configuration async {
    final loaded = _config ?? await (_loading ??= CinemaCloudConfig.load());
    return _config ??= loaded;
  }
  void configure(CinemaCloudConfig value) {
    CinemaDetailCloudWarmup.clear();
    CloudReadHints.instance.clear();
    _hints.clear();
    _displayed.clear();
    _supplementalHints.clear();
    if (!value.quark) unawaited(_library?.clear());
    _config = value;
    revision++;
  }

  Future<void> search(
    OriginalWork work,
    void Function(OriginalEdition) found, {
    required bool Function() current,
    void Function(CloudShare)? share,
    void Function()? updated,
    void Function(String)? unavailable,
    bool explicit = false,
    bool supplemental = false,
    Iterable<CloudShare> directories = const [],
  }) async {
    final generation = revision;
    final stored = await configuration;
    if (generation != revision) return;
    // Preserve prior settings on disk. The Mac app never dispatches requests
    // to a previously configured endpoint or to another drive.
    if (supplemental && (!stored.quark || work.show != null)) return;
    final hints = supplemental ? _supplementalHints : _hints;
    final private = _private;
    final library = supplemental || private ? null : _library;
    final config = quarkOnly || supplemental
        ? CinemaCloudConfig(
            bundled: stored.bundled,
            quark: stored.quark,
            quarkLimitGB: stored.quarkLimitGB,
          )
        : stored;
    final optedIn = config.pan == null && (explicit || config.bundled);
    final builtin = optedIn && worker.available;
    // A manual search may revisit Quark directories while the catalogue is
    // offline. Reacquire the listing and grant and verify the file again.
    final revisit = supplemental && explicit && stored.quark
        ? directories
              .where((h) =>
                  h.link.scheme == 'https' &&
                  h.link.host == 'pan.quark.cn' &&
                  h.link.port == 443 &&
                  h.link.userInfo.isEmpty &&
                  h.link.pathSegments.length == 2 &&
                  h.link.pathSegments.first == 's')
              .toList()
        : <CloudShare>[];
    revisit.sort((a, b) {
      final quality = (b.lower?.width ?? 0).compareTo(a.lower?.width ?? 0);
      return quality != 0 ? quality : b.rank.compareTo(a.rank);
    });
    final played = !private && !supplemental && config.quark && optedIn
        ? _displayed.recall(work, DateTime.now()) : const <CloudShare>[];
    final useDirectory = builtin ||
        (optedIn && config.quark && (played.isNotEmpty || library != null || revisit.isNotEmpty));
    if ((!useDirectory && !config.enabled) || !current()) return;
    final names = cloudQueryNames(work, supplemental: supplemental);
    if (names.isEmpty) return;
    final client = cloudClient();
    final limitGB = config.quarkLimitGB;
    int selectionLimitGB() => generation == revision ? limitGB : 0;
    var active = true;
    bool live() => active && generation == revision && current();
    final cancellation = Timer.periodic(const Duration(milliseconds: 250), (t) {
      if (live()) return;
      t.cancel();
      client.close(force: true);
    });
    final seen = <String>{};
    var verified = false;
    final reported = <String>{};
    String memberIdentity(String path, String listing) =>
        !supplemental && cinemaBluRayMember(path, listing: listing)
            ? cinemaBluRayIdentity(path)
            : path;
    final shares = <String>{};
    // Retain cropped 2160p editions without prematurely ending the
    // full-width search or reducing its directory budget.
    bool verifiedTarget(QuarkFile file) =>
        !file.manualOnly && file.verifiedSize.isNotEmpty &&
        (supplemental
            // Repeated UHD grants must not end a request for other qualities.
            ? revisit.isEmpty || file.belowUhd
            : (file.video?.width ?? 0) >= 3840);

    void media(
      String label,
      Uri service,
      String path,
      int size,
      CloudResolve resolve, {
      String auth = '',
      QuarkFile? inspectedFile,
      CloudShare? directory,
      OriginalWork? localWork,
    }) {
      // Mounted files have no provider video metadata. A disc-labelled
      // filename nominates a candidate, never a pre-verified track.
      final mountedDisc = service != CinemaQuarkDrive.service &&
          !supplemental && cinemaBluRay1080Label(path);
      if (!live() ||
          size <= 0 ||
          seen.length >= 24 ||
          ((inspectedFile?.bluRay1080 == true || mountedDisc) && seen.length >= 20) ||
          (supplemental &&
              (inspectedFile == null ||
                  !inspectedFile.supplemental ||
                  !inspectedFile.verifiedSupplement ||
                  inspectedFile.manualOnly)) ||
          (!(service == CinemaQuarkDrive.service &&
                  inspectedFile?.folderBased == true) &&
              !matches(
                localWork ?? work,
                // The share hash scopes the route ID only. An artificial
                // parent changes the identity of numbered season members.
                inspectedFile?.path ?? path,
                tagged4K: service == CinemaQuarkDrive.service,
                supplemental: supplemental,
                listingTitle: directory?.title ?? '',
              ))) {
        return;
      }
      final key = _hash(jsonEncode([label, service.toString(), path, size]));
      if (!seen.add(key)) return;
      if (inspectedFile != null && verifiedTarget(inspectedFile)) {
        verified = true;
      }
      final id = Uri(scheme: 'naku-cloud', path: key);
      directory?.mediaIds.add(id);
      found(
        OriginalEdition.fromOnline(
          inspectedFile?.folderBased == true
              ? inspectedFile!.path.split('/').where((s) => s.isNotEmpty).toList().reversed.take(3).toList().reversed.join(' / ')
              : path.split('/').last,
          OriginalOnline(
            OriginalTransport.cloud,
            id,
            source: label,
            discCandidate: mountedDisc,
            cloud: CloudMedia(
              id,
              service,
              size,
              resolve,
              authorization: auth,
              head: inspectedFile?.head,
              bluRay1080: !supplemental && inspectedFile?.bluRay1080 == true,
              dvProfile: inspectedFile?.video?.dvProfile,
              localChineseSubtitle: inspectedFile?.localChineseSubtitle,
              segmented: service == CinemaQuarkDrive.service && label == '夸克',
              selectionLimitGB:
                  service == CinemaQuarkDrive.service ? selectionLimitGB : null,
              supplemental: supplemental,
              supplementPart: inspectedFile?.supplementPart,
              verifiedSize: inspectedFile?.verifiedSize ?? '',
              manualOnly: inspectedFile?.manualOnly ?? false,
              slowAt: inspectedFile?.slow == true ? DateTime.now() : null,
              directorySize:
                  inspectedFile != null &&
                      inspectedFile.wide &&
                      inspectedFile.height > 0
                  ? '${inspectedFile.width}×${inspectedFile.height}'
                  : '',
              authorizeFirstHop:
                  service == CinemaQuarkDrive.service && label == '夸克'
                  ? CinemaQuarkDrive.authorizeDownload
                  : null,
            ),
          ),
          size: size,
        ),
      );
    }

    Future<void> attempt(String label, Future<void> Function() action) async {
      try {
        await action();
      } on Exception {
        if (live() && reported.add(label)) unavailable?.call(label);
      }
    }

    // Three concurrent directory requests. A failed, expired or lower-quality
    // share releases its slot so later arrivals can still be considered.
    final pending = <CloudShare>[];
    final inspecting = <Future<void>>{};
    var inspected = 0, nonQuark = 0;
    final readable = <(String, int), int>{};
    // Keep one alternate grant for a given object. Different editions of the
    // same size are never collapsed without matching provider fingerprints.
    var responsive = 0;
    var loginExpired = false;
    Future<void> inspect(CloudShare hit) async {
      try {
        await CinemaQuarkDrive.inspect(
          client,
          hit.link,
          hit.code,
          connected: config.quark,
          reopening: hit.fromSeasonLibrary || hit.played,
          played: hit.played,
          supplemental: supplemental,
          requestedWork: hit.localWork ?? work,
          listingTitle: hit.title,
          seasonEpisodes: !supplemental && work.series && work.show == null
              ? (episodes) { if (live()) hit.seasonEpisodes.addAll(episodes); } : null,
          limitGB: limitGB,
          sizeSkipped: (bytes) {
            final smallest = hit.smallestSkipped;
            if (smallest == null || bytes < smallest) {
              hit.smallestSkipped = bytes;
            }
          },
          alreadyChecked: (digest, size) =>
              (readable[(digest, size)] ?? 0) >= 2,
          markReadable: (digest, size) =>
              readable.update((digest, size), (n) => n + 1, ifAbsent: () => 1),
          live: live,
          matches: (path) => matches(
            hit.localWork ?? work,
            path,
            tagged4K: true,
            supplemental: supplemental,
            listingTitle: hit.title,
          ),
          listedEpisode: work.series && work.show == null
              ? (path, siblings) => cloudListedEpisode(
                  hit.localWork ?? work, memberIdentity(path, hit.title),
                  listing: hit.title, siblings: siblings,
                )
              : null,
          folderIdentity: (path) => cloudFolderIdentity(
            hit.localWork ?? work,
            supplemental ? cloudSupplementalIdentity(path) : memberIdentity(path, hit.title),
            listing: hit.title,
          ),
          plausible: (path) =>
              !work.series &&
              work.show == null &&
              !cloudNonFeature(path) &&
              cloudFeatureYear(work, path),
          tagged: hit.level == 3,
          related: (name) => _related(hit.localWork ?? work, name),
          season: work.season,
          collection: hit.level == 0,
          lower: (file) {
            if (!live() ||
                work.series ||
                work.show != null ||
                file.width < 1 ||
                file.height < 1) {
              return;
            }
            // Accept a lower resolution *only* as a directory report. This
            // callback can never add a playback route or request a grant.
            if (cloudDirectoryMatch(hit.localWork ?? work, file.path) &&
                file.width > (hit.lower?.width ?? 0)) {
              hit.lower = file;
            }
          },
          found: (file) {
            if (!live()) return;
            if (hit.fromSeasonLibrary &&
                !work.series &&
                (!CloudSeasonLibrary._movieFile(hit.localWork ?? work, file.path) ||
                    file.resolve != null &&
                        (file.manualOnly || file.verifiedSize.isEmpty))) {
              return;
            }
            if (file.blocked == 401 || file.blocked == 31001) loginExpired = true;
            if (file.blocked == -1 && reported.add('夸克')) unavailable?.call('夸克');
            hit.files.add(file);
            updated?.call();
            if (file.resolve case final resolve?) {
              if (!file.slow && verifiedTarget(file)) responsive++;
              if (useDirectory && config.quark && !private && !_private) {
                final now=DateTime.now();
                hints.remember(work, hit, now);
                unawaited(library?.remember(work, hit, now));
              }
              media(
                '夸克',
                CinemaQuarkDrive.service,
                '/${_hash(hit.link.path)}${file.path}',
                file.size,
                resolve,
                inspectedFile: file,
                directory: hit,
                localWork: hit.localWork,
              );
            }
          },
        );
      } on Exception catch (error) {
        if (supplemental &&
            error is QuarkRequestError &&
            (error.code == 401 || error.code == 31001)) {
          loginExpired = true;
        }
        hit.failed = true;
        if (live() && reported.add('夸克')) unavailable?.call('夸克');
      } finally {
        hit.inspected = true;
        if (live()) updated?.call();
      }
    }

    // Some indexes stream a full page of bare names ahead of slower UHD
    // listings. Leave room for them within the same inspection limit.
    var collecting = true;
    final discoveryClock = Stopwatch()..start();
    final priorities = <CloudShare, int>{};
    int priority(CloudShare hit) => priorities.putIfAbsent(
      hit, () => hit.inspectionPriority(work, limitGB),
    );

    void pump() {
      if (!live() || pending.isEmpty || inspecting.length >= 3) return;
      pending.sort((a, b) => priority(b).compareTo(priority(a)));
      final limit = config.quark && responsive < 2 ? 24 : 12;
      while (live() &&
          (!supplemental || !loginExpired && responsive < 2) &&
          inspecting.length < 3 &&
          pending.isNotEmpty &&
          inspected < limit) {
        if (collecting && builtin && !supplemental && !verified &&
            discoveryClock.elapsedMilliseconds < 9000 &&
            inspected >= limit - limit ~/ 6 && pending.first.level < 3) {
          break;
        }
        final next = pending.removeAt(0);
        inspected++;
        late final Future<void> job;
        job = inspect(next).whenComplete(() {
          inspecting.remove(job);
          pump();
        });
        inspecting.add(job);
      }
    }

    var channelsUnreachable = false, localAnswered = false;
    var localResults = false;
    bool? catalogueRetry;
    void consume(Map d) {
      if (d['catalogue_retry_allowed'] case final bool permitted) {
        catalogueRetry = permitted;
        return;
      }
      if (d['channels_unreachable'] == true) {
        channelsUnreachable = true;
        return;
      }
      final groups = d['merged_by_type'];
      if (groups is! Map) return;
      final quark = groups['quark'];
      if (quark is List) {
        if (quark.whereType<Map>().any((row) => row['source'] != 'nakuCatalogue')) {
          localResults = true;
        }
        if (quark.isEmpty || localResults) localAnswered = true;
      }
      final previous = shares.length;
      final batch = <String, CloudShare>{};
      for (final result in groups.values.whereType<List>()) {
        for (final row in result.whereType<Map>().take(128)) {
          if (!live() || shares.length >= 128) break;
          final hit = CloudShare.parse(work, row, supplemental: supplemental);
          if (hit == null) continue;
          final isQuark = hit.link.host == 'pan.quark.cn';
          if (!isQuark && (quarkOnly || nonQuark >= 20)) continue;
          final identity = isQuark ? hit.link.pathSegments[1] : hit.link.path;
          final key = _hash('${hit.link.host}/$identity');
          if (shares.contains(key)) continue;
          final old = batch[key];
          if (old == null) {
            if (batch.length < 128) batch[key] = hit;
          } else if (isQuark && hit.level > old.level &&
              (old.code.isEmpty || hit.code == old.code) &&
              old.link.query == hit.link.query) {
            // Evaluate duplicate descriptions before opening the directory.
            // Never combine a code, URL or trusted alias from different rows.
            batch[key] = hit;
          }
        }
      }
      for (final entry in batch.entries) {
        if (!live() || shares.length >= 128) break;
        final hit = entry.value;
        final isQuark = hit.link.host == 'pan.quark.cn';
        if (!isQuark && nonQuark >= 20) continue;
        if (builtin && !supplemental && shares.length >= 120 &&
            (!isQuark || hit.level < 3)) {
          continue;
        }
        shares.add(entry.key);
        if (isQuark) {
          pending.add(hit);
        } else {
          nonQuark++;
        }
        share?.call(hit);
      }
      if (live() && shares.length > previous) {
        pump();
        updated?.call();
      }
    }

    Future<void> discover(Uri base, String name) async {
      final d = await _post(
        client,
        _api(base, 'search'),
        config.panToken.isEmpty ? '' : 'Bearer ${config.panToken}',
        {'kw': name, 'res': 'merge', 'src': 'all'},
      );
      consume(d);
    }

    Future<void> publicSearch() async {
      if (useDirectory) {
        if (config.quark && live()) {
          final now = DateTime.now();
          // Start the strongest in-memory leads while the season library
          // is still reading. All leads must pass a fresh listing and probe.
          void use(Iterable<CloudShare> hits, {bool saved = false}) {
            for (final hit in hits) {
              if (!shares.add(_hash('${hit.link.host}/${hit.link.pathSegments[1]}'))) continue;
              hit.fromSeasonLibrary = saved;
              pending.add(hit);
              share?.call(hit);
            }
            if (pending.isNotEmpty) {
              pump();
              updated?.call();
            }
          }
          use(revisit.take(8).map((hit) => CloudShare(
            hit.provider, hit.title, hit.link, hit.code,
            level: hit.level, rank: hit.rank, localWork: hit.localWork,
          )));
          if (!private) {
            use(played.map((hit) => hit..played = true));
            use(hints.recall(work, now));
          }
          if (library != null) {
            final saved = await library.recall(work,now)
                .timeout(const Duration(milliseconds:180),onTimeout:()=> <CloudShare>[]);
            if (!live()) return;
            use(saved, saved:true);
          }
        }
        if (builtin && live()) {
          await attempt('PanSou', () => worker.search(names, consume, live));
        }
      } else if (config.pan case final base?) {
        await Future.wait([
          for (final q in names) attempt('PanSou', () => discover(base, q)),
        ]);
      }
      Future<void> drain() async {
        collecting = false;
        pump();
        while (live() && inspecting.isNotEmpty) {
          await Future.any(inspecting.toList());
        }
      }

      // A slow directory or manual-only file must not consume the whole
      // opportunity to discover a verified alternative. Existing inspection
      // slots, deduplication and the original hard deadline apply throughout.
      if (inspecting.isNotEmpty && !verified && config.quark && builtin) {
        await Future.wait(inspecting.toList()).then<void>((_) {}).timeout(
          const Duration(milliseconds: 1100),
          onTimeout: () {},
        );
      }
      // The helper pauses the failed channel host. An independent index
      // that did answer can still query a different spelling on this route.
      // If local lookup produced nothing, retry only the healthy directory.
      if (channelsUnreachable && !localResults ||
          !localAnswered && catalogueRetry != null && shares.isEmpty) {
        if (live() &&
            catalogueRetry == true &&
            (quarkOnly || supplemental) &&
            config.quark &&
            !loginExpired &&
            !verified &&
            inspected < 24 &&
            discoveryClock.elapsedMilliseconds < 11500) {
          final alternate = cloudRetryNames(work, names, supplemental: supplemental);
          await attempt('PanSou', () => worker.retryCatalogue(alternate, consume, live));
        }
        await drain();
        if (channelsUnreachable && live() && seen.isEmpty && reported.add('PanSou')) {
          unavailable?.call('PanSou');
        }
        return;
      }
      // An index can return just the disc-size editions on one attempt.
      // Give an alias the widest channel set once, within the same deadline.
      // Keep the existing share IDs, so the same grant is never requested twice.
      // "builtin" already checks explicit intent or the user's opt-in to
      // search automatically on opening details.
      if (live() &&
          builtin &&
          catalogueRetry != false &&
          (quarkOnly || supplemental) &&
          config.quark &&
          !loginExpired &&
          !verified &&
          inspected < 24 &&
          (supplemental || localAnswered || shares.isNotEmpty || reported.contains('PanSou'))) {
        // Once the first wave is complete, keep the last slots useful even
        // when the alias request stalls or never produces another batch.
        final release = Timer(const Duration(milliseconds: 900), () {
          collecting = false;
          pump();
        });
        try {
          await attempt(
            'PanSou',
            () => worker.search(
              cloudRetryNames(work, names, supplemental: supplemental),
              consume,
              live,
            ),
          );
        } finally {
          release.cancel();
        }
      }
      await drain();
    }

    Future<void> openList(Uri base) async {
      final root = config.root;
      final seenPaths = <String>{};
      final dirs = <String>{root};
      bool safe(String path) =>
          path == root ||
          (path.startsWith(root == '/' ? '/' : '$root/') &&
              path.substring(1).split('/').every(_component));
      void inspect(Map row, String folder) {
        if (!live() || !safe(folder)) return;
        final name = row['name'];
        if (name is! String || !_component(name)) return;
        final path = _join(folder, name);
        if (row['is_dir'] == true) {
          if (dirs.length < 8 &&
              (_related(work, path) || (folder == root && root == '/'))) {
            dirs.add(path);
          }
          return;
        }
        final size = row['size'];
        if (size is! int || !seenPaths.add(path)) return;
        media('OpenList', base, path, size, (http) async {
          final data = await _post(
            http,
            _api(base, 'fs/get'),
            config.openToken,
            {'path': path},
          );
          if (data['is_dir'] == true ||
              data['name'] != name ||
              data['size'] != size ||
              data['raw_url'] is! String ||
              data['raw_url'].isEmpty) {
            throw const FormatException('网盘文件不可用');
          }
          final url = base.resolve(data['raw_url']);
          return (
            url: url,
            length: size,
            version: jsonEncode([path, data['hash_info'], data['modified']]),
          );
        });
      }

      Future<void> query(String q) async {
        try {
          final data = await _post(
            client,
            _api(base, 'fs/search'),
            config.openToken,
            {
              'parent': root,
              'keywords': q,
              'scope': 0,
              'page': 1,
              'per_page': 80,
            },
          );
          final rows = data['content'];
          if (rows is List) {
            for (final row in rows.whereType<Map>()) {
              final parent = row['parent'];
              if (parent is String) inspect(row, parent.isEmpty ? '/' : parent);
            }
          }
        } on Exception {
          // OpenList installations without an index still expose fs/list.
        }
      }

      Future<void> list(String path) async {
        final data = await _post(
          client,
          _api(base, 'fs/list'),
          config.openToken,
          {'path': path, 'page': 1, 'per_page': 200, 'refresh': false},
        );
        final rows = data['content'];
        if (rows is List) {
          for (final row in rows.whereType<Map>()) {
            inspect(row, path);
          }
        }
      }

      await Future.wait([
        for (final q in names) query(q),
        attempt('OpenList', () => list(root)),
      ]);
      final visited = {root};
      while (live() && visited.length < dirs.length) {
        final batch = dirs.difference(visited).take(3).toList();
        visited.addAll(batch);
        await Future.wait([
          for (final path in batch) attempt('OpenList', () => list(path)),
        ]);
      }
    }

    try {
      await Future.wait([
        publicSearch(),
        if (config.openList case final base?)
          attempt('OpenList', () => openList(base)),
        if (config.dav case final base?)
          attempt(
            'WebDAV',
            () => _dav(client, base, config.davAuth, work, live, media),
          ),
      ]).timeout(Duration(seconds: config.quark ? 18 : 12));
    } finally {
      active = false;
      cancellation.cancel();
      client.close(force: true);
    }
  }

  static bool _related(OriginalWork work, String path) {
    final key = originalNameKey(path);
    return work.keys.any((name) => key.contains(name));
  }

  static bool matches(
    OriginalWork work,
    String path, {
    bool tagged4K = false,
    bool supplemental = false,
    String listingTitle = '',
  }) {
    if (!supplemental &&
        (tagged4K ? cinemaBluRayMember(path, listing: listingTitle)
                  : cinemaBluRay1080Label(path))) {
      path = cinemaBluRayIdentity(path);
      tagged4K = true; // Only relax the identity check, not the track probe.
    }
    if (supplemental) {
      if (work.show != null || !cloudSupplementalFeature(work, path)) {
        return false;
      }
      path = cloudSupplementalIdentity(path);
      if (cloudYearFirstFilm(work, path.split('/').last)) return true;
      if (work.series && cloudSupplementalPack(work, path, listingTitle)) {
        return true;
      }
      if (cloudSupplementPart(path.split('/').last) != null) return false;
      final members = path.split('/').where((part) => part.isNotEmpty).toList();
      if (!work.series &&
          listingTitle.isNotEmpty &&
          (members.length == 1 ||
              members.length == 2 &&
                  work.keys.contains(originalNameKey(members.first))) &&
          cloudScopedFilm(
            work,
            '${cloudSupplementalIdentity(listingTitle)}/${members.last}',
            tagged: true,
            supplemental: true,
          )) {
        return true;
      }
      // Only the work identity is established here. Playback requires
      // a second, independent media inspection and a nonzero Range read.
      tagged4K = true;
    }
    final parts = path.split('/');
    final file = parts.last;
    // A UHD share or parent directory is a discovery hint only. A child
    // marked 1080p, a trailer and an unmatched episode remain ineligible.
    final parents = parts.take(parts.length - 1);
    if (parents.any(originalExcludedRelease)) return false;
    final tagged = tagged4K || parents.any(originalQualityLabel);
    if (!supplemental &&
        !RegExp(
          r'\.(?:mkv|mp4|mov|m4v)$',
          caseSensitive: false,
        ).hasMatch(file)) {
      return false;
    }
    if (work.matchRelease(file, tagged4K: tagged) == false) return true;
    if (!supplemental && cloudRankedMovie(work, file, tagged: tagged)) return true;
    if (cloudBilingualPart(work, file, tagged: tagged)) return true;
    if (work.series && cloudScopedEpisode(work, path, tagged: tagged)) {
      return true;
    }
    if (parts.length < 2) return false;
    final parent = parts[parts.length - 2];
    // Only inherit an identity for a bare episode or a perfectly matching
    // film title. Never turn another work or a trailer into the main movie.
    if (work.series &&
        RegExp(
          r'^(?:S\d{1,2}E\d+|E[P]?\d+|第\d+集)(?![a-z\d])',
          caseSensitive: false,
        ).hasMatch(file)) {
      return work.matchRelease('$parent $file', tagged4K: tagged) == false;
    }
    return cloudScopedFilm(
      work,
      path,
      tagged: tagged,
      supplemental: supplemental,
    );
  }

  Future<void> _dav(
    HttpClient client,
    Uri base,
    String auth,
    OriginalWork work,
    bool Function() live,
    void Function(String, Uri, String, int, CloudResolve, {String auth}) media,
  ) async {
    final queue = {base.replace(path: '${base.path}/')};
    final visited = <Uri>{};
    while (live() && visited.length < queue.length && visited.length < 8) {
      final folder = queue.difference(visited).first;
      visited.add(folder);
      final req = await client.openUrl('PROPFIND', folder);
      req.followRedirects = false;
      req.headers.set("accept-encoding", "identity");
      if (auth.isNotEmpty) req.headers.set('authorization', auth);
      req.headers.set('depth', '1');
      req.headers.set('content-type', 'application/xml; charset=utf-8');
      req.write(
        '<propfind xmlns="DAV:"><prop><resourcetype/><getcontentlength/><getetag/></prop></propfind>',
      );
      final xml = XmlDocument.parse(await _body(req));
      for (final row
          in xml.findAllElements('response', namespace: 'DAV:').take(500)) {
        String? field(String name) =>
            row.findAllElements(name, namespace: 'DAV:').firstOrNull?.innerText;
        final href = field('href');
        if (href == null || !live()) continue;
        final url = folder.resolve(href);
        if (url.scheme != base.scheme ||
            url.origin != base.origin ||
            url.userInfo.isNotEmpty ||
            url.hasQuery ||
            url.hasFragment ||
            !url.path.startsWith(folder.path) ||
            url.path == folder.path ||
            !url.pathSegments.where((e) => e.isNotEmpty).every(_component)) {
          continue;
        }
        final path = '/${url.pathSegments.join('/')}';
        if (field('collection') != null) {
          if (queue.length < 8 && _related(work, path)) {
            queue.add(
              url.path.endsWith('/') ? url : url.replace(path: '${url.path}/'),
            );
          }
          continue;
        }
        final size = int.tryParse(field('getcontentlength') ?? '') ?? 0;
        final version = field('getetag') ?? path;
        media(
          'WebDAV',
          base,
          path,
          size,
          (_) async => (url: url, version: version, length: size),
          auth: auth,
        );
      }
    }
  }
}
