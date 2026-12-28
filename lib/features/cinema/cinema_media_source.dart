import 'package:kazumi/services/video_source/video_source_format.dart';
import 'cinema_archive_films.dart';
import 'cinema_models.dart';
import 'cinema_public_series.dart';
import 'cinema_nas_media.dart';
import 'package:kazumi/services/video_source/video_source_service.dart';

bool cinemaUsesDirectMedia(
  CinemaSource source,
  CinemaRoute route,
  CinemaEpisode episode,
) =>
    source.kind == CinemaSourceKind.direct ||
    episode.isDirect ||
    (source.kind == CinemaSourceKind.maccms &&
        RegExp(
          r'm3u8|\bmp4\b|\bhls\b|\bdirect\b',
          caseSensitive: false,
        ).hasMatch(route.name));

/// Use the same URL, format hint and headers for playback and offline queues.
Future<({String url, VideoSourceFormat format, Map<String, String> headers})>
resolveCinemaMedia({
  required CinemaSource source,
  required CinemaRoute route,
  required CinemaEpisode episode,
  required Future<VideoSource> Function(String url, bool legacy) resolve,
  CinemaNASClient? nasClient,
  bool forDownload = false,
  BiliPlaybackQuality? biliQuality,
}) async {
  if (source.id == cinemaNASSource.id) {
    return (
      url: await (nasClient ?? CinemaNASClient()).resolveReference(episode.url),
      headers: <String, String>{},
      format: VideoSourceFormat.auto,
    );
  }
  // Only the stable BV/part reference is saved in history. Resolve a new
  // address for the selected episode, never hand the HTML page to the decoder.
  if (source.id == cinemaDirectSource.id && isCinemaPublicVideo(episode.url)) {
    final stream = await resolveCinemaPublicVideo(
      episode.url,
      forDownload: forDownload,
      preferMP4: route.name == cinemaPublicMP4RouteName,
      quality: biliQuality,
    );
    return (
      url: stream.toString(),
      headers: cinemaPublicVideoHeaders,
      format: VideoSourceFormat.auto,
    );
  }
  final page = requireHttpUrl(episode.url);
  final headers = Map<String, String>.of(source.headers);
  if (cinemaUsesDirectMedia(source, route, episode)) {
    return (
      url:
          source.id == cinemaDirectSource.id &&
              page.host == 'archive.org' &&
              route.name == '公开片库'
          ? (await cinemaArchivePlaybackLocation(page)).toString()
          : page.toString(),
      headers: headers,
      format: page.path.toLowerCase().endsWith('.m3u8')
          ? VideoSourceFormat.hls
          : VideoSourceFormat.auto,
    );
  }
  final result = await resolve(
    page.toString(),
    source.rule?['useLegacyParser'] == true,
  );
  if (!headers.keys.any((key) => key.toLowerCase() == 'referer')) {
    headers['Referer'] = page.toString();
  }
  return (
    url: requireHttpUrl(result.url).toString(),
    format: result.format,
    headers: headers,
  );
}
