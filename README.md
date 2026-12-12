# 青霞 · Qingxia

iPadOS 18+ 围棋复盘工具。SwiftUI、进程内 KataGo Analysis 和 Eigen CPU 后端。使用 iPad Pro M4 测试时，请先备份原有棋谱。

## 构建与安装

1. 在 GitHub Actions 的 [Build Qingxia iPad IPA](https://github.com/Mimo-Wang/Qingxia/actions/workflows/build-ipa.yml) 选择 Run workflow，选择需要测试的分支（本次为 `feature/m4-review`）。默认工作流只自动构建 main/master。现有工作流仍下载旧 b18 资源，工程不打包它。如果下载失败，可在工作流移除 Download KataGo b18 model 这一步。
2. 从对应运行下载 Qingxia-ipa，解压后将 IPA 交给自己的签名工具重签侧载。尽量保持原有签名身份与 Bundle ID。删除旧 App 会丢失其容器中的数据。
3. 首次启动自动缓存 b10c128。如果无法联网，在其他设备下载[官方权重](https://media.katagotraining.org/uploaded/networks/models/kata1/kata1-b10c128-s1141046784-d204142634.txt.gz)，保持 gzip 压缩，用“文件”保存后在应用设置中导入。文件名可为 `model.txt.gz`。只接受这个版本，大小 14,466,254 字节，SHA-256 `3d8a24697ba25fe4da39af4c2b6bd405907b0ad8295322f5a550fa2d8fe4a2f4`。无模型时仍可打谱。

## 复盘

- 从棋谱库导入单局 UTF-8 SGF，编辑存入 Documents/SGF。支持根节点摆子、让子、注释和嵌套变化。单文件上限 8 MiB，节点上限 20,000，路径深度上限 2,048。中途摆子或棋谱集合请先拆分。导出前检查变化和注释。
- 退回后另下会创建分支。选择候选查看 PV，确认后落子或加入变化。试算所选点时显示落子后的结果。整盘分析按当前分支运行，曲线用黑方视角，恶手按实际落子方相邻已完成结果计算。默认损失 3 目或 10 个胜率百分点，可在设置调整。结果随搜索预算变化，仅供参考。
- 引擎等待版本握手，分析中若连续 15 秒无有效回包会提示错误。检查诊断日志和模型后重试。内存告警或过热后请先等待资源恢复。

## 验证

macOS 安装 Xcode 命令行工具后，在仓库根目录执行 `bash scripts/test-review.sh`，覆盖输入队列、树、恶手与请求隔离、文件库。还需单独运行 iOS Release 构建验证 SwiftUI 和 ObjC++ 集成。

真机检查：空盘握手及首包、快速切换同手数分支、试算与取消、[让子样例](Tests/variations.sgf)导出再读、横竖屏及分屏、断网导入和前后台恢复。记录模型、线程数、首包秒数、访问数/秒、持续分析 20 分钟前后温度状态及内存峰值。用相同局面和预算比较 2 与 4 线程。启动时可用内存至少 1024 MiB 默认用 4 线程，否则用 2 线程。若要强制比较，可在测试构建中调整 KataGoEngine.start 的 threads 常量。系统仍可能因资源压力终止进程。
