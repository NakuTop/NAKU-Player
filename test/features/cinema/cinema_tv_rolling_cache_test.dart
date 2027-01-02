import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_media_cache.dart';
import 'package:kazumi/services/platform/naku_device.dart';
import 'package:kazumi/services/storage/cinema_disk_cache_files.dart';

class _BlockedInventory extends CinemaDiskCacheFiles {
  bool blocked = false;
  final entered = Completer<void>();
  final release = Completer<void>();

  @override
  Future<List<CinemaCacheFile>> entries() async {
    if (blocked) {
      if (!entered.isCompleted) entered.complete();
      await release.future;
    }
    return [];
  }
}

void main() {
  test(
    'TV completes chunked playback while directory maintenance is blocked',
    () async {
      final wasTV = NakuDevice.isTV;
      NakuDevice.isTV = true;
      final folder = await Directory.systemTemp.createTemp('naku-tv-busy-');
      final inventory = _BlockedInventory();
      final cache = CinemaMediaCache(directory: folder, diskFiles: inventory);
      final origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final http = HttpClient();
      origin.listen((request) async {
        final out = request.response;
        if (request.uri.path.endsWith('.m3u8')) {
          out.write('#EXTM3U\n#EXTINF:10,\nstart.ts\n#EXT-X-ENDLIST\n');
        } else {
          out.headers.chunkedTransferEncoding = true;
          out.add(Uint8List(1024));
          await out.flush();
          out.add(Uint8List(8192));
        }
        await out.close();
      });
      try {
        final opened = (await cache.open(
          'http://127.0.0.1:${origin.port}/vod.m3u8',
          {},
          backgroundPrefetchAllowed: false,
        ))!;
        final index = await (await http.getUrl(Uri.parse(opened.url))).close();
        final line = (await index.transform(utf8.decoder).join())
            .split('\n')
            .firstWhere((s) => s.startsWith('http'));
        inventory.blocked = true;
        final sweep = cache.refreshTotals();
        await inventory.entered.future.timeout(const Duration(seconds: 2));
        final req = await http.getUrl(Uri.parse(line));
        final res = await req.close().timeout(const Duration(seconds: 2));
        final size = await res
            .fold<int>(0, (n, chunk) => n + chunk.length)
            .timeout(const Duration(seconds: 2));
        expect(size, 9216);
        expect(res.headers.value('X-Naku-Origin'), 'fresh');
        expect(cache.bytesUsed, 0);
        inventory.release.complete();
        await sweep;
        await cache.refreshTotals();
        expect(cache.bytesUsed, 9216);
        final replay = await (await http.getUrl(Uri.parse(line))).close();
        expect(replay.headers.value('X-Naku-Origin'), isNull);
        await replay.drain<void>();
      } finally {
        if (!inventory.release.isCompleted) inventory.release.complete();
        http.close(force: true);
        await cache.shutdown();
        cache.dispose();
        await origin.close(force: true);
        await folder.delete(recursive: true);
        NakuDevice.isTV = wasTV;
      }
    },
  );

  test(
    'TV rolls the default 2 GiB cache early and retains rewindable ranges',
    () async {
      final wasTV = NakuDevice.isTV;
      NakuDevice.isTV = true;
      final folder = await Directory.systemTemp.createTemp('naku-tv-window-');
      final cache = CinemaMediaCache(directory: folder);
      final origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final http = HttpClient();
      final reads = <String, int>{};
      const mb = 1 << 20;
      origin.listen((request) async {
        final path = request.uri.path;
        reads.update(path, (n) => n + 1, ifAbsent: () => 1);
        final out = request.response;
        if (path.endsWith('m3u8')) {
          out.headers.contentType = ContentType(
            'application',
            'vnd.apple.mpegurl',
          );
          out.write('#EXTM3U\n#EXT-X-TARGETDURATION:10\n');
          for (int i = 0; i < 30; i++) {
            out.write('#EXTINF:10,\n$i.ts\n');
          }
          out.write('#EXT-X-ENDLIST\n');
        } else {
          final bytes = Uint8List(mb)
            ..[0] = int.parse(path.substring(1).split('.').first);
          out.add(bytes);
        }
        await out.close();
      });
      try {
        // Sparse files exercise the real byte thresholds without writing 2 GiB.
        for (var i = 0; i < 62; i++) {
          final f = File('${folder.path}/old$i.bin');
          final handle = await f.open(mode: FileMode.write);
          await handle.truncate((32 * mb) - (i == 0 ? 2 * mb : 0));
          await handle.close();
        }
        final opened = (await cache.open(
          'http://127.0.0.1:${origin.port}/index.m3u8',
          {},
          backgroundPrefetchAllowed: false,
          titleKey: 'fixture',
        ))!;
        final playlist = await (await (await http.getUrl(
          Uri.parse(opened.url),
        )).close()).transform(utf8.decoder).join();
        final urls = playlist
            .split('\n')
            .where((s) => s.startsWith('http'))
            .map(Uri.parse)
            .toList();
        Future<void> get(int i, {bool ranged = false}) async {
          final req = await http.getUrl(urls[i]);
          if (ranged) req.headers.set('Range', 'bytes=0-127');
          final res = await req.close();
          expect(res.statusCode, ranged ? 206 : 200);
          final bytes = await res.expand((chunk) => chunk).toList();
          expect(bytes.length, ranged ? 128 : mb);
          expect(bytes.first, i);
        }

        await get(0);
        // Force a genuine LRU conflict. The rewind segment should survive
        // even if its access time predates every unrelated entry.
        for (var i = 0; i < 200 && cache.totalCacheBytes < 1983 * mb; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        final first = folder.listSync().whereType<File>().singleWhere(
          (f) => f.path.endsWith('.bin') && f.lengthSync() == mb,
        );
        final oldest = DateTime.utc(2001);
        await first.setLastModified(oldest);
        await first.setLastAccessed(oldest);
        opened.session.update(const Duration(seconds: 28), buffering: false);
        await get(1);
        // At exactly 1984 MiB the old implementation did not evict anything.
        for (var i = 0; i < 300 && cache.totalCacheBytes > 1856 * mb; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        // Evict whole files. A 30 MiB entry can force one extra 32 MiB eviction.
        expect(cache.totalCacheBytes, inInclusiveRange(1825 * mb, 1856 * mb));
        await get(0, ranged: true);
        await get(1, ranged: true);
        expect(reads['/0.ts'], 1);
        expect(reads['/1.ts'], 1);
        opened.session.update(const Duration(seconds: 210), buffering: false);
        await get(21);
        await get(21, ranged: true);
        expect(reads['/21.ts'], 1);
        expect(cache.hits, 3);
      } finally {
        http.close(force: true);
        await cache.shutdown();
        cache.dispose();
        await origin.close(force: true);
        await folder.delete(recursive: true);
        NakuDevice.isTV = wasTV;
      }
    },
  );
}
