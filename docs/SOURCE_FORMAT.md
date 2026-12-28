# 软件源格式与 .tipa 优先策略

## 软件源 JSON

与 AltStore / TrollApps 软件源格式兼容，示例：

```json
{
  "name": "My Repo",
  "website": "https://example.com",
  "iconURL": "https://example.com/icon.png",
  "featuredApps": ["com.example.app"],
  "apps": [
    {
      "name": "Example App",
      "bundleIdentifier": "com.example.app",
      "developerName": "Developer",
      "version": "1.2.0",
      "minOSVersion": "15.0",
      "iconURL": "https://example.com/app.png",
      "screenshotURLs": ["https://example.com/shot1.png"],
      "downloadURL": "https://example.com/Example_1.2.0.ipa",
      "tipaURL": "https://example.com/Example_1.2.0.tipa",
      "versions": [
        {
          "version": "1.2.0",
          "date": "2026-01-01",
          "downloadURL": "https://example.com/Example_1.2.0.ipa",
          "minOSVersion": "15.0",
          "localizedDescription": "更新说明"
        }
      ]
    }
  ]
}
```

兼容细节：
- `minOSVersion` / `minimumOSVersion` 均支持（应用顶层或版本对象），仅在加入下载队列后显示「iOS xx+」标签；低于当前系统时橙色提示，但仅作提示、不影响安装。
- `screenshots` 与 `screenshotURLs` 均支持，优先 `screenshotURLs`；字典形式（如 `{"iphone": [...]}`）会安全忽略。
- `size` 支持字符串或数字。
- `news`、`tintColor`、`appPermissions` 会被安全忽略。
- 顶层 `downloadURL` 若未在 `versions` 中出现，会自动合成为最新一条版本；顶层 tipa 字段会合并进对应版本。
- 应用详情会聚合所有订阅源中相同 `bundleIdentifier` 的版本，按数值版本号降序展示，可选择任意历史版本安装（含降级）。

## GitHub 仓库 / Releases 直接作为订阅源

粘贴 `https://github.com/<owner>/<repo>` 或其 `/releases` 页面即可作为订阅源，无需手动维护 JSON。实现会读取最近 10 个 Release 的 `.ipa` / `.tipa` 资产，按「应用名 + 版本号」聚合为同一版本的两个候选（`.ipa` 作为主地址、`.tipa` 作为显式 tipa 字段），并按数值版本号降序生成历史版本列表。

## .tipa 优先 / .ipa 回退

**仅在应用加入下载队列后**执行以下解析（设置中可关闭，默认开启）；软件源刷新与浏览阶段不发起任何包探测：

1. 按优先级收集 `.tipa` 候选：
   - 显式字段：`tipaURL` / `tipaDownloadURL` / `downloadURLTipa` / `tipa` / `tipaUrl`，以及 `downloadURLs` / `alternativeDownloadURLs` 中的 `.tipa`（应用顶层与版本对象均可）。
   - GitHub Release 同名资源：若 `.ipa` 来自 `github.com/<owner>/<repo>/releases/download/<tag>/...`，查询该 Release 的资产列表（缓存 24 小时），找出真实 `.tipa` 文件名。这覆盖了 `.ipa` 与 `.tipa` 文件名不一致的仓库（如 `App-1.0-unsigned.ipa` 与 `App-1.0.tipa`）。
   - 文件名变体推导：同名 `.tipa`，以及去除 `-unsigned` / `_unsigned` / `-unencrypted` / `-ipa` / `-raw` / `-trollstore` 后缀后的 `.tipa`。
   - `downloadURL` 本身即为 `.tipa` 时直接使用。
2. 对每个候选发送 `HEAD` 请求；若服务器不支持 HEAD（405/501/403/其他非 404 状态）或请求失败，改用 `Range: bytes=0-0` 的 GET 探测（最多读取 1 字节即取消，不会下载整包）。
3. 首个确认存在（2xx/416）的 `.tipa` 被选为 `preferredDownloadURL`，格式标记为 `TIPA`。
4. 若所有 `.tipa` 均不存在，则回退到 `.ipa` 下载地址，格式标记为 `IPA`。
5. **入队后检测**：点击「获取」「更新」或「全部更新」时立即入队并打开队列，随后并行执行最低系统版本提示与 `.tipa` 解析；界面不会等待网络探测，`TIPA` 与 `iOS xx+` 徽章只在队列项中出现。若系统版本低于声明要求，仅以橙色徽章与提示文案提醒，**不阻断下载与安装**。
6. 下载阶段若首选 `.tipa` 请求失败，会自动尝试同版本的 `.ipa` 兜底地址；下载后统一暂存为 `/var/mobile/.TrollApps/tmp/<UUID>.ipa`，与上游 TrollApps 的暂存布局一致，供 root helper 静默安装。
7. **下载速度与加速（3.6.0）**：下载过程按 0.2~0.25 秒窗口采样并指数平滑，队列显示实时速度（MB/s / KB/s）、已下载/总大小，底部栏显示整体速度。对 `HEAD` 探测到 `Accept-Ranges: bytes` 且大小 ≥ 6 MB 的安装包，默认启用 4 路并发 `Range` 分段下载，各段完成后按序合并；若服务器返回非 206、段下载失败或关闭「多线程加速下载」，自动回退到优化后的单流会话（`ephemeral`、30 秒请求超时、每主机 6 连接）。
8. **失败重试（3.6.0 / 3.7.0）**：队列失败项提供「重试」按钮，底部栏提供「重试失败」；重试会重新按 Bundle ID 匹配最新源版本并执行 TIPA 与最低系统版本提示，然后重新入队处理。系统版本不兼容同样可以重试。
9. **完成后自动移除（3.7.0）**：安装或卸载成功后立即从队列删除该项，队列空时底部常驻横条自动消失。

### 冷启动性能与限流保护

- **持久化缓存**：探测、解析与 GitHub Release 资产结果写入 `Application Support/TrollApps/package-cache.json`（24 小时 TTL），冷启动直接加载，第二次打开几乎无需重复探测。软件源 JSON 原始响应另存 `source-cache/`，网络异常时回退到上次成功的快照，避免误报「源损坏」。
- **不做有效性检测与隐藏**：添加或刷新订阅源时不预先校验可达性，也不会把加载失败的源移入「异常源」或隐藏；所有订阅源始终保留在列表中，可单独刷新、重试或删除。
- **默认源刷新修复（3.5.0）**：`Accept` 头放宽为 `application/json, text/plain, */*`（兼容 `raw.githubusercontent.com` 的 `text/plain` 响应），源请求超时提高至 25 秒（适配 810 KB 的 AltGallery 全量源）；当 ETag 已缓存但本地快照缺失而收到 304 时，自动去掉 `If-None-Match` 无条件重取，避免每次刷新都 304 失败的死循环；JSON 解码对可选字段做宽容处理。
- **GitHub API 配额与熔断**：匿名 GitHub API 仅 60 次/小时，因此单次启动最多发起 12 次 Release 资产查询，一旦收到 403/429 立即熔断本次会话，后续仅依赖显式字段与文件名推导，不再出现限流风暴。
- **并发与超时**：全局 HEAD/Range 探测并发上限 6，单次探测超时 4 秒、源 JSON 超时 25 秒。只有明确的 404/410/403 才会缓存「不存在」，瞬时网络错误不缓存。切换「优先获取 .tipa」开关会清空缓存并对队列中尚未开始下载的项目重新检测。

## URL Scheme

- 添加软件源：`trollapps://add?url=<源地址或 repo[Base64] 分享码>`
- 软件源分享码：`repo[Base64(逗号分隔的源地址列表)]`
