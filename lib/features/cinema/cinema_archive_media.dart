import 'cinema_cloud_origin.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:kazumi/services/network/macos_system_proxy.dart';
import 'cinema_direct_media.dart';
import 'cinema_models.dart';

/// Entered explicitly in the desktop search field. Never send the pasted URL
/// to film catalogues or use a user-supplied server for metadata requests.
typedef CinemaArchiveItem = ({String id, String? file});

CinemaArchiveItem? cinemaArchiveItem(String text) {
  if (!text.trimLeft().toLowerCase().startsWith('https://')) return null;
  final uri = Uri.tryParse(text.trim());
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.userInfo.isNotEmpty ||
      uri.port != 443 ||
      !const {'archive.org', 'www.archive.org'}.contains(uri.host)) {
    return null;
  }
  final List<String> parts;
  try {
    parts = uri.pathSegments;
  } on FormatException {
    return null;
  }
  if (parts.length < 2 ||
      !const {'details', 'download'}.contains(parts.first) ||
      !RegExp(r'^[a-zA-Z0-9_-][a-zA-Z0-9_.-]{0,99}$').hasMatch(parts[1])) {
    return null;
  }
  final file = parts.skip(2).join('/');
  return (id: parts[1], file: file.isEmpty ? null : file);
}

typedef CinemaArchiveVideo = ({
  CinemaTitle title,
  String file,
  int seconds,
  int size,
  int width,
  int height,
});

bool _restricted(Object? field) =>
    field != null &&
    !const {'false', '0', ''}.contains(field.toString().toLowerCase());

List<CinemaArchiveVideo> cinemaArchiveVideos(
  CinemaArchiveItem item,
  Object? json,
) {
  final metadata = json is Map ? json['metadata'] : null;
  if (json is! Map ||
      metadata is! Map ||
      metadata['identifier'] != item.id ||
      metadata['mediatype'] != 'movies' ||
      _restricted(json['is_dark']) ||
      _restricted(metadata['access-restricted-item']) ||
      json['files'] is! List) {
    return [];
  }
  final found = <CinemaArchiveVideo>[];
  final names = <String>{};
  for (final row in (json['files'] as List).whereType<Map>()) {
    final file = row['name'];
    if (row['source'] != 'original' ||
        _restricted(row['private']) ||
        file is! String ||
        file.length > 1024 ||
        (item.file != null && item.file != file) ||
        !RegExp(
          r'\.(mkv|mp4|m4v|webm|mov)$',
          caseSensitive: false,
        ).hasMatch(file) ||
        RegExp(r'[\x00-\x1f\\\x7f]').hasMatch(file) ||
        file.split('/').any((s) => s.isEmpty || s == '.' || s == '..') ||
        !names.add(file)) {
      continue;
    }
    final uri = Uri(
      scheme: 'https',
      host: 'archive.org',
      pathSegments: ['download', item.id, ...file.split('/')],
    );
    final name = file
        .split('/')
        .last
        .replaceFirst(
          RegExp(r'(?:\.(?:mp4|webm|mov|m4v|mkv))+$', caseSensitive: false),
          '',
        )
        .trim();
    int number(String key) {
      final value = num.tryParse(row[key].toString());
      return value != null && value.isFinite && value > 0 && value < 1e15
          ? value.round()
          : 0;
    }

    found.add((
      title: createCinemaDirectMedia(
        uri.toString(),
        name: name.length > 120
            ? String.fromCharCodes(name.runes.take(60))
            : name,
      ),
      file: file,
      seconds: number('length'),
      size: number('size'),
      width: number('width'),
      height: number('height'),
    ));
  }
  // Metadata helps order the manual picker. It must never confirm UHD or
  // win an automatic race, and each file has its own playback identity.
  found.sort((a, b) {
    final pixels = (b.width * b.height).compareTo(a.width * a.height);
    return pixels != 0 ? pixels : a.file.compareTo(b.file);
  });
  return found;
}

Future<List<CinemaArchiveVideo>> loadCinemaArchiveVideos(
  CinemaArchiveItem item,
) async => cinemaArchiveVideos(
  item,
  await loadCinemaArchiveJson(Uri.https('archive.org', '/metadata/${item.id}')),
);

Future<Object?> loadCinemaArchiveJson(Uri uri) async {
  if (uri.origin != 'https://archive.org' ||
      uri.userInfo.isNotEmpty ||
      !(uri.path.startsWith('/metadata/') ||
          uri.path == '/advancedsearch.php')) {
    throw const FormatException('条目地址无效');
  }
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 6)
    ..findProxy = MacOSSystemProxy.findProxy;
  final timer = Timer(
    const Duration(seconds: 14),
    () => client.close(force: true),
  );
  try {
    final request = await client.getUrl(uri);
    request.followRedirects = false;
    final response = await request.close();
    if (response.statusCode != 200) throw const HttpException('无法读取条目');
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response) {
      if (bytes.length + chunk.length > 2 * 1024 * 1024) {
        throw const FormatException('条目过大');
      }
      bytes.add(chunk);
    }
    return jsonDecode(utf8.decode(bytes.takeBytes()));
  } finally {
    timer.cancel();
    client.close(force: true);
  }
}

class CinemaArchivePicker extends StatefulWidget {
  const CinemaArchivePicker({
    super.key,
    required this.item,
    this.load = loadCinemaArchiveVideos,
  });
  final CinemaArchiveItem item;
  final Future<List<CinemaArchiveVideo>> Function(CinemaArchiveItem) load;
  @override
  State<CinemaArchivePicker> createState() => _CinemaArchivePickerState();
}

class _CinemaArchivePickerState extends State<CinemaArchivePicker> {
  late Future<List<CinemaArchiveVideo>> files = widget.load(widget.item);
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('选择原文件'),
    content: SizedBox(
      width: 520,
      child: FutureBuilder<List<CinemaArchiveVideo>>(
        future: files,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.done &&
              snapshot.hasError) {
            return TextButton.icon(
              onPressed: () {
                final retry = widget.load(widget.item);
                setState(() {
                  files = retry;
                });
              },
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('读取失败，重新加载'),
            );
          }
          final videos = snapshot.data;
          if (videos == null) {
            return const Padding(
              padding: EdgeInsets.all(18),
              child: Center(
                heightFactor: 1,
                child: CircularProgressIndicator.adaptive(),
              ),
            );
          }
          if (videos.isEmpty) return const Text('条目里没有公开的视频原文件');
          return SizedBox(
            height: (videos.length * 92.0).clamp(92, 400),
            child: ListView.builder(
              itemCount: videos.length,
              itemBuilder: (_, i) {
                final v = videos[i];
                final info = [
                  if (v.width > 0 && v.height > 0)
                    '标注 ${v.width} × ${v.height}',
                  if (v.seconds > 0) '${(v.seconds / 60).round()} 分钟',
                  if (v.size > 0) '${(v.size / 1e9).toStringAsFixed(2)} GB',
                  if (v.size > 0 && v.seconds > 0)
                    '平均 ${(v.size * 8e-6 / v.seconds).toStringAsFixed(1)} Mbps',
                ].join('  ·  ');
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    v.file,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: info.isEmpty ? null : Text(info),
                  trailing: const Icon(Icons.play_circle_outline_rounded),
                  onTap: () => Navigator.of(context).pop(v.title),
                );
              },
            ),
          );
        },
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
    ],
  );
}

/// A paired device can only name an Archive identifier. Redirects to file
/// servers are resolved here, with no cookies or application credentials.
class CinemaArchiveOrigin implements CinemaRangeOrigin {
  CinemaArchiveOrigin(this.uri, this.length) {
    if (uri.host != 'archive.org' ||
        cinemaArchiveItem(uri.toString())?.file == null ||
        !uri.path.startsWith('/download/') ||
        uri.hasQuery ||
        uri.hasFragment ||
        length <= 0 ||
        !allows(uri)) {
      throw const FormatException('公开文件地址无效');
    }
  }
  @override
  final Uri uri;
  @override
  final int length;
  Uri? _resolved;
  Uri? get verifiedLocation => _resolved;
  static bool allows(Uri u) =>
      u.scheme == 'https' &&
      u.userInfo.isEmpty &&
      u.port == 443 &&
      (u.host == 'archive.org' || u.host.endsWith('.archive.org')) &&
      !u.hasFragment &&
      u.pathSegments.every(
        (part) =>
            part.isNotEmpty &&
            part != '..' &&
            part != '.' &&
            !part.contains('/') &&
            !part.contains('\\'),
      );

  @override
  HttpClient client() => HttpClient()
    ..autoUncompress = false
    ..connectionTimeout = const Duration(seconds: 5)
    ..findProxy = MacOSSystemProxy.findProxy;

  @override
  Future<HttpClientResponse> range(
    HttpClient client,
    int start,
    int end,
  ) async {
    if (start < 0 || end <= start || end > length) {
      throw const FormatException('分段范围无效');
    }
    var target = _resolved ?? uri;
    var retry = target != uri;
    for (var hops = 0; hops < 5; hops++) {
      if (!allows(target)) throw const FormatException('文件跳转无效');
      final request = await client.getUrl(target);
      request.followRedirects = false;
      request.headers.set('range', 'bytes=$start-${end - 1}');
      request.headers.set('accept-encoding', 'identity');
      final response = await request.close().timeout(
        const Duration(seconds: 8),
        onTimeout: () {
          final timeout = TimeoutException('公开文件分段响应超时');
          request.abort(timeout);
          throw timeout;
        },
      );
      if (response.statusCode == 206 &&
          response.headers.value('content-range') ==
              'bytes $start-${end - 1}/$length' &&
          (response.contentLength < 0 ||
              response.contentLength == end - start)) {
        _resolved = target;
        return response;
      }
      final redirect = response.headers.value('location');
      await response.listen((_) {}).cancel();
      if (response.isRedirect && redirect != null) {
        target = target.resolve(redirect);
      } else if (retry) {
        retry = false;
        _resolved = null;
        target = uri;
      } else {
        break;
      }
    }
    throw const FormatException('公开文件分段不可读');
  }
}
