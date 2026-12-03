import 'package:flutter/material.dart';
import 'package:kazumi/features/cinema/cinema_media_routing.dart';
import 'package:kazumi/request/core/dio_factory.dart';
import 'package:kazumi/request/core/network_config.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:kazumi/bean/dialog/dialog_helper.dart';
import 'package:kazumi/bean/settings/network_mirror_settings.dart';
import 'package:kazumi/bean/settings/settings_detail_scaffold.dart';
import 'package:kazumi/bean/settings/settings_list.dart';
import 'package:kazumi/services/network/macos_system_proxy.dart';
import 'package:kazumi/services/network/proxy_manager.dart';
import 'package:kazumi/services/storage/storage.dart';

class ProxySettingsPage extends StatefulWidget {
  const ProxySettingsPage({super.key});

  @override
  State<ProxySettingsPage> createState() => _ProxySettingsPageState();
}

class _ProxySettingsPageState extends State<ProxySettingsPage> {
  Future<void> _setProxyEnabled(bool value) async {
    if (value && !GStorage.getSetting(SettingsKeys.proxyConfigured)) {
      KazumiDialog.showToast(message: '请先在代理配置中完成测试');
      return;
    }
    await GStorage.putSetting(SettingsKeys.proxyEnable, value);
    if (value) {
      ProxyManager.applyProxy();
    } else {
      ProxyManager.clearProxy();
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final proxyEnabled = GStorage.getSetting(SettingsKeys.proxyEnable);
    return SettingsDetailScaffold(
      title: const Text('网络设置'),
      body: SettingsList(
        sections: [
          const NetworkMirrorSettings(),
          SettingsSection(
            title: const Text('视频连接'),
            tiles: [
              if (Theme.of(context).platform == TargetPlatform.macOS)
                SettingsTile.switchTile(
                  leading: Icons.alt_route_rounded,
                  title: const Text('手动播放与下载自动选择连接'),
                  description: ValueListenableBuilder<int>(
                    valueListenable: MacOSSystemProxy.changes,
                    builder: (context, revision, _) {
                      if (NetworkConfig.fromSettings().hasProxy) {
                        return const Text('优先直连，失败时尝试播放器代理');
                      }
                      if (MacOSSystemProxy.hasHTTPProxy) {
                        return const Text('优先直连，失败时尝试 macOS 系统代理');
                      }
                      return const Text('当前仅直连，可在 macOS 或下方配置代理');
                    },
                  ),
                  initialValue: GStorage.getSetting(
                    SettingsKeys.mediaAutoRouting,
                  ),
                  onToggle: (value) async {
                    await GStorage.putSetting(
                      SettingsKeys.mediaAutoRouting,
                      value ?? true,
                    );
                    CinemaMediaRouter.instance.close();
                    if (mounted) setState(() {});
                  },
                ),
              SettingsTile.switchTile(
                leading: Icons.video_settings_rounded,
                title: const Text('视频直连'),
                enabled:
                    Theme.of(context).platform != TargetPlatform.macOS ||
                    !GStorage.getSetting(SettingsKeys.mediaAutoRouting),
                description: const Text(
                  '手动播放和下载使用直连；关闭时跟随代理设置。',
                ),
                initialValue: GStorage.getSetting(
                  SettingsKeys.mediaDirectConnection,
                ),
                onToggle: (value) async {
                  await GStorage.putSetting(
                    SettingsKeys.mediaDirectConnection,
                    value ?? false,
                  );
                  DioFactory.resetDownloadClient();
                  if (mounted) setState(() {});
                },
              ),
            ],
          ),
          SettingsSection(
            title: const Text('代理'),
            tiles: [
              SettingsTile.switchTile(
                leading: Icons.vpn_key_rounded,
                onToggle: (value) => _setProxyEnabled(value ?? !proxyEnabled),
                title: const Text('启用代理'),
                description: const Text('启用后网络请求将通过代理服务器'),
                initialValue: proxyEnabled,
              ),
              SettingsTile(
                leading: Icons.tune_rounded,
                onPressed: (_) async {
                  await context.pushNamed('/settings/proxy/editor');
                  if (mounted) setState(() {});
                },
                title: const Text('代理配置'),
                description: const Text('配置代理服务器地址和认证信息'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
