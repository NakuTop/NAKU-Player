import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/mini/mini_wire.dart';
import 'package:kazumi/features/cinema/mini/mini_media_grants.dart';
import 'package:kazumi/features/cinema/mini/mini_supply.dart';
import 'package:kazumi/features/cinema/cinema_tv_background_policy.dart';

void main() {
  final local = Uri.parse('http://127.0.0.1:4242/${miniId()}/video.mkv');
  final host = Uri.parse('http://192.168.1.31:4222/media/${miniId()}/source');
  final auth = MiniAuth(miniId(), 'fixture', miniId());
  final epoch = miniId();
  int requests = 0, delivered = 0;
  MiniMediaGrants bind(Uri target) => MiniMediaGrants(
    local: local,
    remote: target,
    auth: auth,
    epoch: epoch,
    length: 40000000000,
    onStart: () => ++requests,
    onProgress: (_, count, done, status) {
      delivered += count;
    },
  );

  test('direct range, progress and cancellation belong to a single lease', () {
    final owner = bind(host);
    const range = 'bytes=125829120-';
    final result = owner.authorize(range)!;
    expect(
      result.keys,
      unorderedEquals(['id', 'url', 'tv', 'proof', 'length']),
    );
    expect(result['length'], 40000000000);
    expect(owner.authorize('bytes=40000000000-'), isNull);
    expect(owner.authorize('bytes=9-2'), isNull);
    final proof = result['proof'] as String;
    final row = auth.read(host.path, proof);
    expect(row['epoch'], epoch);
    expect(row['method'], 'GET');
    expect(row['range'], range);
    expect(() => auth.read(host.path, proof), throwsFormatException);
    owner.record(result['id'], 512, true, 206);
    owner.record(result['id'], 512, true, 206);
    final preempted = owner.authorize('bytes=10-40')!;
    owner.close();
    owner.record(preempted['id'], 9, false, 206);
    expect(delivered, 512);
    expect(owner.authorize(range), isNull);
  });

  test(
    'only exact private Mini file endpoints can get single-range grants',
    () {
      for (final uri in [
        host.replace(host: 'example.org'),
        host.replace(host: '127.0.0.1'),
        host.replace(query: 'other'),
        host.replace(path: '/mini/check'),
        host.replace(userInfo: 'other'),
        host.replace(fragment: 'unexpected'),
      ]) {
        expect(bind(uri).authorize(''), isNull);
      }
      final owner = bind(host);
      for (final invalid in [
        null,
        'bytes=12-22,1-4',
        'bytes=-3',
        'x',
        'bytes=1-\n',
      ]) {
        expect(owner.authorize(invalid), isNull);
      }
      for (var i = 0; i < 12; i++) {
        expect(owner.authorize('bytes=1-'), isNotNull);
      }
      expect(owner.authorize(''), isNull);
      owner.close();
    },
  );

  test('server reserve and TV decoder queue are reported separately', () {
    expect(miniSupplyLabel(0, 'inactive'), isNull);
    expect(miniSupplyLabel(7 << 20, 'filling'), '7 MiB · 预读中');
    expect(miniSupplyLabel(6 << 20, 'disk-floor'), contains('磁盘'));
    String? wait(int ahead, int age, bool pending) => miniWaitReason(
      ahead: ahead,
      originIdle: 3500,
      pending: 1,
      reading: pending,
      localIdle: 5000,
      sampleAge: age,
      state: 'filling',
    );
    expect(wait(5 << 20, 300, true), contains('局域网'));
    expect(wait(0, 300, true), contains('片源'));
    expect(wait(5 << 20, 6000, true), isNull);
    expect(wait(0, 200, false), isNull);
  });

  test('lightweight work yields on seek, pause or pressure', () {
    final light = CinemaTVBackgroundPolicy.lightweight(),
        media = CinemaTVBackgroundPolicy();
    bool sample(
      CinemaTVBackgroundPolicy p,
      int second, {
      bool paused = false,
      bool busy = false,
    }) => p.update(
      now: Duration(seconds: second),
      position: Duration(seconds: second),
      bufferedUntil: Duration(seconds: second + 9),
      ready: true,
      playing: !paused,
      buffering: busy,
      foreground: true,
      interacting: false,
    );
    for (final i in [0, 1, 2, 3, 4, 5]) {
      sample(light, i);
      expect(sample(media, i), isFalse);
    }
    expect(light.allowed, isTrue);
    expect(sample(light, 6, paused: true), isFalse);
    expect(sample(light, 8, busy: true), isFalse);
  });
}
