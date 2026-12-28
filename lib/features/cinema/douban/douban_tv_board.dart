part of 'douban_page.dart';

/// The TV keeps the navigation and filters outside the scrolling poster wall.
/// Paging, source identity and cancellation use the same session as desktop.
extension _DoubanTV on _DoubanPageState {
  Widget _tvBoard(BuildContext context) => Theme(
    data: CinemaTheme.of(context),
    child: Scaffold(
      key: const ValueKey('douban-board'),
      backgroundColor: CinemaTheme.background,
      body: SafeArea(
        minimum: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                _tvAction(
                  '返回',
                  () => Navigator.of(context).maybePop(),
                  icon: Icons.arrow_back_rounded,
                ),
                if (MediaQuery.sizeOf(context).width >= 890)
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 18),
                    child: Text(
                      '豆瓣榜单',
                      style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                Expanded(
                  child: Align(
                    alignment: Alignment.center,
                    child: _tvRail('tabs', [
                      for (final (i, name)
                          in _DoubanPageState._boardNames.indexed)
                        _tvAction(
                          _DoubanPageState._boardLabels[i],
                          () => _selectBoard(name),
                          id: name,
                          active: _boardIndex == i,
                          autofocus: _boardIndex == i,
                        ),
                    ]),
                  ),
                ),
                _tvAction(
                  '刷新',
                  () => _showCharts ? _change(_state, _loadCharts) : _refresh(),
                  icon: Icons.refresh_rounded,
                ),
              ],
            ),
            Expanded(child: _showCharts ? _tvCharts() : _tvBrowse()),
          ],
        ),
      ),
    ),
  );

  Widget _tvRail(String id, List<Widget> children) => SingleChildScrollView(
    key: PageStorageKey('tv-douban-rail-$id'),
    scrollDirection: Axis.horizontal,
    padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 6),
    child: Row(spacing: 10, children: children),
  );

  Widget _tvAction(
    String label,
    VoidCallback onPress, {
    String? id,
    bool active = false,
    bool autofocus = false,
    IconData? icon,
    bool menu = false,
  }) => CinemaTVFocus(
    radius: 12,
    scale: 1,
    child: TextButton(
      key: id == null ? null : ValueKey('tv-douban-$id'),
      autofocus: autofocus,
      style: CinemaTVButtons.style(chosen: active),
      onPressed: onPress,
      child: icon != null
          ? Icon(icon, size: 24, semanticLabel: label)
          : menu
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
                const SizedBox(width: 4),
                const Icon(Icons.expand_more_rounded, size: 21),
              ],
            )
          : Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
    ),
  );

  Widget _tvMessage({VoidCallback? retry, String label = '加载失败，重试'}) => Center(
    child: retry == null
        ? const CircularProgressIndicator()
        : _tvAction(label, retry),
  );

  Widget _tvCharts() => FutureBuilder<DoubanCharts>(
    future: _charts,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) return _tvMessage();
      final data = snapshot.data;
      if (data == null || data.sections.isEmpty) {
        return _tvMessage(retry: () => _change(_state, _loadCharts));
      }
      final current =
          data.sections.where((s) => s.label == _board).firstOrNull ??
          data.sections.first;
      void showGenre(String label) {
        _change(_state, () {
          _genreToken?.cancel();
          _genre = label;
          _chartGenre = _repository.genreChart(
            data.genres[label]!,
            cancelToken: _genreToken = CancelToken(),
          );
        });
      }

      final genre = _genre;
      final ranges = {
        for (int i = 0; i < 250; i += 50) '${i + 1}–${i + 50}': i,
      };
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _tvRail('charts', [
            for (final section in data.sections)
              _tvAction(
                section.label,
                () => _change(_state, () {
                  _genreToken?.cancel();
                  _chartGenre = null;
                  _genre = null;
                  _board = section.label;
                }),
                id: 'section-${section.label}',
                active: genre == null && section == current,
              ),
            if (genre == null && current.collection == DoubanRanking.top250)
              _tvMenu(
                '排名',
                '${_topStart + 1}–${_topStart + 50}',
                ranges.keys,
                (v) => _change(_state, () => _topStart = ranges[v]!),
                allowAll: false,
              ),
            if (data.genres.isNotEmpty)
              _tvMenu(
                '分类榜',
                genre ?? '',
                data.genres.keys,
                showGenre,
                allowAll: false,
              ),
          ]),
          Expanded(
            child: genre == null
                ? _tvSection(current)
                : FutureBuilder<List<DoubanTitle>>(
                    future: _chartGenre,
                    builder: (_, result) {
                      if (result.connectionState != ConnectionState.done) {
                        return _tvMessage();
                      }
                      final titles = result.data;
                      if (titles == null || titles.isEmpty) {
                        return _tvMessage(retry: () => showGenre(genre));
                      }
                      return _tvGrid('genre-$genre', titles, ranked: true);
                    },
                  ),
          ),
        ],
      );
    },
  );

  Widget _tvSection(DoubanChartSection section) {
    final ranking = section.collection;
    if (ranking == null) {
      return _tvGrid('chart-${section.label}', section.items, ranked: true);
    }
    final start = ranking == DoubanRanking.top250 ? _topStart : 0;
    final key = (ranking, start);
    return FutureBuilder<List<DoubanTitle>>(
      future: _rankPages.putIfAbsent(
        key,
        () => _repository.rankedMovies(
          ranking,
          start: start,
          cancelToken: _chartToken!,
        ),
      ),
      builder: (_, result) {
        if (result.connectionState != ConnectionState.done) return _tvMessage();
        final items = result.data;
        if (items == null || items.isEmpty) {
          if (ranking == DoubanRanking.weekly) {
            return _tvGrid('weekly', section.items, ranked: true);
          }
          return _tvMessage(
            retry: () => _change(_state, () => _rankPages.remove(key)),
          );
        }
        return _tvGrid(
          '${ranking.name}-$start',
          items,
          ranked: true,
          rankStart: start,
        );
      },
    );
  }

  Widget _tvMenu(
    String label,
    String value,
    Iterable<String> options,
    ValueChanged<String> onSelect, {
    bool allowAll = true,
  }) {
    final choices = <String>{
      if (allowAll) '',
      ...options.where((v) => v.isNotEmpty && v != '全部' && v != '不限类型'),
      if (value.isNotEmpty) value,
    };
    return _tvAction(
      value.isEmpty ? label : value,
      () async {
        final option = await showDialog<String>(
          context: context,
          builder: (ctx) => Dialog(
            backgroundColor: CinemaTheme.background,
            child: SizedBox(
              width: 360,
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 8,
                  children: [
                    for (final item in choices)
                      _tvAction(
                        item.isEmpty ? '全部$label' : item,
                        () => Navigator.of(ctx).pop(item),
                        autofocus:
                            item ==
                            (choices.contains(value) ? value : choices.first),
                        active: item == value,
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
        if (mounted && option != null && option != value) onSelect(option);
      },
      id: 'menu-$label',
      menu: true,
      active: value.isNotEmpty,
    );
  }

  Widget _tvBrowse() {
    final state = _state;
    final filters = state.filters;
    final types = state.categories['类型'];
    final genres = types?.options(format: filters.format) ?? const <String>[];
    final regions = state.categories['地区']?.tags ?? const <String>[];
    final years = state.tagGroups['年代'] ?? const <String>[];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _tvRail(_kind.name, [
          for (final sort in state.sorts)
            _tvAction(
              sort.text,
              () {
                if (sort.name == state.sort) return;
                state.sort = sort.name;
                _selectFilters(filters);
              },
              id: 'sort-${sort.name}',
              active: state.sort == sort.name,
            ),
          if (_kind == DoubanKind.tv &&
              types != null &&
              types.groups.isNotEmpty)
            _tvMenu(
              '形式',
              filters.format,
              types.groups.keys,
              (v) => _selectFilters(
                filters.copyWith(
                  format: v,
                  genre: types.options(format: v).contains(filters.genre)
                      ? filters.genre
                      : '',
                ),
                categoriesChanged: true,
              ),
            ),
          if (genres.isNotEmpty)
            _tvMenu(
              '类型',
              filters.genre,
              genres,
              (v) => _selectFilters(
                filters.copyWith(genre: v),
                categoriesChanged: true,
              ),
            ),
          if (regions.isNotEmpty)
            _tvMenu(
              '地区',
              filters.region,
              regions,
              (v) => _selectFilters(
                filters.copyWith(region: v),
                categoriesChanged: true,
              ),
            ),
          if (years.isNotEmpty)
            _tvMenu(
              '年代',
              filters.year,
              years,
              (v) => _selectFilters(filters.copyWith(year: v)),
            ),
          _tvAction('重置', _reset),
        ]),
        Expanded(
          child: state.items.isNotEmpty
              ? _tvGrid(_kind.name, state.items, page: state)
              : state.loading
              ? _tvMessage()
              : state.error != null
              ? _tvMessage(retry: _refresh)
              : _tvMessage(label: '暂无结果，重置筛选', retry: _reset),
        ),
      ],
    );
  }

  Widget _tvGrid(
    String id,
    List<DoubanTitle> items, {
    bool ranked = false,
    int rankStart = 0,
    _KindState? page,
  }) => LayoutBuilder(
    builder: (context, constraints) {
      final width = constraints.maxWidth - 16;
      final columns = (width / 170).floor().clamp(3, 7);
      final posterWidth = (width - 18 * (columns - 1)) / columns;
      // Let two rows fit the viewport if only a small height adjustment
      // is required. Smaller displays scroll instead of flattening posters.
      final captionHeight = MediaQuery.textScalerOf(context).scale(44) + 16;
      final twoRows = (constraints.maxHeight - 32) / 2;
      final extent = twoRows.clamp(
        posterWidth * 1.30 + captionHeight,
        posterWidth * 1.43 + captionHeight,
      );
      final more = page != null && (page.more || page.error != null);
      return GridView.builder(
        key: PageStorageKey('tv-douban-grid-$id'),
        primary: false,
        controller: page?.scroll,
        padding: const EdgeInsets.all(8),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          crossAxisSpacing: 18,
          mainAxisSpacing: 16,
          mainAxisExtent: extent,
        ),
        itemCount: items.length + (more ? 1 : 0),
        itemBuilder: (context, i) {
          if (i == items.length) {
            final state = page!;
            return Center(
              child: _tvAction(
                state.loading
                    ? '加载中'
                    : state.error != null
                    ? '重试'
                    : '加载更多',
                () {
                  if (!state.loading) {
                    unawaited(
                      _loadPage(
                        _kind,
                        append: state.failedAppend || state.error == null,
                      ),
                    );
                  }
                },
              ),
            );
          }
          final item = items[i];
          final rank = ranked ? rankStart + i + 1 : null;
          if (!ranked) {
            return _tvCard(
              item,
              rank,
              onFocus: (focused) {
                if (!focused ||
                    page == null ||
                    i < items.length - columns * 2) {
                  return;
                }
                // Start the next page before its button can replace a focused
                // target. Leave a manual retry for slow or failed requests.
                if (mounted &&
                    !_showCharts &&
                    page == _state &&
                    identical(page.items, items) &&
                    page.more &&
                    !page.loading &&
                    page.error == null) {
                  unawaited(_loadPage(_kind, append: true));
                }
              },
            );
          }
          if (item.poster.isNotEmpty) return _tvCard(item, rank);
          return FutureBuilder<DoubanTitle>(
            key: ValueKey('tv-douban-poster-${item.id}'),
            future: _movieCards.putIfAbsent(item.id, () {
              // Avoid launching an entire screen of subject requests at once.
              final slot = _coverIndex++ % _coverSlots.length;
              final token = _chartToken!;
              final pending = _coverSlots[slot].then(
                (_) => token.isCancelled
                    ? Future.value(item)
                    : _repository.chartMovie(item, token),
              );
              _coverSlots[slot] = pending.then<void>(
                (_) {},
                onError: (Object _) {},
              );
              return pending;
            }),
            builder: (_, result) => _tvCard(result.data ?? item, rank),
          );
        },
      );
    },
  );

  Widget _tvCard(DoubanTitle item, int? rank, {ValueChanged<bool>? onFocus}) {
    Widget poster(String url) => url.isEmpty
        ? _posterFallback()
        : CachedNetworkImage(
            imageUrl: url,
            httpHeaders: doubanImageHeaders,
            cacheManager: ProxyAwareImageCacheManager.cinemaInstance,
            memCacheWidth: 360,
            fit: BoxFit.cover,
            placeholder: (_, _) => _posterFallback(),
            errorWidget: (_, _, _) => _posterFallback(),
          );
    final score = item.score;
    return CinemaTVFocus(
      child: Material(
        color: CinemaTheme.raised,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('tv-douban-title-${item.id}'),
          onFocusChange: onFocus,
          onTap: () => widget.onSelect(item),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    poster(item.poster),
                    if (rank != null)
                      Positioned(
                        left: 8,
                        top: 8,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: Colors.black87,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 4,
                            ),
                            child: Text(
                              '$rank',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
                child: Text(
                  item.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 2, 10, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        item.year,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: CinemaTheme.muted,
                          fontSize: 15,
                        ),
                      ),
                    ),
                    if (score != null && score > 0)
                      Text(
                        '★ ${score.toStringAsFixed(1)}',
                        style: const TextStyle(
                          color: Color(0xffffcf78),
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
