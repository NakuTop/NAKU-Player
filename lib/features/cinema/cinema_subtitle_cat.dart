import 'package:dio/dio.dart';
import 'package:html/parser.dart' as html;

import 'cinema_media_identity.dart';

/// Read only already-published SRT links. No upload, on-demand translation,
/// browser scripts or generated file paths.
class CinemaSubtitleCat {
  CinemaSubtitleCat(this.dio);
  final Dio dio;
  static const host = 'www.subtitlecat.com';
  static const provider = 'Subtitle Cat · 机译';

  Future<String> _page(Uri uri) async {
    try {
      return await _read(uri);
    } on DioException catch (error) {
      if (!(error.type == DioExceptionType.connectionTimeout ||
          error.type == DioExceptionType.receiveTimeout ||
          error.type == DioExceptionType.connectionError ||
          const {502, 503, 504}.contains(error.response?.statusCode))) {
        rethrow;
      }
      await Future<void>.delayed(const Duration(milliseconds: 350));
      return _read(uri);
    }
  }

  Future<String> _read(Uri uri) async {
    const limit = 1024 * 1024;
    final token = CancelToken();
    final result = await dio
        .getUri<String>(
          uri,
          cancelToken: token,
          options: Options(
            responseType: ResponseType.plain,
            followRedirects: false,
            headers: {'Accept': 'text/html'},
          ),
          onReceiveProgress: (count, total) {
            if (count > limit || total > limit) token.cancel();
          },
        )
        .timeout(
          const Duration(seconds: 5),
          onTimeout: () {
            token.cancel();
            throw DioException.receiveTimeout(
              timeout: const Duration(seconds: 5),
              requestOptions: RequestOptions(path: uri.toString()),
            );
          },
        );
    final page = result.data ?? '';
    if (result.statusCode != 200 || page.length > limit) {
      throw const FormatException('字幕页面无效');
    }
    return page;
  }

  static Uri? _link(String? href) {
    if (href == null ||
        href.length > 520 ||
        !RegExp(r'^/?subs/[0-9]+/[^/\\?#]+$').hasMatch(href)) {
      return null;
    }
    final uri = Uri.tryParse(
      'https://$host/${href.replaceFirst(RegExp(r"^/"), "")}',
    );
    if (uri == null ||
        uri.pathSegments.length != 3 ||
        RegExp(r'[%/\\?#\x00-\x1f]').hasMatch(uri.pathSegments.last)) {
      return null;
    }
    return uri;
  }

  Future<List<Map<String, dynamic>>> movies({
    required String title,
    required String year,
    required int Function(String) releaseScore,
  }) async {
    if (title.isEmpty ||
        title.length > 140 ||
        RegExp(r'[/\\?:&=]|[\x00-\x1f]').hasMatch(title) ||
        !RegExp(r'^(?:19|20)\d{2}$').hasMatch(year)) {
      return [];
    }
    final key = cinemaMediaTitleKey(title);
    if (key.isEmpty) return [];
    final page = await _page(
      Uri.https(host, '/index.php', {'search': '$title $year'}),
    );
    final versions = <Uri, int>{};
    final stamp = RegExp('[ ._(\\[-]$year(?![a-zA-Z0-9])');
    for (final item in html.parse(page).querySelectorAll('tr')) {
      final page = _link(item.querySelector('a[href]')?.attributes['href']);
      if (page == null) continue;
      final name = page.pathSegments.last;
      final match = stamp.firstMatch(name);
      if (!name.endsWith('.html') ||
          match == null ||
          cinemaMediaTitleKey(name.substring(0, match.start)) != key ||
          RegExp(
            r'trailer|teaser|sample|cam[ ._-]*rip|forced|commentary|\bextras?\b',
            caseSensitive: false,
          ).hasMatch(name)) {
        continue;
      }
      final metrics = item.querySelectorAll('.sub-table__metric-value');
      final langs = metrics.isEmpty
          ? 0
          : int.tryParse(
                  RegExp(r'^\d+').stringMatch(metrics.last.text.trim()) ?? '',
                ) ??
                0;
      versions[page] =
          releaseScore(name) * 10 +
          (item.querySelector('[title="Rated good by users"]') != null
              ? 24
              : 0) +
          (item.text.contains('translated from English') ? 6 : 0) +
          langs.clamp(0, 30);
    }
    final sorted = versions.keys.toList()
      ..sort((a, b) => versions[b]!.compareTo(versions[a]!));
    final files = await Future.wait(
      sorted.take(4).map((page) async {
        final base = page.pathSegments.last.replaceFirst(
          RegExp(r'\.html$'),
          '',
        );
        try {
          final doc = html.parse(await _page(page));
          for (final variant in ['zh-CN', 'zh-TW', 'zh']) {
            for (final node in doc.querySelectorAll('a[href\$=".srt"]')) {
              final file = _link(node.attributes['href']);
              if (file == null ||
                  file.pathSegments.last != '$base-$variant.srt') {
                continue;
              }
              return <String, dynamic>{
                'provider': provider,
                'url': file.toString(),
                'subtitleFileName': file.pathSegments.last,
                'sourceUrl': page.toString(),
                'lang': 'zh',
                'machineTranslated': true,
              };
            }
          }
        } on Exception {
          // A dead release does not invalidate other cuts.
        }
        return null;
      }),
    );
    return files.whereType<Map<String, dynamic>>().toList();
  }
}
