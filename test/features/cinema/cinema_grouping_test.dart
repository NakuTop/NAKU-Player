import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/features/cinema/cinema_movie_versions.dart';
import 'package:kazumi/features/cinema/cinema_repository.dart';
import 'package:kazumi/features/cinema/cinema_grouping.dart';
import 'package:kazumi/features/cinema/cinema_models.dart';

CinemaTitle _title(
  String id, {
  String source = 'first',
  String name = '星际穿越',
  String year = '2014',
  String category = '科幻片',
  String doubanId = '',
}) => CinemaTitle(
  id: id,
  sourceId: source,
  title: name,
  year: year,
  category: category,
  doubanId: doubanId,
);

void main() {
  test('numbered dubs of a movie join its other posters, never actual multipart titles', () {
    const provider=CinemaSource(id:'a',name:'源',kind:CinemaSourceKind.maccms,url:'https://api.example/');
    CinemaTitle parse(String category,String remarks,{String name='山海'}) =>
        CinemaRepository.parseMacCmsPage(provider,{
          'list':[{
            'vod_id':'123','vod_name':name,'type_name':category,'vod_remarks':remarks,
            'vod_year':'2016','vod_play_from':'hls',
            'vod_play_url':r'第 1 集$https://media.example/a.m3u8#第 2 集$https://media.example/b.m3u8',
          }],
        }).items.single;
    final item=parse('动画电影','HD中字|国语');
    final second=_title('b',name:'山海。',year:'2016',category:'4K电影',doubanId:'1234567');
    expect(groupCinemaTitles([item,second]).single.variants,hasLength(2));
    expect(item.routes.single.episodes.map((e)=>e.name),['HD中字','国语']);
    expect(item.routes.single.episodes.last.url,endsWith('b.m3u8'));
    expect(cinemaHasMovieVersions(item,0),isTrue);
    for(final other in [parse('日本动漫','HD中字|国语'),parse('动画电影','第2集'),parse('电影','国语|粤语|英语'),parse('剧情片','HD国语|日语',name:'山海第一季')]){
      expect(other.routes.single.episodes.first.name,'第 1 集');
      expect(cinemaHasMovieVersions(other,0),isFalse);
    }
  });

  test(
    'a named anime season resolves a numbered listing and metadata card without joining other seasons',
    () {
      const series = '星际旅程';
      const numberedAlias = 'Star Journey Season 2';
      final bare = _title(
        's1',
        source: 'feed-a',
        name: series,
        year: '2022',
        category: '日本动漫',
        doubanId: '35001432',
      );
      final bareMetadata = _title(
        '35001432',
        source: 'douban-discovery',
        name: series,
        year: '2022',
        category: '电视剧',
        doubanId: '35001432',
      );
      final numbered = _title(
        's2a',
        source: 'feed-a',
        name: '星际旅程第二季',
        year: '2023',
        category: '日本动漫',
        doubanId: '36189163',
      ).copyWith(aliases: numberedAlias);
      final themed = _title(
        's2b',
        source: 'feed-b',
        name: '$series—远航篇—',
        year: '2023',
        category: '日韩动漫',
        doubanId: '36189163',
      ).copyWith(aliases: numberedAlias);
      final wrongSeason = _title(
        's3',
        source: 'feed-b',
        name: '星际旅程第三季',
        year: '2023',
        category: '日韩动漫',
        doubanId: '36189164',
      ).copyWith(aliases: numberedAlias);
      final groups = groupCinemaTitles([
        bareMetadata,
        bare,
        numbered,
        themed,
        wrongSeason,
      ]);
      expect(groups.map((group) => group.variants), [
        [bareMetadata, bare],
        [numbered, themed],
        [wrongSeason],
      ]);
      expect(groups.first.representative, same(bare));
    },
  );

  test(
    'decorated feeds group a TV release separately from its same-year theatrical preview',
    () {
      final episodes = [
        const CinemaRoute(
          name: '线路',
          episodes: [
            CinemaEpisode(name: '第01集', url: 'https://example.test/1.m3u8'),
            CinemaEpisode(name: '第02集', url: 'https://example.test/2.m3u8'),
          ],
        ),
      ];
      CinemaTitle entry(
        String id,
        String name, {
        String day = '',
        String subject = '',
        String aliases = '',
        String category = '日本动漫',
        List<CinemaRoute> routes = const [],
        String remarks = '',
      }) => CinemaTitle(
        id: id,
        sourceId: 'provider-$id',
        title: name,
        year: '2026',
        category: category,
        doubanId: subject,
        releaseDateText: day,
        aliases: aliases,
        routes: routes,
        remarks: remarks,
      );
      final numbered = entry(
        'season-beacon',
        '星际旅程 破晓篇(2026)',
        day: '2026-07-25(日本)',
        subject: '36189165',
        aliases: 'Star Journey Season 4',
        routes: episodes,
      );
      final dash = entry('season-dashes', '星际旅程-破晓篇-', routes: episodes);
      final tag = entry('season-classifier', '星际旅程-破晓篇-动漫', remarks: '更新至10集');
      final preview = entry(
        'theater-beacon',
        '星际旅程 破晓篇',
        day: '2026-06-21',
        subject: '38532820',
        aliases: '星际旅程 破晓篇 剧场版',
      );
      final previewBadge = entry(
        'theater-misfiled',
        '星际旅程 破晓篇',
        day: '2026-06-21(日本)',
        subject: '38532820',
        remarks: '抢先版',
      );
      final previewIdless = entry(
        'theater-idless',
        '星际旅程-破晓篇-',
        day: '2026-06-21',
        category: '动画电影',
      );
      final ambiguous = entry('ambiguous', '星际旅程 破晓篇', remarks: '抢先版');
      final groups = groupCinemaTitles([
        numbered,
        dash,
        tag,
        preview,
        previewBadge,
        previewIdless,
        ambiguous,
      ]);
      expect(groups.map((group) => group.variants), [
        [numbered, dash, tag],
        [preview, previewBadge, previewIdless],
        [ambiguous],
      ]);
    },
  );

  test(
    'provider punctuation joins anime rows while editions and conflicting IDs stay distinct',
    () {
      CinemaTitle anime(String id, String name) => _title(
        id,
        source: 'feed-$id',
        name: name,
        year: '2024',
        category: '日本动漫',
      );
      final entries = [
        anime('a', '死神千年血战篇相克谭').copyWith(imdbId: 'tt100001'),
        anime('b', '死神千年血战篇-相克谭-'),
        anime('c', '《死神 千年血战篇：相克谭》'),
        anime('other', '死神千年血战篇（诀别谭）'),
        anime('conflict', '死神千年血战篇／相克谭').copyWith(imdbId: 'tt100002'),
      ];
      final grouped = groupCinemaTitles(entries.take(4));
      expect(grouped.map((group) => group.variants.length), [3, 1]);
      expect(grouped.first.variants, entries.take(3));
      expect(
        groupCinemaTitles(entries).every(
          (group) =>
              !group.variants.contains(entries.first) ||
              !group.variants.contains(entries.last),
        ),
        isTrue,
      );
    },
  );

  test('an explicit alias cannot relabel bare titles of another season', () {
    CinemaTitle show(
      String id,
      String name,
      String year, [
      String alias = '',
    ]) => CinemaTitle(
      id: id,
      sourceId: 'feed',
      title: name,
      category: '大陆综艺',
      year: year,
      aliases: alias,
    );
    final rows = [
      show('a', '山海巡游', '2023'),
      show('b', '山海巡游 第1季', '2023'),
      show('c', '山海巡游第二季', '2024', '山海巡游 第2季'),
      show('d', '山海巡游2', '2024'),
    ];
    expect(
      groupCinemaTitles(rows).map((g) => g.variants.map((t) => t.id).join()),
      ['ab', 'cd'],
    );
  });

  test(
    'variety season numbers, themed aliases and adjacent broadcast years share only corroborated seasons',
    () {
      CinemaTitle show(
        String id,
        String name, {
        String year = '2024',
        String aliases = '',
        String subject = '42',
      }) => CinemaTitle(
        id: id,
        sourceId: 'feed',
        title: name,
        category: '大陆综艺',
        year: year,
        aliases: aliases,
        doubanId: subject,
        actors: '甲演员 / 乙演员',
      );
      final rows = [
        show('1', '山海旅行 第五季'),
        show('2', '山海旅行5', subject: ''),
        show('3', '山海旅行·远洋季', aliases: '山海旅行第五季', year: '2023'),
        show('4', '山海旅行 远洋季 第5季', subject: ''),
        show('5', '山海旅行5会员Plus版', subject: ''),
        show('6', '山海旅行第六季'),
        show('7', '山海旅行第五季', subject: '99'),
        show('8', '山海旅行2050', subject: ''),
      ];
      // Conflicting provider subjects must not be joined by an ambiguous record.
      expect(groupCinemaTitles(rows.take(6)).map((g) => g.variants.length), [
        5,
        1,
      ]);
      expect(groupCinemaTitles([rows[0], rows[6], rows[7]]).length, 3);
    },
  );
  test('variety editions join the correct season across sources', () {
    CinemaTitle entry(String id, String title, String year, String remarks) =>
        CinemaTitle(
          sourceId: id,
          id: id,
          title: title,
          year: year,
          remarks: remarks,
          category: '大陆综艺',
          actors: '演员甲 / 演员乙',
        );
    final rows = [
      entry('a', '现在就出发', '2023', ''),
      entry('b', '现在就出发 第三季', '2025', ''),
      entry('c', '现在就出发第三季（加更版）', '2025', ''),
      entry('d', '现在就出发第四季', '2026', ''),
      entry('e', '现在就出发第4季（加更版）', '2026', '更新至20261126期'),
      entry('f', '现在就出发（加更版）', '', '更新至20261126期'),
      entry('g', '现在就出发 新春特别节目', '2026', ''),
    ];
    expect(
      groupCinemaTitles(rows).map((g) => g.variants.map((v) => v.id).join()),
      ['a', 'bc', 'def', 'g'],
    );
  });
  test(
    'a regional release can be recovered from matching credits across sources',
    () {
      CinemaTitle entry(
        String id,
        String year,
        String douban,
        String director,
        String actors,
      ) => CinemaTitle(
        id: id,
        sourceId: id,
        title: '爱乐之城',
        category: '爱情片',
        year: year,
        doubanId: douban,
        director: director,
        actors: actors,
      );
      final primary = entry('a', '2016', '', '达米恩·查泽雷', '瑞恩·高斯林,艾玛·斯通');
      final regional = entry(
        'b',
        '2017',
        '25934014',
        '达米恩·查泽雷,',
        '艾玛·斯通、瑞恩·高斯林',
      );
      expect(groupCinemaTitles([primary, regional]).single.variants, [
        primary,
        regional,
      ]);
      expect(groupCinemaTitles([regional, primary]).single.variants, [
        regional,
        primary,
      ]);
      for (final other in [
        entry('x', '2017', '', '另一位', '瑞恩·高斯林,艾玛·斯通'),
        entry('x', '2017', '', '达米恩·查泽雷', '艾玛·斯通'),
        entry('x', '2020', '25934014', '达米恩·查泽雷', '瑞恩·高斯林,艾玛·斯通'),
      ]) {
        expect(groupCinemaTitles([primary, other]), hasLength(2));
      }
    },
  );
  test(
    'premiere year suffix needs corroboration for a different local release year',
    () {
      final movie = _title(
        'official',
        name: '摔跤吧！爸爸',
        year: '2016',
        doubanId: '26387939',
      );
      final regional = _title(
        'regional',
        name: '摔跤吧！爸爸2016',
        year: '2017',
        doubanId: '26387939',
      );
      final regular = _title('online', name: '摔跤吧爸爸国语', year: '2016');
      for (final items in [
        [regional, movie, regular],
        [regular, movie, regional],
      ]) {
        expect(groupCinemaTitles(items).single.variants, items);
      }
      for (final other in [
        _title(
          'remake',
          name: movie.title,
          year: '2017',
          doubanId: movie.doubanId,
        ),
        _title('other', name: regional.title, year: '2017', doubanId: '99999'),
        _title(
          'commentary',
          name: regional.title,
          year: '2017',
          category: '电影解说',
          doubanId: movie.doubanId,
        ),
      ]) {
        expect(groupCinemaTitles([movie, other]), hasLength(2));
      }
    },
  );
  test('translated aliases group only compatible editions', () {
    final original = _title(
      '1',
      name: '明日边缘',
    ).copyWith(aliases: 'Edge of Tomorrow / 异空战士');
    final translation = _title('2', source: 'other', name: '异空战士');
    final remake = _title('3', name: '异空战士', year: '2025');
    final groups = groupCinemaTitles([original, translation, remake]);
    expect(groups.map((group) => group.variants.length), [2, 1]);
  });

  test('user source order outranks a later source quality label', () {
    final ordinary = _title('jl', source: 'juliang');
    final high = _title('4k', source: 'other', name: '星际穿越4K');
    expect(
      orderCinemaVariants([high, ordinary], ['other', 'juliang']).first,
      high,
    );
    expect(orderCinemaVariants([high, ordinary], ['juliang', 'other']), [
      ordinary,
      high,
    ]);
  });

  test(
    'detail keeps freshly loaded routes even if its 4K card has a higher quality label',
    () {
      final card = CinemaTitle(
        id: '4k',
        sourceId: 'one',
        title: '星际穿越国语4K',
        category: '4K电影',
        year: '2014',
        doubanId: '1889243',
        imdbId: 'tt0816692',
      );
      final detail = CinemaTitle(
        id: '4k',
        sourceId: 'one',
        title: '星际穿越',
        category: '科幻片',
        year: '2014',
        routes: const [
          CinemaRoute(
            name: 'fresh',
            episodes: [
              CinemaEpisode(name: '正片', url: 'https://example.com/actual.m3u8'),
            ],
          ),
        ],
      );
      final merged = inheritCinemaRatingMetadata(detail, card);
      expect(
        merged.routes.single.episodes.single.url,
        'https://example.com/actual.m3u8',
      );
      expect(merged.title, detail.title);
      expect(merged.imdbId, 'tt0816692');
      final conflict = inheritCinemaRatingMetadata(
        detail.copyWith(imdbId: 'tt0120338'),
        card,
      );
      expect(conflict.imdbId, 'tt0120338');
      expect(conflict.routes.single.name, 'fresh');
    },
  );

  test(
    'same work keeps all source variants and prefers Feifan as representative',
    () {
      final first = _title('a', source: 'maccms-360', doubanId: '1889243');
      final preferred = CinemaTitle(
        id: 'b',
        sourceId: 'maccms-feifan',
        title: '星际穿越（原声版）',
        year: '2014',
        category: '剧情片',
        doubanId: '1889243',
        poster: 'https://example.com/poster.jpg',
        description: '来源自己的简介',
        remarks: '正片',
        sourceHits: 100,
        sourceDoubanScore: 9.4,
        sourceUpdatedAt: DateTime.utc(2026, 10, 8),
        releaseDateText: '2014-11-07(美国)',
        imdbId: 'tt0816692',
        rottenTomatoesId: 'm/interstellar_2014',
        routes: const [
          CinemaRoute(
            name: 'source-route',
            episodes: [
              CinemaEpisode(name: '正片', url: 'https://example.com/movie.m3u8'),
            ],
          ),
        ],
      );
      final input = [first, preferred];
      final group = groupCinemaTitles(input).single;
      expect(group.variants, orderedEquals(input));
      expect(identical(group.variants[1], preferred), isTrue);
      expect(group.representative.toJson(), preferred.toJson());
      expect(group.key, first.key);
      expect(input, [first, preferred]);
      expect(
        groupCinemaTitles(
          input,
          preferredSourceId: 'maccms-360',
        ).single.representative,
        same(first),
      );
      expect(
        groupCinemaTitles(
          input,
          preferredSourceId: 'absent',
        ).single.representative,
        same(first),
      );
    },
  );

  test(
    'without shared IDs only exact normalized name year and kind can merge',
    () {
      final groups = groupCinemaTitles([
        _title('a', name: 'Interstellar', category: '科幻片'),
        _title(
          'b',
          source: 'second',
          name: ' interstellar （英语版） ',
          category: '剧情片',
        ),
        _title('c', source: 'third', name: 'Interstellar', doubanId: '1889243'),
      ]);
      expect(groups, hasLength(1));
      expect(groups.single.variants, hasLength(3));
    },
  );

  test(
    'language editions and colon variants merge but descriptive cuts stay distinct',
    () {
      final suffixes = ['（原声版）', '(普通话版)', '【国语版】', '[英语版]', ' 原声版', '英语版'];
      final input = [
        _title('base'),
        for (var i = 0; i < suffixes.length; i++)
          _title('language-$i', name: '星际穿越${suffixes[i]}'),
        _title('cut', name: '星际穿越（导演剪辑版）'),
        _title('inside', name: '星际穿越（国语版）幕后'),
        _title('punctuation', name: '星际：穿越'),
      ];
      final groups = groupCinemaTitles(input);
      expect(groups, hasLength(3));
      expect(groups.first.variants, hasLength(2 + suffixes.length));
      expect(groups.skip(1).map((group) => group.representative.id), [
        'cut',
        'inside',
      ]);
    },
  );

  test(
    'conflicting nonempty Douban IDs never share a group through an ID-less item',
    () {
      for (final order in [
        [
          _title('id-a', doubanId: '1001'),
          _title('unknown'),
          _title('id-b', doubanId: '2002'),
        ],
        [
          _title('unknown'),
          _title('id-a', doubanId: '1001'),
          _title('id-b', doubanId: '2002'),
        ],
        [
          _title('id-a', doubanId: '1001'),
          _title('id-b', doubanId: '2002'),
          _title('unknown'),
        ],
      ]) {
        final groups = groupCinemaTitles(order);
        expect(groups.length, greaterThanOrEqualTo(2));
        for (final group in groups) {
          final ids = group.variants
              .map((title) => title.doubanId)
              .where((id) => id.isNotEmpty)
              .toSet();
          expect(ids.length, lessThanOrEqualTo(1));
        }
        expect(groups.expand((group) => group.variants), hasLength(3));
      }
      final ambiguous = groupCinemaTitles([
        _title('a', doubanId: '1001'),
        _title('b', doubanId: '2002'),
        _title('unknown'),
        _title('same-a', doubanId: '1001'),
      ]);
      expect(ambiguous, hasLength(3));
      expect(ambiguous.first.variants.map((title) => title.id), [
        'a',
        'same-a',
      ]);
      expect(ambiguous.last.variants.single.id, 'unknown');
    },
  );

  test(
    'shared ID permits missing metadata but never conflicting known metadata',
    () {
      final groups = groupCinemaTitles([
        _title('unknown', year: '', category: '', doubanId: '1889243'),
        _title('known', doubanId: '1889243'),
        _title('remake', year: '2026', doubanId: '1889243'),
        _title('series', category: '欧美剧', doubanId: '1889243'),
        _title('wrong-name', name: '另一部电影', doubanId: '1889243'),
      ]);
      // Missing metadata must not arbitrarily select among conflicting works.
      expect(groups, hasLength(5));
      final unambiguous = groupCinemaTitles([
        _title('unknown', year: '', category: '', doubanId: '1889243'),
        _title('known', doubanId: '1889243'),
      ]);
      expect(unambiguous.single.variants.map((title) => title.id), [
        'unknown',
        'known',
      ]);
    },
  );

  test('missing years or unknown kinds stay separate without a shared ID', () {
    for (final fields in [
      (year: '', category: '电影'),
      (year: '未知', category: '电影'),
      (year: '2014/2015', category: '电影'),
      (year: '2014', category: ''),
      (year: '2014', category: '其他'),
    ]) {
      expect(
        groupCinemaTitles([
          _title('a', year: fields.year, category: fields.category),
          _title('b', year: fields.year, category: fields.category),
        ]),
        hasLength(2),
      );
    }
  });

  test('a public documentary retains both spellings of its native sources', () {
    const card = CinemaTitle(
      id: '100501',
      sourceId: 'douban-discovery',
      title: '山川四季6',
      year: '1998',
      category: '电影',
      genres: '纪录片 / 传记',
      aliases: 'Mountains 6 / 山川四季第六季',
      doubanId: '100501',
    );
    final provider = _title(
      '11',
      source: 'row1',
      name: card.title,
      year: card.year,
      category: '纪录片',
      doubanId: card.doubanId,
    );
    final variant = provider.copyWith(sourceId: 'row2', category: '记录片');
    for (final records in [
      [card, provider, variant],
      [variant, provider, card],
    ]) {
      expect(groupCinemaTitles(records).single.variants, records);
    }
    for (final other in [
      provider.copyWith(year: '2002'),
      provider.copyWith(doubanId: '100502'),
      provider.copyWith(doubanId: ''),
      provider.copyWith(category: '纪录剧集'),
      provider.copyWith(category: '电影解说'),
      provider.copyWith(category: '欧美剧'),
      provider.copyWith(
        routes: const [
          CinemaRoute(
            name: 'series',
            episodes: [
              CinemaEpisode(name: '第01集', url: 'https://example.com/a.m3u8'),
              CinemaEpisode(name: '第02集', url: 'https://example.com/b.m3u8'),
            ],
          ),
        ],
      ),
      _title(
        '12',
        name: '山川四季7',
        year: card.year,
        category: '纪录片',
        doubanId: card.doubanId,
      ),
      _title(
        '13',
        name: '山川四季第六季',
        year: card.year,
        category: '纪录片',
        doubanId: card.doubanId,
      ),
    ]) {
      expect(
        groupCinemaTitles([card, other]),
        hasLength(2),
        reason: other.title,
      );
    }
    expect(
      groupCinemaTitles([card.copyWith(category: '电视剧'), provider]),
      hasLength(2),
    );
    expect(
      groupCinemaTitles([card.copyWith(sourceId: 'movie'), provider]),
      hasLength(2),
    );
  });

  test('movies series anime commentary and documentaries cannot be mixed', () {
    for (final id in ['', '1889243']) {
      final groups = groupCinemaTitles([
        _title('movie', category: '科幻片', doubanId: id),
        _title('series', category: '欧美剧', doubanId: id),
        _title('anime', category: '日韩动漫', doubanId: id),
        _title('commentary', category: '电影解说', doubanId: id),
        _title('documentary', category: '纪录片', doubanId: id),
      ]);
      expect(groups, hasLength(5));
    }
  });

  test(
    'season numbers remain distinct while exact 1 through 99 forms normalize',
    () {
      for (final pair in [
        ('一', '1'),
        ('六', '6'),
        ('十', '10'),
        ('十九', '19'),
        ('二十', '20'),
        ('九十九', '99'),
      ]) {
        expect(
          groupCinemaTitles([
            _title(
              'chinese',
              name: '流人 第${pair.$1}季',
              year: '2026',
              category: '欧美剧',
            ),
            _title(
              'arabic',
              name: '流人第${pair.$2}季',
              year: '2026',
              category: '美国剧',
            ),
          ]),
          hasLength(1),
        );
      }
      expect(
        groupCinemaTitles([
          _title(
            'five',
            name: '流人第五季',
            year: '2026',
            category: '欧美剧',
            doubanId: '1001',
          ),
          _title(
            'six',
            name: '流人第六季',
            year: '2026',
            category: '欧美剧',
            doubanId: '1001',
          ),
          _title(
            'series',
            name: '流人',
            year: '2026',
            category: '欧美剧',
            doubanId: '1001',
          ),
        ]),
        hasLength(3),
      );
      expect(
        groupCinemaTitles([
          _title('hundred-chinese', name: '长剧第一百季', category: '欧美剧'),
          _title('hundred-arabic', name: '长剧第100季', category: '欧美剧'),
        ]),
        hasLength(2),
      );
    },
  );

  test('only series and anime recognize an explicit series-year range', () {
    for (final category in ['欧美剧', '日韩动漫']) {
      final groups = groupCinemaTitles([
        _title('plain', name: '流人第一季', year: '2022', category: category),
        _title('open', name: '流人 第一季', year: '2022–', category: category),
        _title('closed', name: '流人第1季', year: '2022-2026', category: category),
      ]);
      expect(groups, hasLength(1));
      expect(groups.single.variants, hasLength(3));
    }
    for (final year in ['2022–', '2022-2026', '2022/2026']) {
      expect(
        groupCinemaTitles([
          _title('plain', year: '2022'),
          _title('range', year: year),
        ]),
        hasLength(2),
      );
    }
    expect(
      groupCinemaTitles([
        _title('plain', category: '欧美剧', year: '2022'),
        _title('reversed', category: '欧美剧', year: '2022-2020'),
      ]),
      hasLength(2),
    );
  });

  test(
    'appending pages preserves group keys order duplicates and language variants',
    () {
      final first = _title('first', source: 'fast', doubanId: '1889243');
      final other = _title('other', source: 'fast', name: '另一部电影');
      final preferred = _title(
        'preferred',
        source: 'maccms-feifan',
        doubanId: '1889243',
      );
      final language = _title(
        'language',
        source: 'fast',
        name: '星际穿越国语版',
        doubanId: '1889243',
      );
      final newWork = _title('new-work', source: 'later', name: '新增电影');
      final pageOne = [first, other];
      final originalGroups = groupCinemaTitles(pageOne);
      final appended = [first, other, first, preferred, language, newWork];
      final recomputed = groupCinemaTitles(appended);
      expect(
        recomputed.take(2).map((group) => group.key),
        originalGroups.map((group) => group.key),
      );
      expect(recomputed.map((group) => group.key), [
        first.key,
        other.key,
        newWork.key,
      ]);
      expect(recomputed.first.variants, [first, preferred, language]);
      expect(recomputed.first.representative, same(preferred));
      expect(recomputed.expand((group) => group.variants), hasLength(5));
      expect(pageOne, [first, other]);
      expect(appended, hasLength(6));
    },
  );

  test(
    'the same provider ID is deduplicated but matching IDs on other sources remain',
    () {
      final first = _title('same-id', source: 'a');
      final second = _title('same-id', source: 'b');
      final group = groupCinemaTitles([first, first, second, second]).single;
      expect(group.variants, [first, second]);
      expect(groupCinemaTitles(const []), isEmpty);
    },
  );
}
