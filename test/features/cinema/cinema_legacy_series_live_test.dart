import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_catalog_view.dart';
import 'package:kazumi/features/cinema/cinema_filters.dart';
import 'package:kazumi/features/cinema/cinema_aggregate_catalog.dart';
import 'package:kazumi/features/cinema/cinema_models.dart';
import 'package:kazumi/features/cinema/cinema_repository.dart';
import 'package:kazumi/features/cinema/cinema_search_discovery.dart';
import 'package:kazumi/features/cinema/cinema_store.dart';

void main() {
  test(
    'public search keeps older series visible among namesake releases',
    () async {
      final discovery = CinemaSearchDiscoveryRepository();
      final repository = CinemaRepository();
      final sources = {
        for (final source in [...bundledCinemaSources, cinemaRuyiSource])
          if (source.kind == CinemaSourceKind.maccms && source.enabled)
            source.id: source,
      };
      for (final (query, year, id) in [
        ('二人世界', '1970', '4023708'),
        ('三口之家', '1968', '3821075'),
      ]) {
        final hints = await discovery.searchCatalog(query);
        final items = <CinemaTitle>[];
        var failed = 0;
        for (final name in [query, ...hints.queries]) {
          await Future.wait(
            sources.values.map((source) async {
              try {
                final rows = (await repository.search(source, name)).items;
                items.addAll(
                  name == query
                      ? rows
                      : hints.matchingAlternatives(rows, query, name),
                );
              } catch (_) {
                failed++;
              }
            }),
          );
        }
        final view = CinemaCatalogViewCache().resolve(
          items: items,
          discovery: hints.titles.map((t) => t.metadata).toList(),
          filters: const CinemaFilters(),
          grouped: true,
          search: query,
          preferredKind: CinemaAggregateKind.series,
        );
        final show = view.visible
            .where((t) => t.doubanId == id && t.year == year)
            .single;
        final records = view.variants[show.key]!.where(
          (v) => v.sourceId != 'douban-discovery',
        );
        stdout.writeln(
          'SERIES $query $year $id; sources=${sources.length}; aliases=${hints.queries}; failures=$failed; position=${view.visible.indexOf(show) + 1}; providerRows=${records.length}; score=${show.sourceDoubanScore}',
        );
        expect(view.visible.first.key, show.key);
        expect(show.category, contains('剧'));
      }
    },
    skip: Platform.environment['NAKU_LIVE_TESTS'] != '1',
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
