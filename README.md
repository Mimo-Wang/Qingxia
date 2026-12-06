# Qingxia — KataGo iPadOS 起始工具包

本目录是配合 `KataGo-iPadOS-技术路线报告.md` 的**参考骨架**，不是开箱即用的完整工程。

## 目录内容

| 文件 | 用途 |
|---|---|
| `Qingxia/bridge/KataGoAnalysisBridge.h/.mm` | 进程内运行 KataGo analysis：替换 `cin/cout/cerr` 的 streambuf 为线程安全队列，然后调用 `MainCmds::analysis()` |
| `Qingxia/bridge/KataGoAnalysisBridgeObjC.h/.mm` | Objective-C 外壳，把 C++ 桥暴露给 Swift，并把回调切回主线程 |
| `Qingxia/swift/KataGoEngine.swift` | Swift 侧请求/响应模型与引擎封装；按 `id` + `turnNumber` 匹配结果 |
| `Qingxia/swift/QingxiaApp.swift` | App 入口，注入 `GameStore` |
| `Qingxia/swift/ContentView.swift` | 主界面：分栏布局、工具栏、SGF 导入导出 |
| `Qingxia/swift/GameStore.swift` | 对局/引擎状态、落子、分析调度、胜率序列 |
| `Qingxia/swift/GoBoard.swift` | 轻量围棋规则、GTP/SGF 坐标转换、SGF 解析与导出 |
| `Qingxia/swift/BoardView.swift` | `Canvas` 棋盘：棋子、候选圆点、PV 数字、ownership/policy 热图 |
| `Qingxia/swift/CandidateListView.swift` | 候选手列表（胜率/目差/LCB/访问数），点击显示 PV |
| `Qingxia/swift/AnalysisPanel.swift` | 当前局面指标、Swift Charts 胜率曲线、引擎日志 |
| `Qingxia/swift/SettingsView.swift` | 棋盘路数、贴目、规则、访问数、热图模式 |
| `Qingxia/config/analysis_ipad.cfg` | iPad Pro M4 起步配置（FP16、批量 32、缓存 2^20、2×8 线程） |
| `scripts/build_ipa.sh` | 本地 Mac：`xcodebuild archive` + `exportArchive` 生成 IPA |
| `scripts/build_ipa_unsigned.sh` | **无 Mac**：在云端 Mac / CI 上生成未签名 IPA，交给 Sideloadly 重签 |
| `scripts/ExportOptions.plist` | ad-hoc 导出配置模板 |
| `scripts/Qingxia.entitlements` | 大内存 entitlement 模板（需 profile 授权） |
| `.github/workflows/build-ipa.yml` | **GitHub Actions 云编译工作流**：公开仓库免费 macOS 运行器 |
| `scripts/build-ipa-workflow.yml` | 上述工作流的模板副本 |
| `project.yml` | XcodeGen 工程骨架，云端自动生成 `.xcodeproj`，无需本地 Xcode |
