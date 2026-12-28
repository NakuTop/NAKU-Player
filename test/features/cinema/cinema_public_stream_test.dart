import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kazumi/features/cinema/cinema_models.dart';
import 'package:kazumi/features/cinema/cinema_public_series.dart';
import 'package:kazumi/features/cinema/cinema_public_stream.dart';
import 'package:kazumi/features/cinema/cinema_tv_media_policy.dart';

const _first = 'https://media.bilivideo.com/1.mp4';
const _second = 'https://media.bilivideo.com/2.mp4';
const _stable = 'https://www.bilibili.com/video/BV1234567890?cid=';
final _now = DateTime.utc(2026, 1, 1);
const _parts = [
  {'url': _first, 'length': 90000, 'order': 1},
  {'url': _second, 'length': 30000, 'order': 2},
];
const _video = {'baseUrl': _first, 'mimeType': 'video/mp4'};
const _audio = {'base_url': _second, 'mime_type': 'audio/mp4'};
const _dash = {
  'duration': 120,
  'video': [_video],
  'audio': [_audio],
};
CinemaPublicStream _parse(Map<String, dynamic> play) =>
    CinemaPublicStream.parse(
      {'format': 'mp4480', 'timelength': 120000, ...play},
      seconds: 120,
      now: _now,
      blocked: (r) => r['is_drm'] == true || r['is_preview'] == true,
    );

http.Response _json(Map<String, dynamic> data) => http.Response.bytes(
  utf8.encode(jsonEncode({'code': 0, 'data': data})),
  200,
);

void main() {
  test(
    'Android keeps the exact two tracks but never persists a signed URL',
    () {
      final stream = _parse({'dash': _dash});
      final handle = stream.stageAndroid();
      expect(handle.host, '127.0.0.1');
      expect(handle.port, 0);
      expect(handle.toString(), isNot(contains('bilivideo')));
      final plan = CinemaPublicStream.consumeAndroid(handle);
      expect(plan!.androidParts.single, {
        'video': _first,
        'audio': _second,
        'duration': 120000,
      });
      expect(CinemaPublicStream.consumeAndroid(handle), isNull);
    },
  );
  test(
    'legacy TV keeps the highest supported Bili representation with AAC',
    () async {
      final environment = CinemaTVMediaEnvironment(
        supported: () => true,
        reader: () async => {
          'displayCapabilities': {
            'known': true,
            'legacyHuawei': true,
            'dolbyVision': false,
          },
          'decoderCapabilities': [
            {'codec': 'HEVC', 'maxWidth': 3840, 'maxHeight': 2160},
            {'codec': 'AVC', 'maxWidth': 1920, 'maxHeight': 1088},
          ],
        },
      );
      await environment.refresh();
      final stream = CinemaPublicStream.parse(
        {
          'timelength': 120000,
          'dash': {
            ..._dash,
            'video': [
              for (final pair in [
                ('dvhe.05', 'dv'),
                ('av01', 'av1'),
                ('hvc1', 'uhd'),
                ('avc1', 'hd'),
              ])
                {
                  ..._video,
                  'baseUrl': 'https://media.bilivideo.com/${pair.$2}.m4s',
                  'width': pair.$2 == 'hd' ? 1920 : 3840,
                  'height': pair.$2 == 'hd' ? 1080 : 2160,
                  'codecs': pair.$1,
                  'bandwidth': pair.$2 == 'uhd' ? 4 : 10,
                },
            ],
          },
        },
        seconds: 120,
        now: _now,
        blocked: (_) => false,
        acceptsVideo: environment.supportsPublicVideo,
      );
      expect(stream.video.single.url.path, '/uhd.m4s');
      expect(stream.audio.single.url.toString(), _second);
      expect(environment.preferServerDemux, isTrue);
    },
  );

  test(
    'a large-index movie retains the original MP4 route after restoring history',
    () async {
      final types = <String>[];
      final service = CinemaPublicSeries(
        client: MockClient((req) async {
          final path = req.url.path;
          if (path.endsWith('/view')) {
            return _json({
              'title': '长夏风松林 (1971)',
              'bvid': 'BV1234567890',
              'duration': 5520,
              'pages': [
                {'cid': 1, 'page': 1, 'part': '正片', 'duration': 5520},
              ],
            });
          }
          if (path.endsWith('/playurl')) {
            types.add(req.url.queryParameters['fnval']!);
            return _json({
              'format': 'mp4720',
              'timelength': 5520000,
              'durl': [
                {'url': _first},
              ],
            });
          }
          final bytes = Uint8List(4096);
          final data = ByteData.sublistView(bytes);
          data.setUint32(0, 32);
          data.setUint32(4, 0x66747970);
          data.setUint32(32, 9 * 1024 * 1024);
          data.setUint32(36, 0x6d6f6f76);
          return http.Response.bytes(
            bytes,
            206,
            headers: {'content-range': 'bytes 0-4095/345000000'},
          );
        }),
      );
      addTearDown(service.close);
      final upload = await service.selectedVideo(
        const CinemaPublicVideo(bv: 'BV1234567890', title: '长夏风松林', rank: 1),
      );
      final title = await service.preparePart(upload, 0);
      final routes = CinemaTitle.fromJson(title.toJson()).routes;
      expect(routes.map((r) => r.name), ['B站', cinemaPublicMP4RouteName]);
      final ref = routes.last.episodes.single.url;
      expect(routes.first.episodes.single.url, ref);
      expect(isCinemaPublicVideo(ref), isTrue);
      expect((await service.resolve(ref, preferMP4: true)).toString(), _first);
      expect(types, ['0']);
    },
    skip: !Platform.isMacOS,
  );

  test(
    'signed MP4 relocation accepts only an HTTPS Bilibili media host',
    () async {
      final origin = Uri.parse(_first);
      for (final forbidden in [
        'https://media.bilivideo.com.evil.test/m.mp4',
        'https://user:pass@media.bilivideo.com/a',
        'https://media.bilivideo.com:8123/a',
        'http://mirror.bilivideo.com/v',
        '//localhost/a',
        '/login?from=x',
        '/new#fragment',
        '/new?deadline=1',
      ]) {
        expect(
          CinemaPublicStream.redirect(origin, forbidden),
          isNull,
          reason: forbidden,
        );
      }
      final calls = <String>[];
      final service = CinemaPublicSeries(
        client: MockClient((req) async {
          final path = req.url.path;
          calls.add(path);
          if (path.endsWith('/view')) {
            return _json({
              'bvid': 'BV1234567890',
              'pages': [
                {'duration': 120, 'cid': 1},
              ],
            });
          }
          if (path.endsWith('/playurl')) {
            return _json({
              'format': 'mp4480',
              'timelength': 120000,
              'durl': [
                {'url': _first},
              ],
            });
          }
          expect(req.headers['range'], 'bytes=0-4095');
          if (path == '/1.mp4') {
            return http.Response('', 302, headers: {'location': _second});
          }
          return http.Response.bytes([
            0,
            0,
            0,
            20,
            ...ascii.encode('ftypisom'),
          ], 206);
        }),
      );
      addTearDown(service.close);
      expect((await service.resolve('${_stable}1')).toString(), _second);
      expect(calls.skip(2), ['/1.mp4', '/2.mp4']);
    },
  );

  test(
    'an oversized index can use public DASH, and a missing track retains MP4',
    () async {
      for (final audio in [true, false]) {
        final types = <String>[];
        final service = CinemaPublicSeries(
          client: MockClient((req) async {
            final path = req.url.path;
            if (path.endsWith('/view')) {
              return _json({
                'bvid': 'BV1234567890',
                'pages': [
                  {'duration': 120, 'cid': 1},
                ],
              });
            }
            if (path.endsWith('/playurl')) {
              final fnval = req.url.queryParameters['fnval']!;
              types.add(fnval);
              if (fnval == '0') {
                return _json({
                  'format': 'mp4720',
                  'timelength': 120000,
                  'durl': [
                    {'url': _first},
                  ],
                });
              }
              return _json({
                'timelength': 120000,
                'dash': {..._dash, if (!audio) 'audio': []},
              });
            }
            final bytes = Uint8List(4096);
            final data = ByteData.sublistView(bytes);
            data.setUint32(0, 32);
            data.setUint32(4, 0x66747970);
            data.setUint32(32, 9 * 1024 * 1024);
            data.setUint32(36, 0x6d6f6f76);
            return http.Response.bytes(
              bytes,
              206,
              headers: {'content-range': 'bytes 0-4095/345000000'},
            );
          }),
        );
        addTearDown(service.close);
        final raw = await service.resolve('${_stable}1', preferMP4: true);
        expect(raw.toString(), _first);
        expect(types, ['0']);
        final out = await service.resolve('${_stable}1');
        expect(types, ['0', '16']);
        expect(out.host, audio ? '127.0.0.1' : 'media.bilivideo.com');
        expect(
          (await service.resolve('${_stable}1', forDownload: true)).toString(),
          _first,
        );
        expect(types, ['0', '16']);
      }
    },
    skip: !Platform.isMacOS,
  );

  test(
    'only a large MP4 index compares same-file CDN deliveries once',
    () async {
      const alternate = 'https://backup.bilivideo.com/1.mp4';
      const incorrect = 'https://other.bilivideo.com/1.mp4';
      final plan = _parse({
        'durl': [
          {
            'url': _first,
            'backup_url': [incorrect, alternate, 'https://not.example/1.mp4'],
          },
        ],
      });
      final calls = <String>[];
      final sample = Uint8List(256 * 1024);
      final view = ByteData.sublistView(sample);
      view.setUint32(0, 32);
      view.setUint32(4, 0x66747970);
      view.setUint32(36, 0x6d6f6f76);
      final client = MockClient((r) async {
        final url = r.url.toString();
        calls.add(url);
        expect(r.headers['range'], 'bytes=0-262143');
        if (url == _first) {
          await Future<void>.delayed(const Duration(milliseconds: 30));
        }
        if (url == alternate) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        return http.Response.bytes(
          url == incorrect ? Uint8List(sample.length) : sample,
          206,
          headers: {'content-range': 'bytes 0-262143/315000000'},
        );
      });
      view.setUint32(32, 65536);
      plan.observeHeader(
        Uint8List.sublistView(sample, 0, 4096),
        'bytes 0-4095/315000000',
      );
      expect((await plan.bestDelivery(client, {})).toString(), _first);
      expect(calls, isEmpty);
      view.setUint32(32, 5000000);
      plan.observeHeader(
        Uint8List.sublistView(sample, 0, 4096),
        'bytes 0-4095/315000000',
      );
      expect((await plan.bestDelivery(client, {})).toString(), alternate);
      expect((await plan.bestDelivery(client, {})).toString(), alternate);
      expect(calls, unorderedEquals([_first, incorrect, alternate]));
      expect((await plan.open(forDownload: true)).toString(), _first);
    },
  );

  test('single MP4 remains direct and deadline limits cache reuse', () async {
    final deadline = _now.millisecondsSinceEpoch ~/ 1000 + 80;
    final url = '$_first?deadline=$deadline';
    final plan = _parse({
      'durl': [
        {'url': url},
      ],
    });
    expect((await plan.open()).toString(), url);
    expect(plan.cacheUntil(_now), _now.add(const Duration(seconds: 50)));
    expect(
      _parse({
        'durl': [
          {
            'url': '$_first?deadline=1',
            'backup_url': [_second],
          },
        ],
      }).video.single.url.toString(),
      _second,
    );
    expect(
      () => _parse({
        'durl': [
          {'url': '$_first?deadline=1'},
        ],
      }),
      throwsFormatException,
    );
  });
  test(
    'split delivery uses one timeline with exactly one video and one audio track',
    () async {
      final source = _parse({
        'dash': {
          ..._dash,
          'video': [
            {
              ..._video,
              'baseUrl': 'https://not.example/track',
              'bandwidth': 90000,
            },
            {..._video, 'is_drm': true, 'bandwidth': 80000},
            _video,
          ],
        },
      });
      expect(source.urls.map((u) => u.toString()), [_first, _second]);
      expect(source.edl.split('!new_stream'), hasLength(2));
      expect(source.direct, isFalse);
      await expectLater(source.open(forDownload: true), throwsFormatException);
    },
  );
  test(
    'truncated, protected, duplicated or out-of-order segments are never advertised',
    () {
      for (final play in [
        {
          'dash': {..._dash, 'audio': []},
        },
        {
          'dash': {..._dash, 'duration': 33},
        },
        {
          'dash': {
            ..._dash,
            'audio': [
              {..._audio, 'is_drm': true},
            ],
          },
        },
        {'dash': _dash, 'durl': _parts},
        {'durl': _parts.reversed.toList()},
        {
          'durl': [
            _parts[0],
            {..._parts[1], 'url': _first},
          ],
        },
        {
          'durl': [
            _parts[0],
            {..._parts[1], 'length': 4000},
          ],
        },
        {
          'durl': [
            _parts[0],
            {..._parts[1], 'is_preview': true},
          ],
        },
        {
          'durl': [
            _parts[0],
            {..._parts[1], 'url': 'https://127.0.0.1/secret'},
          ],
        },
        {
          'durl': [_parts[0], null, _parts[1]],
        },
      ]) {
        expect(() => _parse(play), throwsFormatException);
      }
    },
  );
  test('native EDL quotes playlist metacharacters by byte count', () {
    const crafty = '$_first?q=1,2;!new_stream';
    final edl = _parse({
      'durl': [
        {..._parts.first, 'url': crafty},
        _parts.last,
      ],
    }).edl;
    expect(
      edl,
      '# mpv EDL v0\n%${utf8.encode(crafty).length}%$crafty,0,90.0\n%${utf8.encode(_second).length}%$_second,0,30.0\n',
    );
  });
  test('only stable references to distinct CIDs on one BV are accepted', () {
    expect(isCinemaPublicVideo('${_stable}123,456'), isTrue);
    for (final tail in [
      '0,2',
      '1,1',
      '1,2,3,4',
      '1,2&x=3',
      '1,',
      '1,a',
      '1%2C2',
    ]) {
      expect(isCinemaPublicVideo(_stable + tail), isFalse);
    }
  });
  test('checks every page, then opens only a private in-memory EDL', () async {
    final old = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = old);
    final ids = <String>[];
    final probes = <String>[];
    http.Response api(Object data) => http.Response.bytes(
      utf8.encode(jsonEncode({'code': 0, 'data': data})),
      200,
    );
    final service = CinemaPublicSeries(
      client: MockClient((r) async {
        final url = r.url;
        if (url.path.endsWith('/view')) {
          return api({
            'bvid': 'BV1234567890',
            'pages': [
              {'cid': 12, 'duration': 120},
              {'cid': 31, 'duration': 130},
            ],
          });
        }
        if (url.path.endsWith('/playurl')) {
          final id = url.queryParameters['cid']!;
          ids.add(id);
          return api({
            'format': 'mp4480',
            'timelength': id == '12' ? 120000 : 130000,
            'durl': [
              {'url': id == '12' ? _first : _second},
            ],
          });
        }
        expect(r.headers['Range'], 'bytes=0-4095');
        probes.add(url.toString());
        return http.Response.bytes([
          0,
          0,
          0,
          28,
          ...ascii.encode('ftypisom'),
        ], 206);
      }),
    );
    addTearDown(service.close);
    await expectLater(
      service.resolve('${_stable}12,999'),
      throwsFormatException,
    );
    expect(ids, isEmpty);
    final local = await service.resolve('${_stable}12,31');
    expect(ids, ['12', '31']);
    expect(probes, [_first, _second]);
    expect(local.host, '127.0.0.1');
    final client = HttpClient()..findProxy = ((_) => 'DIRECT');
    addTearDown(() => client.close(force: true));
    final wrong = await (await client.getUrl(
      local.replace(path: '/other.edl'),
    )).close();
    expect(wrong.statusCode, 404);
    await wrong.drain<void>();
    final result = await (await client.getUrl(local)).close();
    expect(result.statusCode, 200);
    expect(result.headers.value('cache-control'), 'no-store');
    final edl = await utf8.decoder.bind(result).join();
    expect(edl, contains('$_first,0,120.0\n'));
    expect(edl, contains('$_second,0,130.0\n'));
    await expectLater(
      service.resolve('${_stable}12,31', forDownload: true),
      throwsFormatException,
    );
    expect(ids, ['12', '31']);
  }, skip: !Platform.isMacOS);
}
