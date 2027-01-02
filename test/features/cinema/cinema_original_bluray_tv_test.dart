import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_cloud_index.dart';
import 'package:kazumi/features/cinema/cinema_models.dart';
import 'package:kazumi/features/cinema/cinema_original_match.dart';
import 'package:kazumi/features/cinema/cinema_original_search.dart';
import 'package:kazumi/features/cinema/cinema_tv_media_policy.dart';

OriginalEdition ticket(String id, {bool disc = false, bool verified = true}) =>
    OriginalEdition.fromOnline(
      'Archive 1080p BluRay AVC',
      OriginalOnline(
        OriginalTransport.cloud,
        Uri.parse('mini-media:$id'),
        miniTicket: id,
        miniVerified: verified,
        miniBluRay1080: disc,
        miniResolution: disc ? '1920×1080' : '3840×2160',
      ),
      size: 10000000000,
    );

class _Mini extends CinemaCloudIndex {
  _Mini() : super.quark();

  final arrive = Completer<void>();

  @override
  List<OriginalEdition> recentMatches(OriginalWork work) => [
    ticket('previous', disc: true),
  ];

  @override
  Future<void> search(
    OriginalWork work,
    void Function(OriginalEdition) found, {
    required bool Function() current,
    void Function(CloudShare)? share,
    void Function()? updated,
    void Function(String)? unavailable,
    bool explicit = false,
    bool supplemental = false,
    Iterable<CloudShare> directories = const [],
  }) async {
    await arrive.future;
    if (current()) found(ticket('latest'));
  }
}

void main() {
  testWidgets('TV waits for fresh 4K alongside cached verified Blu-ray', (
    tester,
  ) async {
    const movie = CinemaTitle(
      id: 'film',
      sourceId: 'fixture',
      year: '1981',
      title: 'Night Ferry',
      category: '电影',
    );
    final drive = _Mini();
    final lookup = CinemaOriginalSearch(
      identity: (_) async => [],
    ).findForMini(movie, '正片', drive);
    addTearDown(lookup.dispose);
    await tester.pump();
    expect(lookup.tvCloudSelection?.edition.bluRay1080, isTrue);
    final ready = lookup.firstTVCloud(skip: Completer<void>().future);
    await tester.pump(const Duration(milliseconds: 950));
    drive.arrive.complete();
    await tester.pump();
    expect((await ready)?.edition.online?.miniTicket, 'latest');
    expect(lookup.tvCloudSelection?.edition.online?.miniTicket, 'latest');
  });

  test(
    'TV need only decode AVC at 1080p for verified Blu-ray, never trusts the release name',
    () async {
      final env = CinemaTVMediaEnvironment(
        supported: () => true,
        reader: () async => {
          'key': 'fixture',
          'decoderCapabilities': [
            {'codec': 'AVC', 'maxWidth': 1920, 'maxHeight': 1080},
          ],
        },
      );
      await env.refresh();
      final disc = ticket('disc', disc: true);
      expect(disc.label, contains('蓝光 1080p'));
      expect(disc.online?.resolution, '1920×1080');
      expect(disc.acceptsOriginalFrame(1920, 1080), isTrue);
      expect(
        ticket(
          'spoof',
          disc: true,
          verified: false,
        ).acceptsOriginalFrame(1920, 1080),
        isFalse,
      );
      expect(ticket('regular').acceptsOriginalFrame(1920, 1080), isFalse);
      expect(env.originalCompatibility(disc), 0);
      expect(env.originalCompatibility(ticket('uhd')), -1);
    },
  );
}
