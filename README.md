# MicroGo — 一个自带三种 AI 的围棋程序（MCTS · Pachi · KataGo）

一个纯 Delphi（Object Pascal）实现的围棋程序，目标是把 AlphaGo / AlphaGo Zero 的几个关键部件
在 Pascal 里从零实现一遍：

| 部件 | 对应 AlphaGo | 本仓库实现 | 文件 |
| --- | --- | --- | --- |
| 规则内核 | — | 提子、劫（含超级劫）、禁入点、真眼、面积计分、Zobrist | `GoCore.pas` |
| 搜索 | MCTS + RAVE | MCTS + RAVE + 5 类落子先验 | `GoEngine.pas` |
| 策略/价值网络 | Policy & Value Net | 3×3 卷积 + 残差块 + 双头 CNN，含反向传播与 Adam | `GoNet.pas` |
| AlphaZero 式搜索 | PUCT | 网络先验 + 网络价值，无随机模拟 | `GoZero.pas` |
| 自我对弈训练 | RL 管线 | 自对弈 → 样本缓冲 → 交叉熵+均方误差训练 → 保存权重 | `GoZero.pas` / `GoTrain.dpr` |
| 对局界面 | — | VCL 棋盘、悔棋、形势图、SGF 存读 | `GoForm.pas` |
| 协议 | — | GTP 引擎，可接入 Sabaki / GoGui / Lizzie | `GoGTP.dpr` |

全部代码可用 Delphi 12 命令行编译，不依赖任何第三方库。

![界面截图](docs/screenshot.png)

（上图为 9 路对局：人执黑，AI 用 MCTS+RAVE 应手，状态栏显示 12000 次模拟 / 836 ms /
每秒 14354 次模拟 / AI 胜率 50%。）

---

## 1. 目录结构

```
weiqi/
  src/
    GoCore.pas     规则内核（棋盘、气、提子、劫、计分、SGF 坐标）
    GoUtil.pas     随机数、计时器
    GoEngine.pas   MCTS + RAVE 搜索引擎（随机模拟 + 模式先验）
    GoNet.pas      卷积神经网络（前向/反向/Adam/权重存取）
    GoZero.pas     AlphaZero 式 PUCT 搜索 + 自对弈 + 训练
    GoGtpClient.pas 外部 GTP 引擎客户端（管道 + 读取线程），驱动 Pachi / KataGo 等开源引擎
    GoForm.pas     VCL 主窗体（纯代码建界面，无 .dfm）
    GoDelphi.dpr   图形界面程序
    GoGTP.dpr      GTP 引擎
    GoTrain.dpr    自对弈 / 训练 / 评估控制台
    GoTest.dpr     规则单元测试（37 项）
    GoNetTest.dpr  网络梯度数值校验
    GoDebug.dpr    增量链状态 vs 重建状态的一致性检查（200 局随机对局逐步比对）
    GoBench.dpr    搜索速度、自对弈基准
    GoStrength.dpr 调参用：引擎 vs 随机合法着法（统计胜率、胜差、乱弃着次数）
    GoLadder.dpr   调参用：不同模拟次数/不同配置互相对局
    GtpTest.dpr    外部 GTP 引擎客户端测试
    build.bat      一键编译
  tools/           辅助脚本（不属于 Delphi 代码）
    gomatch.py     任选两个 GTP 引擎互相对局，量棋力差距
    eval3.py       三种模式循环赛（9 路），支持按模式/局数/贴目/每手秒数
    shot.ps1       启动界面、模拟点击、截图（回归验证用；坐标按棋盘面板算）
  bin/             编译产物
  bin/pachi/       Pachi 12.90 + KataGo（外部开源引擎，见第 7 节）
                   含两个网络：g170e-b10c128（11 MB）与 kata1-b18c384nbt（93 MB）
```

## 2. 编译

需要 Delphi 12（Studio 23.0）。命令行即可，无需 IDE：

```bat
cd src
build.bat            :: 全部
build.bat gui        :: 只编译界面
build.bat gtp        :: 只编译 GTP 引擎
build.bat train      :: 只编译训练器（64 位）
build.bat test       :: 只编译规则测试
```

`build.bat` 会自动带上 `-NS`（单元命名空间）与 `-U`（lib 路径），
这是命令行调用 `dcc32` 最容易踩的坑（否则报 `F2613 Unit 'SysUtils' not found`）。

**编译前先把 `bin\` 里正在运行的程序关掉**：产物要复制到 `bin\`，文件被占用时
`copy` 会失败。早先这里静默吞掉了错误，导致「编译成功但跑的还是旧程序」，
现在 `build.bat` 会逐字节比对，复制不全直接报 `*** COPY FAILED ***`。

产物在 `bin/`：`GoDelphi.exe`、`GoGTP.exe`、`GoTrain.exe`、`GoTest.exe` 等。

## 3. 使用

### 3.1 图形界面 `GoDelphi.exe`

- 直接点棋盘落子（人执黑），AI 用 MCTS+RAVE 搜索应手；
- 顶部按钮：新局 / 悔棋 / 让AI走 / 停一手 / 认输 / 形势图 / 执黑执白 / 存SGF / 读SGF；
- **形势图**：空地用小 X 标归属（黑 X 黑空、白 X 白空，有子的点不标），信息行同时给目数估计；
- 右上角四个下拉框：**强度**、**路数**（9 / 13 / 19）、**AI 类型**、**限时**：
  - `MCTS+RAVE`：内置引擎，强度 = 快 4000 / 标准 12000 / 强 30000 / 30 秒 60000 /
    60 秒 120000 次模拟；
  - `外部引擎(Pachi)`：调用 `bin/pachi/pachi.exe`，19 路约 3 段，
    强度 = 每手思考 1 / 3 / 10 / 30 / 60 秒（`time_settings 0 N 1`）；
  - `KataGo(CPU)`：调用 `bin/pachi/katago_cpu.exe`，**棋力最强，且带胜率**，
    9/13/19 路都能下，强度同样是每手 1 / 3 / 10 / 30 / 60 秒；
- 第二行 **网络** 下拉框（默认「自动（按本机性能）」）：
  - `自动（按本机性能）`：程序按显卡等级挑能带动的最大网络
    （现代独显 ≤ 300 MB，老独显/核显 ≤ 24 MB），右侧提示行写出结论，
    例如「本机性能：老独显 ｜ 自动选择 b10c128」；跳过的更大网络会在信息行写明原因；
  - 其余条目是 `bin/pachi/` 里找到的 `*.bin.gz` / `*.bin`（按体积从大到小），
    选中即用（会重启 KataGo 进程）；首次用某个网络要等一次 OpenCL 调优，约 1~4 分钟；
- 状态栏显示模拟次数、每秒模拟数、AI 胜率、黑方胜率、手数；
  黑胜率按**搜索那一方**的颜色换算（`FWinColor`），不能拿 `ToMove` 去推——
  AI 思考时 `ToMove` 正是 AI 自己，会算出反的（曾经把白 99% 显示成黑 99%）。
  还没搜过时不显示胜率，不拿 50% 冒充；
- 命令行可直接指定开局模式：`GoDelphi.exe ext`（Pachi）、`GoDelphi.exe katago`（KataGo）；
- **每手计时 + 读秒**（`限时` 下拉：不限 / 10 / 20 / 30 / 60 秒）：
  - 每手从时限重新开始；一手用满时限仍未落子，就消耗一次**读秒**，再给一手的时间
  - 读秒机会 3 次，状态栏显示 `读秒 8 秒（剩 2 次）` 这样的倒计时
  - 3 次读秒用完还超时 → **超时判负**，本局结束
  - 计时只对人这一方；AI 的思考时间由 `强度` 下拉控制，不参与判负
    （否则 `强` 档 10 秒遇到 `限时 10 秒` 会变成机器自己判负）
- 搜索在工作线程中进行，界面不卡。
- 神经网络（`GoZero.pas`）不再出现在界面的 AI 列表里：它只训练过 6 轮、棋力比随机强不了多少，
  留着容易让人误以为它比 Pachi 强。训练管线仍在，用 `GoTrain` / `GoNetTest` 单独跑。

### 3.2 GTP 引擎 `GoGTP.exe`

支持 `protocol_version boardsize clear_board komi play genmove undo showboard
final_score time_settings kgs-time_settings quit` 等命令，可直接挂到图形前端：

- Sabaki：`Engines → Manage Engines → 添加 GoGTP.exe`
- GoGui / Lizzie / Quarry 同理。

```bat
echo genmove B | GoGTP.exe
```

强度用 `level N`（`set_level N` 同义）设定每手模拟次数，范围 100 ~ 4000000，
默认 8000：

```bat
printf 'boardsize 9\nclear_board\nlevel 20000\ngenmove B\nquit\n' | GoGTP.exe
```

（这个命令早先读错了参数下标——`args` 里只有参数本身，没有命令名——所以永远返回
`bad level`，等于没生效。现在 `args[0]` 取对了。）

### 3.3 训练器 `GoTrain.exe`

```bat
:: 自检：搜索 + 一局自对弈 + 训练几步 + 权重存取
GoTrain selftest

:: 训练（9 路，8 通道 1 残差块）
GoTrain train -iters 4 -games 24 -sims 120 -epochs 3 -ch 8 -blocks 1 -size 9 -out weights9.bin

:: 只用已有权重跑自对弈
GoTrain selfplay -games 3 -sims 100 -out weights9.bin
```

参数：`-iters` 轮数、`-games` 每轮自对弈局数、`-sims` 每手模拟次数、
`-epochs` 每轮训练轮次、`-batch` 批大小、`-lr` 学习率、`-ch/-blocks` 网络规模。

### 3.4 规则测试 `GoTest.exe`

```
通过 30 项, 失败 0 项
```

覆盖：单子提子、多子提子、劫、自杀、真眼不填、超级劫、计分、
Zobrist 一致性、增量链状态与重建状态一致（40 局随机对局逐步校验）。

## 4. 设计说明

### 4.1 规则内核 `GoCore.pas`

- **填充坐标**：棋盘放在 `(N+2)×(N+2)` 的数组里，四周是 `BWall`，邻接表按填充宽度缓存，
  所以 `DoPlay` 里没有任何边界分支（越界即 `-1`）。
- **链结构**：循环链表 `FChainOf / FChainNext`，每链缓存气数 `FLibCnt`、第一口气 `FLib1`、链大小。
- **提子后加气**：被提空的每个点给四周各方各加一口气，**不做整链重算**。
- **合并**：按链大小把小链并入大链（union by size），新气数
  `libs = libBig + libSmall − 两链共享的空点数`，共享点用临时标记去重。
  **落子点必须单独处理**：它落子前是各相邻己方链的一口气，落子后变成子，
  所以合并前要先给这些链各减 1（去重），否则气数虚高 1，`WouldBeSuicide`
  会把「能提子的点」误判成自杀（现象：该提子处提示「不能落子」）。
  `GoTest` 里有对应回归用例 `TestEdgeGroupLibs`。
  顺带一提：`CheckIntegrity` 早期是拿 `FLibCnt` 和 `FLibCnt` 比（`GroupLiberties`
  只是读缓存），所以查不出这类错误；现在改成用独立洪水填充重算后再比。
  早期版本用「合并后整链重算」，随机对局里链会长到上百子，一步要扫 400 多次邻接，
  是当时 8 倍性能差距的来源。
- **计分**：面积法（Tromp-Taylor）洪水填充，中立区标 4，**区域一次收集再写回**
  （先写回会让中立区被反复入栈，栈溢出）。

### 4.2 搜索引擎 `GoEngine.pas`

michi（`pasky/michi`）的 MCTS+RAVE 结构，Pascal 重写并加速：

- 节点池 + `Urgency = (1−β)·Q + β·AMAF`，`β = AV/(AV + V + V·RAVE_EQUIV)`
- 展开阈值、时间控制、认输判定、子树复用（`Advance`）
- 落子先验（5 类）：吃子（15/30）、3×3 模式位图（13 个手工模式 + 16 种对称/换色展开）、
  与上一手 CFG 距离（24/22/8）、一二线惩罚、自紧气惩罚
- 模拟阶段：局部吃子 → 局部模式 → 随机扫描（`CanPlay` 一次合并检查，避免重复计算）
- 选点按访问次数取最大；**打平时随机挑一个**，**展开时也打乱候选点顺序**。
  空盘上所有点完全对称，固定顺序会让枚举靠前的点（A1）永远占优——GTP 引擎里实测
  就是永远走 A1，加上这两处随机化后开局才正常（A1 / J9 / A9 轮换）

### 4.3 神经网络 `GoNet.pas`

- 输入 6 个平面：己方子 / 对方子 / 空点 / 上一手 / 劫 / 行棋方
- 主干：3×3 卷积（Ch 通道，ReLU）→ N 个残差块
- 策略头：1×1 卷积（2 通道）→ 全连接 → softmax（`N×N+1`，最后一格是停一手）
- 价值头：1×1 卷积（1 通道）→ 全连接 64 → 全连接 1 → tanh
- 反向传播手写实现，Adam 优化器，权重二进制保存/读取
- 梯度用有限差分校验（`GoNetTest.dpr`，余弦相似度 0.99999）

### 4.4 AlphaZero 式搜索与训练 `GoZero.pas`

- PUCT：`Q(s,a) + c_puct · P(s,a) · sqrt(N(s)) / (1 + N(s,a))`
- 叶子节点直接用网络评估（**不做随机模拟**），终局用面积判定 ±1
- 自对弈：前 16 手按访问分布温度采样，之后取访问最多；记录
  （局面特征, MCTS 访问分布, 终局胜负）
- 训练：策略交叉熵 + 价值均方误差，Adam，样本缓冲每轮清空
- 评估：两个网络各执黑白对下，统计胜率

## 5. 参考资料（GitHub 上的调研结论）

写之前把这些项目逐个读过，实现思路主要来自它们：

| 项目 | 星 | 用途 |
| --- | --- | --- |
| `pasky/michi` | 277 | **主要参考**。最小 MCTS+RAVE 引擎：`TreeNode` 的 PriorV/PriorW/AVisits/AWins、`rave_urgency` 公式、13 个 3×3 模式、CFG 距离启发、模拟中的吃子/模式/随机三段式 |
| `tensorflow/minigo` | 3532 | AlphaGo Zero 复现的工程结构：自对弈 → 训练 → 评估 → 晋级 的循环，SGF 数据集格式 |
| `leela-zero/leela-zero` | 5592 | 无模拟 MCTS + 深残差网络的搜索写法，以及权重文件格式的取舍 |
| `lightvector/KataGo` | 5391 | PUCT 参数、神经网络结构、训练数据管道的最佳实践 |
| `CGLemon/Sayuri` | 142 | AlphaZero 系 Go 引擎的 C++ 实现，节点结构与先验归一化方式 |
| `kobanium/Ray` | 81 | 轻量级 AlphaZero 风格实现，代码量小，便于对照 |
| `kalliduz/StegoUCT` | 4 | 唯一找到的 Delphi 围棋引擎（Pascal，GPL-3.0），UCT + GTP；自述 "Simple"，未采用 |

结论：Delphi/Pascal 圈子里几乎没有围棋 AI（只有上面那个 "Simple" 项目），所以规则、搜索、
网络、训练全部从零写。**要真能对弈，正确做法是驱动成熟的开源引擎，见第 7 节。**

## 6. 性能（i5 级 CPU，单线程，Delphi 12 Win32）

| 项目 | 数值 |
| --- | --- |
| 规则：随机对局（9 路，含着点枚举） | 约 7200 局/秒 |
| 搜索：MCTS+RAVE（9 路） | 约 14000 次模拟/秒 |
| 搜索：12000 次模拟（界面「标准」） | 约 0.85 秒 |
| 搜索：30000 次模拟（界面「强」） | 约 2.1 秒 |
| 纯随机模拟（不含搜索开销） | 约 22000 次/秒 |
| 网络前向（9 路，8 通道 1 残差块） | 0.44 ms |
| 网络前向+反向 | 0.84 ms |
| 网络前向（9 路，16 通道 2 残差块） | 2.53 ms |
| AlphaZero 自对弈一局（9 路，120 次模拟/手） | 约 5.4 秒 |
| 一轮训练（24 局自对弈 + 201 批次） | 约 132 秒 |

实测训练日志（`GoTrain train -iters 6 -games 24 -sims 120 -ch 8 -blocks 1`）：

```
自对弈 24 局 2131 手, 用时 128.7 秒, 样本 2131 条
训练 201 个批次, 用时 3.1 秒, 策略损失 4.5987, 价值损失 0.9939
已保存: weights9.bin
```

小样本反复训练的收敛情况（269 条样本，学习率 0.02）：

```
第 1 轮: 策略 4.3479  价值 0.9448      <- 均匀分布的理论值 ln(82) = 4.4067
第 4 轮: 策略 4.2196  价值 1.0016
第 9 轮: 策略 4.2114  价值 0.9712
```

策略损失从 4.35 降到 4.21（低于均匀分布的 4.41），说明网络确实在拟合 MCTS 的访问分布；
价值损失停在 1.0 附近是正常的：自对弈里胜负几乎全由贴目决定，z 在黑白两侧各占一半，
能学到的「位置相关」信号很少——这正是样本量不足的表现，与代码正确性无关。

## 7. 引用开源引擎（棋力差距是数量级的）

自己从零写的 MCTS 上限很低，真正要能对弈就得用成熟引擎。本项目的做法是
**界面用 Delphi，引擎用开源**：`GoGtpClient.pas` 用匿名管道 + 读取线程把外部
GTP 引擎拉起来，界面每次轮到 AI 就把整盘着法复现一遍再要它应手。

- **Pachi 12.90**（`pasky/pachi`，GPL-2.0，562★）：自带 dcnn 策略网络和模式库，
  官方提供 Windows 64 位构建。界面里选「AI: 外部引擎(Pachi)」即可。
- **KataGo 1.15.3**（`lightvector/KataGo`，**MIT**，个人开源项目而非公司产品）：
  Pachi 的发布包里就带了 `katago_cpu.exe` 和 `g170e-b10c128` 网络，所以接它不需要
  再下载任何东西。界面里选「AI: KataGo(CPU)」即可。MIT 比 GPL 更宽松，
  分发时只需保留版权声明，不像 Pachi 那样要求整个程序开源。

`bin/pachi/` 需要这些文件（合计约 135 MB，解压到该目录即可）：

| 文件 | 来源 | 作用 |
| --- | --- | --- |
| `pachi.exe` | release 的 `pachi-12.90-win64-*.zip` | 主程序 |
| `patterns_mm.spat` / `patterns_mm.gamma` | 同上 | 空间模式库（18016 个模式） |
| `detlef54.prototxt` / `detlef54.trained` | 同上 | dcnn 策略网络 |
| `katago_cpu.exe` | 同上（**别漏**） | 定式修正用的外部 KataGo 引擎 |
| `katago.cfg` / `g170e-b10c128-*.bin.gz` | 同上 | KataGo 配置与小网络（11 MB） |
| `kata1-b18c384nbt-*.bin.gz` | KataGo 官方发布页 | 大网络（93 MB；现代显卡用，见 7.1） |
| `opening.dat` | 同上 | 定式库 |
| `josekifix.gtp` | 源码仓库根目录（**发布包里没有**） | 326 条定式修正数据 |

下载：
`https://github.com/pasky/pachi/releases` → `pachi-12.90-win64-noavx.zip`；
`josekifix.gtp` 在 `https://raw.githubusercontent.com/pasky/pachi/master/josekifix.gtp`。

启动正常的日志长这样（缺文件时会报 `CreateProcess() failed` 或
`Joseki fixes: file josekifix.gtp missing`，棋力不受影响但开局修正会关掉）：

```
Threads: 8
External engine: KataGo version 1.15.3+g170-b10c128-s1141M
Loading joseki fixes ...
Loaded 326 overrides.
```

### 7.1 KataGo（MIT 授权，自带胜率）

KataGo 和 Pachi 一样是独立进程 + GTP，复用同一个 `GoGtpClient.pas`，区别只有三点：

1. 启动参数要带配置和网络（Pachi 是裸的）：
   ```
   katago_cpu.exe gtp -config katago.cfg -model g170e-b10c128-*.bin.gz -override-config
     logToStderr=true,logAllGTPCommunication=false,numSearchThreads=8,
     maxVisits=1000000,maxPlayouts=1000000
   ```
   把 `maxVisits` / `maxPlayouts` 顶到 100 万，是为了让 `time_settings` 的时限说了算
   （`katago.cfg` 默认写死 `maxPlayouts = 100`，不覆盖的话「强度」下拉框无效）。
2. 着法用 `kata-genmove_analyze <颜色> 1000` 而不是 `genmove`，这样顺带拿到胜率。
3. 解析要多绕两道弯，见下。

**两个 GTP 协议坑**（都踩过，都写进了 `GoGtpClient.pas` 的注释）：

- 分析命令会**先回一个空的 `=` 应答**，之后才流式输出 `info ...` 行，最后是
  `play D5`。如果按「遇到 `=` 就结束」去读，会立刻收到那个空应答，什么都拿不到。
  `SendEx` 加了 `SkipEmptyAck` 参数专门跳过它。
- 一行 `info move` 里**排着所有候选着法**（每个都带 `winrate`），一行能有一万多字节。
  第一个 `winrate` 才是根着法的胜率，后面那些属于各条 PV 分支——取错了会得到
  完全相反的结论（实测同一局面：取第一个是黑 65.8%，取最后一个是黑 1.6%）。
- `kata-genmove_analyze W` 的 `winrate` 是**行棋方（W）视角**，不是固定的黑方视角
  （用 `komi 100.5` / `komi -90` 两个极端局面验证过）。

**本机检测与自动选择**（`FindKataGoEx`）：

- 启动时（以及切到 KataGo 时）检测显卡：`EnumDisplayDevices` 取独立显卡名，
  再查 `System32\nvcuda.dll` 判断有没有 NVIDIA 驱动。
- `bin/pachi/` 下如果有 GPU 版引擎（按 `katago_trt.exe` → `katago_cuda.exe` →
  `katago_gpu.exe` → `katago_opencl.exe` 的顺序找），且检测到 NVIDIA 显卡，就用 GPU 版；
  否则回退 `katago_cpu.exe`。界面信息行会直接写出结论，例如：
  `本机检测：显卡 NVIDIA Quadro K2100M（没有 GPU 版引擎）｜ KataGo → CPU 版 · 网络 g170e-…`
- 检测到 GPU 时，AI 下拉框里的 `KataGo(CPU)` 会自动改成 `KataGo(GPU)`。
- 网络选择在界面第二行「网络:」下拉框（`ListKataGoModels` + `GPUCapacityClass`）：
  - 默认「自动（按本机性能）」：按显卡等级挑能带动的最大网络。
    现代独显（RTX / GTX 16 及以上、RX 5xxx 及以上）≤ 300 MB；
    老独显 / 核显（如 Quadro K2100M）≤ 24 MB。跳过的更大网络会在信息行写明
    （「b18c384nbt 本机带不动，已跳过」）。
  - 其余条目是 `bin/pachi/` 里找到的 `*.bin.gz` / `*.bin`（按体积从大到小），
    选中即用，会重启 KataGo 进程（引擎缓存按 `exe|model` 分开记）。
  - 实测（Quadro K2100M，9 路，每手时间 → Root visits）：

    | 每手时间 | b10c128（11 MB） | b18c384nbt（93 MB） |
    | --- | --- | --- |
    | 1 秒 | 57 | 2~3 |
    | 3 秒 | 288 | 5~6 |
    | 10 秒 | — | 26 |
    | 30 秒 | — | 210 |

    1 秒档大网络 0:2 输给 b10c128；30 秒档 2:0 赢（B+28.5 / W+15.5）。
    所以老显卡上大网络要配「30 秒 / 60 秒」档；现代显卡 1 秒档约 200~500 visit。
  - 首次使用某个网络会做一次 OpenCL 调优（约 1~4 分钟），
    缓存进 `KataGoData/opencltuning/`，之后秒开。
- 注意 `EnumDisplayDevices` 的 `cb` 字段必须先填结构体大小，否则会踩栈
  （实测不填会随机崩溃，`0xc0000005` 出在 `ntdll`）。

**GPU 版（已随包附带 `katago_opencl.exe`）**

包里带了 KataGo 1.19.0 的 OpenCL 版（`katago_opencl.exe` + `bz2.dll` / `z.dll` /
`zip.dll` / `libssl-3-x64.dll` / `libcrypto-3-x64.dll` / `msvcp140*.dll` /
`vcruntime140*.dll`，共约 27 MB）。它不依赖 CUDA 运行库，
NVIDIA / AMD / Intel 显卡都能跑。

**这些 dll 一个都不能少。** 少一个（比如 `libssl-3-x64.dll`），Windows 会弹
「katago_opencl.exe - 系统错误：找不到 xxx.dll」，而且是个模态框，把整个程序卡住。
所以 `TGtpEngine.Create` 里把 `CreateProcess` 包在 `SetErrorMode(SEM_FAILCRITICALERRORS
or SEM_NOOPENFILEERRORBOX)` 里，`finally` 里恢复：弹框被压掉，`CreateProcess` 直接
失败，程序走回退路径（CPU 版）。想换成 CUDA 版：把 KataGo release 里的
`katago.exe` 改名为 `katago_cuda.exe` 丢进 `bin/pachi/` 即可（CUDA 版需要自己装
CUDA 12.x + cuDNN，且显卡计算能力 ≥ 5.0）。

**探针**：`FindKataGoEx` 选中 GPU 版后，会先起引擎做一次 9 路 2 秒的 `genmove`
（`ProbeKataGo`，超时 12 秒），能走出棋才采用；跑不起来（显卡不支持 / 驱动太老）
就回退 `katago_cpu.exe`，并在信息行写明「GPU 版无法运行，已回退 CPU 版」。
这样旧机器上不会因为放了个跑不动的 GPU 版而卡死。

**探针放后台线程**（`TProbeThread`）：OpenCL 首次调参要几十秒甚至两三分钟，同步试跑
会把窗口冻住。所以开机先 `FindKataGoEx(FKG, False)` 快速检测（不试跑）把界面显示
出来，再起线程试跑；跑完在 `ProbeDone` 里刷新信息行和 AI 下拉框的标签。
试跑结果用单元级变量 `GProbeKey`（`exe|model`）/ `GProbeOK` 缓存，
之后切换 AI 模式、开局都不用再等；换了网络会重新试跑。
切 AI 下拉框、开始搜索时都用 `DoProbe := False`，不会卡界面；如果探针已经判过不行，
`FindKataGoEx` 会直接用缓存的结论回退 CPU。

**两个 OpenCL 后端的坑**（都是实测踩出来的）：

- **它不吃 `time_settings`。** CPU 版按 `time_settings 0 N 1` 到点就下，OpenCL 版会
  一直搜到 `maxVisits` 上限（`maxVisits=1000000` 就等于永远不下）。
  所以 GPU 版启动参数里额外加 `maxTime=<强度秒数>`，CPU 版不加。
- **启动目录会生成 `KataGoData/`**（OpenCL 调参缓存），首次运行要调参：
  实测冷缓存 9 路约 1~2 分钟（热缓存 2.6 秒）。包里带了本机（Quadro K2100M）的
  调参缓存，同一台机器上直接用；换机器会重新调参一次。

实测（Quadro K2100M，19 路每手 5 秒）：CPU 版 131 次访问，OpenCL 版 291 次访问
（约 2.2 倍）。旧显卡上提升有限；现代独显上差距是几十倍。

CPU 版速度（i7-4800MQ，8 线程，含约 1.5 秒加载网络）：

| 路数 | playouts | 每手耗时 |
| --- | --- | --- |
| 9 | 100 | 约 1.2 秒 |
| 9 | 500 | 约 6 秒 |
| 19 | 100 | 约 3 秒 |
| 19 | 500 | 约 12 秒 |

比 GPU 慢两个数量级，但 9 路每手 1 秒已经比 Pachi 明显强（同条件 2:0），
19 路每手 3 秒约 5 段水平。

![KataGo 模式](docs/screenshot-katago.png)

（上图为 KataGo 模式：每手思考 1.8 秒，AI 胜率 97.0%，黑方胜率 3%。）

换成 GNU Go 也可以：把可执行文件放进 `pachi/`、`engines/` 或程序目录，
`GoGtpClient.FindExternalEngine` 会依次找 `pachi\pachi.exe`、`engines\pachi.exe`、
`pachi.exe`、`gnugo\gnugo.exe`、`engines\gnugo.exe`、`gnugo.exe`。

实测（9 路，贴 6.5，Pachi 每手 1 秒，内置引擎每手 4000 次模拟）：

| 对局 | 结果 |
| --- | --- |
| Pachi 执黑 | 黑胜 74.5 目 |
| Pachi 执白 | 白胜 87.5 目 |

也就是说内置引擎和 Pachi 差了不止一个数量级——**要下棋就用外部引擎，内置引擎留作
无依赖的演示/参考实现**。

### 7.2 为什么能到职业级（计算 × 评估）

棋力到职业级不是靠某个「绝招」，而是三样东西都做到极限：

| 层 | 作用 | 在 KataGo 里 |
| --- | --- | --- |
| 策略/价值网络 | 棋感：一「眼」看出该下哪、形势如何 | `b18c384nbt`（18 块 × 384 通道，约 9300 万参数） |
| PUCT 搜索 | 读棋：带网络先验的树搜索，无随机模拟 | KataGo 实现 |
| 自对弈训练 | 经验：几百万局自我对弈学出来 | GPU 集群跑数周 |

关键：**网络负责「评估」，搜索负责「计算」**，两者相乘才到职业级。

- 纯蒙特卡洛（`GoEngine.pas` 的 MCTS+RAVE）只有搜索骨架，评估靠随机模拟——随机下法看不到几十手之后，所以天花板只有 9 路 15 级左右。
- 有了网络价值头，叶子直接给「谁好、好多少」；策略头先验把 99% 的烂分支剪掉，几百次访问就能锁定好点。职业级和业余级的差别：**不是算得多，而是「知道该算什么」**。

KataGo 比 AlphaGo Zero 还多几步：更大网络（18×384）、多路数共用训练（9/13/19 权重共享）、
辅助目标（ownership + 计分头）让价值头更准、训练动态强化（更强网络打谱 / 动态贴目 / 加大搜索量）。

**人类职业高段是怎么做的**：另一条路——读棋 + 棋形 + 大局观，靠经验压缩。人不是穷举，而是先筛掉
不可能的分支、只算关键变化；棋形/手筋是几千年积累的模式知识（≈ 网络策略头先验）；
厚薄 / 模样 / 实地是价值头。所以人不需要几百万局自对弈——人脑抽象泛化 + 千年棋谱就是「训练数据」。

| | 人类职业高段 | 职业级引擎（KataGo） |
| --- | --- | --- |
| 计算 | 只算关键变化，几十手 | 大规模树搜索，每手几十万 visit |
| 评估 | 棋形 + 厚薄 + 大局观（经验） | 神经网络价值头（数据学出来） |
| 经验来源 | 千年棋谱 + 个人训练 | 几百万局自对弈 |
| 共同点 | 都是「先压缩分支，再深算」 | 同左 |

一句话：职业级 = 会「算」+ 会「看」。引擎把「看」做成神经网络、「算」做成 PUCT；
人把「看」做成棋形功夫、「算」做成读棋。

**对纯 Delphi 的启示**：想纯 Delphi 也到职业级，只有一条路——给 `GoZero.pas` 的 PUCT 配上真正
训练好的策略/价值网络，这需要 GPU + 几十万到几百万局自对弈 + 数周训练，正是「界面 Delphi + 引擎
KataGo」方案刻意绕开的部分。所以现在的架构在棋力上是最优解：自己写规则和界面，把「算」和「看」交给成熟引擎。

### 为什么不是「把开源代码移植成 Delphi」

- 移植 GNU Go / Pachi 等于把几万行 C 重写一遍（Pachi 还有 Caffe 的 dcnn 推理），
  工作量和维护成本都远超收益；
- 用管道驱动 GTP 是围棋界标准做法（Sabaki、Lizzie、GoGui 全是这么干的），
  两边解耦，换引擎不用改界面；
- 许可上也没有问题：GPL 引擎以独立进程被调用，不链接进 Delphi 程序。

GitHub 上确实有唯一一个 Delphi 围棋引擎 `kalliduz/StegoUCT`（Pascal，GPL-3.0，4★），
但它自述是 "Simple Go Engine"，棋力不会比本项目的内置引擎强，所以没有采用。

## 8. 评估函数：为什么要「居中」

最初的实现是教科书式 MCTS：模拟到终局，用面积判定输赢（±1）。这个做法在 9 路上有个
隐蔽的坑：**随机模拟的系统偏置比贴目还大**。随机模拟体现不出先手方的效率优势，所以
黑方的平均目差大约是 −5 目，而 9 路要贴 6.5 目——于是每一次模拟都判黑方输，所有候选
着法的价值全挤在 0 附近，搜索对「输 3 目」和「输 11 目」没有区分能力，最后只能靠落子
先验瞎挑，看起来就是「乱下一气」。

现在的做法（score-difference MCTS）：

```
平均目差 FAvgM  <- 搜索过程中模拟结果的平均值（指数滑动）
本轮价值        = 0.5 + 0.5 * (目差 - FAvgM) / (|目差 - FAvgM| + 4)
```

只比「比本局面的平均水平好还是差」，贴目、先手这些常数偏置自动抵消，区分度就回来了。
终局判胜负、状态栏胜率仍然用扣了贴目的绝对目差。

另外，michi 原版的选择策略是纯贪心（取 `rave_urgency` 最大的子节点），实测把模拟次数
从 2000 提到 8000 完全换不来棋力（50% 胜率，等于白算）。加上 UCT 探索项
`c·sqrt(ln N / n)` 之后，8000 模拟能赢 2000 模拟 62%，模拟次数这才变得有意义。

## 9. 已知局限

- **MCTS+RAVE 引擎的水平大约在 9 路 15 级左右**。随机模拟的评估精度是天花板：
  加模拟次数只能小幅提升（实测 8000 比 2000 强约 120 Elo），真正变强要靠训练好的
  策略/价值网络，而这需要 GPU 和几十万局自对弈。
- 训练在 CPU 上用纯 Delphi 做，速度远不及 GPU；短时间训练出来的网络棋力很弱
  （几十局样本只能看出管线跑通，看不出棋力提升）。想要棋力请用 `GoEngine` 的 MCTS+RAVE 引擎。
- 网络只支持 9 路训练得比较充分；13/19 路结构相同但未训练。
- Pachi 模式不显示胜率（GTP 的 `genmove` 只回着法）；KataGo 模式有胜率，
  因为走的是 `kata-genmove_analyze`。
- 大网络 `b18c384nbt` 在老显卡上跑不动（Quadro K2100M 每手 1 秒只有 2~3 visit），
  自动模式会跳过它；要它得配现代显卡，或者把强度选到「30 秒」以上。
- GTP 的 `showboard` 输出把换行压成空格（部分前端仍能显示，非标准）。
- 死活判定用面积法，不做终局死活搜索；`GoEngine` 的模拟终局同理。
- 未实现：让子棋、计时器严格实现、多线程搜索（搜索为单线程，界面线程与搜索线程分离）。
