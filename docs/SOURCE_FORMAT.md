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
      "iconURL": "https://example.com/app.png",
      "screenshotURLs": ["https://example.com/shot1.png"],
      "downloadURL": "https://example.com/Example_1.2.0.ipa",
      "tipaURL": "https://example.com/Example_1.2.0.tipa",
      "versions": [
        {
          "version": "1.2.0",
          "date": "2026-01-01",
          "downloadURL": "https://example.com/Example_1.2.0.ipa",
          "localizedDescription": "更新说明"
        }
      ]
    }
  ]
}
```

兼容细节：
- `screenshots` 与 `screenshotURLs` 均支持，优先 `screenshotURLs`。
- `size` 支持字符串或数字。
- `news`、`tintColor`、`appPermissions` 会被安全忽略。
- 顶层 `downloadURL` 若未在 `versions` 中出现，会自动合成为最新一条版本。

## .tipa 优先 / .ipa 回退

软件源刷新（含「检查更新」「全部更新」）时，对每个版本执行以下解析（设置中可关闭，默认开启）：

1. 收集 `.tipa` 候选，顺序为：
   - 由 `downloadURL` 的 `.ipa` 后缀推导出的同名 `.tipa`
   - `tipaURL` / `tipaDownloadURL` / `downloadURLTipa`
   - `downloadURLs` / `alternativeDownloadURLs` 中的 `.tipa`
2. 对每个 `.tipa` 候选发送 `HEAD` 请求；若服务器不支持 HEAD（405/501），改用 `Range: bytes=0-0` 的 GET 探测。
3. 首个确认存在（2xx）的 `.tipa` 被选为 `preferredDownloadURL`，格式标记为 `TIPA`。
4. 若所有 `.tipa` 均不存在，则回退到 `.ipa` 下载地址，格式标记为 `IPA`。
5. 下载阶段若首选 `.tipa` 请求失败，会自动尝试同版本的 `.ipa` 兜底地址。

探测结果带 5 分钟内存缓存，并按最多 8 个并发分批执行，避免大源刷新阻塞界面。

## URL Scheme

- 添加软件源：`trollapps://add?url=<源地址或 repo[Base64] 分享码>`
- 软件源分享码：`repo[Base64(逗号分隔的源地址列表)]`
