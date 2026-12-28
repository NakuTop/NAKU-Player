import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_cloud_index.dart';
import 'package:kazumi/features/cinema/cinema_models.dart';
import 'package:kazumi/features/cinema/cinema_original_search.dart';
import 'package:kazumi/features/cinema/cinema_pan_search.dart';
import 'package:kazumi/services/network/macos_system_proxy.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  final worker = Platform.environment['NAKU_TEST_PANSEARCH'];
  final proxy = Uri.tryParse(
    Platform.environment['NAKU_TEST_HTTPS_PROXY'] ?? '',
  );
  if (proxy != null && proxy.hasPort) {
    MacOSSystemProxy.setConfiguration({
      'HTTPSEnable': 1,
      'HTTPSProxy': proxy.host,
      'HTTPSPort': proxy.port,
    });
  }
  for (final m in [
    ('峡湾', 'Fjord', '2026'),
    ('盗梦空间', 'Inception', '2010'),
    ('千与千寻', 'Spirited Away', '2001'),
    ('恋恋风尘', 'Dust in the Wind', '1986'),
    ('海上钢琴师', 'The Legend of 1900', '1998'),
  ]) {
    test('read-only PanSou discovery ${m.$1}', () async {
      final clock = Stopwatch()..start();
      final index = CinemaCloudIndex(
        const CinemaCloudConfig(bundled: true),
        CinemaPanSearch(binary: worker),
      );
      final search = CinemaOriginalSearch(
        cloudIndex: index,
        identity: (_) async => [],
        get: (_) async => null,
      );
      final lookup = search.findForPlayback(
        CinemaTitle(
          id: 'test',
          sourceId: 'test',
          title: m.$1,
          aliases: m.$2,
          year: m.$3,
          category: '电影',
        ),
        '正片',
        includeArchive: true,
      );
      await lookup.finished;
      while (lookup.cloudBusy) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      final files = lookup.cloudShares.expand((s) => s.files);
      stdout.writeln(
        'SEARCH ${m.$1} names=${lookup.work?.names} ms=${clock.elapsedMilliseconds} shares=${lookup.cloudShares.length} files=${files.map((f) => "${f.size} ${f.width}x${f.height}").toList()} issues=${lookup.cloudErrors}',
      );
      expect(
        lookup.cloudFiles,
        isEmpty,
        reason: 'No user authorization supplied',
      );
      expect(lookup.cloudErrors.contains('PanSou'), isFalse);
    }, skip: worker == null);
  }
}
