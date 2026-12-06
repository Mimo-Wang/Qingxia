# KataGo iPadOS 起始工具包

本目录是配合 `KataGo-iPadOS-技术路线报告.md` 的**参考骨架**，不是开箱即用的完整工程。

## 目录内容

| 文件 | 用途 |
|---|---|
| `bridge/KataGoAnalysisBridge.h/.mm` | 进程内运行 KataGo analysis：替换 `cin/cout/cerr` 的 streambuf 为线程安全队列，然后调用 `MainCmds::analysis()` |
| `bridge/KataGoAnalysisBridgeObjC.h/.mm` | Objective-C 外壳，把 C++ 桥暴露给 Swift，并把回调切回主线程 |
| `swift/KataGoEngine.swift` | Swift 侧请求/响应模型与引擎封装；按 `id` + `turnNumber` 匹配结果 |
| `swift/QingxiaApp.swift` | App 入口，注入 `GameStore` |
| `swift/ContentView.swift` | 主界面：分栏布局、工具栏、SGF 导入导出 |
| `swift/GameStore.swift` | 对局/引擎状态、落子、分析调度、胜率序列 |
| `swift/GoBoard.swift` | 轻量围棋规则、GTP/SGF 坐标转换、SGF 解析与导出 |
| `swift/BoardView.swift` | `Canvas` 棋盘：棋子、候选圆点、PV 数字、ownership/policy 热图 |
| `swift/CandidateListView.swift` | 候选手列表（胜率/目差/LCB/访问数），点击显示 PV |
| `swift/AnalysisPanel.swift` | 当前局面指标、Swift Charts 胜率曲线、引擎日志 |
| `swift/SettingsView.swift` | 棋盘路数、贴目、规则、访问数、热图模式 |
| `config/analysis_ipad.cfg` | iPad Pro M4 起步配置（FP16、批量 32、缓存 2^20、2×8 线程） |
| `scripts/build_ipa.sh` | 本地 Mac：`xcodebuild archive` + `exportArchive` 生成 IPA |
| `scripts/build_ipa_unsigned.sh` | **无 Mac**：在云端 Mac / CI 上生成未签名 IPA，交给 Sideloadly 重签 |
| `scripts/ExportOptions.plist` | ad-hoc 导出配置模板 |
| `scripts/Qingxia.entitlements` | 大内存 entitlement 模板（需 profile 授权） |
| `.github/workflows/build-ipa.yml` | **GitHub Actions 云编译工作流**：公开仓库免费 macOS 运行器 |
| `project.yml` | XcodeGen 工程骨架，云端自动生成 `.xcodeproj`，无需本地 Xcode |

## 接入步骤（在 macOS + Xcode 中）

1. 准备 KataGo 源码：
   - **先出包**：`git clone https://github.com/ChinChangYang/KataGo.git -b v1.13.2-coreml1`
   - **长期**：`git clone https://github.com/lightvector/KataGo.git`（master，model v17）
2. 新建 iPadOS App target（Deployment Target = 18.0），并把 KataGo 的 `core/`、`game/`、`search/`、`neuralnet/`、`command/analysis.cpp` 编成静态库 `KataGoCore`。**不要**编译 KataGo 的 `main.cpp`。
3. 按所选路线接入 Metal 后端：
   - 路线 B：复用 `metalbackend.mm` + `metalbackend.swift` + `metalbridge.h`，设置 `SWIFT_OBJC_BRIDGING_HEADER` 与 `SWIFT_OBJC_INTERFACE_HEADER_NAME = metalswift.h`；
   - 路线 A：使用官方 CMake 的 `KataGoSwift` 静态库（Swift/C++ interop），并交叉编译 `katagocoreml` 依赖。
4. 把本目录的 `bridge/` 两个 ObjC++ 文件和 `swift/KataGoEngine.swift` 加入 App target；在 Bridging Header 中 `#import "KataGoAnalysisBridgeObjC.h"`。
5. 将 `config/analysis_ipad.cfg` 与 `.bin.gz` 模型作为资源加入 App。启动时复制到 Application Support，再用绝对路径初始化 `KataGoEngine`。
6. 调用 `engine.start()`，然后 `engine.analyze(moves:...)`；监听 `$lastResponse` 更新 UI。
7. 用 `scripts/build_ipa.sh` 归档导出，再用 Sideloadly / AltStore 侧载。

## 重要提醒

- 这些文件是**骨架**，没有在 Xcode 中编译验证；路径、宏定义、target membership 需按实际工程调整。
- 桥接层替换了全局 `cin/cout/cerr`，App 其他线程不要并发使用这些流。
- 模型默认用 b18（约 98 MB）；b28/tf3（约 260 MB）建议让用户从「文件」App 导入，避免 IPA 过大。
- 免费 Apple ID 侧载签名 7 天过期，需 AltStore 自动刷新或手动重签。
- 当前 Linux 沙箱**无法**生成 IPA；必须在 macOS 上执行构建脚本。
- **没有 Mac 怎么办？** 见 `/workspace/无Mac构建与侧载教程.md`：用 GitHub Actions 公开仓库的免费 macOS 运行器云编译，下载 IPA 到 Windows，再用 Sideloadly 侧载到 iPad。`project.yml` 用于让 XcodeGen 在云端生成 iOS App 工程（注意：`ChinChangYang` 的 Xcode 工程本身是 **macOS 命令行工具**，需新建 iOS App target 并把 KataGo 源码编进去）。
