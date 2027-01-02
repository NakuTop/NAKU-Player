import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_original_match.dart';
import 'package:kazumi/features/cinema/mini/mini_recent_files.dart';

void main() {
  var now = DateTime.utc(2026, 1, 1);
  final recent = MiniRecentFiles(clock: () => now);
  OriginalWork work({
    String name = '片名',
    String year = '2001',
    String id = 'tt1234567',
    int? season,
    int? episode,
  }) => OriginalWork(
    names: [name, 'Movie'],
    years: {year},
    imdbId: id,
    season: season,
    episode: episode,
  );
  OriginalEdition file(String ticket, {bool verified = true}) =>
      OriginalEdition.fromOnline(
        '原画',
        OriginalOnline(
          OriginalTransport.cloud,
          Uri.parse('mini-media:film'),
          miniVerified: verified,
          miniTicket: ticket,
        ),
        size: 8000000000,
      );
  setUp(recent.clear);
  test('recent Blu-rays cannot bury the only UHD grant before the limit', () {
    final uhd = file('uhd');
    recent.remember(work(), uhd);
    for (var i = 0; i < 4; i++) {
      recent.remember(
        work(),
        OriginalEdition.fromOnline(
          '蓝光 1080p',
          OriginalOnline(
            OriginalTransport.cloud,
            Uri.parse('mini-media:disc-$i'),
            miniVerified: true,
            miniBluRay1080: true,
            miniResolution: '1920×1080',
            miniTicket: 'disc-$i',
          ),
          size: 2000000000,
        ),
      );
    }
    final rows = recent.recall(work());
    expect(rows.map((r) => r.online?.miniTicket), ['uhd', 'disc-3', 'disc-2']);
    recent.discard('uhd');
    expect(recent.recall(work()).first.bluRay1080, true);
  });

  test(
    'sparse poster can reopen a feature but never bridge conflicting IDs',
    () {
      final f = file('a');
      final sparse = OriginalWork(names: ['片名。'], years: {'2001'});
      recent.remember(work(), f);
      expect(recent.recall(sparse), [f]);
      expect(
        recent.recall(OriginalWork(names: ['Movie'], years: {'2001'})),
        isEmpty,
      );
      recent.remember(work(id: 'tt9999999'), file('b'));
      expect(recent.recall(sparse), isEmpty);
      expect(recent.recall(work()), [f]);
    },
  );

  test('only verified hits and opened files bridge a short outage', () {
    final f = file('a', verified: false);
    recent.remember(work(), f);
    expect(recent.recall(work()), isEmpty);
    recent.remember(work(), f, played: true);
    now = now.add(const Duration(minutes: 9));
    expect(recent.recall(work(name: '片名。')), [f]);
    now = now.add(const Duration(minutes: 1));
    expect(recent.recall(work()), isEmpty);
  });
  test('no cross-title, remake or adjacent episode leakage', () {
    final f = file('a');
    recent.remember(work(), f);
    expect(recent.recall(work(year: '2003')), isEmpty);
    expect(recent.recall(work(id: 'tt9999999')), isEmpty);
    expect(recent.recall(work(season: 1, episode: 1)), isEmpty);
    recent.remember(work(season: 1, episode: 1), f);
    expect(recent.recall(work(season: 1, episode: 2)), isEmpty);
    expect(recent.recall(work(season: 2, episode: 1)), isEmpty);
    expect(recent.recall(work(season: 1, episode: 1)), [f]);
  });
  test('renewals replace the old ticket; rejected and logged out are gone', () {
    final b = file('b');
    recent.remember(work(), file('a'));
    recent.remember(work(), b);
    recent.discard('a');
    expect(recent.recall(work()), [b]);
    recent.discard('b');
    expect(recent.recall(work()), isEmpty);
    recent.remember(work(), b);
    recent.clear();
    expect(recent.recall(work()), isEmpty);
  });
}
