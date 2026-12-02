import 'package:flutter_test/flutter_test.dart';
import 'package:kazumi/request/config/api_endpoints.dart';
import 'package:kazumi/services/update/auto_updater.dart';

void main() {
  test('The Windows installer picker accepts a base-specific delta EXE', () {
    const delta = {
      'name': 'NAKUPlayer-3.2.55-Windows-x64-from-3.2.50-Delta-Setup.exe',
      'browser_download_url':
          'https://github.com/NakuTop/NAKU-Player/releases/download/'
          'v3.2.55-windows/NAKUPlayer-3.2.55-Windows-x64-from-3.2.50-Delta-Setup.exe',
      'digest': 'sha256:21b5ad25a6ea931ebe53c60c7f1e49fb491f303330f4640366698960e0ea0c53',
    };
    final asset = getUpdateAssetForType(
      [delta],
      InstallationType.windowsInstaller,
    );
    expect(getUpdateDownloadUrlFromAsset(asset), delta['browser_download_url']);
    expect(getUpdateFileHashFromAsset(asset!), delta['digest']!.substring(7));
    expect(getUpdateAssetForType([delta], InstallationType.windowsPortable), isNull);
  });

  test('Windows uses its own NAKU feed and selects exact package types', () {
    expect(
      Uri.parse(ApiEndpoints.windowsApp).host,
      'raw.githubusercontent.com',
    );
    expect(
      Uri.parse(ApiEndpoints.windowsApp).path,
      '/NakuTop/NAKU-Player/main/windows-update.json',
    );
    final assets = <Map<String, dynamic>>[
      {'name': 'NAKUPlayer-3.2.0-macOS-universal.zip'},
      {'name': 'NAKUPlayer-3.2.0-Android-Mobile.apk'},
      {'name': 'NAKUPlayer-3.2.0-Windows-x64-portable.zip'},
      {'name': 'NAKUPlayer-3.2.0-Windows-x64-Setup.exe'},
    ];
    expect(
      getUpdateAssetForType(assets, InstallationType.windowsInstaller)?['name'],
      'NAKUPlayer-3.2.0-Windows-x64-Setup.exe',
    );
    expect(
      getUpdateAssetForType(assets, InstallationType.windowsPortable)?['name'],
      'NAKUPlayer-3.2.0-Windows-x64-portable.zip',
    );
    expect(
      getUpdateAssetForType(
        assets.take(2).toList(),
        InstallationType.windowsInstaller,
      ),
      isNull,
    );
    expect(getUpdateAssetForType(assets, InstallationType.windowsMsix), isNull);
  });
}
