import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_cloud_origin.dart';
import 'package:kazumi/features/cinema/cinema_cloud_match.dart';
import 'package:kazumi/features/cinema/cinema_cloud_index.dart';
import 'package:kazumi/features/cinema/cinema_cloud_quark.dart';
import 'package:kazumi/features/cinema/cinema_models.dart';
import 'package:kazumi/features/cinema/cinema_nas_media.dart'
    show cinemaNASSource;
import 'package:kazumi/features/cinema/cinema_original_engine.dart';
import 'package:kazumi/features/cinema/cinema_original_match.dart';
import 'package:kazumi/features/cinema/cinema_original_search.dart';
import 'package:kazumi/features/cinema/cinema_quark_supplement.dart';

const work = CinemaTitle(
  id: '1020345',
  doubanId: '1020345',
  sourceId: 'douban-discovery',
  title: '海湾 第二季',
  aliases: 'Seaside Season 2 / 海湾 第三季 / https://private.local/a',
  year: '1984',
  category: '电视剧',
);
OriginalEdition file({
  bool supplemental = true,
  bool segmented = true,
  bool uncertain = false,
  int bytes = 400000000,
  int? dv,
  String size = '960×540',
}) {
  final uri = Uri.https('example.invalid', '/object');
  return OriginalEdition.fromOnline(
    'episode.mp4',
    OriginalOnline(
      OriginalTransport.cloud,
      uri,
      cloud: CloudMedia(
        uri,
        CinemaQuarkDrive.service,
        bytes,
        (_) => throw StateError('no network'),
        segmented: segmented,
        manualOnly: uncertain,
        verifiedSize: size,
        dvProfile: dv,
        supplemental: supplemental,
      ),
    ),
    size: bytes,
  );
}

void main() {
  test(
    'an explicit alternate season spelling recovers the bare series and the right pack',
    () {
      const card = CinemaTitle(
        id: "123",
        sourceId: "douban-discovery",
        year: "1984",
        category: "电视剧",
        title: '海湾2',
        aliases: '海の家2 / 海湾 第二季 / 海湾 第三季',
      );
      final w = cinemaQuarkSupplementWork(card, episodeLabel: '第4集')!;
      expect((w.season, w.episode), (2, 4));
      expect(cinemaQuarkSupplementWork(card, episodeLabel: 'S01E04'), isNull);
      final queries = cloudQueryNames(w, supplemental: true);
      expect(queries.first, '海湾2');
      expect(queries, containsAll(['海湾', '海湾第二季', '海湾 S02']));
      expect(queries.join(), isNot(contains('S01')));
      expect(
        CloudShare.parse(w, {
          'url': 'https://pan.quark.cn/s/show-pack',
          'note': '【标题】：海湾 2季全 1080P 日语中字',
        }, supplemental: true),
        isNotNull,
      );
      expect(
        cinemaQuarkSupplementWork(card.copyWith(aliases: '海湾 第三季'))!.season,
        1,
      );
    },
  );

  test(
    'supplemental searches keep the original script and try the series without changing file identity',
    () {
      final w = OriginalWork(
        names: ['海湾：初雪', '雪の浜', 'The Cove'],
        years: {'1971'},
      );
      final q = cloudQueryNames(w, supplemental: true);
      expect(q.take(3), ['海湾:初雪', '雪の浜', 'The Cove']);
      final again = cloudRetryNames(w, q, supplemental: true);
      // Two-character fragments are too broad to send to the directory.
      expect(again.first, '雪の浜');
      expect(q.join(), isNot(matches(RegExp('1080p|4K|2160p'))));
      final special = OriginalWork(names: ['南海小镇 第五季 特别篇 小路'], years: {'1971'});
      expect(
        cloudRetryNames(
          special,
          cloudQueryNames(special, supplemental: true),
          supplemental: true,
        ).first,
        '南海小镇',
      );
      expect(special.keys, isNot(contains('南海小镇')));
      CloudShare? hint(String s) => CloudShare.parse(special, {
        'url': 'https://pan.quark.cn/s/old-pack',
        'note': s,
      }, supplemental: true);
      expect(hint('南海小镇 1-7季'), isNotNull);
      expect(hint('南海小镇(7季全+电影)'), isNotNull);
      expect(hint('南海小镇 1-4季'), isNull);
      expect(hint('南海小镇 第五季 特别篇 小路'), isNotNull);
      expect(hint('南海小镇 第五季 特别篇 别处'), isNull);
      expect(hint('东南海小镇 1-7季'), isNull);
      bool playable(String name) => CinemaCloudIndex.matches(
        special,
        '南海小镇 1-7季/$name.mp4',
        supplemental: true,
      );
      expect(playable('南海小镇 第五季 特别篇 小路 1971 720p'), isTrue);
      expect(playable('南海小镇 第五季 特别篇 小路 2011 720p'), isFalse);
      expect(playable('南海小镇 第五季 第1集'), isFalse);
      expect(playable('01'), isFalse);
    },
  );

  test('walk declared RealMedia objects to retrieve the time line', () {
    final header = ByteData(68)
      ..setUint32(0, 0x2e524d46)
      ..setUint32(4, 18)
      ..setUint32(18, 0x50524f50)
      ..setUint32(22, 50)
      ..setUint32(48, 945678);
    expect(
      cinemaRealMediaDuration(header.buffer.asUint8List()),
      const Duration(milliseconds: 945678),
    );
    header.setUint32(22, 51);
    expect(cinemaRealMediaDuration(header.buffer.asUint8List()), isNull);
    header.setUint32(4, 0);
    expect(cinemaRealMediaDuration(header.buffer.asUint8List()), isNull);
  });
  test('real UHD is accepted on a verified supplementary path, too', () {
    final e = file(size: '3840×2160');
    expect(cinemaVerifiedQuarkSupplement(e.online!.cloud, 3840, 2160), isTrue);
    expect(cinemaVerifiedQuarkSupplement(e.online!.cloud, 1920, 1080), isFalse);
  });
  test(
    'public alias matching retains requested season and episode and excludes URLs',
    () {
      final target = cinemaQuarkSupplementWork(work, episodeLabel: '第3集')!;
      expect((target.season, target.episode), (2, 3));
      expect(target.names, contains('海湾'));
      expect(target.names.join(), isNot(contains('private')));
      expect(target.names.join(), isNot(contains('第三季')));
      expect(cinemaQuarkSupplementWork(work, episodeLabel: 'S01E02'), isNull);
      expect(cinemaQuarkSupplementWork(work, episodeLabel: '花絮'), isNull);
      expect(
        cinemaQuarkSupplementWork(work.copyWith(sourceId: cinemaNASSource.id)),
        isNull,
      );
      expect(cinemaQuarkSupplementWork(work.copyWith(year: '')), isNull);
    },
  );
  test(
    'verified lower resolution is excluded from all UHD auto choices, including preferred hash',
    () {
      final edition = file();
      final matches = OriginalMatches(
        cinemaQuarkSupplementWork(work, episodeLabel: '第3集')!,
        [edition],
      );
      expect(cinemaQuarkSupplementCandidate(edition), isTrue);
      expect(
        CinemaOriginalEngine.instance.preferred(
          matches,
          preferredHash: edition.hash,
        ),
        isNull,
      );
      final player = originalPlaybackTarget(work, (
        matches: matches,
        edition: edition,
      ));
      expect(player.episode, 2);
      expect(player.title.routes.first.episodes[player.episode].name, '第3集');
      expect(
        player.title.toJson().toString(),
        isNot(contains('example.invalid')),
      );
      expect(
        cinemaVerifiedQuarkSupplement(edition.online!.cloud, 960, 540),
        isTrue,
      );
      expect(
        cinemaVerifiedQuarkSupplement(edition.online!.cloud, 960, 536),
        isFalse,
      );
      expect(
        cinemaVerifiedQuarkSupplement(edition.online!.cloud, 3840, 2160),
        isFalse,
      );
    },
  );
  test(
    'manual only, unrelated or unverified objects never enter automatic catalogue',
    () {
      for (final e in [
        file(bytes: 40000000000),
        file(size: ''),
        file(uncertain: true),
        file(supplemental: false),
        file(segmented: false),
        file(dv: 5),
      ]) {
        expect(cinemaQuarkSupplementCandidate(e), isFalse);
      }
    },
  );
}
