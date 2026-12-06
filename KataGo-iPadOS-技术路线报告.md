# 在 iPadOS 上运行 KataGo + Lizzie 级图形界面：技术线路报告

> 调研日期：2026-12-06。目标设备：iPad Pro M4（iPadOS 18+）。目标产物：可侧载的 IPA。

## 0. 结论摘要（先看这里）

1. **技术可行，且已有商业验证**：SakataGo 是一款已经上架的 iOS/iPadOS 应用，明确说明使用 **SwiftUI + C++ + KataGo Metal 后端**、完全本地推理、要求 iPadOS 18+，并支持候选手、目数/胜率、领地估计、SGF 与逐手复盘 [1]。这证明「M4 GPU 本地跑 KataGo + 现代 UI」这条路是通的。
2. **核心不是 cloud，也不是简单 GUI**：正确做法是把 KataGo **作为静态库链进 App 进程**，通过内存流重定向接入它的 **analysis JSON 协议**，再用 SwiftUI 消费 `moveInfos / rootInfo / ownership / policy / pv` 字段。iOS 不允许在 App 内 spawn 随包分发的独立可执行文件，所以「打包 katago 二进制 + 子进程通信」这条路走不通。
3. **推荐双路线推进**：
   - **路线 B（先出包）**：基于 `ChinChangYang/KataGo` v1.13.2-coreml1 分支，其 Xcode 工程使用 **Objective-C++ 桥接 Swift Metal 后端**，改动最少，最容易在 2–4 周内产出可侧载 IPA；代价是只支持较老模型版本（约 v11–v14），用 b18/b28 网络仍远超人类职业水平。
   - **路线 A（长期）**：基于官方 master（2026-12 提交 `52df93b`，支持 model v17、transformer、MPSGraph+CoreML 混合后端），需要 iOS 化 CMake/Swift-C++ interop 并交叉编译 protobuf/abseil，工作量明显更大，但能用最新 tf3/b40 等网络。
4. **IPA 必须在 macOS 上生成**：当前沙箱是 Linux，没有 Xcode、iOS SDK 和签名材料，**无法在这里产出真实 IPA**。本报告附带一套可复现的构建脚本与桥接骨架，在 Mac 上按第 5 节执行即可得到 IPA，再用 Sideloadly / AltStore 侧载。
5. **Lizzie 级体验的关键不在引擎，而在 UI 数据消费**：analysis 协议已经提供 Lizzie 所需的全部数据；需要补的是候选手列表、胜率曲线、PV 预览、ownership/policy 热图、整盘自动分析、变化树与 SGF 读写。

---

## 1. 竞品与现状调研

| 产品 | 运行方式 | 复盘/分析能力 | 与本次目标的关系 |
|---|---|---|---|
| SakataGo [1] | **本地 Metal 后端**，SwiftUI+C++，iOS 18+，b18/b28 双模型 | 候选手提示、目数/胜率、领地、SGF、逐手复盘、人类棋风 | 最接近目标，但闭源；不支持 SGF 变化树，复盘栈只有 20 个位置 |
| Go Lab: AI Baduk KataGo [2] | 本地 Metal + Core ML，KataGo v1.18.2 | Top10 候选、PV、胜率曲线、mistake report、变化树、joseki 库 | 功能很强，说明 Analysis Engine 足以支撑 Lizzie 级 GUI；但仍需付费且非侧载 |
| A Master of Go [3] | 本地 M2/M4 GPU，报道 M2 iPad Pro 上 KataGo b18c384nbt 约 250 playouts/s | 以对弈为主，分析较弱 | 提供性能 Reference：本地 M 系列 GPU 完全够用 |
| Go katago（App Store 国区）[4] | **云端 RTX 1060/3090/4090 算力**，按豆子收费 | 云端分析 | 正是用户要避开的路线：依赖网络、无法利用 M4、延迟高 |
| Lizzie（桌面） | 本地 GPU + GTP `kata-analyze` | 候选手、胜率曲线、变化树、热图、自动复盘 | 本次 GUI 对标对象 |

**结论**：市场空白确实存在——「完全本地 + 深度复盘（Lizzie 级）」的 iPadOS 侧载应用。`Go Lab` 已证明 analysis 协议能撑起复杂复盘；SakataGo 已证明 SwiftUI + Metal 能在 iOS 上落地。

---

## 2. 总体架构

```
┌──────────────────────────────────────────────────────────┐
│ SwiftUI 视图层                                           │
│  BoardView(MTKView)  CandidateList  WinRateChart          │
│  OwnershipOverlay    PVPreview      VariationTree         │
└───────────────────────────┬──────────────────────────────┘
                            │ @Observable / async stream
┌───────────────────────────▼──────────────────────────────┐
│ KataGoEngine (Swift)                                     │
│  发送 JSON line → 接收 JSON line → 按 (id,turnNumber) 归并 │
│  节流 10~20Hz；切手时 terminate_all                        │
└───────────────────────────┬──────────────────────────────┘
                            │ C ABI / ObjC++ 桥
┌───────────────────────────▼──────────────────────────────┐
│ KataGoAnalysisBridge (C++ streambuf)                     │
│  cin/cout/cerr rdbuf 替换为线程安全队列                    │
└───────────────────────────┬──────────────────────────────┘
                            │ 进程内直接调用
┌───────────────────────────▼──────────────────────────────┐
│ KataGo MainCmds::analysis()（静态库，非子进程）            │
│  MCTS + nnCache → NNEvaluator → Metal/MPSGraph → M4 GPU   │
└──────────────────────────────────────────────────────────┘
```

### 为什么选 Analysis Engine 而不是 GTP

KataGo 同时提供 GTP `kata-analyze` 和独立的 analysis 引擎。对 Lizzie 级 GUI，analysis 引擎更合适 [5]：

- 原生返回 `ownership`（领地概率）、`policy`（原始策略）、`rootInfo`、`moveInfos`、`pv`；
- 支持 `analyzeTurns` 一次批量分析整盘；
- 支持 `reportDuringSearchEvery` 做搜索中实时刷新（中间结果 `isDuringSearch: true`，最终结果一定有且仅有一次 `false`）；
- 支持 `terminate` / `terminate_all` / `clear_cache`，切手和内存管理都方便；
- 异步、按 `id` + `turnNumber` 匹配，不要求顺序。

GTP 路线仅在需要复用现有 Lizzie 协议代码时才考虑。

### 进程内集成的关键技巧

当前 master 的 `MainCmds::analysis(args)` 是一个单体函数，直接用 `std::cin` / `std::cout` [6]。因此最省事的嵌入方式不是重构 KataGo，而是：

1. 自定义 `std::streambuf`：`underflow()` 从线程安全队列取一行喂给 `getline(cin, line)`；
2. 自定义输出 `streambuf`：`overflow()` 收到 `'\n'` 后把完整 JSON 行推给 Swift 回调；
3. 在后台线程调用 `MainCmds::analysis({...})`，同时替换 `cin/cout/cerr` 的 `rdbuf`；
4. 需要停止时向输入队列推送 EOF（或发送 `terminate_all`），让引擎优雅退出。

注意：`analysis()` 内部自己会调用 `Board::initHash()` / `ScoreValue::initTables()`，无需外部重复初始化；配置或模型错误会以异常抛出，必须在线程入口捕获并转成 UI 错误提示，不能让它冒到 App 顶层。

---

## 3. 引擎 iOS 化：三条路线

### 路线对比

| 维度 | A. 官方 master（推荐长期） | B. ChinChangYang v1.13.2-coreml1（推荐先出包） | C. Eigen CPU 兜底 |
|---|---|---|---|
| 源码 | lightvector/KataGo @ `52df93b`（2026-12） | ChinChangYang/KataGo tag `v1.13.2-coreml1` | 任意版本 |
| 模型版本 | 最高 v17，支持 tf3 transformer/b40 | 约 v11–v14，支持 b18c384nbt / b28c512nbt | 同左 |
| 后端 | Metal：MPSGraph + CoreML 混合；GPU 与 ANE 可分线程 [7] | Metal：Swift MPSGraph + ObjC++ 桥；另有 CoreML 后端 | 纯 CPU Eigen |
| Swift 互操作 | **C++ interop**（`-cxx-interoperability-mode=default`），C++ 直接 include 生成的 `KataGoSwift-swift.h` [7] | **Objective-C 桥**：`.mm` 文件把 C++ 结构体转成 Swift 对象，Swift 生成 `metalswift.h` 供 `.mm` 调用 [8] | 无 |
| 额外依赖 | protobuf、abseil（katagocoreml 运行时把 bin 模型转成 CoreML）[7] | 无运行时转换库 | Eigen、zlib |
| iOS 化工作量 | 大：改 CMake 的 macOS 硬编码部署目标、交叉编译 protobuf/abseil、处理 Swift target triple | 中：改 Xcode 工程平台/部署目标、把命令行 target 改成静态库、接 App target | 小 |
| 风险 | Swift/C++ interop + iOS 交叉编译链；CoreML 编译产物泄漏问题 [9] | 旧版本不支持最新网络；MPSGraph 老实现对新 GPU 优化不足 | 性能远低于 GPU，不能作为最终方案 |
| 适用 | 追求最新棋力、长期维护 | **最快拿到可侧载 IPA，验证 UI 与协议** | UI 联调、无 GPU 环境降级 |

### 推荐执行顺序

**Phase 1（路线 B，2–4 周）**：拿 v1.13.2-coreml1 的 Xcode 工程，新增 iOS app target，复用其 `metalbackend.mm` + `metalbackend.swift` 的 ObjC 桥；模型用 `kata1-b18c384nbt-s9996604416-d4316597426.bin.gz`（约 97.9 MB）。先把「棋盘 + 候选手 + 胜率」跑通并产出 IPA。

**Phase 2（路线 A，4–8 周）**：把桥接层保留，替换 KataGo 内核为官方 master，切到 model v17；用 `kata1-tf3-b11c768-s12652M-d6659M.bin.gz`（约 262 MB）或 b28（约 271 MB）。先用 macOS 命令行验证 benchmark，再迁 iOS。

**Phase 3**：补 Lizzie 级复盘功能（变化树、整盘自动分析、热图切换、blunder 分类）。

### 路线 A 的 iOS 化要点（官方 master）

官方 CMake 在 `USE_BACKEND=METAL` 时硬编码 macOS：

- `project(katago LANGUAGES CXX Swift)`，要求 **Ninja + Swift ≥ 5.9 + AppleClang** [7]；
- `set(CMAKE_OSX_DEPLOYMENT_TARGET 13.0)`，Swift 编译目标被写成 `arm64-apple-macosx13.0`；
- 包含 `external/macos/cmake/modules/InitializeSwift.cmake`，并 `add_subdirectory(external/katagocoreml)`。

需要改成：

```cmake
set(CMAKE_SYSTEM_NAME iOS)
set(CMAKE_OSX_SYSROOT iphoneos)
set(CMAKE_OSX_DEPLOYMENT_TARGET 18.0)     # 与 SakataGo 一致，MPSGraph 更稳 [1]
set(CMAKE_Swift_FLAGS "-target arm64-apple-ios18.0 -cxx-interoperability-mode=default")
# 不构建 katago 可执行 target，只构建 KataGoCore 静态库
```

同时 `katagocoreml` 依赖的 protobuf/abseil 必须交叉编译为 iOS 静态库；这是路线 A 最大的工程负担。若只想快速验证，可先用路线 B 的 ObjC 桥版本。

### 路线 B 的 Xcode 工程改造要点

该工程的 `katago` target 是 macOS 命令行工具（`productType = "com.apple.product-type.tool"`、`SDKROOT = macosx`、`MACOSX_DEPLOYMENT_TARGET = 13.2`）[8]，**不是 iOS App 工程**。因此不能只改 Deployment Target，必须新建 iOS App target 并把源码编进去。改造步骤：

1. 复制工程，新增 **iOS App target**；保留 `metalbackend.swift`、`metalbackend.mm`、`metalbackend.cpp`、`coremlbackend.*`、`coremlmodel.m` 及所有 `core/game/search/neuralnet/...` C++ 源文件；
2. 设置 `IPHONEOS_DEPLOYMENT_TARGET = 18.0`、`TARGETED_DEVICE_FAMILY = 2`、`SUPPORTED_PLATFORMS = iphoneos`；
3. 沿用 `SWIFT_OBJC_BRIDGING_HEADER = neuralnet/metalbridge.h`、`SWIFT_OBJC_INTERFACE_HEADER_NAME = metalswift.h` [8]；把命令行 `main.cpp` 从 Sources 移除，保留 `main.h` 供桥接调用 `MainCmds::analysis()`；
4. 链接 `Metal.framework`、`MetalPerformanceShaders.framework`、`MetalPerformanceShadersGraph.framework`、`CoreML.framework`、`libz.tbd`（这些框架在 iOS 上均存在）；
5. 把模型 `.bin.gz` 与配置 `.cfg` 作为 Bundle Resource；启动时复制到 Application Support 目录，再传绝对路径给引擎（KataGo 会在当前工作目录写日志，需先 `chdir` 到沙箱可写目录）。

### 模型与内存

| 模型 | 文件大小（HTTP Content-Length 实测） | 定位 |
|---|---|---|
| `kata1-b18c384nbt-s9996604416-d4316597426.bin.gz` | 97,898,094 B（≈93 MiB） | **默认内置**；速度/棋力平衡，IPA 体积可控 |
| `kata1-b28c512nbt-s13255194368-d5935380940.bin.gz` | 271,440,852 B（≈259 MiB） | 可选；满血棋力，建议由用户从「文件」App 导入 |
| `kata1-tf3-b11c768-s12652M-d6659M.bin.gz` | 262,042,114 B（≈250 MiB） | 最新 transformer，需路线 A |
| `kata1-b18c384nbt-uec.bin.gz` | 97,610,638 B | 旧版 b18，适合路线 B 验证 |

内存建议：`nnCacheSizePowerOfTwo` 从 20（约 100 万条）起步，`nnMaxBatchSize = 32`，`numAnalysisThreads = 2`、`numSearchThreadsPerAnalysisThread = 8`（乘积 16，符合官方分析配置建议的交互场景 [10]）。如使用 b28/tf3 或大缓存，加入 `com.apple.developer.kernel.increased-memory-limit` entitlement（iOS 15+ 可用，但必须由 provisioning profile 授权）[11]；同时用 `os_proc_available_memory()` 做运行时降级。

> 注意：官方配置明确说明 transformer 网络**不要**走 Neural Engine（`metalDeviceToUseThreadN = 100`），应只用 GPU [10]。

---

## 4. GUI：与 Lizzie 对齐

### 功能对照表

| Lizzie 能力 | 数据来源（Analysis Engine） | 本方案实现 |
|---|---|---|
| 棋盘落子、手数、提子、劫 | App 本地 Go 规则引擎 | 自研轻量规则层（19/13/9 路），SGF 载入时重建 |
| 候选手圆点（按胜率/目差着色） | `moveInfos[].winrate / scoreLead / visits` | `BoardView` 叠加半透明圆点，颜色按 LCB 梯度 |
| 候选手列表（胜率、目差、访问数、LCB） | `moveInfos[]` | `List` + 排序切换；点击后显示 PV |
| 胜率曲线 / 目差曲线 | 每手 `rootInfo`（整盘 `analyzeTurns`） | Swift Charts 双曲线，支持黑/白/行棋方视角切换 |
| PV 预览 | `moveInfos[].pv` | 在棋盘上以数字序列叠加，支持逐手前进 |
| 领地热图 / ownership | `ownership`（长度 361，值域 [-1,1]） | `MTKView` 纹理叠加；点击切换 ownership / policy / 关闭 |
| 原始策略热图 | `policy`（长度 362，最后一个为 pass） | 同上；`-1` 表示非法手 |
| 整盘自动分析 | `analyzeTurns: [0..N]` | 后台批量请求，结果落库，逐手显示 loss |
| 恶手分类 | 相邻两手 `rootInfo.winrate/scoreLead` 差值 | `<1pt` 最佳，`1–3` 缓手，`>3` 恶手（阈值可设） |
| 变化树 / SGF 分支 | App 本地 SGF 树 | 最小 SGF(FF[4]) 解析器 + 变化树 UI；导出变化为 SGF |
| 引擎参数调节 | `maxVisits` / `overrideSettings` | 设置页：访问数、思考时间、规则、贴目、模型切换 |
| 快捷键 / 方向键 | — | iPadOS 外接键盘：←→ 切手、空格显示候选、H 热图 |

### UI 实现建议

- **棋盘渲染**：用 `UIViewRepresentable` 包一层 `MTKView`。棋盘纹理预渲染，棋子用 instanced draw，热图用一张 19×19 的 `MTLTexture` 以双线性采样叠加。这样 120Hz ProMotion 下重绘成本很低；若想更快出原型，先用 SwiftUI `Canvas`，后续再换 MTKView。
- **状态管理**：`@Observable final class AnalysisStore`，字段包括 `nodes:[GameNode]`、`currentNodeID`、`candidates:[MoveInfo]`、`rootInfo`、`ownership:[Float]?`、`policy:[Float]?`。引擎回调只更新 store，视图订阅。
- **节流**：`reportDuringSearchEvery = 0.3`，Swift 侧按 100 ms 合并（coalesce）一次 UI 刷新；避免 60 fps 解析 JSON。
- **切手取消**：用户快速按 ←→ 时，先发 `{"action":"terminate_all"}`，再提交新 id 的请求，防止旧结果覆盖。
- **后台**：App 进后台发 `terminate_all` 并停止 GPU 任务（iOS 不允许后台持续使用 GPU [12]），恢复时重发当前局面分析。
- **SGF**：路线 B 阶段只需支持主线 `B/W/AB/AW/KM/RU/SZ` 与分号节点；变化树阶段再支持括号分支。

---

## 5. 从源码到可侧载 IPA

### 前置条件（必须在 macOS 上；没有 Mac 时用云端 Mac）

- Mac + Xcode 16+（含 iOS 18 SDK）、Command Line Tools、`brew install cmake ninja protobuf pkg-config`；
- **无 Mac 用户**：用 GitHub Actions 公开仓库的免费 macOS 运行器（或 Codemagic / 云 Mac 租赁）完成同样的构建，详见同目录《无Mac构建与侧载教程.md》；
- 免费 Apple ID 即可（Sideloadly / AltStore 会代签），付费 Developer Program 可避免 7 天重签；
- 目标 iPad 开启「开发者模式」，首次安装后在「设置 → 通用 → VPN 与设备管理中」信任证书。

### 构建步骤

```bash
# 1) 取得源码（二选一）
git clone https://github.com/ChinChangYang/KataGo.git katago-ios -b v1.13.2-coreml1
# 或官方 master：git clone https://github.com/lightvector/KataGo.git katago-ios

# 2) 将附带的 bridge/config/swift 文件加入 Xcode 工程，确认：
#    - App target 的 Deployment Target = iPadOS 18.0
#    - 链接 Metal / MPS / MPSGraph / CoreML / libz
#    - 模型 .bin.gz 与 .cfg 加入 Copy Bundle Resources

# 3) 归档 + 导出 IPA
chmod +x scripts/build_ipa.sh
./scripts/build_ipa.sh Qingxia.xcodeproj Qingxia build
# 产物：build/ipa/Qingxia.ipa
```

`scripts/ExportOptions.plist` 使用 `method = ad-hoc`（或 `development`）。若使用自己付费团队签名，把 `teamID` 与 `provisioningProfiles` 写进去；若交给 AltStore/Sideloadly 重签，保持 ad-hoc 即可，entitlements 会随 IPA 携带 [13]。

### 侧载

1. **Sideloadly**（最简单）：连接 iPad → 拖入 IPA → 填 Apple ID → Start；
2. **AltStore 2.2+**：安装 AltServer → 安装 AltStore 到 iPad → My Apps「+」选 IPA。免费账号 7 天过期，AltServer 可在同一 Wi-Fi 下自动刷新 [12]；
3. 首次打开若提示「不受信任的开发者」，到设置里信任对应证书。

### IPA 体积策略

- 内置 b18（约 98 MB）：最终 IPA 约 100–120 MB，侧载耗时可接受；
- b28 / tf3（约 260–270 MB）：不要默认内置，改成「文件 App 导入」或首次启动时下载，避免 IPA 过大导致侧载失败。

---

## 6. 里程碑与风险

| 阶段 | 交付物 | 验收标准 |
|---|---|---|
| M0 | 路线 B 的 iOS 工程骨架 + 空棋盘 | iPad Pro M4 上启动不崩，Metal 设备初始化成功 |
| M1 | 进程内 analysis 桥通 | 发送一个示例 query，收到 `rootInfo` 与 `moveInfos` |
| M2 | 候选手 + 胜率文字 | 落子后 1–3 秒内出现 Top10 候选手 |
| M3 | Lizzie 级 UI | 胜率曲线、PV、ownership 热图、变化树可用 |
| M4 | 首个 IPA | Sideloadly 安装成功，离线运行，无网络请求 |
| M5 | 路线 A 升级 | 切到官方 master + model v17，benchmark 记录 visits/s |

主要风险与对策：

| 风险 | 说明 | 对策 |
|---|---|---|
| Swift/C++ interop 在 iOS 上编译失败 | 官方 master 的 CMake 只验证过 macOS [7] | 先走路线 B 的 ObjC 桥；路线 A 在 macOS 命令行先跑通再迁 iOS |
| CoreML 编译产物泄漏 | `MLModel.compileModel(at:)` 每次启动产生约 50 MiB `.mlmodelc` 且不回收 [9] | 应用侧统一设置 `TMPDIR` 到 App 的 Caches 目录；或打上 PR #1274 的补丁 |
| 内存超限被系统杀掉 | b28 + 大 nnCache 可能超过默认 App 内存上限 | 加 increased-memory-limit entitlement；`os_proc_available_memory()` 动态降级；默认 b18 |
| 后台 GPU 被挂起 | iOS 限制后台 GPU 使用 [12] | 进后台主动 terminate，回前台重算 |
| 旧模型棋力/功能不足 | 路线 B 不支持 transformer | 明确定位为 MVP；M5 升级路线 A |
| App Store 审核 | 侧载无需审核 | 不走 App Store，规避审核风险 |

---

## 7. 参考资料

[1]: https://sakatago.hefer-software.de/ "SakataGo 官网：SwiftUI + C++ + Metal 后端、iOS 18+、功能说明"
[2]: https://whatsaifor.com/api/app-store/apps/6759075233/open?country=US&platform=IOS "Go Lab: AI Baduk KataGo Lite App Store 描述"
[3]: http://whatsaifor.com/api/app-store/apps/1442035374/open?platform=IOS "A Master of Go：M2 iPad Pro KataGo b18c384nbt 性能描述"
[4]: https://apps.apple.com/cn/app/go-katago/id1509047602 "Go katago：云端 RTX 算力说明"
[5]: https://github.com/lightvector/KataGo/blob/master/docs/Analysis_Engine.md "KataGo Parallel Analysis Engine 协议文档"
[6]: https://github.com/lightvector/KataGo/blob/master/cpp/command/analysis.cpp "KataGo analysis 命令实现（stdin/stdout 循环）"
[7]: https://github.com/lightvector/KataGo/blob/master/cpp/CMakeLists.txt "KataGo CMake：Metal 后端与 Swift interop 配置"
[8]: https://github.com/ChinChangYang/KataGo/tree/v1.13.2-coreml1/cpp/xcode "ChinChangYang fork 的 Xcode 工程与 ObjC 桥"
[9]: https://github.com/lightvector/KataGo/issues/1266 "CoreML 编译产物泄漏 issue"
[10]: https://github.com/lightvector/KataGo/blob/master/cpp/configs/analysis_example.cfg "分析引擎示例配置与 Metal 参数说明"
[11]: https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.kernel.increased-memory-limit "Apple: increased-memory-limit entitlement"
[12]: https://github.com/Guo-astro/backburner/blob/main/docs/INSTALL-IPHONE.md "AltStore/Sideloadly 侧载、后台 GPU 与 entitlement 实践"
[13]: https://github.com/OpenStrap/edge/blob/main/guides/IOS_SIDELOAD.md "Sideloadly/AltStore 侧载步骤与 7 天签名限制"

正文引用：[1] [2] [3] [4] [5] [6] [7] [8] [9] [10] [11] [12] [13]。

---

## 附：本目录交付内容

- `KataGo-iPadOS-技术路线报告.md`：本报告
- `Qingxia-kit/bridge/KataGoAnalysisBridge.h/.mm`：进程内 analysis 桥接骨架
- `Qingxia-kit/config/analysis_ipad.cfg`：iPad 调优配置
- `Qingxia-kit/swift/KataGoEngine.swift`：Swift 侧 JSON 收发与 Codable 模型
- `Qingxia-kit/scripts/build_ipa.sh`、`ExportOptions.plist`：归档导出 IPA 脚本

> 代码为**参考骨架**，已在设计上对齐 KataGo 源码结构，但需在 macOS/Xcode 中按实际工程路径校准后才能编译。它不能替代真实构建验证。
