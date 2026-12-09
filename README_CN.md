# RaterKit

[English](README.md)

App 评分引导 + 用户反馈收集的 iOS 与 macOS 客户端。Swift Package，iOS 17+ / macOS 14+，纯 SwiftUI，零三方依赖。

在你自定义的时机弹出预询问，把「去评分」和「意见反馈」两个选项并排给所有用户：评分跳 App Store 写评价页，反馈打开内建表单（邮箱 + 正文 + 截图 + 设备/版本信息）。不按用户的好恶分流 —— 只把满意用户引去评分属于 review gating，会被审核以 5.6.1 拒掉。

```
                        ┌──────────────┐
   你的 App ──触发──▶  │  预询问弹窗   │ ← 文案由服务端下发，改文案不用发版
                        └──────┬───────┘
                    「去评分」  │  「意见反馈」
                   ┌───────────┴───────────┐
                   ▼                       ▼
        App Store 写评价页          内建反馈表单
        (write-review 链接)      邮箱/正文/截图/设备信息
                                          │
                                          ▼
                                    rater-collector
```

服务端是一个独立仓库：**[rater-collector](https://github.com/fdddf/rater-collector)**（Cloudflare Worker + D1 + R2，自带管理后台）。先把它部署好拿到 API Key，再回来接客户端。

## 安装

`Package.swift` 或 Xcode → Add Package Dependency：

```swift
.package(url: "https://github.com/fdddf/RaterKit.git", from: "2.0.0")
```

## 用起来

```swift
import RaterKit

@main
struct MyApp: App {
    init() {
        Rater.configure(
            .init(
                // 部署 rater-collector 后 wrangler 会打印出这个地址
                endpoint: URL(string: "https://rater-collector.<你的-cf-子域>.workers.dev")!,
                appID: "my-app",
                apiKey: "rtr_pub_xxx",
                appStoreID: "123456789"
            )
        )
    }

    var body: some Scene {
        WindowGroup {
            ContentView().raterPrompt()
        }
    }
}
```

在关键动作处埋点，规则满足时自动弹：

```swift
Rater.shared.record(event: "export_completed")
await Rater.shared.promptIfEligible()
```

## 四种调用姿势

```swift
await Rater.shared.promptIfEligible()     // 规则满足才弹（最常用）
Rater.shared.record(event: "export")      // 关键动作埋点
await Rater.shared.presentPrompt()        // 强制弹，绕过规则（设置页入口）
Rater.shared.presentFeedbackForm()        // 直接打开反馈表单
```

SwiftUI 挂载：根视图加 `.raterPrompt()`。设置页若本身是 sheet，它盖在根视图之上，从里面弹出的评分卡会被画在看不见的地方——改用两个独立入口：评分行用 `.raterRatingPrompt(isPresented:)`，反馈行用 `.raterFeedbackSheet(isPresented:)`，两者都自带弹出层，不依赖 `.raterPrompt()`。UIKit 宿主用 `RaterUIKitPresenter`（仅 iOS）。Mac 上评分卡和反馈表单以 sheet 形式出现在所挂载的窗口上。

## 会话

设备发出的每条反馈都会变成一个会话：用户可以在 app 里看到你的回复并接着回，你在 rater-collector 后台作答。入口放在哪由宿主 app 决定，再用 `unreadCount` 给它加角标：

```swift
// 放在自己的 NavigationStack 里，比如设置页的一行
NavigationLink {
    RaterConversationsView()
} label: {
    Label("我的反馈", systemImage: "bubble.left.and.text.bubble.right")
        .badge(Rater.shared.unreadCount)
}

// 或者放在任何地方，自带 sheet
Button("我的反馈") { showsConversations = true }
    .raterConversations(isPresented: $showsConversations)
```

- `Rater.shared.unreadCount` 可被观察。RaterKit 会在启动、每次回到前台、以及会话被读过之后刷新它 —— 但只在这台设备发过反馈之后（`hasConversations`）才会请求，用户从不写反馈的 app 不会多出任何请求。
- 双方都能发图片（每条最多 4 张，和反馈截图一样在设备上压缩）和链接；消息里的网址、邮箱、电话号码都可以直接点。反馈本身的截图也会显示在会话里。图片功能需要 rater-collector 已执行迁移 `0004_message_attachments`。
- 会话靠轮询：打开某个会话时每 5 秒一次，列表页每 15 秒一次。后台不跑任何东西，也没有推送通知。
- 离线时写的消息会和反馈提交一样进入队列，网络恢复后自动发出。
- 归属按安装区分：一个存在 Keychain 里的随机 token，随每条反馈一起发送。卸载重装后还在，加密备份迁移到新手机也会带过去，但不会同步到别的设备。
- `try await Rater.shared.deleteConversationHistory()` 会从服务端删除这台设备发过的所有内容，并开始一份新的历史 —— 适合放在"删除我的数据"一类入口。

## 触发规则

这是主要的可定制点。所有规则**全部通过**才会弹：

```swift
Rater.configure(.init(
    endpoint: ..., appID: ..., apiKey: ...,
    rules: [
        .notAfterRated,                 // 评过就不再打扰
        .notAfterOptOut,                // 明确拒绝过就不再打扰
        .remoteEnabled,                 // 服务端可随时全量关停
        .anyOf([                        // 任一满足即可
            .event("export", atLeast: 2),
            .daysSinceInstall(atLeast: 1),
        ]),
        .maxPromptsPerVersion(1),
        .cooldown(days: 60),
        .custom("isPaidUser") { _ in Subscription.shared.isActive },
    ]
))
```

不传 `rules` 时用 `RaterConfiguration.defaultRules`：装了 3 天 + 启动过 5 次 + 本版本没弹过 + 距上次弹超过 60 天 + 没评过也没拒过 + 服务端没关停。多数工具类 app 可以直接用。

其中 `daysSinceInstall` / `launchCount` / `totalEvents` / `cooldown` / `maxPromptsPerVersion` **五条会优先读服务端下发的阈值**，代码里写的数字只是默认值 —— 这就是「不发版调触发时机」的实现方式。

调试时开 `isDebugLoggingEnabled: true`，或直接看 `evaluate()`：引擎**刻意不短路**，`TriggerDecision.blockedBy` 会一次列出所有没过的规则，而不是只报第一条。

```swift
let decision = await Rater.shared.evaluate()
print(decision.blockedBy)   // 例如 ["launchCount(atLeast: 5)", "cooldown(days: 60)"]
```

## 其它已实现的东西

- **远程配置**两层缓存（内存 + 磁盘）+ ETag + 并发合流，`configCacheTTL` 默认 6 小时
- **离线重试队列**：提交失败落盘，`NWPathMonitor` 网络恢复后自动重放，幂等 key 保证服务端不会出现重复记录，5 次后放弃
- **截图**自动降采样 + JPEG 压缩（默认长边 1600px / 质量 0.7）
- **诊断信息**采集，并在表单里对用户透明展示「将会发送什么」
- **埋点**批量上报，不含任何用户标识
- **隐私清单**（`PrivacyInfo.xcprivacy`）声明 SDK 收集了什么、用途是什么，Xcode 会把它合并进 app 的隐私报告。App Store 的隐私标签仍需要你填写一致的内容
- **String Catalog** 共 11 种语言（en / de / es / fr / it / ja / ko / pt / ru / zh-Hans / zh-Hant，源语言 en）。这里只包含表单自身的界面文案；触发弹窗的文案和分类标签来自远程配置，需要在后台翻译。

隐私相关的三个开关都可以单独关：`collectsDiagnostics`、`isTelemetryEnabled`、`isOfflineRetryEnabled`。

## 示例 App

`Example/RaterDemo/` 是可直接跑的 SwiftUI demo，通过相对路径引用本仓库的包。设置页可以直接填 API Key 和 base URL，`configCacheTTL` 调成了 5 秒，方便在后台改完文案立刻看到效果。

```bash
cd Example/RaterDemo && xcodegen generate && open RaterDemo.xcodeproj
```

本地联调需要同时跑着服务端（在 rater-collector 仓库里 `npx wrangler dev`）。

## 测试

```bash
xcodebuild -scheme RaterKit -destination 'platform=iOS Simulator,name=iPhone 17 Pro' test
```

包是 iOS-only 的，`swift test` 在 macOS 宿主上跑不了，必须走模拟器。

## ⚠️ 与服务端的契约

`RaterCopy.default`（`Sources/RaterKit/Configuration/RaterConfiguration.swift`）里的兜底文案，必须和 rater-collector 仓库 `src/routes/config.ts` 里的 `FALLBACK` **逐字一致** —— 一个是客户端离线时的兜底，一个是服务端没配文案时的兜底，用户可能在两次启动间分别看到这两份，不一致会显得很奇怪。

改任何一边都要同步改另一边。这是拆成两个仓库后唯一需要人工看住的地方。

## 许可

MIT
