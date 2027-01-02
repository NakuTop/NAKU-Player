import 'package:flutter/material.dart';

import 'cinema_cloud_index.dart';
import 'cinema_cloud_origin.dart';
import 'cinema_cloud_quark.dart';
import 'cinema_original_match.dart';
import 'cinema_original_search.dart';
import 'cinema_webview_page.dart';

Future<bool> showCloudSettings(BuildContext context) async {
  final settings = await CinemaCloudIndex.instance.configuration;
  if (!context.mounted) return false;
  return await showDialog<bool>(
        context: context,
        builder: (_) => _Settings(settings),
      ) ??
      false;
}

class _Settings extends StatefulWidget {
  const _Settings(this.config);
  final CinemaCloudConfig config;
  @override
  State<_Settings> createState() => _SettingsState();
}

class _SettingsState extends State<_Settings> {
  late bool bundled = widget.config.bundled, quark = widget.config.quark;
  late int limitGB = widget.config.quarkLimitGB;
  bool saving = false, checking = false;
  String? error;

  Future<void> connect() async {
    setState(() {
      checking = true;
      error = null;
    });
    try {
      // Reconnecting explicitly opens the provider even for stale sessions.
      var ok = !quark && await CinemaQuarkDrive.signedIn();
      if (!mounted) return;
      if (!ok) {
        await Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (ctx) => CinemaWebviewPage(
              title: '登录夸克后返回',
              url: CinemaQuarkDrive.view,
              mediaToolsEnabled: false,
              onClose: () => Navigator.pop(ctx),
            ),
          ),
        );
        if (!mounted) return;
        ok = await CinemaQuarkDrive.signedIn();
      }
      if (!mounted) return;
      if (ok) {
        quark = true;
      } else {
        error = '未确认夸克登录，请重试';
      }
    } catch (_) {
      error = '暂时无法连接夸克网盘';
    } finally {
      if (mounted) setState(() => checking = false);
    }
  }

  Future<void> save() async {
    setState(() {
      saving = true;
      error = null;
    });
    try {
      // Editing the Quark opt-in must not erase unrelated legacy settings.
      final c = widget.config;
      await CinemaCloudConfig(
        bundled: bundled,
        quark: quark,
        quarkLimitGB: limitGB,
        pan: c.pan,
        openList: c.openList,
        root: c.root,
        dav: c.dav,
        openToken: c.openToken,
        panToken: c.panToken,
        davAuth: c.davAuth,
      ).save();
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) {
        setState(() {
          saving = false;
          error = '设置未保存';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final busy = checking || saving;
    return AlertDialog(
      title: const Text('夸克网盘'),
      content: SizedBox(
        width: 400,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.cloud_outlined),
                  const SizedBox(width: 12),
                  Expanded(child: Text(quark ? '已关联' : '未关联')),
                  TextButton(
                    onPressed: busy ? null : connect,
                    child: Text(
                      checking
                          ? '确认中'
                          : quark
                          ? '重新登录'
                          : '登录并关联',
                    ),
                  ),
                  if (quark)
                    TextButton(
                      onPressed: busy
                          ? null
                          : () => setState(() {
                              quark = false;
                              error = null;
                            }),
                      child: const Text('断开关联'),
                    ),
                ],
              ),
              if (!quark)
                Text(
                  '关联后可读取支持免转存的原文件。',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              const Divider(height: 28),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: const Text('打开详情时自动搜索'),
                subtitle: const Text('按片名查询公开的夸克分享'),
                value: bundled,
                onChanged: busy ? null : (v) => setState(() => bundled = v),
              ),
              const Divider(height: 28),
              Row(
                children: [
                  const Expanded(child: Text('原画大小上限')),
                  MenuAnchor(
                    menuChildren: [
                      for (final gb in CinemaQuarkDrive.limitsGB)
                        MenuItemButton(
                          onPressed: busy
                              ? null
                              : () => setState(() => limitGB = gb),
                          trailingIcon: limitGB == gb
                              ? const Icon(Icons.check_rounded, size: 18)
                              : null,
                          child: Text(
                            gb == CinemaQuarkDrive.defaultLimitGB
                                ? '$gb GB（默认）'
                                : '$gb GB',
                          ),
                        ),
                    ],
                    builder: (context, controller, _) => FilledButton.tonalIcon(
                      key: const ValueKey('quark-size-limit'),
                      onPressed: busy
                          ? null
                          : () {
                              if (controller.isOpen) {
                                controller.close();
                              } else {
                                controller.open();
                              }
                            },
                      icon: const Icon(Icons.expand_more_rounded, size: 18),
                      iconAlignment: IconAlignment.end,
                      label: Text('$limitGB GB'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                '仅搜索小于 $limitGB GB 的单部电影或单集。调高上限可找到更多版本，大文件更依赖持续网速，起播和拖动时可能缓冲更久。',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                  height: 1.5,
                ),
              ),
              if (error != null)
                Text(
                  error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: saving ? null : () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: busy ? null : save, child: const Text('保存')),
      ],
    );
  }
}

typedef _Choice = ({OriginalEdition edition, CloudMedia media, bool slow});

/// Hide duplicate rows only in the picker. The engine retains every source
/// and grant for retries. Equal names or lengths alone are not identities.
List<_Choice> _choices(OriginalLookup lookup, int limitGB) {
  final now = DateTime.now();
  final ranked = <_Choice>[];
  for (final edition in lookup.cloudFiles) {
    final media = edition.online?.cloud;
    if (edition.transport != OriginalTransport.cloud ||
        media == null ||
        media.service != CinemaQuarkDrive.service ||
        media.id != edition.online?.uri ||
        !CinemaQuarkDrive.acceptsSize(media.length, limitGB: limitGB) ||
        media.length != edition.size) {
      continue;
    }
    ranked.add((edition: edition, media: media, slow: media.limitedAt(now)));
  }
  ranked.sort((a, b) {
    if (a.media.manualOnly != b.media.manualOnly) {
      return a.media.manualOnly ? 1 : -1;
    }
    final measuredA = a.media.verifiedSize.isNotEmpty;
    final measuredB = b.media.verifiedSize.isNotEmpty;
    if (measuredA != measuredB) return measuredA ? -1 : 1;
    if (measuredA && measuredB && a.media.bluRay1080 != b.media.bluRay1080 &&
        !a.media.supplemental && !b.media.supplemental) {
      return a.media.bluRay1080 ? 1 : -1;
    }
    if ((a.media.dvProfile == 5) != (b.media.dvProfile == 5)) {
      return a.media.dvProfile == 5 ? 1 : -1;
    }
    if (a.slow != b.slow) return a.slow ? 1 : -1;
    final size = a.edition.size.compareTo(b.edition.size);
    return size != 0 ? size : a.edition.hash.compareTo(b.edition.hash);
  });
  final unique = <_Choice>[];
  for (final choice in ranked) {
    if (unique.any(
      (c) =>
          c.edition.hash == choice.edition.hash ||
          c.media.likelySamePayload(choice.media),
    )) {
      continue;
    }
    unique.add(choice);
  }
  return unique;
}

class _NoMovies extends StatelessWidget {
  const _NoMovies(this.lookup, this.settings);
  final OriginalLookup lookup;
  final VoidCallback settings;

  @override
  Widget build(BuildContext context) {
    final hits = lookup.cloudShares.where(
      (hit) => hit.link.host == 'pan.quark.cn',
    );
    final files = hits
        .expand((hit) => hit.files)
        .where((f) => !f.needsIdentity);
    final lower = hits
        .map((hit) => hit.lower)
        .whereType<QuarkFile>()
        .fold<QuarkFile?>(
          null,
          (a, b) => a == null || a.width < b.width ? b : a,
        );
    final skipped = hits.map((hit) => hit.smallestSkipped).whereType<int>();
    final suggested = !lookup.cloudBusy && files.isEmpty
        ? CinemaQuarkDrive.limitsGB
              .where(
                (gb) => skipped.any(
                  (size) => CinemaQuarkDrive.acceptsSize(size, limitGB: gb),
                ),
              )
              .firstOrNull
        : null;
    final expired = files.any((f) => f.blocked == 401 || f.blocked == 31001);
    final needsLogin = files.any((f) => f.blocked == null && f.resolve == null);
    String message() {
      if (expired) return '夸克登录已过期';
      if (needsLogin) return '目录已匹配，关联夸克后可检查原文件';
      if (lookup.cloudBusy ||
          (lookup.work == null && !lookup.done && hits.isEmpty)) {
        return '正在匹配原画…';
      }
      if (files.any((f) => f.blocked == 23018)) {
        return '目录已匹配，夸克未开放免转存读取';
      }
      if (files.isNotEmpty) return '目录已匹配，原文件暂时无法读取';
      if (suggested != null) {
        return '调高至 $suggested GB 可继续检查较大的同名文件';
      }
      if (lower != null) {
        return '目录最高 ${lower.width}×${lower.height}，未找到 4K 或蓝光 1080p';
      }
      if (lookup.cloudErrors.isNotEmpty || hits.any((hit) => hit.failed)) {
        return '部分夸克分享暂时无法核对，请重试';
      }
      return '未找到可读取的 4K 或蓝光 1080p';
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(message(), textAlign: TextAlign.center),
          if (suggested != null)
            TextButton(onPressed: settings, child: const Text('调整大小上限')),
          if (expired || needsLogin)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: FilledButton.tonal(
                onPressed: settings,
                child: Text(expired ? '重新关联' : '关联夸克'),
              ),
            ),
        ],
      ),
    );
  }
}

Future<OriginalEdition?> showCloudMovies(
  BuildContext context,
  OriginalLookup lookup,
) {
  lookup.ensureCloudSearch();
  return showDialog<OriginalEdition>(
    context: context,
    builder: (ctx) => ListenableBuilder(
      listenable: lookup,
      builder: (context, _) {
        final limitGB = CinemaCloudIndex.instance.quarkLimitGB;
        final files = _choices(lookup, limitGB);
        final ranges = {
          for (final hit in lookup.cloudShares)
            if (hit.seasonEpisodes.length >= 2)
              for (final id in hit.mediaIds) id: hit.episodeRange(lookup.work?.season),
        };
        void retry() => lookup.refreshCloud(explicit: true);
        Future<void> settings() async {
          if (await showCloudSettings(ctx) && ctx.mounted) retry();
        }

        return AlertDialog(
          title: Row(
            children: [
              const Expanded(child: Text('夸克原画')),
              IconButton(
                tooltip: '重新搜索',
                onPressed: lookup.cloudBusy ? null : retry,
                icon: const Icon(Icons.refresh_rounded),
              ),
              Tooltip(
                message: '夸克设置',
                child: TextButton.icon(
                  onPressed: settings,
                  icon: const Icon(Icons.tune_rounded, size: 18),
                  label: Text('小于 $limitGB GB'),
                ),
              ),
            ],
          ),
          content: SizedBox(
            width: 500,
            child: ListView(
              shrinkWrap: true,
              children: [
                if (lookup.cloudBusy) const LinearProgressIndicator(),
                if (files.isEmpty) _NoMovies(lookup, settings),
                for (final file in files)
                  ListTile(
                    key: ValueKey(file.edition.hash),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                    leading: const Icon(Icons.play_circle_outline_rounded),
                    title: Text(
                      [
                        if (file.media.verifiedSize.isNotEmpty)
                          file.media.bluRay1080
                              ? (file.media.verifiedSize == '1920×1080'
                                  ? '蓝光 1080p · 1920×1080'
                                  : file.edition.bluRayLabel)
                              : '4K · ${file.media.verifiedSize}${file.media.dvProfile == 5 ? " · 杜比视界 P5" : ""}'
                        else if (file.media.directorySize.isNotEmpty)
                          '目录 ${file.media.directorySize}'
                        else
                          '分辨率待测',
                        if (file.edition.size >= limitGB * 1000000000 - 5000000)
                          '< $limitGB GB'
                        else
                          '${(file.edition.size / 1e9).toStringAsFixed(2)} GB',
                        if (ranges[file.media.id] case final label? when label.isNotEmpty) label,
                        if (file.media.manualOnly) '需核对片名或集数',
                        if (file.slow) '读取较慢',
                      ].join(' · '),
                    ),
                    subtitle: Text(
                      file.edition.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: () => Navigator.pop(ctx, file.edition),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('关闭'),
            ),
          ],
        );
      },
    ),
  );
}
