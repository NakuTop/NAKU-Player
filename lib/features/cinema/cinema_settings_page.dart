import 'package:flutter/foundation.dart';
import 'package:kazumi/services/platform/naku_device.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_modular/flutter_modular.dart';

import 'cinema_store.dart';
import 'cinema_subtitle_appearance.dart';

import 'cinema_theme.dart';
import 'cinema_bili_login.dart';
import 'cinema_bili_account.dart';
import 'cinema_settings_catalog.dart';
import 'cinema_window_close_settings.dart';
import 'cinema_desktop_window_settings.dart';
import 'cinema_homepod_audio_settings.dart';
import 'cinema_navigation_preferences.dart';

/// Shared settings entry; source editing remains owned by the home store.
class CinemaSettingsPage extends StatelessWidget {
  const CinemaSettingsPage({
    super.key,
    required this.onSources,
    required this.onAppearance,
    required this.onUpdates,
    required this.enabledSourceCount,
    required this.sourceCount,
    this.onOpenRoute,
    this.onTools,
    this.platform,
    this.navigationPreferences,
    this.store,
  });

  final TargetPlatform? platform;
  final CinemaStore? store;
  final VoidCallback onSources;
  final VoidCallback? onTools;
  final VoidCallback onAppearance;
  final VoidCallback onUpdates;
  final int? enabledSourceCount;
  final int? sourceCount;
  final ValueChanged<String>? onOpenRoute;
  final CinemaNavigationPreferences? navigationPreferences;

  @override
  Widget build(BuildContext context) =>
      CinemaPanelTheme(child: Builder(builder: _build));

  Widget _build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final inset = constraints.maxWidth < 600 ? 16.0 : 28.0;
      final width = (constraints.maxWidth - inset * 2).clamp(0.0, 1080.0);
      final twoColumns = width >= 900;
      final columnWidth = twoColumns ? (width - 20) / 2 : width;
      final desktopRefined =
          (platform ?? Theme.of(context).platform) == TargetPlatform.macOS &&
          constraints.maxWidth >= 800;
      final android =
          (platform ?? defaultTargetPlatform) == TargetPlatform.android;
      final refined = desktopRefined || android;
      void openRoute(String route) {
        final callback = onOpenRoute;
        if (callback != null) {
          callback(route);
        } else {
          context.pushNamed(route);
        }
      }

      Widget searchable(Widget child) {
        if ((platform ?? Theme.of(context).platform) != TargetPlatform.macOS) {
          return child;
        }
        return _SettingsSearch(
          width: width.toDouble(),
          actions: _searchActions(context, openRoute),
          row: (action) => _entry(
            key: 'settings-${action.id}',
            icon: action.icon,
            title: action.title,
            compact: true,
            subtitle: _essentialDescription(action.id),
            onTap: action.open,
          ),
          child: child,
        );
      }

      if (desktopRefined) {
        return searchable(
          _desktopSettings(
            context,
            width: width.toDouble(),
            inset: inset,
            openRoute: openRoute,
          ),
        );
      }

      final list = ListView(
        key: const PageStorageKey('cinema-settings-scroll'),
        padding: EdgeInsets.fromLTRB(inset, 6, inset, 32),
        children: [
          Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: width,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _groupSurface(
                    refined: refined,
                    child: Column(
                      children: [
                        _entry(
                          key: 'settings-sources',
                          icon: Icons.video_library_outlined,
                          title: '片源管理',
                          compact: refined,
                          subtitle:
                              sourceCount == null || enabledSourceCount == null
                              ? (refined ? '' : '电影和剧集的影视接口')
                              : '已启用 $enabledSourceCount / $sourceCount 个片源',
                          onTap: onSources,
                        ),
                        if ((platform ?? Theme.of(context).platform) ==
                            TargetPlatform.macOS)
                          _biliAccount(context),
                        if (store != null &&
                            (platform ?? Theme.of(context).platform) ==
                                TargetPlatform.macOS)
                          _subtitleEntry(context),
                        if (onTools != null)
                          _entry(
                            key: 'settings-tools-v2',
                            icon: Icons.tune_rounded,
                            title: '播放缓存与片库迁移',
                            compact: refined,
                            subtitle: refined ? '' : '影视订阅、批量导入、缓存与完整片库备份',
                            onTap: onTools!,
                          ),
                        if (!refined)
                          const Divider(height: 1, indent: 68, endIndent: 20),
                        _entry(
                          key: 'settings-appearance',
                          icon: Icons.blur_on_rounded,
                          title: '外观与透明度',
                          compact: refined,
                          subtitle: refined ? '' : '调整全局磨砂玻璃背景的透明度',
                          onTap: onAppearance,
                        ),
                        if (!android && !NakuDevice.isTV)
                          _animeNavigationToggle(compact: refined),
                        if (!refined)
                          const Divider(height: 1, indent: 68, endIndent: 20),
                        if (!android) const CinemaWindowCloseSettings(),
                        if (Theme.of(context).platform ==
                            TargetPlatform.macOS) ...[
                          if (!refined)
                            const Divider(height: 1, indent: 68, endIndent: 20),
                          _entry(
                            key: 'settings-desktop-window',
                            icon: Icons.visibility_off_outlined,
                            title: '窗口与快捷隐藏',
                            compact: refined,
                            subtitle: refined ? '' : '全局隐藏 / 显示快捷键、隐藏时暂停与整窗半透明',
                            onTap: () =>
                                showCinemaDesktopWindowSettings(context),
                          ),
                          _entry(
                            key: 'settings-homepod-audio',
                            icon: Icons.speaker_group_outlined,
                            title: 'HomePod 低延迟输出',
                            compact: refined,
                            subtitle: refined ? '' : '将整个 Mac 的声音送到 HomePod',
                            onTap: () =>
                                showCinemaHomePodAudioSettings(context),
                          ),
                        ],
                        if (!refined)
                          const Divider(height: 1, indent: 68, endIndent: 20),
                        if (!android)
                          _entry(
                            key: 'settings-updates',
                            icon: Icons.system_update_alt_rounded,
                            title: '软件更新',
                            compact: refined,
                            subtitle: refined ? '' : '检查新版本与更新记录',
                            onTap: onUpdates,
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 24),
                  Wrap(
                    spacing: 20,
                    runSpacing: 24,
                    children: [
                      for (final group in cinemaSettingsGroups)
                        SizedBox(
                          width: columnWidth,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Padding(
                                padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
                                child: Text(
                                  android && group.title == '动漫与同步'
                                      ? '账号与同步'
                                      : group.title,
                                  style: TextStyle(
                                    fontSize: refined ? 15 : 17,
                                    fontWeight: FontWeight.w600,
                                    color: refined
                                        ? CinemaTheme.muted
                                        : CinemaTheme.text,
                                  ),
                                ),
                              ),
                              _groupSurface(
                                refined: refined,
                                child: Column(
                                  children: [
                                    for (final destination
                                        in group.destinations)
                                      if ((!destination.androidOnly ||
                                              android) &&
                                          (NakuDevice.canDownload ||
                                              destination.id != 'downloads') &&
                                          (!android ||
                                              !{
                                                'rules',
                                                'danmaku',
                                                'keyboard',
                                              }.contains(destination.id)))
                                        _entry(
                                          key: 'settings-${destination.id}',
                                          icon: destination.icon,
                                          title: destination.title,
                                          compact: refined,
                                          subtitle: refined
                                              ? _essentialDescription(
                                                  destination.id,
                                                )
                                              : destination.description,
                                          onTap: () =>
                                              openRoute(destination.route),
                                        ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      );
      return searchable(list);
    },
  );

  List<_SettingAction> _searchActions(
    BuildContext context,
    ValueChanged<String> route,
  ) => [
    if (store != null)
      _SettingAction(
        'subtitle-appearance',
        '字幕大小与位置',
        Icons.subtitles_outlined,
        '字幕高度 字号 字体 subtitle',
        () => _subtitleDialog(context),
      ),
    _SettingAction(
      'homepod-audio',
      'HomePod 低延迟输出',
      Icons.speaker_group_outlined,
      '声音 音频 音响 声卡 扬声器 audio',
      () => showCinemaHomePodAudioSettings(context),
    ),
    _SettingAction(
      'sources',
      '片源管理',
      Icons.video_library_outlined,
      '线路 影视接口 原画 夸克',
      onSources,
    ),
    _SettingAction(
      'bilibili',
      'B 站账号',
      Icons.live_tv_outlined,
      '哔哩哔哩 bilibili 登录 扫码',
      () => showBiliLogin(context),
    ),
    _SettingAction(
      'appearance',
      '外观与透明度',
      Icons.blur_on_rounded,
      '磨砂 玻璃',
      onAppearance,
    ),
    _SettingAction(
      'desktop-window',
      '窗口与快捷隐藏',
      Icons.visibility_off_outlined,
      '快捷键 隐藏 半透明',
      () => showCinemaDesktopWindowSettings(context),
    ),
    _SettingAction(
      'updates',
      '软件更新',
      Icons.system_update_alt_rounded,
      '新版本 升级 检查更新',
      onUpdates,
    ),
    if (onTools != null)
      _SettingAction(
        'tools-v2',
        '播放缓存与片库迁移',
        Icons.tune_rounded,
        '影视订阅 导入 备份',
        onTools!,
      ),
    for (final group in cinemaSettingsGroups)
      for (final item in group.destinations)
        if (!item.androidOnly &&
            (item.id != 'downloads' || NakuDevice.canDownload))
          _SettingAction(
            item.id,
            item.title,
            item.icon,
            '${item.description} ${switch (item.id) {
              'decoder' => '硬解 软解 硬件加速 VideoToolbox hwdec',
              'storage' => '清除缓存 缓存上限 空间',
              'proxy' => 'VPN',
              'player' => '自动播放 画中画 广告 方向键 后台播放 隐身模式 长按',
              _ => '',
            }}',
            () => route(item.route),
          ),
  ];

  Widget _subtitleEntry(BuildContext context) => _entry(
    key: 'settings-subtitle-appearance',
    icon: Icons.subtitles_outlined,
    title: '字幕大小与位置',
    subtitle: '',
    compact: true,
    onTap: () => _subtitleDialog(context),
  );

  Future<void> _subtitleDialog(BuildContext context) async {
    final library = store!;
    var style = CinemaSubtitleAppearance.from(
      library.extras['subtitleAppearance'],
    );
    final result = await showDialog<CinemaSubtitleAppearance>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: const Text('字幕大小与位置'),
          content: SizedBox(
            width: 380,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    height: 156,
                    alignment: Alignment.bottomCenter,
                    padding: EdgeInsets.only(bottom: style.bottom * .55 + 8),
                    decoration: BoxDecoration(
                      color: Colors.black,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        '字幕预览',
                        style: TextStyle(
                          fontSize: style.fontSize,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Text('字幕大小  ${style.fontSize.round()}'),
                  Slider(
                    key: const ValueKey('subtitle-font-size'),
                    value: style.fontSize,
                    min: 18,
                    max: 64,
                    divisions: 46,
                    onChanged: (v) => update(
                      () => style = CinemaSubtitleAppearance(
                        fontSize: v,
                        bottom: style.bottom,
                      ),
                    ),
                  ),
                  Text('字幕高度  ${style.bottom.round()}'),
                  Slider(
                    key: const ValueKey('subtitle-bottom-position'),
                    value: style.bottom,
                    max: 160,
                    divisions: 80,
                    onChanged: (v) => update(
                      () => style = CinemaSubtitleAppearance(
                        fontSize: style.fontSize,
                        bottom: v,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () =>
                  update(() => style = const CinemaSubtitleAppearance()),
              child: const Text('恢复默认'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, style),
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
    if (result == null) return;
    try {
      await library.setExtra('subtitleAppearance', result.toJson());
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.maybeOf(
          context,
        )?.showSnackBar(const SnackBar(content: Text('字幕设置未能保存')));
      }
    }
  }

  Widget _desktopSettings(
    BuildContext context, {
    required double width,
    required double inset,
    required ValueChanged<String> openRoute,
  }) {
    final destinations = {
      for (final group in cinemaSettingsGroups)
        for (final destination in group.destinations)
          destination.id: destination,
    };
    Widget destination(String id) {
      final item = destinations[id]!;
      return _entry(
        key: 'settings-$id',
        icon: item.icon,
        title: item.title,
        compact: true,
        subtitle: _essentialDescription(id),
        onTap: () => openRoute(item.route),
      );
    }

    Widget group(String title, List<Widget> children) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 0, 10, 12),
          child: Semantics(
            header: true,
            child: Text(
              title,
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: CinemaTheme.text,
              ),
            ),
          ),
        ),
        ...children,
      ],
    );
    return ListView(
      key: const PageStorageKey('cinema-settings-scroll'),
      padding: EdgeInsets.fromLTRB(inset, 18, inset, 112),
      children: [
        Align(
          alignment: Alignment.topCenter,
          child: SizedBox(
            width: width,
            child: CinemaGlass(
              key: const ValueKey('cinema-settings-matte'),
              blur: false,
              interactive: false,
              radius: 24,
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        group('播放与片源', [
                          destination('quality'),
                          destination('player'),
                          if (store != null) _subtitleEntry(context),
                          destination('danmaku'),
                          _entry(
                            key: 'settings-sources',
                            icon: Icons.video_library_outlined,
                            title: '片源管理',
                            compact: true,
                            subtitle:
                                sourceCount == null ||
                                    enabledSourceCount == null
                                ? ''
                                : '已启用 $enabledSourceCount / $sourceCount 个片源',
                            onTap: onSources,
                          ),
                          _biliAccount(context),
                          if (onTools != null)
                            _entry(
                              key: 'settings-tools-v2',
                              icon: Icons.tune_rounded,
                              title: '播放缓存与片库迁移',
                              compact: true,
                              subtitle: '',
                              onTap: onTools!,
                            ),
                        ]),
                        const SizedBox(height: 34),
                        group('进阶与动漫', [
                          destination('super-resolution'),
                          destination('decoder'),
                          destination('keyboard'),
                          destination('rules'),
                          if (NakuDevice.canDownload) destination('downloads'),
                        ]),
                      ],
                    ),
                  ),
                  SizedBox(width: width >= 960 ? 64 : 32),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        group('外观与窗口', [
                          _animeNavigationToggle(compact: true),
                          _entry(
                            key: 'settings-appearance',
                            icon: Icons.blur_on_rounded,
                            title: '外观与透明度',
                            compact: true,
                            subtitle: '',
                            onTap: onAppearance,
                          ),
                          destination('interface'),
                          destination('theme'),
                          if (Theme.of(context).platform ==
                              TargetPlatform.macOS)
                            _entry(
                              key: 'settings-desktop-window',
                              icon: Icons.visibility_off_outlined,
                              title: '窗口与快捷隐藏',
                              compact: true,
                              subtitle: '',
                              onTap: () =>
                                  showCinemaDesktopWindowSettings(context),
                            ),
                          if (Theme.of(context).platform !=
                              TargetPlatform.macOS)
                            _entry(
                              key: 'settings-window-close-entry',
                              icon: Icons.close_rounded,
                              title: '关闭窗口时',
                              compact: true,
                              subtitle: '',
                              onTap: () => _openWindowClose(context),
                            ),
                        ]),
                        const SizedBox(height: 34),
                        group('系统与同步', [
                          _entry(
                            key: 'settings-homepod-audio',
                            icon: Icons.speaker_group_outlined,
                            title: 'HomePod 低延迟输出',
                            compact: true,
                            subtitle: '',
                            onTap: () =>
                                showCinemaHomePodAudioSettings(context),
                          ),
                          destination('sync'),
                          destination('proxy'),
                          destination('storage'),
                          _entry(
                            key: 'settings-updates',
                            icon: Icons.system_update_alt_rounded,
                            title: '软件更新',
                            compact: true,
                            subtitle: '',
                            onTap: onUpdates,
                          ),
                          destination('rule-updates'),
                          destination('about'),
                        ]),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _animeNavigationToggle({required bool compact}) {
    final preferences =
        navigationPreferences ?? CinemaNavigationPreferences.instance;
    return ListenableBuilder(
      listenable: preferences,
      builder: (context, _) => Column(
        children: [
          SwitchListTile.adaptive(
            key: const ValueKey('settings-anime-navigation'),
            contentPadding: EdgeInsets.symmetric(horizontal: compact ? 10 : 22),
            secondary: const Icon(
              Icons.animation_rounded,
              color: CinemaTheme.muted,
            ),
            title: const Text('显示动漫入口', style: TextStyle(fontSize: 14)),
            value: preferences.showAnime,
            onChanged: preferences.saving ? null : preferences.setShowAnime,
          ),
          if (preferences.error != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 0, 22, 10),
              child: Text(
                preferences.error!,
                style: const TextStyle(color: CinemaTheme.muted, fontSize: 12),
              ),
            ),
        ],
      ),
    );
  }

  void _openWindowClose(BuildContext context) => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      content: const SizedBox(width: 520, child: CinemaWindowCloseSettings()),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('完成'),
        ),
      ],
    ),
  );

  Widget _groupSurface({required bool refined, required Widget child}) =>
      refined ? child : CinemaGlass(blur: false, child: child);

  String _essentialDescription(String id) => switch (id) {
    'player' => '新打开播放器时生效',
    'super-resolution' => '支持情况取决于设备与视频输出',
    'decoder' => '需同时启用硬件解码',
    'keyboard' => '弹幕快捷键用于动漫',
    'downloads' => '动漫专用',
    'proxy' => '动漫代理；影视沿用系统代理',
    _ => '',
  };

  Widget _biliAccount(BuildContext context) {
    final account = CinemaBiliAccount.shared;
    return ListenableBuilder(
      listenable: account,
      builder: (context, _) => _entry(
        key: 'settings-bilibili',
        icon: Icons.live_tv_outlined,
        title: 'B 站账号',
        subtitle: account.signedIn
            ? '${account.label} · 自动选择最高画质'
            : account.label,
        compact: true,
        onTap: () => showBiliLogin(context),
      ),
    );
  }

  Widget _entry({
    required String key,
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
    bool compact = false,
  }) => Builder(
    builder: (context) => ListTile(
      key: ValueKey(key),
      contentPadding: EdgeInsets.symmetric(
        horizontal: compact ? 10 : 22,
        vertical: compact ? 8 : 14,
      ),
      minLeadingWidth: compact ? 20 : null,
      horizontalTitleGap: compact ? 12 : null,
      shape: compact
          ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(9))
          : null,
      leading: Icon(
        icon,
        color: compact || Theme.of(context).platform == TargetPlatform.macOS
            ? CinemaTheme.muted
            : CinemaTheme.accent,
        size: compact ? 19 : 23,
      ),
      title: Text(
        title,
        style: TextStyle(
          fontSize: compact ? 14 : null,
          fontWeight: FontWeight.w500,
        ),
      ),
      subtitle: subtitle.isEmpty
          ? null
          : Padding(
              padding: const EdgeInsets.only(top: 5),
              child: Text(
                subtitle,
                style: const TextStyle(color: CinemaTheme.muted, fontSize: 12),
              ),
            ),
      trailing: Icon(
        Icons.chevron_right_rounded,
        color: CinemaTheme.muted,
        size: compact ? 16 : 21,
      ),
      onTap: onTap,
    ),
  );
}

class _SettingAction {
  const _SettingAction(this.id, this.title, this.icon, this.terms, this.open);
  final String id, title, terms;
  final IconData icon;
  final VoidCallback open;
}

class _SettingsSearch extends StatefulWidget {
  const _SettingsSearch({
    required this.child,
    required this.width,
    required this.row,
    required this.actions,
  });
  final Widget child;
  final double width;
  final Widget Function(_SettingAction) row;
  final List<_SettingAction> actions;
  @override
  State<_SettingsSearch> createState() => _SettingsSearchState();
}

class _SettingsSearchState extends State<_SettingsSearch> {
  final _text = TextEditingController();
  final _focus = FocusNode();
  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _reset() {
    setState(_text.clear);
    _focus.requestFocus();
  }

  static String _normalize(String text) =>
      text.toLowerCase().replaceAll(RegExp(r'\s+'), '');

  @override
  Widget build(BuildContext context) {
    final query = _normalize(_text.text);
    final hits = [
      if (query.isNotEmpty) ...[
        for (final action in widget.actions)
          if (_normalize(action.title).contains(query)) action,
        for (final action in widget.actions)
          if (!_normalize(action.title).contains(query) &&
              _normalize(action.terms).contains(query))
            action,
      ],
    ];
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyF, meta: true):
            _focus.requestFocus,
        if (_text.text.isNotEmpty)
          const SingleActivator(LogicalKeyboardKey.escape): _reset,
      },
      child: Column(
        children: [
          SizedBox(
            width: widget.width,
            child: TextField(
              key: const ValueKey('settings-search'),
              controller: _text,
              focusNode: _focus,
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) {
                if (hits.isNotEmpty) hits.first.open();
              },
              textInputAction: TextInputAction.search,
              style: const TextStyle(fontSize: 14),
              decoration: InputDecoration(
                hintText: '搜索设置',
                isDense: true,
                filled: true,
                fillColor: const Color(0x12FFFFFF),
                prefixIcon: const Icon(Icons.search_rounded, size: 20),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(13),
                  borderSide: BorderSide.none,
                ),
                suffixIcon: _text.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: '清除搜索',
                        icon: const Icon(Icons.cancel_rounded, size: 18),
                        onPressed: _reset,
                      ),
              ),
            ),
          ),
          Expanded(
            child: query.isEmpty
                ? widget.child
                : SizedBox(
                    width: widget.width,
                    child: hits.isEmpty
                        ? const Center(
                            child: Text(
                              '没有匹配的设置',
                              style: TextStyle(color: CinemaTheme.muted),
                            ),
                          )
                        : ListView(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            children: hits.map(widget.row).toList(),
                          ),
                  ),
          ),
        ],
      ),
    );
  }
}
