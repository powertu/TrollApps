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
- `minOSVersion` / `minimumOSVersion` 均支持（应用顶层或版本对象），用于显示「iOS xx+」最低系统版本标签。
- `screenshots` 与 `screenshotURLs` 均支持，优先 `screenshotURLs`；字典形式（如 `{"iphone": [...]}`）会安全忽略。
- `size` 支持字符串或数字。
- `news`、`tintColor`、`appPermissions` 会被安全忽略。
- 顶层 `downloadURL` 若未在 `versions` 中出现，会自动合成为最新一条版本；顶层 tipa 字段会合并进对应版本。
- 应用详情会聚合所有订阅源中相同 `bundleIdentifier` 的版本，按数值版本号降序展示，可选择任意历史版本安装（含降级）。

## .tipa 优先 / .ipa 回退

软件源刷新（含「检查更新」「全部更新」）时，对**每个订阅源的全部版本**执行以下解析（设置中可关闭，默认开启）：

1. 按优先级收集 `.tipa` 候选：
   - 显式字段：`tipaURL` / `tipaDownloadURL` / `downloadURLTipa` / `tipa` / `tipaUrl`，以及 `downloadURLs` / `alternativeDownloadURLs` 中的 `.tipa`（应用顶层与版本对象均可）。
   - GitHub Release 同名资源：若 `.ipa` 来自 `github.com/<owner>/<repo>/releases/download/<tag>/...`，查询该 Release 的资产列表（缓存 15 分钟），找出真实 `.tipa` 文件名。这覆盖了 `.ipa` 与 `.tipa` 文件名不一致的仓库（如 `App-1.0-unsigned.ipa` 与 `App-1.0.tipa`）。
   - 文件名变体推导：同名 `.tipa`，以及去除 `-unsigned` / `_unsigned` / `-unencrypted` / `-ipa` / `-raw` / `-trollstore` 后缀后的 `.tipa`。
   - `downloadURL` 本身即为 `.tipa` 时直接使用。
2. 对每个候选发送 `HEAD` 请求；若服务器不支持 HEAD（405/501/403/其他非 404 状态）或请求失败，改用 `Range: bytes=0-0` 的 GET 探测（最多读取 1 字节即取消，不会下载整包）。
3. 首个确认存在（2xx/416）的 `.tipa` 被选为 `preferredDownloadURL`，格式标记为 `TIPA`。
4. 若所有 `.tipa` 均不存在，则回退到 `.ipa` 下载地址，格式标记为 `IPA`。
5. **两阶段刷新与后台升级**：先立即展示软件源 JSON 内容，再在后台探测包格式并逐源更新徽章；点击「获取」「更新」或「全部更新」时立即入队并打开队列，同时并发在后台升级为 `.tipa`，因此界面不会等待网络探测。
6. 下载阶段若首选 `.tipa` 请求失败，会自动尝试同版本的 `.ipa` 兜底地址；下载后统一暂存为 `/var/mobile/.TrollApps/tmp/<UUID>.ipa`，与上游 TrollApps 的暂存布局一致，供 root helper 静默安装。

探测与解析结果分别带 5 分钟内存缓存；全局 HEAD/Range 探测并发上限为 8、单源版本探测并发上限为 6，避免连接拥塞造成误判。只有明确的 404/410/403 才会缓存「不存在」，瞬时网络错误不缓存，保证网络波动后仍能优先拿到 `.tipa`。切换「优先获取 .tipa」开关会清空缓存并自动刷新全部软件源。

## URL Scheme

- 添加软件源：`trollapps://add?url=<源地址或 repo[Base64] 分享码>`
- 软件源分享码：`repo[Base64(逗号分隔的源地址列表)]`
