import 'dart:async';
import 'package:flutter/material.dart';

import '../cinema_original_match.dart';
import '../cinema_original_search.dart';
import '../cinema_tv_focus.dart';

/// The two entry points (detail and playing) use the same explicit search.
/// Nothing is committed until the focused row is confirmed with the remote.
Future<OriginalEdition?> showMiniQualities(
  BuildContext context,
  OriginalLookup lookup, {
  String? playingHash,
}) async {
  if (!lookup.canBroadenCloud) return null;
  OriginalEdition? selected;
  unawaited(lookup.searchOtherQualities());
  try {
    selected = await showDialog<OriginalEdition>(
      context: context,
      builder: (context) => MiniQualityPicker(lookup, playingHash: playingHash),
    );
    return selected;
  } finally {
    lookup.closeOtherQualities(selected: selected);
  }
}

class MiniQualityPicker extends StatefulWidget {
  const MiniQualityPicker(this.lookup, {super.key, this.playingHash});
  final OriginalLookup lookup;
  final String? playingHash;

  @override
  State<MiniQualityPicker> createState() => _MiniQualityPickerState();
}

class _MiniQualityPickerState extends State<MiniQualityPicker> {
  final _firstChoice = FocusNode(debugLabel: 'Verified Mini file');
  String? _focusedOnArrival;
  OriginalLookup get lookup => widget.lookup;
  String? get playingHash => widget.playingHash;

  @override
  void dispose() {
    _firstChoice.dispose();
    super.dispose();
  }

  // Autofocus alone does not move away from the Back button when a
  // delayed result appears. Choose once, then leave focus attached to
  // the same file even if better versions arrive or the list reorders.
  void _focusOnArrival(List<OriginalEdition> rows) {
    if (rows.isEmpty) {
      _focusedOnArrival = null;
      return;
    }
    if (_focusedOnArrival != null) return;
    final target = _focusedOnArrival = rows.first.hash;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          _focusedOnArrival != target ||
          ModalRoute.of(context)?.isCurrent != true)
        return;
      if (_firstChoice.context != null) _firstChoice.requestFocus();
    });
  }

  @override
  Widget build(BuildContext context) => Dialog(
    backgroundColor: const Color(0xff17191e),
    insetPadding: const EdgeInsets.symmetric(horizontal: 48, vertical: 28),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 596, maxHeight: 462),
      child: Padding(
        padding: const EdgeInsets.all(22),
        child: ListenableBuilder(
          listenable: lookup,
          builder: (context, _) {
            final other = lookup.otherCloudFiles;
            final rows = [
              ...other,
              for (final file in lookup.cloudFiles)
                if (file.online?.miniVerified == true &&
                    file.online!.resolution.isNotEmpty &&
                    !other.any((e) => e.hash == file.hash))
                  file,
            ];
            _focusOnArrival(rows);
            final busy = lookup.otherCloudBusy;
            final hint = lookup.hasLowerDirectory
                ? lookup.cloudShares
                      .where((s) => s.lower != null)
                      .firstOrNull
                      ?.lower
                : null;
            final status = !lookup.canBroadenCloud
                ? 'Mac mini 已断开'
                : switch (lookup.otherCloudStatus) {
                    CloudAlternativeStatus.link ||
                    CloudAlternativeStatus.expired => '请在 Mac mini 登录夸克',
                    CloudAlternativeStatus.restricted => '夸克未允许读取',
                    CloudAlternativeStatus.unavailable => '目录暂时不可用',
                    _ => rows.isEmpty ? '暂无可播放的版本' : '没有找到其他清晰度',
                  };
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        '夸克原画',
                        style: TextStyle(
                          fontSize: 23,
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (!busy && lookup.canBroadenCloud)
                      TextButton(
                        style: CinemaTVButtons.style(),
                        onPressed: lookup.searchOtherQualities,
                        child: const Text('重新搜索'),
                      ),
                    const SizedBox(width: 10),
                    TextButton(
                      autofocus: rows.isEmpty,
                      style: CinemaTVButtons.style(),
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('返回'),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                if (busy)
                  const LinearProgressIndicator(minHeight: 2)
                else
                  const SizedBox(height: 2),
                if (busy || other.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        busy
                            ? hint == null
                                  ? '正在核对视频清晰度…'
                                  : '目录最高 ${hint.width}×${hint.height}，正在核对视频…'
                            : status,
                        style: const TextStyle(
                          fontSize: 17,
                          color: Color(0xffc0c6d2),
                        ),
                      ),
                    ),
                  ),
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      children: [
                        for (final file in rows)
                          Padding(
                            key: ValueKey('mini-quality-${file.hash}'),
                            padding: const EdgeInsets.only(top: 8),
                            child: TextButton(
                              focusNode: file.hash == _focusedOnArrival
                                  ? _firstChoice
                                  : null,
                              style: CinemaTVButtons.style(
                                chosen: file.hash == playingHash,
                                centered: false,
                              ),
                              onPressed: () => Navigator.of(context).pop(file),
                              child: Row(
                                children: [
                                  Icon(
                                    file.hash == playingHash
                                        ? Icons.check_rounded
                                        : Icons.play_arrow_rounded,
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Text(
                                      [
                                        if (file.bluRay1080) '蓝光',
                                        file.online!.resolution,
                                        if (file.online!.part case final part?)
                                          part == 1 ? '上' : '下',
                                        if (file.chineseSubtitles) '中字',
                                      ].join(' · '),
                                      style: const TextStyle(fontSize: 18),
                                    ),
                                  ),
                                  Text(
                                    '${(file.size / 1e9).toStringAsFixed(1)} GB',
                                    style: const TextStyle(fontSize: 16),
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    ),
  );
}
