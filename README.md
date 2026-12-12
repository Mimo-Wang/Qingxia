<p align="center">
  <img src="assets/logo.svg" width="112" height="112" alt="青霞">
</p>

<h1 align="center">青霞</h1>

<p align="center">iPad 上的围棋复盘应用。棋谱存在本机，引擎也跑在本机。</p>

## 名字

青霞取自清光绪年间王存善所辑的《寄青霞馆弈选》。这部棋谱八卷、续编八卷，光绪二十三年（1897）刻本，收的是前人的对局。它做的是保存和整理；这个应用想做的也是这两件事——把棋谱存好，把棋看明白。

仓库里的标志是一张矢量图 `assets/logo.svg`：青霞底色的局部棋盘，只保留格线、不画星位格点，落着两白一黑三子；它也是 App 图标的母版，按 Apple 规范输出为不透明的方形图，圆角由系统套用。

## 功能

- **棋谱库**：本机的 SGF 文件夹，可新建、导入（支持多选）、搜索、重命名、复制、删除和分享导出。编辑后自动保存，同名文件不会互相覆盖。
- **变化树**：每一步都可以分叉，可切换、提升为主线、删除分支；支持节点注释与根节点摆子。
- **分析**：进程内运行 KataGo，显示候选点、胜率、目差、访问数和推荐变化。实时分析可随时开关，整盘分析可以暂停和继续。
- **恶手**：整盘跑完后标出损失较大的手，默认按 3 目或 10 个胜率百分点判定，阈值可调，点击直接跳到那一手。
- **试算**：单独评估某一个点，满意后再把变化写进棋谱，不影响原来的分支。
- **仪表**：黑方视角的胜率条与胜率曲线、目差和搜索速度。曲线可拖动跳转，没有分析过的手留空。
- **热图**：领地估计与选点分布，可切换或关闭。
- **布局**：横屏为棋谱库、棋盘、仪表三栏；竖屏和分屏改为上下排列。支持深色模式、动态字体和键盘方向键。

界面布局参考 Sabaki 的棋盘与棋谱树，仪表参考 Lizzie 的胜率条、候选列表和走势图。

## 技术路线

| 部分 | 做法 |
| --- | --- |
| 界面 | SwiftUI，iPadOS 18 起，仅 iPad |
| 棋谱 | 自写的 SGF FF[4] 子集，UTF-8，单局，支持变化与摆子 |
| 引擎 | KataGo v1.13.2，源码编进 App，以 analysis 模式在进程内运行 |
| 通信 | 标准输入输出上的逐行 JSON，一条请求一行，回包按 id 与 turnNumber 对齐 |
| 推理 | Eigen 3.4 CPU 后端 |
| 权重 | b10c128，约 14.5 MB（gzip），首次启动下载或从文件导入，安装前校验 SHA-256 |
| 线程 | 按可用内存选 2 或 4 个推理线程，搜索线程与之匹配 |
| 构建 | GitHub Actions 的 macOS 运行器加 XcodeGen，产出未签名 IPA，侧载时重签 |

### 关于取舍

**不用 Metal 和 Core ML。** 早期版本在 iPadOS 27 上试过 MPSGraph 与 Core ML 后端，问题较多，这一版退回 Eigen CPU。代价是慢，换来的是能稳定启动。

**线程数按内存定。** Eigen 后端每个推理线程持有一份完整权重，3×3 卷积还会重排成 Winograd 形式，占用约为直接权重的四倍。b18 在四个线程下接近 1.5 GB，旁加载的 App 会在启动引擎时被系统终止。b10c128 单线程约 50–60 MB，四个线程约 220 MB，所以默认开四个；可用内存不足 1 GB 时降为两个。

**权重不打包。** 安装包里没有模型，只有几 MB；b10c128 的计算量约为 b18 的六分之一，取舍是棋力不在 KataGo 最强的一档。

**只处理本地棋谱。** 没有在线对弈、云分析或账号。唯一的外部请求是下载权重。

## 构建

需要 macOS、Xcode（含 iOS 18 SDK）、XcodeGen 与 Python 3。

```bash
git clone https://github.com/Mimo-Wang/Qingxia.git
cd Qingxia

# 引擎源码与 Eigen 头文件
git clone --depth 1 --branch v1.13.2-coreml1 \
  https://github.com/ChinChangYang/KataGo.git katago
curl -L -o /tmp/eigen.tar.gz \
  https://gitlab.com/libeigen/eigen/-/archive/3.4.0/eigen-3.4.0.tar.gz
mkdir -p katago/cpp/external/eigen
tar -xzf /tmp/eigen.tar.gz -C katago/cpp/external/eigen --strip-components=1

python3 scripts/patch_ios_metal.py
bash scripts/test-review.sh
xcodegen generate --spec project.yml
xcodebuild -project Qingxia.xcodeproj -scheme Qingxia \
  -configuration Release -destination 'generic/platform=iOS' \
  CODE_SIGNING_ALLOWED=NO build
```

也可以直接用仓库的 Actions：向 `main` 推送或手动运行 `Build Qingxia iPad IPA`，完成后下载 `Qingxia-ipa`。工作流会先跑 `scripts/test-review.sh`。

## 安装与权重

1. 用 Sideloadly 或 AltStore 重签未签名 IPA 并安装。
2. 打开应用，进入「设置」→「KataGo · Eigen CPU」→「下载默认模型」。网络不通时，先把 `.txt.gz` 存进「文件」，再选「从文件导入模型…」。保持压缩格式，不要解压。
3. 状态显示已就绪后，新建或导入棋谱，实时分析会自动开始。

## 已知限制

- 真机验收还没做。侧载后的首包分析、连续落子与切换分支、20 分钟持续分析的发热与内存、后台恢复，都需要在 M4 上实测。云端构建和 `scripts/test-review.sh` 已经通过，产物 `Qingxia-ipa` 约 1.9 MB。
- SGF 只支持单局。一个文件多局、对局中途重新摆子会报错或拒绝。
- 推理在 CPU 上，深度计算比 GPU 版慢；没有分布式，也没有 GTP 外接。
- 棋力受 b10c128 限制。换更大的网络要同时下调线程数，否则会重现内存问题。
- 界面与功能的完整程度接近 Sabaki 与 Lizzie 的常用部分，不等于功能对等。

## 目录

```
assets/         标志
Qingxia/
  swift/        界面、棋盘、SGF、棋谱库、分析与复盘
  bridge/       Objective-C++ 桥接与输入队列
  config/       analysis_ipad.cfg
Tests/          SGF、恶手与输入队列的回归用例
scripts/        构建补丁、测试与打包脚本
project.yml     XcodeGen 工程描述
```

## 许可与致谢

KataGo 的引擎与权重来自 [KataGo](https://github.com/lightvector/KataGo)，以 MIT 许可发布；[Eigen](https://eigen.tuxfamily.org/) 以 MPL2 发布。本仓库不包含模型权重。名字来自《寄青霞馆弈选》。
