import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:kazumi/bean/settings/settings_detail_scaffold.dart';
import 'package:kazumi/features/cinema/cinema_nas_sync.dart';
import 'package:kazumi/features/cinema/cinema_settings_host_binding.dart';
import 'sync_settings_widgets.dart';

/// One account service for movie, TV, anime and NAS library records.
class SyncSettingsPage extends StatelessWidget {
  const SyncSettingsPage({
    super.key,
    this.sync,
    this.onConnectNAS,
    this.onBackup,
  });
  final CinemaNASSync? sync;
  final VoidCallback? onConnectNAS, onBackup;

  @override
  Widget build(BuildContext context) {
    final host = CinemaSettingsHostBinding.instance;
    final account = sync ?? host.accountSync;
    void connect() {
      if (onConnectNAS != null) {
        onConnectNAS!();
        return;
      }
      if (!host.openNASAccount()) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('请先返回主界面，再打开 NAS 账号登录。')));
      }
    }

    void backup() {
      if (onBackup != null) {
        onBackup!();
        return;
      }
      if (!host.openLibraryBackup()) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('请先返回主界面，再打开完整片库备份。')));
      }
    }

    Widget content(BuildContext context) => SyncPageBody(
      children: [
        _accountCard(context, account, connect),
        Card(
          child: ListTile(
            leading: const Icon(Icons.backup_outlined),
            title: const Text('片库备份与迁移'),
            subtitle: const Text('导出或恢复片库、片源与设置'),
            trailing: const Icon(Icons.chevron_right),
            onTap: backup,
          ),
        ),
        ExpansionTile(
          title: const Text('其他动漫同步服务'),
          children: [
            ListTile(
              title: const Text('Bangumi 追番状态'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.pushNamed('/settings/bangumi/'),
            ),
            ListTile(
              title: const Text('WebDAV 动漫同步'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.pushNamed('/settings/webdav/'),
            ),
          ],
        ),
      ],
    );
    return SettingsDetailScaffold(
      title: const Text('同步与备份'),
      body: account == null
          ? Builder(builder: content)
          : ListenableBuilder(
              listenable: account,
              builder: (context, _) => content(context),
            ),
    );
  }

  Widget _accountCard(
    BuildContext context,
    CinemaNASSync? account,
    VoidCallback connect,
  ) {
    final theme = Theme.of(context);
    final connected = account?.accountConnected == true;
    final syncing = account?.busy == true;
    final failed = account?.needsAttention == true;
    final canSync = account?.canSyncNow == true;
    final lastSuccess = account?.lastSuccess;
    final status = switch ((syncing, failed, connected, lastSuccess)) {
      (true, _, _, _) => '正在同步…',
      (_, true, _, _) => '同步失败',
      (_, _, false, _) => '登录 NAS 后同步',
      (_, _, true, final DateTime time) =>
        '已同步 · ${_lastSyncTime(context, time)}',
      _ => '已连接 · 等待首次同步',
    };
    final statusColor = failed && !syncing
        ? theme.colorScheme.error
        : theme.colorScheme.onSurfaceVariant;
    return Card(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('观看记录与收藏', style: theme.textTheme.titleLarge),
                const SizedBox(height: 8),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    status,
                    key: const ValueKey('nas-sync-status'),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: statusColor,
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (account != null && connected && (canSync || syncing))
                      FilledButton.icon(
                        key: const ValueKey('nas-sync-now'),
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(120, 44),
                        ),
                        onPressed: canSync && !syncing ? account.syncNow : null,
                        icon:
                            syncing && !MediaQuery.disableAnimationsOf(context)
                            ? const SizedBox.square(
                                dimension: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.sync_rounded),
                        label: Text(failed && !syncing ? '重试' : '立即同步'),
                      ),
                    if (connected && (canSync || syncing))
                      TextButton(
                        onPressed: connect,
                        child: const Text('管理 NAS 账号'),
                      )
                    else
                      FilledButton.icon(
                        onPressed: connect,
                        icon: const Icon(Icons.dns_outlined),
                        label: Text(connected ? '管理 NAS 账号' : '登录 NAS 账号'),
                      ),
                  ],
                ),
                if (account != null && connected) ...[
                  const SizedBox(height: 12),
                  const Divider(),
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('自动同步历史与收藏'),
                    value: account.enabled,
                    onChanged:
                        syncing || account.account == null || account.paused
                        ? null
                        : (value) => unawaited(account.setEnabled(value)),
                  ),
                ],
              ],
            ),
          ),
          if (account != null && (connected || failed))
            ExpansionTile(
              title: const Text('同步详情'),
              tilePadding: const EdgeInsets.symmetric(horizontal: 20),
              childrenPadding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
              expandedCrossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (failed)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      account.status,
                      style: TextStyle(color: statusColor),
                    ),
                  ),
                if (lastSuccess != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      '上次成功同步 · ${_lastSyncTime(context, lastSuccess, relative: false)}',
                    ),
                  ),
                const Text('收藏与观看进度会在同一 NAS 账号下共享。下载的视频保存在当前设备。'),
              ],
            ),
        ],
      ),
    );
  }

  String _lastSyncTime(
    BuildContext context,
    DateTime time, {
    bool relative = true,
  }) {
    final now = DateTime.now(), local = time.toLocal();
    final elapsed = now.difference(local);
    if (relative &&
        !elapsed.isNegative &&
        elapsed < const Duration(minutes: 1)) {
      return '刚刚';
    }
    final l10n = MaterialLocalizations.of(context);
    final clock = l10n.formatTimeOfDay(
      TimeOfDay.fromDateTime(local),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );
    if (DateUtils.isSameDay(now, local)) return clock;
    return '${l10n.formatCompactDate(local)} $clock';
  }
}
