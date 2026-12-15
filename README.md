# Telegram No Force Update

> **项目说明**
>
> - 本项目由 **DeepSeek-4.1-Flash-12-14** 完成：通过一句简单的提示词，耗时 **25m38s**。
> - 使用软件：**WorkBuddy AI**（该模型限免到 12 月底）—— https://workbuddy.ai/invite?code=GDDUKTHS
> - 写在前面：本插件**仅用于测试模型能力**，请勿用于日常使用；Telegram 新版本包含功能更新与安全修复，**推荐大家升级最新版 Telegram**。

屏蔽 Telegram iOS 端强制升级检测的越狱插件（Theos tweak），让旧版本在服务端下发 `blocking`
升级提示后仍能继续正常使用。

## 一、强制升级链路（对照 Telegram 13.0.0 开源代码）

| 步骤 | 文件 | 关键逻辑 |
| --- | --- | --- |
| 1. 拉取升级信息 | `submodules/TelegramCore/Sources/State/AppUpdate.swift` | 调用 `help.getAppUpdate(source: "")`，解析 `help.appUpdate`；`blocking = (flags & 1) != 0` |
| 2. 网络层（iOS 默认引擎） | `submodules/TelegramCore/Sources/SyncCore/SyncCore_NetworkEngineSettings.swift` | iOS 默认 `.mtProtoKit`（macOS 才是 `.rust`） |
| 3. 请求封装 | `submodules/TelegramCore/Sources/Network/MtProtoKitEngine.swift` | 每个 RPC 都包装成 ObjC 的 `MTRequest`，调用 `-[MTRequest setPayload:metadata:shortMetadata:responseParser:]`；`payload` 是 TL 函数体，前 4 字节为 constructor id |
| 4. 响应解析 | `submodules/MtProtoKit/Sources/MTRequestMessageService.m` | `rpcResult = request.responseParser(resultData);`（`resultData` 为原始 TL 响应体） |
| 5. 状态分发 | `submodules/TelegramCore/Sources/State/AccountStateEventHub.swift` | `modifyAppUpdateInfo` 把结果写进 `appUpdateInfoPromise` |
| 6. 弹出升级页 | `submodules/TelegramUI/Sources/ApplicationContext.swift` | 收到非 nil 的 `appUpdateInfo` 就 `updateInfoController(...)`，再 `mainWindow.present(controller, on: .update)` |
| 7. 升级页本身 | `submodules/TelegramUpdateUI/Sources/UpdateInfoController.swift` | `private class UpdateInfoController: ItemListController`；`blocking == true` 时没有 Skip 按钮，用户被全屏卡住 |

相关 TL 常量（`submodules/TelegramApi` 生成代码）：

```
help.getAppUpdate#522d5a7d source:string = help.AppUpdate;   // 1378703997
help.appUpdate#ccbbce30 ...              = help.AppUpdate;   // -860107216
help.noAppUpdate#c45a6536                = help.AppUpdate;   // -1000708810
```

`release-10.15`、`release-11.0`、`release-12.0`、`release-13.0.0` 的生成代码里这三个
constructor id 完全一致。

## 二、插件做法（两层）

### 第一层：根源拦截 `help.getAppUpdate` 的响应（`Tweak.m`）

Hook `-[MTRequest setPayload:metadata:shortMetadata:responseParser:]`：如果 `payload` 前 4 字节是
`0x522d5a7d`（`help.getAppUpdate`），就把 `responseParser` 包一层——不管服务端实际返回什么，
都让原 parser 去解析 4 字节的 `help.noAppUpdate#c45a6536`：

```objc
uint32_t noAppUpdateSignature = 0xc45a6536U;
NSData *fakeResponse = [NSData dataWithBytes:&noAppUpdateSignature length:sizeof(noAppUpdateSignature)];
id (^replacementParser)(NSData *) = ^id(NSData *response) {
    return responseParser(fakeResponse);
};
```

效果：

- Swift 侧解析出的永远是 `Api.help.AppUpdate.noAppUpdate`；
- `AppUpdateInfo(apiAppUpdate:)` 返回 `nil`，`stateManager.appUpdateInfo` 始终为 `nil`；
- `ApplicationContext` 不会创建升级页，`UpdateInfoController` 根本不会出现；
- 请求本身正常成功，不产生错误、不会触发重试，也不改动任何其它 RPC。

### 第二层：升级页兜底移除（`UpdateUIHook.m`）

Hook `-[UIViewController viewWillAppear:]`，按运行时类名匹配升级页控制器
（`UpdateInfoController` 是 `private class`，运行时类名形如
`_TtC16TelegramUpdateUIP33_xxxxxxxx20UpdateInfoController`，用子串匹配），在它显示前通过
`presentingViewController`（`UIViewControllerPresentingProxy`）同步 dismiss，触发
`PresentationContext.dismiss(controller)` 把控制器从 `controllers` 数组和视图树里移除。

这一层用于覆盖第一层够不到的情况（例如手动把网络引擎切到 Rust、或以后版本不走 `MTRequest`）。
`viewWillAppear(false)` 在 `addSubview` 之后、同一个 runloop 内同步调用，此时移除视图不会被渲染
出来，不会闪屏；普通控制器原样走原实现。

## 三、构建

环境：macOS + Theos（`$THEOS` 指向 Theos 根目录）+ `dpkg-deb` + `ldid`。

```bash
cd TelegramNoForceUpdate
chmod +x build.sh
./build.sh
```

`build.sh` 的流程：

1. 把工程复制到 `/tmp` 下的无空格路径（Theos 不支持带空格的工程路径）；
2. `make FINALPACKAGE=1` 编译 arm64 + arm64e；
3. 对合并后的 fat dylib 再显式执行 `xcrun strip -x`，随后 `ldid -S` 重新签名
   （`strip` 会让 Theos 之前写入的签名失效）；
4. `make package FINALPACKAGE=1` 打 rootful 包；
5. 用 `dpkg-deb` 手动打 rootless 包（老版本 Theos 没有 `rootless` scheme）。

产物在 `packages/`：

- `屏蔽TG强制更新_<版本>_有根.deb`：rootful，安装到 `/Library/MobileSubstrate/DynamicLibraries/`；
- `屏蔽TG强制更新_<版本>_无根.deb`：rootless，安装到 `/var/jb/Library/MobileSubstrate/DynamicLibraries/`。

dylib 含 `arm64` + `arm64e` 双切片，已 `strip -x`（仅保留全局符号），只链接系统库
（UIKit / Foundation / libobjc），不依赖 libsubstrate，兼容 ElleKit 与 Cydia Substrate。

## 四、安装

1. **越狱设备**：把对应架构的 deb 传到设备，用 Sileo / Zebra / Filza 安装（或 `dpkg -i`），
   然后完全退出并重新打开 Telegram。
2. **TrollStore 设备**：需要已砸壳的 Telegram IPA，把 `TelegramNoForceUpdate.dylib` 和
   `TelegramNoForceUpdate.plist` 注入 `.app` 后重打包，再用 TrollStore 安装（或用 TrollFools
   这类注入工具）。

> App Store 正版应用无法直接注入 dylib，必须越狱或走 TrollStore / 自签重打包。

## 五、适用版本与限制

- **适用**：Telegram iOS **10.15 – 13.5**。根源层不依赖 UI 类名，只要使用上述 TL constructor
  即可生效（已核对 10.15 / 11.0 / 12.0 / 13.0.0 生成代码，13.5 master 结构一致）；UI 兜底层从
  12.0 起才有专属的 `UpdateInfoController` 类。
- 不伪造版本号；服务端仍认为客户端是旧版本。如果以后服务端对旧版本做协议级限制，本插件无法绕过。
- 本插件仅用于测试模型能力，请勿用于日常使用；**推荐大家升级最新版 Telegram**，自行评估账号与安全风险。

## 六、验证

1. 安装后打开 Console.app，过滤进程 `Telegram` 或关键字 `TelegramNoForceUpdate`：
   - 应看到 `[TelegramNoForceUpdate] help.getAppUpdate intercepted at MTRequest -> help.noAppUpdate`；
   - 正常情况下不会看到 `dismissed forced update screen`（说明根源层已生效，升级页没有创建）；
     若出现该日志，说明是兜底层在起作用。
2. 打开 Telegram，不再出现全屏 "Update Telegram" 页面，原有功能正常使用。

开发时做过的离线验证：

- **MTRequest 拦截单元测试**（macOS，stub 一个同名 `MTRequest` 类，模拟 Swift 侧解析器）：
  `help.getAppUpdate` 的 parser 被替换后，即使喂入 `help.appUpdate` 响应也返回 `noAppUpdate`；
  普通请求的 parser 不受影响：

  ```
  getAppUpdate parser result: Api.help.AppUpdate.noAppUpdate
  normal request parser result: Api.help.AppUpdate.appUpdate(blocking=YES)
  ROOT TEST: PASS
  ```

- **iOS 模拟器端到端测试**：用 Swift 复刻 `PresentationContext` 与 `navigation_setDismiss` /
  `presentingViewController` proxy 流程，把 `UpdateUIHook.m` 编成 dylib 通过
  `DYLD_INSERT_LIBRARIES` 注入，private 的 `UpdateInfoController` 被同步移除
  （`controllers=0, superview=nil`），普通 `ItemListController` 保留（`controllers=1`）。
