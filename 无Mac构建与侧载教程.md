# 没有 Mac：用云端 Mac 构建 KataGo iPadOS IPA 并侧载到 iPad

> 适用机型：iPad Pro M4 / iPadOS 18+；电脑：Windows（用于侧载）。调研日期：2026-12-06。
>
> **先说结论**：iOS App 只能在 macOS + Xcode + Apple iOS SDK 下编译，Windows 和 iPad 本机都做不到。但这不等于你必须买 Mac——**借一台云端的 Mac** 即可。最常见、成本最低的做法是：用 **GitHub Actions 的免费 macOS 运行器**在云端编译出 IPA，下载到 Windows，再用 **Sideloadly** 用你自己的 Apple ID 签名装到 iPad。

---

## 0. 先纠正上一版报告里的一个关键点

上一版报告建议“基于 `ChinChangYang/KataGo` v1.13.2-coreml1 的 Xcode 工程改造”。我核对了该工程的 `project.pbxproj`：它的 `katago` target 是：

```text
productType = "com.apple.product-type.tool";
SDKROOT = macosx;
MACOSX_DEPLOYMENT_TARGET = 13.2;
```

也就是说，它是 **macOS 命令行工具**，不是 iOS App 工程。所以正确做法是：

- 保留它里面的 `metalbackend.swift` / `metalbackend.mm` 和全部 KataGo C++ 源码；
- **新建一个 iPadOS App target**，把这些源码编进去；
- 移除 `main.cpp`，由我们的桥接层直接调用 `MainCmds::analysis()`。

本教程给出的 `project.yml` 就是用 XcodeGen 自动生成这个 iPadOS App 工程，不需要你在本地有 Xcode。

---

## 1. 四条可选路线（按推荐度排序）

| 路线 | 你需要做什么 | 成本 | 适合场景 |
|---|---|---|---|
| **A. GitHub Actions 云编译 + Sideloadly**（推荐） | 把源码传到公开 GitHub 仓库，推送后云端自动编译，下载 IPA | 公开仓库 macOS 运行器**免费且不限时长** [1] | 第一次出包、长期迭代、零成本 |
| **B. Codemagic 云编译** | 连 GitHub 仓库，写一份 `codemagic.yaml` | 个人版每月 **500 分钟 Mac mini M2 免费**，单次构建上限 120 分钟 [2] | 不想折腾 GitHub Actions 语法时 |
| **C. 租一台云 Mac（MacinCloud 等）** | 远程桌面连过去，像用真 Mac 一样开 Xcode 调试 | MacinCloud **$29/月起**（M1 16GB），M2 $32/月，M4 $35/月 [3] | 需要交互式调试、修编译错误最快 |
| **D. iPad 本机编译** | —— | —— | **不可行**。Swift Playgrounds 不能链接 C++ 静态库和 Metal shader，也不能生成 IPA |

**推荐组合**：平时用 A；当编译错误很难从 Actions 日志里判断时，临时租 C 的云 Mac 远程调试 1–2 小时。

---

## 2. 路线 A 详细步骤：GitHub Actions 云编译 + Windows 侧载

### 步骤 1：准备 GitHub 仓库

1. 注册/登录 [GitHub](https://github.com)。
2. 新建一个仓库，例如 `Qingxia`。
3. **务必设为 Public（公开）**：GitHub 的标准 macOS 运行器对公开仓库免费且不限分钟数；私有仓库只有有限的免费额度 [1]。
4. 在本地 Windows 上克隆（用 Git Bash 或 WSL；没有 Git 就先装 [Git for Windows](https://gitforwindows.org/)）：

```bash
git clone https://github.com/<你的用户名>/Qingxia.git
cd Qingxia
```

> 不想暴露代码也可以设私有仓库，但要留意免费额度；一次 KataGo 编译大约 10–20 分钟，私有仓库免费额度通常够几个月用。

### 步骤 2：把源码放进仓库

目标目录结构：

```text
Qingxia/
├─ .github/workflows/build-ipa.yml    # 云编译工作流（本教程附带）
├─ project.yml                         # XcodeGen 工程描述（本教程附带）
├─ Qingxia/                       # App 源码
│  ├─ bridge/                          # 从工具包复制
│  ├─ swift/                           # 从工具包复制
│  ├─ config/                          # 从工具包复制
│  └─ Resources/                       # 模型在 CI 里自动下载到这里
├─ scripts/                            # 从工具包复制
└─ katago/                             # KataGo 源码（子模块）
```

在仓库根目录执行：

```bash
# 把 KataGo 作为子模块加入（路线 B 的分支）
git submodule add -b v1.13.2-coreml1 https://github.com/ChinChangYang/KataGo.git katago

# 把本教程附带的工具包内容复制进来（假设你已下载并解压 Qingxia-kit）
cp -r /path/to/Qingxia-kit/bridge Qingxia/
cp -r /path/to/Qingxia-kit/swift  Qingxia/
cp -r /path/to/Qingxia-kit/config Qingxia/
cp -r /path/to/Qingxia-kit/scripts .
mkdir -p .github/workflows
cp /path/to/Qingxia-kit/.github/workflows/build-ipa.yml .github/workflows/
cp /path/to/Qingxia-kit/project.yml .

git add . && git commit -m "init katago ipad build" && git push
```

> **模型不要提交进 Git**。单个文件 97.9 MB，虽然低于 GitHub 100 MB 硬限制，但会让仓库很臃肿。工作流会在云端自动下载。

### 步骤 3：确认工作流内容

附带的 `.github/workflows/build-ipa.yml` 关键逻辑是：

```yaml
runs-on: macos-15          # GitHub 托管的 arm64 Mac（M1），公开仓库免费 [1]
steps:
  - uses: actions/checkout@v4
    with: { submodules: recursive }
  - uses: maxim-lobanov/setup-xcode@v1
    with: { xcode-version: latest-stable }
  - run: brew install xcodegen
  - run: curl -L -o Qingxia/Resources/kata1-b18c384nbt.bin.gz <模型直链>
  - run: xcodegen generate --spec project.yml
  - run: xcodebuild ... CODE_SIGNING_ALLOWED=NO build   # 生成未签名 .app
  - run: zip -qry Qingxia-unsigned.ipa Payload      # 手工打包 IPA
  - uses: actions/upload-artifact@v4                    # 上传 IPA
```

这里**不做苹果签名**，因为 Sideloadly 会在 Windows 上用你的 Apple ID 重新签名。手工 `zip` 成 IPA 比 `xcodebuild -exportArchive` 更简单，不需要开发者账号和描述文件。

### 步骤 4：触发构建并下载 IPA

1. 推送后，打开仓库网页 → **Actions** 标签。
2. 左侧选 **Build KataGo iPad IPA** → 点最新一次运行（或点 **Run workflow** 手动触发）。
3. 等待约 10–20 分钟。绿色勾选表示成功。
4. 页面底部 **Artifacts** 里找到 `Qingxia-unsigned-ipa`，下载并解压。
5. 再解压一次里面的 zip，得到 `Qingxia-unsigned.ipa`。
   - `upload-artifact` 会自动再套一层 zip，所以通常要解压两次。

> 如果失败，点开红色步骤看日志。最常见的错误是 `project.yml` 里包含的 KataGo 源文件不精确：缺头文件、某个 `.cpp` 依赖了额外库。按错误删掉不需要的源文件即可，见第 5 节。

### 步骤 5：Windows 端安装侧载工具

1. **卸载 Microsoft Store 版 iTunes / iCloud**（如果装过）。Sideloadly 需要 Apple 官网的网页版安装包，Store 版缺少必要驱动 [4]。
2. 到 Apple 官网下载并安装：
   - [iTunes for Windows（64-bit）](https://www.apple.com/itunes/download/win64/)
   - [iCloud for Windows](https://support.apple.com/en-us/HT204283)
3. 到 [sideloadly.io](https://sideloadly.io/) 下载 Windows 版 Sideloadly（当前 v0.80.0），安装。
4. 用 USB 线把 iPad 连到 Windows：
   - iPad 解锁，弹出“信任此电脑?”时点**信任**并输密码；
   - 打开一次 iTunes，确认能看到设备，然后关掉 iTunes。

### 步骤 6：在 iPad 上开启开发者模式

iPadOS 16+ 必须打开，否则侧载 App 无法运行：

**设置 → 隐私与安全性 → 开发者模式 → 开启**（需重启，重启后再确认开启）。

### 步骤 7：用 Sideloadly 安装 IPA

1. 打开 Sideloadly，顶部设备列表应出现你的 iPad。
2. 把 `Qingxia-unsigned.ipa` **拖进** Sideloadly 窗口。
3. 在 Apple ID 栏填你的 Apple ID：
   - **强烈建议注册一个专门用来侧载的小号**，不要用自己的主账号；
   - 免费 Apple ID 即可；
   - 如果开了两步验证，按提示输验证码，或到 [appleid.apple.com](https://appleid.apple.com) 生成**App 专用密码**填进去。
4. 点 **Start**。Sideloadly 会向 Apple 申请免费签名证书，然后把 App 装到 iPad。
5. 等待出现 **Done**。
6. 在 iPad 上：**设置 → 通用 → VPN 与设备管理 → 你的 Apple ID → 信任**。
   - 不信任的话，打开 App 会提示“不受信任的企业级开发者”。

### 步骤 8：处理 7 天过期问题

免费 Apple ID 的签名 **7 天到期** [4]，到期后 App 打不开。三种解决办法：

| 方法 | 操作 | 评价 |
|---|---|---|
| 手动重签 | 每周用数据线连电脑，再把同一个 IPA 拖进 Sideloadly 点 Start（bundle id 保持不变，进度不会丢） | 最笨但最可靠 |
| Sideloadly 自动刷新 | 在 Sideloadly 设置里开启自动刷新守护进程，电脑开机并在同一网络时会自动重签 | 省心，但依赖 Windows 电脑常开 [4] |
| 买 Apple Developer Program | $99/年，签名有效期 1 年，且不受免费账号 3 个 App 限制 | 长期用最省事 |

> 免费账号还有“同时最多 3 个侧载 App”的限制 [4]。如果提示 App ID 用完，删掉一个旧的侧载 App 即可。

> 不想每次都连 Windows：先用 Windows 上的 AltServer 把 **AltStore** 装到 iPad，之后 AltStore 支持直接在 iPad 上从「文件」App 选取 IPA 安装和刷新；但首次安装 AltStore 仍需要 Windows 电脑。

---

## 3. 路线 B：Codemagic（备选云编译）

如果 GitHub Actions 的 YAML 调整让你头疼，Codemagic 更简单：

1. 注册 [Codemagic](https://codemagic.io/)，用 GitHub 登录并授权仓库。
2. 在仓库根目录加 `codemagic.yaml`：

```yaml
workflows:
  katago-ios:
    name: KataGo iPad IPA
    instance_type: mac_mini_m2
    max_build_duration: 120
    scripts:
      - name: Install XcodeGen
        script: brew install xcodegen
      - name: Download model
        script: |
          mkdir -p Qingxia/Resources
          curl -L -o Qingxia/Resources/kata1-b18c384nbt.bin.gz \
            https://media.katagotraining.org/uploaded/networks/models/kata1/kata1-b18c384nbt-s9996604416-d4316597426.bin.gz
      - name: Build
        script: |
          xcodegen generate --spec project.yml
          xcodebuild -project Qingxia.xcodeproj -scheme Qingxia \
            -configuration Release -destination 'generic/platform=iPadOS' \
            CODE_SIGNING_ALLOWED=NO build
          APP=$(find build/Build/Products -name Qingxia.app -type d | head -1)
          mkdir -p Payload && cp -R "$APP" Payload/
          zip -qry Qingxia-unsigned.ipa Payload
    artifacts:
      - Qingxia-unsigned.ipa
```

3. 在 Codemagic 网页点 **Start new build**，结束后下载 Artifact。
4. 后续侧载步骤与路线 A 的步骤 5–8 完全相同。

免费额度：个人版每月 500 分钟 M2 机器，单次上限 120 分钟，Artifact 保留 30 天 [2]。

---

## 4. 路线 C：租云 Mac 远程调试（适合修编译错误）

当你需要交互式看 Xcode 报错时：

1. 注册 [MacinCloud](https://macincloud.com/)，选 **Managed Server Plan** 的 Xcode 方案：
   - M1 16GB：`$29/月`；M2 16GB：`$32/月`；M4 16GB：`$35/月` [3]；
   - 已预装 Xcode、iOS Simulator、Command Line Tools。
2. 用 Windows 自带的**远程桌面（RDP）**连接，或者在 iPad 上装 **Microsoft Remote Desktop / Jump Desktop** 连接。
3. 在云 Mac 里：
   - `git clone` 你的仓库（带子模块）；
   - `brew install xcodegen cmake ninja`；
   - 用 Xcode 打开生成的 `Qingxia.xcodeproj`，直接改编译错误；
   - 本机执行 `scripts/build_ipa_unsigned.sh` 得到 IPA。
4. 把 IPA 通过云盘（OneDrive/Google Drive）或 RDP 驱动器重定向传回 Windows，再按步骤 5–8 侧载。

> MacinCloud 的机器在多个数据中心，选离你近的节点（如洛杉矶、新加坡、东京）延迟更低。按小时/按月的方案都有，短期调试可以先用月付最低档。

---

## 5. 第一次构建几乎一定会遇到的工程问题（必读）

附带的 `project.yml` 是**骨架**，目的是把流水线跑通。KataGo 原本是为桌面命令行设计的，iOS 化时最可能要改这几处：

| 问题 | 表现 | 处理 |
|---|---|---|
| 源文件太多 | 报 `xxx.cpp: No such file` 或链接符号重复 | 在 `project.yml` 的 `sources.excludes` 里排除 `main.cpp`、`tests/`、`selfplay*`、`distributed/`、`command/` 下除 `analysis.cpp` 外的文件 |
| 缺头文件 | `'xxx.h' file not found` | 在 `settings.HEADER_SEARCH_PATHS` 加 `katago/cpp`、`katago/cpp/external` 等路径 |
| C++ 标准不对 | `tuple` / `optional` / concepts 相关错误 | 设置 `CLANG_CXX_LANGUAGE_STANDARD: c++17`、`CLANG_CXX_LIBRARY: libc++` |
| Swift/ObjC 桥 | `metalswift.h` 找不到 | 确认 `SWIFT_OBJC_BRIDGING_HEADER` 指向 `KataGoAnalysisBridgeObjC.h`，`SWIFT_OBJC_INTERFACE_HEADER_NAME = metalswift.h` |
| Metal 框架链接失败 | `framework not found MetalPerformanceShadersGraph` | 在 `project.yml` 的 `frameworks` 加上 `Metal`、`MetalPerformanceShaders`、`MetalPerformanceShadersGraph`、`CoreML`，并链接 `libz.tbd` |
| 模型路径错误 | 启动时报 model not found | 确认 `Resources/` 里的 `.bin.gz` 进了 Copy Bundle Resources；启动时复制到 Application Support 并用绝对路径传给引擎 |
| 工作目录不可写 | KataGo 写日志崩溃 | 启动后先 `chdir` 到 `Application Support` 目录 |
| 内存不够 | iPad 杀进程 | 默认只内置 b18；`nnCacheSizePowerOfTwo=20` 起步；b28/tf3 改成从「文件」App 导入 |

**渐进式验证策略**：

1. 第一阶段：先用 KataGo 的 **Eigen CPU 后端**编译，目标只是把“空棋盘 + 能落子 + 能显示一行胜率文字”的 IPA 装到 iPad，证明流水线通。速度慢没关系。
2. 第二阶段：在云 Mac 里把 Metal 后端接上，验证 Metal 设备初始化成功。
3. 第三阶段：再补候选手、胜率曲线、PV、ownership 热图等 Lizzie 级功能。

这样不会因为一次改太多东西而卡在编译阶段。

---

## 6. 模型直链（已实测）

```text
URL: https://media.katagotraining.org/uploaded/networks/models/kata1/kata1-b18c384nbt-s9996604416-d4316597426.bin.gz
HTTP 200
Content-Length: 97,898,094 B（约 93 MiB）
```

不要默认内置 b28（约 259 MiB）或 tf3（约 250 MiB），否则 IPA 过大，侧载和传输都会变慢。

---

## 7. 常见问题速查

| 现象 | 原因 | 解决 |
|---|---|---|
| Sideloadly 看不到 iPad | 装了 Store 版 iTunes；没点“信任”；数据线只能充电 | 卸载 Store 版装官网版；换线/换口；解锁 iPad 点信任 |
| 安装报 `Untrusted Developer` | 没信任证书 | 设置 → 通用 → VPN 与设备管理 → 信任 |
| 7 天后 App 打不开 | 免费签名过期 | 重签、开自动刷新，或买开发者账号 |
| 提示 `3 apps limit` | 免费 Apple ID 限制 | 删掉一个旧侧载 App |
| 云端构建 7GB 内存不够 | 标准 `macos-15` 是 3 核 M1 / 7GB [1] | 减少 `xcodebuild -jobs 2`；或改用付费的 `macos-15-xlarge`（14GB） |
| IPA 装完一打开就闪退 | 未签名 IPA 里缺资源 / 桥接符号 | 看 Sideloadly 的安装日志；先在云 Mac 里用 Xcode 真机调试 |

---

## 8. 参考资料

[1]: https://docs.github.com/en/actions/reference/runners/github-hosted-runners "GitHub 托管运行器：公开仓库标准 macOS 运行器免费；macos-15 为 3 核 M1 / 7GB"
[2]: https://codemagic.io/pricing/ "Codemagic 定价：个人版每月 500 分钟 M2，单次 120 分钟上限"
[3]: https://macincloud.com/pages/managed.html "MacinCloud Managed 方案：M1 $29/月起，M2 $32/月，M4 $35/月，预装 Xcode"
[4]: https://sideloadly.io/#docs "Sideloadly 文档：iTunes 要求、7 天签名、3 App 限制、开发者模式、自动刷新"
[5]: https://media.katagotraining.org/uploaded/networks/models/kata1/kata1-b18c384nbt-s9996604416-d4316597426.bin.gz "b18 模型直链，实测 97,898,094 字节"

---

## 附：本教程附带的文件

- `Qingxia-kit/.github/workflows/build-ipa.yml`：GitHub Actions 云编译工作流
- `Qingxia-kit/project.yml`：XcodeGen 工程骨架
- `Qingxia-kit/scripts/build_ipa_unsigned.sh`：云 Mac / CI 上生成未签名 IPA 的脚本
- 以及上一版报告中的桥接层、Swift 引擎封装、配置和 entitlements 模板
