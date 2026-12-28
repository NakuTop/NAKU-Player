# 构建、签名与发布

发布仓库：`NakuTop/NAKU-Player`。更新 Feed：
`https://raw.githubusercontent.com/NakuTop/NAKU-Player/main/appcast.xml`。

## 版本与构建

以下以 `1.0.0+7` 为例。构建号必须大于上一版本；包版本、Git tag、更新目录和发布说明必须一致。先更新 `pubspec.yaml`、CHANGELOG 与版本相关资料，再运行仓库约定的检查：

```sh
flutter pub get
(cd macos && pod install)
flutter test --no-pub test/features/cinema test/bangumi_search_request_test.dart
flutter analyze --no-pub lib/features/cinema test/features/cinema
flutter build macos --release --no-pub
```

使用仓库指定的 Flutter / Dart、Xcode 和已提交的 `macos/Podfile.lock`。网络测试单独启用，并区分接口访问、实际视频播放、双方同步和更新安装链路的验收结果。不要把本地两客户端测试表述为已通过真实跨国网络验收。

1.9.0 起在 `pubspec.yaml` 中按项目关闭 SwiftPM，macOS 原生依赖统一通过 CocoaPods 构建。`Podfile` 为锁定的 media-kit 版本显式加入上游 C 桥接文件及公开头文件，保持其 `mpv/` 目录结构；不修改全局插件缓存。切换构建方式时应清理旧的构建产物，避免 SwiftPM 残留的同名 `.swiftmodule` 优先于 CocoaPods 框架被载入。本版本包含新的钥匙串原生通道，不能复用旧版应用宿主。

如果受限构建环境无法打开 `.xcworkspace`，在 `flutter pub get` 和 `pod install` 后，可从仓库根目录按顺序构建 Pods 和应用项目；两个命令必须使用相同的产物目录：

```sh
xcodebuild build -project macos/Pods/Pods.xcodeproj -target Pods-Runner \
  -configuration Release -sdk macosx -arch arm64 \
  ONLY_ACTIVE_ARCH=NO \
  SYMROOT="$PWD/build/macos/Build/Products" \
  OBJROOT="$PWD/build/macos/Build/Intermediates.noindex"
xcodebuild build -project macos/Runner.xcodeproj -scheme Runner \
  -configuration Release -sdk macosx -destination 'generic/platform=macOS' \
  -derivedDataPath build/macos ARCHS=arm64 ONLY_ACTIVE_ARCH=NO \
  SYMROOT="$PWD/build/macos/Build/Products" \
  OBJROOT="$PWD/build/macos/Build/Intermediates.noindex"
```

这仍是完整的原生与 Flutter 构建。系统缓存目录权限需由宿主授权，不应通过改动依赖代码绕过。

## 弹幕服务配置

弹弹play 的在线接口需要本项目自己的 AppId / AppSecret，用户无需登录不等于接口无需应用签名。按[官方接入文档](https://doc.dandanplay.com/open/)前往[开发者平台](https://dev.dandanplay.com)申请；不要提取或复用其他应用的凭据。

macOS 1.9.0 起也可在设置的弹弹play项目中填写、保存和测试连接。运行时配置仅写入本机钥匙串，不进入 Hive/WebDAV/导出；其他平台暂保留编译时配置。1.9.1 起 Bilibili 自动匹配、公开弹幕和本地文件导入独立可用，见[使用说明](DOWNLOADS_AND_DANMAKU.md)。

本项目保留编译时配置 `DANDANAPI_APPID` 和 `DANDANAPI_KEY`。将这两个字段保存在仓库之外、仅发布者可读的私有 JSON 文件，用环境变量 `NAKU_PRIVATE_DEFINES` 指向该文件，然后构建：

```sh
flutter build macos --release --no-pub \
  --dart-define-from-file="$NAKU_PRIVATE_DEFINES"
```

不要把私有配置、实际字段值或展开后的构建命令写入 Git、日志或发布附件；CI 应使用本项目自己的保密配置。客户端编译时配置不是服务端密钥保险库，应遵守弹弹play 对客户端应用的授权要求。

缺少任意一个字段时，应用不会发送空凭据签名请求，动漫播放会改用 Bilibili 自动匹配。设置将弹弹play标为可选服务；普通视频播放、已有离线弹幕和弹幕显示设置仍保留。配置齐全的提示只表示字段存在，不代表服务连接或作品匹配已通过验收。弹弹play分集匹配仍保留上游约定；Bilibili 使用 Bangumi 作品映射及 API 返回的实际集号，不拼接弹幕编号。

## 代码签名与打包

构建完成后，先完成应用及嵌套框架、Sparkle XPC 服务和辅助程序的代码签名。签名时保留应用所需的 App Sandbox、网络和 Sparkle mach-lookup entitlements；不要用 `codesign --deep --sign` 代替逐层签名。正式使用 Developer ID 时，再完成 Apple 公证与 stapling，然后打包。

`package_macos.py` 校验已签名的成品并打包。主程序、Flutter 框架、Sparkle、XPC、辅助工具及内置声卡安装包中的驱动和代理都必须仅含 arm64。脚本验证原版、暂存副本和 ZIP 解压后的签名，并用 `hdiutil verify` 验证 DMG。打包阶段不重签、不访问钥匙串，也不发布文件。

在仓库根目录执行，输出目录可自行指定：

```sh
python3 scripts/package_macos.py --help
python3 -m py_compile scripts/package_macos.py
python3 scripts/package_macos.py \
  --app build/macos/Build/Products/Release/NAKUPlayer.app \
  --output artifacts/1.0.0 \
  --version 1.0.0
(cd artifacts/1.0.0 && shasum -a 256 -c SHA256SUMS)
```

输出：

- `NAKUPlayer-1.0.0-macOS-arm64.zip`：Sparkle 更新归档，同时可手动解压安装。
- `NAKUPlayer-1.0.0-macOS-arm64.dmg`：常规下载安装包。
- `INSTALL-zh-CN.txt`：简短安装和一起看说明。
- `SHA256SUMS`：上述文件的 SHA-256。

两个归档均包含展示名为 `NAKU播放器.app` 的应用、`Applications` 链接和安装说明。脚本拒绝覆盖已有同名成品；重新打包时请使用新目录或明确移走旧文件。打包不包含工作区路径、用户数据、发布私钥或本机配置。

受限环境无法使用磁盘映像服务时可加 `--zip-only`，仅生成同样经过架构、原始签名、复制与解压签名校验的 ZIP。此时不生成或宣称校验了 DMG；ZIP 可手动安装，也可作为 Sparkle 更新归档。

本地 ad-hoc 代码签名不等于 Developer ID 签名或 Apple 公证。默认安装说明准确标明当前 ad-hoc 状态；未来切换到公证发行时，发布者须同步更新安装说明。Sparkle 的发布签名用来验证更新的发布者和内容，不能替代 Apple 公证。

## Sparkle 更新签名

从 [Sparkle 官方发行页](https://github.com/sparkle-project/Sparkle/releases) 获取签名工具。当前签名工具为 2.10.0，应用运行时 CocoaPods 锁定 2.9.6；使用 Ed25519 更新签名。私钥仅保留在发布机器的 macOS 登录钥匙串，account 为 `NakuTop.NAKUPlayer`。不要导出到源码、日志或 Release，也不要为常规升级生成替代密钥。应用 `Info.plist` 中的 `SUPublicEDKey` 必须对应这个 account。

设置实际工具目录，然后签署最终 ZIP：

```sh
NAKU_SPARKLE_BIN=/path/to/Sparkle/bin
"$NAKU_SPARKLE_BIN/sign_update" --account NakuTop.NAKUPlayer \
  artifacts/1.0.0/NAKUPlayer-1.0.0-macOS-arm64.zip
```

工具返回可公开的 `sparkle:edSignature` 和 `length`。将其原样填入下列模板，替换占位值；`sparkle:version` 为构建号，`sparkle:shortVersionString` 为用户可见版本号。ZIP URL 必须指向已经存在且可匿名下载的正式 Release 资产。

```xml
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>NAKU播放器</title>
    <link>https://github.com/NakuTop/NAKU-Player</link>
    <description>NAKU播放器 macOS 更新</description>
    <item>
      <title>NAKU播放器 1.0.0</title>
      <sparkle:version>7</sparkle:version>
      <sparkle:shortVersionString>1.0.0</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>13.0</sparkle:minimumSystemVersion>
      <sparkle:hardwareRequirements>arm64</sparkle:hardwareRequirements>
      <description><![CDATA[此处填写本版本更新说明。]]></description>
      <enclosure
        url="https://github.com/NakuTop/NAKU-Player/releases/download/v1.0.0/NAKUPlayer-1.0.0-macOS-arm64.zip"
        length="REPLACE_WITH_EXACT_BYTE_LENGTH"
        type="application/octet-stream"
        sparkle:edSignature="REPLACE_WITH_ARCHIVE_SIGNATURE" />
    </item>
  </channel>
</rss>
```

先验证 ZIP 签名，再为最终 XML 嵌入签名。以下 `ARCHIVE_SIGNATURE` 是上一步的公开签名，不是私钥：

```sh
"$NAKU_SPARKLE_BIN/sign_update" --account NakuTop.NAKUPlayer --verify \
  artifacts/1.0.0/NAKUPlayer-1.0.0-macOS-arm64.zip 'ARCHIVE_SIGNATURE'
"$NAKU_SPARKLE_BIN/sign_update" --account NakuTop.NAKUPlayer appcast.xml
"$NAKU_SPARKLE_BIN/sign_update" --account NakuTop.NAKUPlayer --verify appcast.xml
```

签署 XML 后不要格式化、改变换行或修改内容。任何后续修改都必须重新签署并验证。应用开启 `SURequireSignedFeed` 与更新归档签名验证，必须同时发布正确签名的 Feed 和 ZIP。不要将归档签名错填为 XML 签名，也不要把 DMG 的签名填入 ZIP enclosure。

## GitHub 与安装验收

1. 审阅并提交最终源码，创建 `v1.0.0` tag，确保它对应实际构建来源，保留 GPL 和所有依赖许可证。源码中不得包含私人凭据或用户观看记录。
2. 导出该 tag 的源码 ZIP，把源码 ZIP 的 SHA-256 加入 `SHA256SUMS`，然后再次验证所有条目。例如：

   ```sh
   git archive --format=zip --prefix=NAKU-Player-1.0.0/ v1.0.0 \
     > artifacts/1.0.0/NAKU-Player-1.0.0-source.zip
   (cd artifacts/1.0.0 && shasum -a 256 NAKU-Player-1.0.0-source.zip >> SHA256SUMS)
   (cd artifacts/1.0.0 && shasum -a 256 -c SHA256SUMS)
   ```

3. 发布非草稿、非预发布的 GitHub Release，上传 ZIP、DMG、源码 ZIP、安装说明与校验清单。不要覆盖已发布的同版本归档；修复应递增版本和构建号。
4. 在未携带 GitHub 身份凭据的请求中下载正式资产，核对字节长度和 SHA-256。带认证的 `gh` 元数据查询不能替代匿名资产下载验证。
5. 资产可访问后提交已签名的 `appcast.xml` 到 `main`，从实际 Feed URL 下载，再验证 XML 签名。
6. 用前一构建实际执行“软件更新 → 检查更新 → 安装”，验证应用重启、版本和用户片源 / 收藏 / 历史保留，再检查最新版状态。仅看到“已经是最新版”不构成完整升级验收。

原 Kazumi 的多平台发布工作流保留在 `docs/` 文本归档中，不在本仓库自动执行。独立仓库不需要、也不包含上游 Bangumi 镜像或弹幕私钥。

## 本机应用副本清理

日常使用只保留 `/Applications/NAKU播放器.app`。构建和升级验证产生的 `.app` 会被 Spotlight / Launch Services 识别，不能把历史副本直接留作备份。验证后应先用 `ditto` 压缩归档、解压逐文件校验，确认没有进程使用旧路径，再按旧路径注销 Launch Services 并移除已归档的展开副本。备份 ZIP 放在 `.noindex` 目录；不得删除用户的片源、收藏、历史或签名钥匙。

验收鼠标问题时必须包含实际鼠标点击，AX 语义按钮调用成功不能替代鼠标命中测试。自动化工具无法发送有效坐标点击时，应记录限制并让用户测试已安装的具体版本。

## 差分更新（后续 macOS 正式发布必做）

macOS 3.1.1 起默认自动检查并后台下载更新，归档校验完成后弹出安装窗口，播放期间保留重启保护。对已有安装只迁移一次自动下载默认值，此后保留用户在软件更新中的明确选择；不使用强制升级阻断普通使用。无匹配差分时仍使用完整归档。

从 4.4.1 起，macOS 只发布 arm64。每个新版条目均须包含 `<sparkle:hardwareRequirements>arm64</sparkle:hardwareRequirements>`，包括仅发布完整 ZIP 时。保留 4.4.0 通用版的原始条目供 Intel 客户端使用。已验证的通用版基线使用 Sparkle 2.9.6，支持[按硬件筛选更新](https://sparkle-project.org/documentation/publishing/)。

可先在下方命令末尾追加 `--verify-only`，在临时目录从原通用版生成差分、重建并核对新应用的文件、权限、架构和代码签名。此模式不签署差分、不上传、不写更新目录。

保留并发布完整 ZIP。完整归档上传后、启用更新目录前，对上一正式版调用：

```sh
python3 scripts/publish_macos_delta.py \
  --old-archive /path/to/previous-release.zip \
  --new-archive /path/to/current-release.zip \
  --feed appcast.xml --sparkle-bin /path/to/Sparkle/bin
```

该命令自动生成 format 4 差分、应用补丁、逐文件对比新版内容和权限、核验代码签名、签署差分、上传且匿名下载校验，最后添加 deltaFrom 并重新签署 Feed。只使用既有钥匙串身份，不导出私钥，不覆盖已发布附件。成功后提交并推送更新目录；再从实际 Feed URL 读取验证。必须保留完整 enclosure；无对应差分的旧版和差分失败的客户端使用完整包。

当前 format 4 适用于 Sparkle 2.7 及以上的旧客户端；现有 macOS 客户端使用 2.9.6。不得为更早运行时强行生成 format 4。首次发布没有上一正式包时仅发布完整包。差分生成失败时不得伪称已启用；保留完整包发布并报告原因。
