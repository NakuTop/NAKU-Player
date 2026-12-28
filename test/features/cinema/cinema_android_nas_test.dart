import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_android_nas.dart';
import 'package:kazumi/features/cinema/cinema_nas_media.dart';
import 'package:kazumi/services/platform/naku_device.dart';

class _Headers implements HttpHeaders {
  final values = <String, String>{};
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    values[name.toLowerCase()] = '$value';
  }

  @override
  String? value(String name) => values[name.toLowerCase()];
  @override
  set contentType(ContentType? value) {
    values['content-type'] = '$value';
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Response extends Stream<List<int>> implements HttpClientResponse {
  _Response(this.bytes, this.headers, {this.statusCode = 200});
  final List<int> bytes;
  @override
  final HttpHeaders headers;
  @override
  final int statusCode;
  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream.value(bytes).listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Request implements HttpClientRequest {
  _Request(this.url, this.transport);
  final Uri url;
  final _Client transport;
  final bytes = <int>[];
  @override
  final headers = _Headers();
  @override
  bool followRedirects = false;
  @override
  void add(List<int> data) => bytes.addAll(data);
  @override
  Future<HttpClientResponse> close() async {
    transport.requests.add(this);
    final responseHeaders = _Headers();
    Map<String, dynamic> result = {'code': 200, 'data': <String, dynamic>{}};
    if (url.path.endsWith('/byAlias')) {
      result['data'] = {'alias': 'example', 'relayDomain': 'cn21.ug.link'};
    } else if (url.path.endsWith('/create/qrCode')) {
      result['data'] = {
        'qrCode': 'private-poll-id',
        'url': 'https://example.ugnas.com/scan',
      };
    } else if (url.path.endsWith('/oauth/token')) {
      result['code'] = transport.qrCode;
      result['data'] = {
        'user': {
          'scanType': 'localScan',
          'linkParams': jsonEncode({
            'token': 'encrypted-token',
            'token_safe': true,
            'auth_type': transport.authType,
            'public_key': 'test-public-key',
            if (transport.wrongQRAccount) 'username': 'mallory',
          }),
        },
      };
    } else if (url.path.endsWith('/current/user')) {
      if (transport.currentUserErrors.isNotEmpty) {
        result['code'] = transport.currentUserErrors.removeAt(0);
      }
      result['data'] = {'username': 'alice', 'uid': 1000};
    } else if (url.path.endsWith('/machine/common')) {
      result['data'] = {
        'common': {
          'serial': url.host == '192.168.8.4'
              ? transport.lanSerial
              : 'TEST-NAS',
        },
      };
    } else if (url.path.endsWith('/verify/check')) {
      responseHeaders.set('X-Rsa-Token', 'test-public-key');
    } else if (url.path.endsWith('/verify/login')) {
      result['data'] = {
        'token': 'secret-token',
        'auth_type': transport.authType,
        'public_key': 'test-public-key',
        'sn': 'TEST-NAS',
        'nas_name': 'Test NAS',
      };
    } else if (url.path.endsWith('/priority_link')) {
      result['data'] = {
        'ipv4': ['192.168.8.4', '8.8.8.8'],
        'http_port': 9999,
      };
    } else if (url.path.endsWith('/verify/sn')) {
      if (transport.hintFailures > 0) {
        transport.hintFailures--;
        result['code'] = 500;
      }
      result['data'] = {
        'site_code': 'CN',
        'url': 'https://api-zh.ugnas.com',
        'sn': url.host == '192.168.8.4'
            ? transport.lanHint
            : transport.remoteHint,
      };
    } else if (url.path.endsWith('/web/info')) {
      result['data'] = {
        'transcodeable': [
          {'resolution': '1920x1080', 'name': '1080P'},
        ],
        'resolution': {'name': '1080P'},
        'audios': [
          {'id': 7, 'language': '中文', 'isDefault': 1},
        ],
        'subtitles': [
          {'id': 12, 'language': '简体中文', 'is_text': 1},
        ],
        'duration': 1500,
        'width': 1920,
        'height': 1080,
        ...transport.playbackOverrides,
      };
    } else if (url.path.endsWith('/getHomeShare')) {
      result['data'] = {'path': '/home/alice'};
    } else if (url.path.endsWith('/getDirFileList')) {
      final params = jsonDecode(utf8.decode(bytes)) as Map;
      final path = params['path'] as String;
      final isSync = path.endsWith('/${transport.account}/');
      final page = params['page'] as int;
      result['data'] = {
        'files': [
          if (!isSync)
            for (final name in ['NakuPlayer', 'sync-v1']) {'name': name},
          if (path.endsWith('/sync-v1/')) {'name': transport.account},
          if (isSync)
            for (final name
                in transport.files.keys.skip((page - 1) * 200).take(200))
              {'name': name},
        ],
      };
    } else if (url.path.endsWith('/fileUpload')) {
      final text = utf8.decode(bytes);
      String field(String name) => RegExp(
        'name="$name"\\r\\n\\r\\n([^\\r]+)',
      ).firstMatch(text)!.group(1)!;
      if (field('first_request') == 'false') {
        final start =
            text.indexOf('Content-Type: application/octet-stream\r\n\r\n') +
            'Content-Type: application/octet-stream\r\n\r\n'.length;
        transport.files[field('filename')] = text.substring(
          start,
          text.lastIndexOf('\r\n--'),
        );
      }
    } else if (url.path.endsWith('/downloadFile')) {
      final missingToken =
          transport.authType == 'header' &&
          (headers.value('X-Ugreen-Token') != 'rsa-decrypted-token' ||
              url.queryParameters.containsKey('token'));
      final code = missingToken
          ? 1010
          : transport.fileErrors.isEmpty
          ? null
          : transport.fileErrors.removeAt(0);
      if (code != null) {
        return _Response(
          utf8.encode(
            jsonEncode({
              'code': code,
              'msg': code == 1010 ? 'Token cannot be empty!' : 'request failed',
            }),
          ),
          responseHeaders,
        );
      }
      final bytes = utf8.encode(
        transport.files[url.queryParameters['paths']!.split('/').last]!,
      );
      if (transport.partialDownload) {
        responseHeaders.set(
          'Content-Range',
          'bytes 0-${bytes.length - 1}/${bytes.length + 2}',
        );
        return _Response(bytes, responseHeaders, statusCode: 206);
      }
      return _Response(bytes, responseHeaders);
    } else if (url.path.endsWith('/get_all')) {
      if (transport.expireOnce) {
        result['code'] = 9902;
        transport.expireOnce = false;
      }
      result['data'] = {
        'media_lib_arr': [
          {'id': 1},
        ],
      };
    }
    return _Response(utf8.encode(jsonEncode(result)), responseHeaders);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Client implements HttpClient {
  final requests = <_Request>[];
  final currentUserErrors = <int>[];
  final files = <String, String>{};
  final playbackOverrides = <String, dynamic>{};
  String account = "";
  String remoteHint = "pinned-device", lanHint = "wrong-device";
  bool expireOnce = false, wrongQRAccount = false;
  int qrCode = 81520;
  String authType = 'url';
  final fileErrors = <int>[];
  bool partialDownload = false;
  int hintFailures = 0;
  String lanSerial = 'TEST-NAS';
  @override
  set connectionTimeout(Duration? value) {}
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      _Request(url, this);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Client http;
  late CinemaAndroidNAS nas;
  String? saved;
  Completer<void>? blockRead;
  setUp(() {
    http = _Client();
    saved = null;
    nas = HttpOverrides.runZoned(
      () => CinemaAndroidNAS(),
      createHttpClient: (_) => http,
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('naku/secure'), (
          call,
        ) async {
          final a = call.arguments as Map? ?? {};
          switch (call.method) {
            case 'qrKey':
              return 'ephemeral-public-key';
            case 'qrDecrypt':
              return 'decrypted-token';
            case 'rsa':
              return 'rsa-${a['text']}';
            case 'seal':
              return base64Encode(utf8.encode('${a['text']}'));
            case 'open':
              return utf8.decode(base64Decode('${a['text']}'));
            case 'write':
              saved = a['value'];
              return null;
            case 'read':
              await blockRead?.future;
              return saved;
            case 'delete':
              saved = null;
              return null;
          }
          return null;
        });
  });
  Future<Map> login() async =>
      await nas.invoke('login', {
            'address': 'https://example.ug.link',
            'username': 'alice',
            'password': 'pass',
          })
          as Map;
  test('Mini account check is immediate under NAS queue pressure and closes at logout request', () async {
    final ns = (await login())['namespace'] as String;
    expect(nas.hasCastAccount(''), isFalse);
    expect(nas.hasCastAccount('${ns}other'), isFalse);
    final held = blockRead = Completer<void>();
    final reading = nas.invoke('savedLogin');
    await Future<void>.delayed(Duration.zero);
    expect(nas.hasCastAccount(ns), isTrue);
    final leaving = nas.invoke('logout');
    expect(nas.hasCastAccount(ns), isFalse);
    held.complete();
    await reading;
    await leaving;
    blockRead = null;
    expect(nas.hasCastAccount(ns), isFalse);
    await login();
    expect(nas.hasCastAccount(ns), isTrue);
  });
  test(
    'Windows NAS client uses shared protocol and native secure bridge',
    () async {
      expect(NakuDevice.hasNAS, isTrue);
      final session = await HttpOverrides.runZoned(
        () => CinemaNASClient().call('login', {
          'address': 'https://example.ug.link',
          'username': 'alice',
          'password': 'pass',
        }),
        createHttpClient: (_) => http,
      );
      expect(session['username'], 'alice');
      expect(session['namespace'], isNotEmpty);
      expect(jsonDecode(saved!)['username'], 'alice');
      expect(
        http.requests.any((r) => r.url.path.endsWith('/verify/login')),
        isTrue,
      );
    },
    skip: !Platform.isWindows,
  );
  test(
    'QR waiting scanned authorization persists verified session and restores without password',
    () async {
      final qr = await nas.invoke('qrCreate', {
        'address': 'https://example.ug.link',
      });
      expect(qr, {'url': 'https://example.ugnas.com/scan', 'region': 'CN'});
      final create = http.requests.firstWhere(
        (r) => r.url.path.endsWith('/create/qrCode'),
      );
      expect(jsonDecode(utf8.decode(create.bytes))['clientType'], 'Mac');
      expect(saved, isNull);
      expect(await nas.invoke('qrPoll'), {'state': 'waiting'});
      http.qrCode = 81308;
      expect(await nas.invoke('qrPoll'), {'state': 'scanned'});
      http.qrCode = 200;
      final session = await nas.invoke('qrPoll') as Map;
      expect(session['state'], 'authorized');
      expect(session.containsKey('token'), false);
      expect(jsonDecode(saved!)['token'], 'decrypted-token');
      expect(jsonDecode(saved!).containsKey('password'), false);
      await nas.invoke('logout');
      final restored = await nas.invoke('restore') as Map;
      expect(restored['namespace'], session['namespace']);
      expect(
        http.requests.any((r) => r.url.path.endsWith('/verify/login')),
        false,
      );
      await expectLater(
        nas.invoke('qrPoll'),
        throwsA(isA<PlatformException>()),
      );
    },
  );
  test(
    'QR creation and polling stay on NAS CN cloud even on an overseas client',
    () async {
      final result =
          await nas.invoke('qrCreate', {'address': 'https://example.ug.link'})
              as Map;
      expect(result['region'], 'CN');
      await nas.invoke('qrPoll');
      final cloud = http.requests
          .where(
            (r) =>
                r.url.path.endsWith('/create/qrCode') ||
                r.url.path.endsWith('/oauth/token'),
          )
          .toList();
      expect(cloud, hasLength(2));
      expect(cloud.every((r) => r.url.host == 'api-zh.ugnas.com'), true);
      expect(
        CinemaAndroidNAS.cloudOrigin({'site_code': 'CN'}),
        'https://api-zh.ugnas.com/api/',
      );
      expect(
        () => CinemaAndroidNAS.cloudOrigin({
          'url': 'https://api-zh.ugnas.com.evil.example',
        }),
        throwsA(isA<PlatformException>()),
      );
    },
  );
  test(
    'UGlink verifies target but desktop QR does not bind a routing hint',
    () async {
      final result =
          await nas.invoke('qrCreate', {'address': 'https://ug.link/example'})
              as Map;
      expect(result['url'], startsWith('https://'));
      final create = http.requests.firstWhere(
        (r) => r.url.path.endsWith('/create/qrCode'),
      );
      final body = jsonDecode(utf8.decode(create.bytes)) as Map;
      expect(body.containsKey('sn'), false);
      expect(body['qrType'], 'LOCAL_LOGIN');
      expect(http.requests.any((r) => r.url.path.endsWith('/byAlias')), true);
      expect(
        http.requests.any(
          (r) =>
              r.url.host == 'example.cn21.ug.link' &&
              r.url.path.endsWith('/verify/sn'),
        ),
        true,
      );
      expect(http.requests.any((r) => r.url.host == 'ug.link'), false);
    },
  );
  test(
    'QR rejects mismatched account without persisting and clears temporary key',
    () async {
      await nas.invoke('qrCreate', {'address': 'https://example.ug.link'});
      http.qrCode = 200;
      http.wrongQRAccount = true;
      await expectLater(
        nas.invoke('qrPoll'),
        throwsA(isA<PlatformException>()),
      );
      expect(saved, isNull);
      expect(await nas.invoke('currentSession'), isEmpty);
    },
  );
  test('cancel invalidates a queued QR poll before adoption', () async {
    await nas.invoke('qrCreate', {'address': 'https://example.ug.link'});
    http.qrCode = 200;
    final pending = nas.invoke('qrPoll');
    final assertion = expectLater(pending, throwsA(isA<PlatformException>()));
    await nas.invoke('qrCancel');
    await assertion;
    expect(saved, isNull);
    expect(await nas.invoke('currentSession'), isEmpty);
  });
  test('QR expiration and cancellation prevent further polling', () async {
    await nas.invoke('qrCreate', {'address': 'https://example.ug.link'});
    http.qrCode = 8058;
    expect(await nas.invoke('qrPoll'), {'state': 'expired'});
    await expectLater(nas.invoke('qrPoll'), throwsA(isA<PlatformException>()));
    await nas.invoke('qrCreate', {'address': 'https://example.ug.link'});
    await nas.invoke('qrCancel');
    await expectLater(nas.invoke('qrPoll'), throwsA(isA<PlatformException>()));
    expect(saved, isNull);
  });
  test(
    'login persists credentials only via secure store; page reentry makes no request',
    () async {
      final info = await login();
      expect(info['namespace'], hasLength(64));
      expect(info.containsKey('token'), false);
      expect(jsonDecode(saved!)['password'], 'pass');
      final count = http.requests.length;
      expect(await nas.invoke('currentSession'), info);
      expect(http.requests.length, count);
      final metadata = await nas.invoke('savedLogin') as Map;
      expect(metadata.keys, unorderedEquals(['address', 'username']));
      await nas.invoke('logout');
      expect(await nas.invoke('currentSession'), isEmpty);
      expect(saved, isNotNull);
      await nas.invoke('restore');
      expect(
        (await nas.invoke('currentSession') as Map)['namespace'],
        info['namespace'],
      );
      await nas.invoke('forget');
      expect(saved, isNull);
    },
  );
  test(
    'account mismatch refuses a media reference before sending request',
    () async {
      await login();
      final count = http.requests.length;
      await expectLater(
        nas.invoke('ensure', {'namespace': 'b' * 64}),
        throwsA(isA<PlatformException>()),
      );
      expect(http.requests.length, count);
    },
  );
  test(
    'rotated routing hint recovers LAN automatically without clearing saved login',
    () async {
      final info = await login();
      final args = {'namespace': info['namespace'], 'force': true};
      await nas.invoke('autoConnect', args);
      expect((await nas.invoke('connectionInfo') as Map)['mode'], 'remote');
      http.remoteHint = 'fresh-device';
      http.lanHint = 'fresh-device';
      final result = await nas.invoke('autoConnect', args) as Map;
      expect(result['changed'], true);
      expect(result['currentAddress'], 'http://192.168.8.4:9999');
      final current = await nas.invoke('connectionInfo') as Map;
      expect(current['mode'], 'local');
      expect(current['autoRouteStatus'], contains('局域网直连'));
      expect(jsonDecode(saved!)['routes']['hint'], 'fresh-device');
      expect(
        (await nas.invoke('currentSession') as Map)['namespace'],
        info['namespace'],
      );
    },
  );
  test(
    'temporary routing hint read failure retains working remote login',
    () async {
      final info = await login();
      final args = {'namespace': info['namespace'], 'force': true};
      await nas.invoke('autoConnect', args);
      http.hintFailures = 1;
      final result = await nas.invoke('autoConnect', args) as Map;
      expect(result['changed'], false);
      expect(
        (await nas.invoke('currentSession') as Map)['namespace'],
        info['namespace'],
      );
      expect(jsonDecode(saved!)['routes']['hint'], 'pinned-device');
    },
  );
  test(
    'matching public hint still requires matching authenticated hardware identity',
    () async {
      final info = await login();
      http.lanHint = http.remoteHint;
      http.lanSerial = 'OTHER-NAS';
      await expectLater(
        nas.invoke('autoConnect', {
          'namespace': info['namespace'],
          'force': true,
        }),
        throwsA(isA<PlatformException>()),
      );
      expect((await nas.invoke('connectionInfo') as Map)['mode'], 'remote');
      expect(
        (await nas.invoke('currentSession') as Map)['namespace'],
        info['namespace'],
      );
    },
  );
  test('wrong LAN identity never receives session credentials', () async {
    final info = await login();
    final result =
        await nas.invoke('autoConnect', {
              'namespace': info['namespace'],
              'force': true,
            })
            as Map;
    expect(result['changed'], false);
    final local = http.requests
        .where((r) => r.url.host == '192.168.8.4')
        .toList();
    expect(local, isNotEmpty);
    for (final request in local) {
      expect(request.url.path, '/ugreen/v1/verify/sn');
      expect(request.url.query, '');
      expect(request.headers.value('x-ugreen-token'), isNull);
      expect(request.bytes, isEmpty);
    }
    expect(http.requests.any((r) => r.url.host == '8.8.8.8'), false);
  });
  test(
    'expired session renews once with the saved account and retries catalogue',
    () async {
      final info = await login();
      http.expireOnce = true;
      final libraries = await nas.invoke('libraries') as Map;
      expect(libraries['media_lib_arr'], isNotEmpty);
      expect(
        http.requests.where((r) => r.url.path.endsWith('/verify/login')).length,
        2,
      );
      expect(
        (await nas.invoke('currentSession') as Map)['namespace'],
        info['namespace'],
      );
    },
  );

  test(
    'NAS playback options preserve real track IDs and clean up the probe task',
    () async {
      final info = await login();
      final options =
          await nas.invoke('playbackOptions', {
                'namespace': info['namespace'],
                'id': 1,
                'library': 2,
                'path': '/Movies/example.mkv',
              })
              as Map;
      expect((options['audios'] as List).first['id'], 7);
      expect((options['subtitles'] as List).last['id'], 12);
      expect((options['subtitles'] as List).first['id'], -1);
      expect(options['durationMs'], 1500);
      final opened = http.requests.singleWhere(
        (r) => r.url.path.endsWith('/web/info'),
      );
      final closed = http.requests.singleWhere(
        (r) => r.url.path.endsWith('/web/close'),
      );
      expect(
        jsonDecode(utf8.decode(opened.bytes))['task_id'],
        jsonDecode(utf8.decode(closed.bytes))['task_id'],
      );
    },
  );

  test(
    'empty NAS tiers retain original playback and reject a transcode start cleanly',
    () async {
      final info = await login();
      http.playbackOverrides['transcodeable'] = [];
      final args = {
        'namespace': info['namespace'],
        'id': 1,
        'library': 2,
        'path': '/Movies/a.mkv',
      };
      final options = await nas.invoke('playbackOptions', args) as Map;
      expect(options['profiles'], isEmpty);
      await expectLater(
        nas.invoke('startPlayback', args),
        throwsA(isA<PlatformException>()),
      );
      expect(
        http.requests.where((r) => r.url.path.endsWith('/web/play')),
        isEmpty,
      );
      expect(
        http.requests.where((r) => r.url.path.endsWith('/web/close')),
        hasLength(2),
      );
    },
  );

  test(
    'malformed and duplicate audio IDs cannot create unusable track menus',
    () async {
      final info = await login();
      http.playbackOverrides['audios'] = [
        {'id': '7', 'language': '中文', 'isDefault': '1'},
        {'id': 7, 'title': '重复'},
        {'id': 'invalid'},
        {'title': '无编号'},
        {'id': 8, 'title': '', 'language': 'English'},
      ];
      final options =
          await nas.invoke('playbackOptions', {
                'namespace': info['namespace'],
                'id': 1,
                'library': 2,
                'path': '/Movies/a.mkv',
              })
              as Map;
      final audios = options['audios'] as List;
      expect(audios.map((v) => v['id']), [7, 8]);
      expect(audios.first['isDefault'], true);
      expect(audios.last['label'], 'English');
    },
  );

  test(
    'NAS sync uploads immutable two-phase revisions with readback and pulls latest writer',
    () async {
      final info = await login();
      http.account = info['namespace'] as String;
      final args = {
        'namespace': info['namespace'],
        'device': '11111111-1111-1111-1111-111111111111',
        'sequence': 1,
        'document': '{"version":1,"hello":"世界"}',
      };
      await nas.invoke('syncPush', args);
      expect(http.files.length, 1);
      final uploads = http.requests
          .where((r) => r.url.path.endsWith('/fileUpload'))
          .length;
      expect(uploads, 2);
      await nas.invoke('syncPush', args);
      expect(
        http.requests.where((r) => r.url.path.endsWith('/fileUpload')).length,
        uploads,
      );
      await expectLater(
        nas.invoke('syncPush', {...args, 'document': 'conflict'}),
        throwsA(isA<PlatformException>()),
      );
      final pulled =
          await nas.invoke('syncPull', {'namespace': info['namespace']}) as Map;
      expect(pulled['documents'], [args['document']]);
    },
  );

  const revision = '11111111-1111-1111-1111-111111111111-000000000001.json';

  test(
    'checking immutable snapshot boundaries is cheap and sees a new page',
    () async {
      http.account = (await login())['namespace'] as String;
      void fill(int first, int end) {
        for (var i = first; i <= end; i++) {
          http.files[revision.replaceFirst(
                '000000000001.json',
                '${i.toString().padLeft(12, '0')}.json',
              )] =
              '{"version":1}';
        }
      }

      fill(1, 1000);
      final first =
          await nas.invoke('syncPull', {'namespace': http.account}) as Map;
      final args = {'namespace': http.account, 'revision': first['revision']};
      http.requests.clear();
      expect((await nas.invoke('syncPull', args))['notModified'], true);
      expect(
        http.requests.where((r) => r.url.path.endsWith('/getDirFileList')),
        hasLength(3),
      );
      fill(1001, 1001);
      expect(
        (await nas.invoke('syncPull', args))['revision'],
        isNot(first['revision']),
      );
    },
  );

  test(
    'QR header session reads back and pulls without exposing its token in the URL',
    () async {
      http.authType = 'header';
      http.qrCode = 200;
      await nas.invoke('qrCreate', {'address': 'https://example.ug.link'});
      final session = await nas.invoke('qrPoll') as Map;
      http.account = session['namespace'] as String;
      const document =
          '{"format":"NAKU-Account-Sync","version":1,"entries":{}}';
      await nas.invoke('syncPush', {
        'namespace': http.account,
        'device': revision.substring(0, 36),
        'sequence': 1,
        'document': document,
      });
      final result = await nas.invoke('syncPull', {'namespace': http.account});
      expect(result['documents'], [document]);
      final reads = http.requests.where(
        (r) => r.url.path.endsWith('/downloadFile'),
      );
      expect(reads, hasLength(2));
      for (final read in reads) {
        expect(read.headers.value('X-Ugreen-Token'), 'rsa-decrypted-token');
        expect(read.url.queryParameters.containsKey('token'), isFalse);
      }
    },
  );

  test(
    'HTTP 200 UGOS expiry during upload readback restores and verifies the same immutable revision',
    () async {
      http.account = (await login())['namespace'] as String;
      http.fileErrors.add(1010);
      const document = '{"version":1,"entries":{}}';
      await nas.invoke('syncPush', {
        'namespace': http.account,
        'device': revision.substring(0, 36),
        'sequence': 1,
        'document': document,
      });
      expect(
        http.requests.where((r) => r.url.path.endsWith('/verify/login')),
        hasLength(2),
      );
      expect(
        http.requests.where((r) => r.url.path.endsWith('/fileUpload')),
        hasLength(2),
      );
      expect(http.files, {revision: document});
      final read = http.requests.lastWhere(
        (r) => r.url.path.endsWith('/downloadFile'),
      );
      expect(read.url.queryParameters['token'], 'secret-token');
    },
  );

  test(
    'UGOS denial remains a permission failure and never becomes a snapshot',
    () async {
      http.account = (await login())['namespace'] as String;
      http.files[revision] = '{"version":1}';
      http.fileErrors.add(403);
      await expectLater(
        nas.invoke('syncPull', {'namespace': http.account}),
        throwsA(
          isA<PlatformException>().having(
            (e) => e.code,
            'code',
            'nas_forbidden',
          ),
        ),
      );
      expect(
        http.requests.where((r) => r.url.path.endsWith('/verify/login')),
        hasLength(1),
      );
    },
  );

  test(
    'file 403 on an expired session retries the original sync once',
    () async {
      http.account = (await login())['namespace'] as String;
      http.files[revision] = '{"version":1}';
      http.fileErrors.add(403);
      http.currentUserErrors.add(9902);
      final result = await nas.invoke('syncPull', {'namespace': http.account});
      expect(result['documents'], [http.files[revision]]);
      expect(
        http.requests.where((r) => r.url.path.endsWith('/verify/login')),
        hasLength(2),
      );
    },
  );

  test(
    'partial snapshot is rejected even if the returned prefix is valid JSON',
    () async {
      http.account = (await login())['namespace'] as String;
      http.files[revision] = '{"version":1}';
      http.partialDownload = true;
      await expectLater(
        nas.invoke('syncPull', {'namespace': http.account}),
        throwsA(
          isA<PlatformException>().having(
            (e) => e.message,
            'message',
            contains('不完整'),
          ),
        ),
      );
    },
  );

  test(
    'reject cleartext remote origins and ambiguous private addresses',
    () async {
      await expectLater(
        nas.invoke('login', {
          'address': 'http://public.example',
          'username': 'alice',
          'password': 'pass',
        }),
        throwsA(isA<PlatformException>()),
      );
      expect(http.requests, isEmpty);
      for (final ip in [
        '127.0.0.1',
        '169.254.1.1',
        '192.168.01.1',
        '172.32.0.1',
        '8.8.8.8',
      ]) {
        expect(CinemaAndroidNAS.privateIPv4(ip), false);
      }
      for (final ip in ['10.1.2.3', '192.168.1.1', '172.16.0.1']) {
        expect(CinemaAndroidNAS.privateIPv4(ip), true);
      }
    },
  );
}
