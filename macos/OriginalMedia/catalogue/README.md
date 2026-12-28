# NAKU 原画目录

macOS 未给公共频道配置代理时，在用户主动查询或已启用自动检索的情况下，并行查询本地内置目录和 Cloudflare。Mac 上的夸克会话负责逐个检查目录、集数、文件大小、视频轨和读权限。播放和拖动仍由 Mac 直接请求网盘。设置了代理时继续遵循系统规则。

## 部署结构

- Pages 入口 `https://naku-public-catalogue.pages.dev/v1/catalogue`。独立于网站和 PWA。Pages 仅通过服务绑定访问私有 Worker。
- Worker 与 Pages 项目同名，均为 `naku-public-catalogue`。只访问程序内列出的公开目录。启用每客户端 IP 每分钟 20 次的限流绑定。禁止指定转发地址、上传用户凭据或读取视频。
- 每次 POST 只发送 `{"names":["中文片名","原文片名"]}` 一类公开检索词，最多四项，共 1024 字节。检索词会发到 Cloudflare 和指定的上游公开频道。返回的候选只包含标题和公开目录编号。夸克登录、播放地址、播放进度、设备标识和下载不随请求发送。
- 采用逐批返回的 NDJSON。兼容普通 JSON。候选在本机再次核对，目录命中不会直接点亮 4K。每个检索最多 29 个上游请求，并发不超过 6。总预算 4.6 秒，单个上游 1.9 秒。未命中和故障不写入边缘缓存。
- 成功结果按检索词摘要保存在当前边缘节点，最长 6 小时。完整查询 15 分钟后、部分查询 1 分钟后触发后台复查。部分刷新与原有命中合并。各节点独立，结果可能不同。
- `GET /health` 检查 Pages 绑定是否存在。根路径只检查固定的 4K 关键词能否返回公共目录数据，健康检查成功缓存 10 分钟。它不验证任何个人网盘、影片或账号。
- 不上传或手工分发账号配置、Wrangler 授权文件或测试原始日志。用户可通过关闭自动检索阻止详情页自动查询。构建时传 `--dart-define=NAKU_PUBLIC_CATALOGUE=` 可完全停用公共目录，保留本机检索。

## 维护

在此目录执行，使用现有 Cloudflare 账户有相应发布权限的 Wrangler。先验证 Worker，后更新入口。入口未改动时无需重复部署 Pages。不要在其他账户复用限流命名空间或创建付费资源。

```sh
node --test worker.test.cjs
wrangler deploy --dry-run
wrangler deploy
(cd pages && wrangler pages deploy public --project-name=naku-public-catalogue --branch=main)
curl --noproxy '*' -sS -o /dev/null -w '%{http_code}\n' https://naku-public-catalogue.pages.dev/
```

本机使用 Miniflare 4 和 Wrangler 4。项目根目录运行 `flutter test --no-pub test/features/cinema/cinema_original_route_test.dart`。验证时分别记录冷启动首个可读 4K、解码首帧、跨缓存拖动和连续播放。若客户端检索失败，先比对本地网络、边缘目录与网盘三处的响应。CDN 探针成功不能判断文件是否可播。
