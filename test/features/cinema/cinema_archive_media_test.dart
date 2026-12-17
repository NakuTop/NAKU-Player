import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_archive_media.dart';
import 'package:kazumi/features/cinema/cinema_models.dart';

void main() {
  const item = (id: 'movie-1', file: null);
  const meta = {'identifier': 'movie-1', 'mediatype': 'movies'};
  const movie = {
    'name': 'One #1/正片 01 (2020).mkv',
    'source': 'original',
    'size': '3000000000',
    'length': '3000.2',
    'width': '3840',
    'height': '1600',
  };
  const other = {
    'name': 'Other.mkv',
    'source': 'original',
    'width': 1920,
    'height': 1080,
  };
  final data = {
    'metadata': meta,
    'files': [other, movie],
  };
  test('explicit public item and file requests only', () {
    expect(
      cinemaArchiveItem(' https://archive.org/details/movie-1/?t=8 '),
      item,
    );
    expect(
      cinemaArchiveItem(
        'https://archive.org/download/movie-1/One%20%231/test%20a.mkv',
      )?.file,
      'One #1/test a.mkv',
    );
    for (final invalid in [
      'ordinary 4k',
      'https://archive.org.example.net/details/a',
      'https://abc@archive.org/details/a',
      'https://archive.org:8000/details/a',
      'http://archive.org/details/a',
      'https://archive.org/details/%FF',
      'https://archive.org/details/a%2Fb',
      'https://archive.org/search?q=4K',
    ]) {
      expect(cinemaArchiveItem(invalid), isNull, reason: invalid);
    }
  });
  test(
    'each upload keeps its own escaped original address with no false quality tier',
    () {
      final results = cinemaArchiveVideos(item, data);
      expect(results.map((v) => v.width), [3840, 1920]);
      expect(results.map((v) => v.title.key).toSet(), hasLength(2));
      final first = results.first;
      expect(first.title.isDirectMedia, isTrue);
      expect(first.seconds, 3000);
      expect(first.size, 3000000000);
      final url = first.title.routes.single.episodes.single.url;
      expect(Uri.parse(url).pathSegments, [
        'download',
        'movie-1',
        'One #1',
        '正片 01 (2020).mkv',
      ]);
      expect(
        cinemaArchiveVideos(cinemaArchiveItem(url)!, data).single.title.key,
        first.title.key,
      );
      expect(
        cinemaArchiveVideos((id: item.id, file: 'Missing.mkv'), data),
        isEmpty,
      );
    },
  );
  test('reject restricted, derived, invalid and duplicate files', () {
    for (final bad in [
      {'is_dark': true},
      {
        'metadata': {...meta, 'identifier': 'other'},
      },
      {
        'metadata': {...meta, 'mediatype': 'audio'},
      },
      {
        'metadata': {...meta, 'access-restricted-item': 'true'},
      },
    ]) {
      expect(cinemaArchiveVideos(item, {...data, ...bad}), isEmpty);
    }
    final allowed = cinemaArchiveVideos(item, {
      ...data,
      'files': [
        {...other, 'private': 'true'},
        {...other, 'source': 'derivative'},
        for (final name in [
          '../not.mkv',
          '/outside.mp4',
          'a//b.mkv',
          'film.srt',
          'bad\nname.mp4',
        ])
          {...movie, 'name': name},
        movie,
        movie,
      ],
    });
    expect(allowed.single.file, movie['name']);
  });
  testWidgets('picker retries and plays only the file explicitly selected', (
    tester,
  ) async {
    var calls = 0;
    CinemaTitle? selection;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (ctx) => TextButton(
            onPressed: () async {
              selection = await showDialog<CinemaTitle>(
                context: ctx,
                builder: (_) => CinemaArchivePicker(
                  item: item,
                  load: (request) async {
                    if (calls++ == 0) throw const FormatException();
                    return cinemaArchiveVideos(request, data);
                  },
                ),
              );
            },
            child: const Text('入口'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('入口'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('读取失败，重新加载'));
    await tester.pumpAndSettle();
    expect(find.textContaining('8.0 Mbps'), findsOneWidget);
    expect(selection, isNull);
    await tester.tap(find.text('Other.mkv'));
    await tester.pumpAndSettle();
    expect(selection?.title, 'Other');
    expect(tester.takeException(), isNull);
  });
}
