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
- `screenshots` 与 `screenshotURLs` 均支持，优先 `screenshotURLs`。
- `size` 支持字符串或数字。
- `news`、`tintColor`、`appPermissions` 会被安全忽略。
- 顶层 `downloadURL` 若未在 `versions` 中出现，会自动合成为最新一条版本。
- 应用详情会聚合所有订阅源中相同 `bundleIdentifier` 的版本，按数值版本号降序展示，可选择任意历史版本安装（含降级）。

## .tipa 优先 / .ipa 回退

软件源刷新（含「检查更新」「全部更新」）时，对**每个订阅源的全部版本**执行以下解析（设置中可关闭，默认开启）：

1. 收集 `.tipa` 候选，顺序为：
   - 由 `downloadURL` 的 `.ipa` 后缀推导出的同名 `.tipa`
   - `tipaURL` / `tipaDownloadURL` / `downloadURLTipa`
   - `downloadURLs` / `alternativeDownloadURLs` 中的 `.tipa`
2. 对每个 `.tipa` 候选发送 `HEAD` 请求；若服务器不支持 HEAD（405/501/403）或请求失败，改用 `Range: bytes=0-0` 的 GET 探测（最多读取 1 字节即取消，不会下载整包）。
3. 首个确认存在（2xx/416）的 `.tipa` 被选为 `preferredDownloadURL`，格式标记为 `TIPA`。
4. 若所有 `.tipa` 均不存在，则回退到 `.ipa` 下载地址，格式标记为 `IPA`。
5. **入队前二次解析**：点击「获取」「更新」或执行批量更新时，会对该版本再次执行同样的 tipa 优先解析，确保多订阅源下即使刷新阶段探测超时或被限流也能拿到 `.tipa`。
6. 下载阶段若首选 `.tipa` 请求失败，会自动尝试同版本的 `.ipa` 兜底地址；下载后统一暂存为 `/var/mobile/.TrollApps/tmp/<UUID>.ipa`，与上游 TrollApps 的暂存布局一致，供 root helper 静默安装。

探测与解析结果分别带 5 分钟内存缓存，按最多 12 个并发分批执行，避免大源刷新阻塞界面；切换「优先获取 .tipa」开关会清空缓存并自动刷新全部软件源。

## URL Scheme

- 添加软件源：`trollapps://add?url=<源地址或 repo[Base64] 分享码>`
- 软件源分享码：`repo[Base64(逗号分隔的源地址列表)]`
