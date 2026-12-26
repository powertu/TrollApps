# 静默安装实现审核报告（对齐上游 TrollApps）

## 上游完整链路

上游 `TheResonanceTeam/TrollApps` 的静默安装由 4 个环节组成，缺一不可：

1. **构建期权限注入**（`TrollApps/build.command`）
   ```bash
   xcodebuild ... CODE_SIGN_IDENTITY="" CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED="NO"
   codesign --remove "$TARGET_APP"
   rm -rf "$TARGET_APP/_CodeSignature" "$TARGET_APP/embedded.mobileprovision"
   ldid -S"$WORKING_LOCATION/entitlements.plist" "$TARGET_APP/$APPLICATION_NAME"
   ```
   不使用 Apple 证书，但**必须用 `ldid -S` 把 entitlements 写入 Mach-O**，其中关键项为
   `platform-application`、`com.apple.private.security.no-sandbox`、
   `com.apple.security.exception.files.absolute-path.read-write`、`com.apple.private.persona-mgmt`。

2. **定位 TrollStore root helper**（`InstallManager.swift` / `UninstallManager.swift`）
   ```swift
   if let trollStoreApp = SBFApplication(applicationBundleIdentifier: "com.opa334.TrollStore") {
       let trollstoreHelperPath = trollStoreApp.bundleURL.path + "/trollstorehelper"
   ```
   `SBFApplication` 来自私有框架 `SpringBoardFoundation.framework`，工程显式链接
   `SpringBoardFoundation.tbd`，桥接头声明 `- (id)initWithApplicationBundleIdentifier:(id)arg1;`
   与 `@property (nonatomic, readonly) NSURL *bundleURL;`。
   注意 Swift 的 `SBFApplication(applicationBundleIdentifier:)` 对应的是**实例初始化方法**
   `initWithApplicationBundleIdentifier:`，不是类方法 `+applicationBundleIdentifier:`。

3. **暂存路径**（`Managers/DownloadManager.swift`）
   ```swift
   let destinationFolderURL = URL(fileURLWithPath: "/var/mobile/.TrollApps/tmp/")
   let IPAPathURL = destinationFolderURL
       .appendingPathComponent(queueItem.id.uuidString)
       .appendingPathExtension(".ipa")
   ```
   无论源地址是 `.ipa` 还是 `.tipa`，一律保存为 `<UUID>.ipa`。

4. **root 提权执行**（`Objective C/TSUtil.m` 的 `spawnRoot`）
   ```objc
   posix_spawnattr_set_persona_np(&attr, 99, POSIX_SPAWN_PERSONA_FLAGS_OVERRIDE);
   posix_spawnattr_set_persona_uid_np(&attr, 0);
   posix_spawnattr_set_persona_gid_np(&attr, 0);
   posix_spawn(&task_pid, [path UTF8String], &action, &attr, argsC, NULL);
   // args = ["trollstorehelper", "install", IPAPathURL.path]
   ```
   `persona_flags_override` 把子进程切到 root persona 后执行 `trollstorehelper install`，
   全程不跳转 TrollStore UI。

## 3.1 版本与上游的差异（失败根因）

| 环节 | 上游 | 3.1 实现 | 后果 |
|---|---|---|---|
| entitlements | `ldid -S` 嵌入 Mach-O | 完全未签名，无 LC_CODE_SIGNATURE | **致命**：TrollStore 对未签名 IPA 只赋予基础权限，不含 `com.apple.private.persona-mgmt`；`posix_spawnattr_set_persona_np` 无法提权，helper 以 mobile 身份运行，安装失败 |
| SBFApplication 调用 | `-initWithApplicationBundleIdentifier:`（实例方法） | `+applicationBundleIdentifier:`（类方法） | 上游同款调用在 SBFApplication 上不存在，该分支必然失败 |
| 私有框架 | 链接 `SpringBoardFoundation.tbd` | 未链接，framework 未加载 | `NSClassFromString(@"SBFApplication")` 返回 nil |
| 暂存路径 | `/var/mobile/.TrollApps/tmp/<UUID>.ipa` | App 沙盒 `Caches/TrollAppsDownloads/<UUID>.tipa` | 路径与扩展名均与上游不一致，root helper 可能无权读取或拒绝 `.tipa` |
| spawnRoot 前置检查 | 无 | `isExecutableFileAtPath` | 若 helper 为 root-only 权限会误判为不可执行 |

## 3.2 修复内容

1. **构建工作流**（`.github/workflows/build.yml`）：新增 `brew install ldid` 与
   `ldid -S"TrollApps/TrollApps/TrollApps.entitlements" "build/Payload/TrollApps.app/TrollApps"`。
   仍不需要任何 Apple 证书或描述文件，也不调用 `codesign`；产物不含 `_CodeSignature` 目录和
   `embedded.mobileprovision`。
2. **工程链接**（`scripts/generate_xcodeproj.py` + `TrollApps/TrollApps/SpringBoardFoundation.tbd`）：
   按上游把 tbd 加入 Frameworks Build Phase 并设置 `LIBRARY_SEARCH_PATHS`。
3. **桥接层**（`Bridging/TrollApps-Bridging-Header.h`、`Bridging/TSUtil.m`）：
   声明与上游一致的 `SBFApplication` 接口，先 `dlopen` SpringBoardFoundation 再以
   `[[appClass alloc] initWithApplicationBundleIdentifier:@"com.opa334.TrollStore"]` 定位
   `trollstorehelper`；`TASpawnRoot` 移除 `isExecutableFileAtPath` 前置检查，并输出
   persona / posix_spawn / 子进程返回码日志便于排查。
4. **暂存路径**（`InstalledAppsService.swift`、`DownloadService.swift`）：统一改为
   `/var/mobile/.TrollApps/tmp/<UUID>.ipa`，与上游逐字节对齐；队列的 TIPA/IPA 展示标签
   仍保留源解析结果，不受暂存扩展名影响。

## 关于「不签名」的取舍

iOS 内核只认可 Mach-O 内 `LC_CODE_SIGNATURE` 中的 entitlements blob。root persona 提权所需
的 `com.apple.private.persona-mgmt` 只能由应用自身携带，TrollStore 安装未签名 IPA 时不会
自动补授该权限。因此：

- **零 Apple 证书签名 + `ldid` 伪签名注入 entitlements**：可以静默安装，与原仓库行为完全一致。
- **绝对零签名（连 entitlements 都不注入）**：`posix_spawn` 无法提权，静默安装不可实现。

当前采用前者。安装本 IPA 时请使用 **TrollStore**（而非签名工具），确保 entitlements 被保留。
