import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/douban/douban_models.dart';
import 'package:kazumi/features/cinema/douban/douban_repository.dart';

void main() {
  late DoubanRepository repo;
  late List<RequestOptions> requests;
  late Map<String, Object> data;
  setUp(() {
    final dio = Dio();
    addTearDown(dio.close);
    requests = [];
    data = {};
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          requests.add(options);
          handler.resolve(
            Response(requestOptions: options, statusCode: 200, data: data),
          );
        },
      ),
    );
    repo = DoubanRepository(dio: dio);
  });
  const movie = {
    'type': 'movie',
    'id': '23899071',
    'title': '榜单影片',
    'card_subtitle': '1994 / 美国 / 剧情 / 导演 / 演员',
    'pic': {'large': 'https://img3.doubanio.com/view/photo/test.jpg'},
    'rating': {'value': 8.6, 'max': 10},
  };
  const anchor = DoubanTitle(
    id: '23899071',
    title: '榜单影片',
    kind: DoubanKind.movie,
  );

  test('Top 250 fetches ranked cards at the raw requested index', () async {
    data = {
      'subject_collection_items': [
        movie,
        {...movie, 'id': '23899072'},
      ],
    };
    final result = await repo.rankedMovies(
      DoubanRanking.top250,
      start: 50,
      cancelToken: CancelToken(),
    );
    expect(
      requests.single.uri.path,
      endsWith('/subject_collection/movie_top250/items'),
    );
    expect(requests.single.queryParameters, {'start': 50, 'count': 50});
    expect(result.map((v) => v.id), ['23899071', '23899072']);
    expect(result.first.year, '1994');
    expect(result.first.score, 8.6);
    expect(result.first.poster, endsWith('/test.jpg'));
    await expectLater(
      repo.rankedMovies(
        DoubanRanking.top250,
        start: 250,
        cancelToken: CancelToken(),
      ),
      throwsA(isA<DoubanException>()),
    );
    expect(requests, hasLength(1));
  });

  test('a missing chart image is resolved by exact work ID', () async {
    data = movie;
    final result = await repo.chartMovie(anchor, CancelToken());
    expect(requests.single.uri.path, endsWith('/movie/23899071'));
    expect(result.poster, endsWith('/test.jpg'));
    expect(result.year, '1994');
    expect(await repo.chartMovie(result, CancelToken()), same(result));
    expect(requests, hasLength(1));
  });

  test('ignore a mismatched ID or type and stop on chart disposal', () async {
    for (final other in [
      {...movie, 'id': '998877'},
      {...movie, 'type': 'tv'},
      {
        ...movie,
        'pic': {'large': 'https://unrelated.example.net/test.jpg'},
      },
    ]) {
      data = other;
      expect(await repo.chartMovie(anchor, CancelToken()), same(anchor));
    }
    expect(
      await repo.chartMovie(anchor, CancelToken()..cancel()),
      same(anchor),
    );
    expect(requests, hasLength(3));
  });
}
