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
| `Qingxia/config/analysis_ipad.cfg` | iPad Pro M4 配置（Eigen CPU 后端、4 个 NN 线程、缓存 2^16） |
| `scripts/build_ipa.sh` | 本地 Mac：`xcodebuild archive` + `exportArchive` 生成 IPA |
| `scripts/build_ipa_unsigned.sh` | **无 Mac**：在云端 Mac / CI 上生成未签名 IPA，交给 Sideloadly 重签 |
| `scripts/ExportOptions.plist` | ad-hoc 导出配置模板 |
| `scripts/Qingxia.entitlements` | 大内存 entitlement 模板（需 profile 授权） |
| `.github/workflows/build-ipa.yml` | **GitHub Actions 云编译工作流**：公开仓库免费 macOS 运行器 |
| `scripts/build-ipa-workflow.yml` | 上述工作流的模板副本 |
| `project.yml` | XcodeGen 工程骨架，云端自动生成 `.xcodeproj`，无需本地 Xcode |

## 性能与当前选择

交互式分析最初用 `b18c384nbt` + 单 Eigen 线程，慢到没法用（单线程约 3 visits/s，
300 visits 要一两分钟）。现在改为：

- 模型 `b10c128`（v8，约 4M 参数，计算量约为 b18 的 1/6，权重约 15MB）；
  它不再打进 IPA，首次启动时从 katagotraining.org 下载并缓存到 Application Support，
  所以 IPA 只有几 MB；
- `numEigenThreadsPerModel = 4`：四个 NN 线程各持一份权重，并行评估；
- 300 visits 的分析从分钟级降到秒级。

想恢复更强棋力，可以换回 b18（内存允许时）或改用 CoreML/ANE 后端；后者本仓库暂未实现，
需要把 `metalbackend.swift` + CoreML mlpackage 一并接进来。

## 已知坑：Eigen 后端的内存放大

Eigen（纯 CPU）后端有两处内存放大，改配置时必须知道：

1. 每个 NN server 线程都会**深拷贝一整份权重**；
2. 3×3 卷积的核会被重排成 Winograd 形式，占用约为直接权重的 **4 倍**。

以 b18c384nbt（v14，26.1M 参数）为例：直接权重约 100MB，但单个 Eigen 线程实际约 **368MB**。
默认线程数是 `min(numAnalysisThreads × numSearchThreadsPerAnalysisThread, CPU 核数)`，在 M4 上就是 4，
也就是约 1.5GB——旁加载的 App 会在启动引擎的瞬间被 jetsam 杀掉，或在线程里触发 `std::bad_alloc`
逃出 `std::thread` → `std::terminate` → `abort`，表现就是「点启动引擎立即闪退、无任何日志」。
当前内置的 b10c128 单线程只有约 50~60MB，4 线程约 220MB，所以可以放心开 4 个 NN 线程。

因此在 `USE_EIGEN_BACKEND` 构建下：

- 必须用 `numEigenThreadsPerModel` 控制 NN 线程数（`numNNServerThreadsPerModel` 会被忽略）；
- `nnMaxBatchSize` 会被固定为 4，配置值无效；
- 换回 b18/b28 等大网络时，按内存把线程数降到 1~2，否则会重现上面的崩溃。

## 坑：TCLAP 会吃掉 args[0]

进程内桥调用 `MainCmds::analysis(args)` 时，`args` 最后会交给 TCLAP 的
`CmdLine::parse(std::vector<std::string>&)`，而它会先执行
`_progName = args.front(); args.erase(args.begin());`
（`external/tclap-1.2.2/include/tclap/CmdLine.h:450`）。

KataGo 自己的 `main()` 传的 `subArgs[0]` 是子命令名 `"analysis"`，所以桥接层也必须补一个
“程序名”占位：

```cpp
std::vector<std::string> args = {
    "qingxia-katago-analysis",   // TCLAP 会把它当程序名丢掉
    "-config", configPath,
    "-model", modelPath,
};
```

少了这一项，`-config` 会被丢掉，配置路径变成非法位置参数，TCLAP 打印 usage 后**直接
`exit(1)`**——没有异常、没有信号，App 表现为「点启动引擎后瞬间消失」，任何崩溃日志都抓不到。
