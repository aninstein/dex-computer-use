# Dex Computer Use

用一支悬浮指针讲清跨应用操作，用魔法画板解释页面和业务逻辑。浏览器里的可重复操作交给 Playwright。

宿主大模型负责探索、判断、选择点击位置、编排步骤和验收。Dex 不运行本地视觉或决策模型，也不自动重规划。可选的 Live 在线模型只识别页面。需要全程离线时，保持在线识别关闭，选择本地推理的宿主、本机听写和朗读，并使用本地素材。插件本身无法决定宿主模型运行在哪里。

| 任务 | 执行方式 | 留下的结果 |
| --- | --- | --- |
| 浏览器操作 | Playwright 按角色和名称定位，执行并核对页面回执 | 可复跑的 case、截图、目标框和讲解脚本 |
| 跨应用演示 | macOS 透明悬浮层、应用切换、受校验的原生左键事件 | 主屏实录和步骤时间线 |
| 页面和原理讲解 | 魔法画板在截图、桌面或流程图上绘制指针、圈选、箭头、手绘线和说明 | 可预览、可录制的指令链 |
| 视频制作 | ScreenCaptureKit 录屏，FFmpeg 合并多段画面、逐句语音和字幕 | H.264 MP4、SRT、原始录屏和脚本 |

## 插件安装

从 0.6.0 起，同一 macOS 用户的 CLI、MCP 和 DSH 通过本机套接字连接一个按需启动的 Dex.app。最后一个宿主退出后，服务和悬浮球仍可使用。各版本的运行包可以并存；使用协议 1 的宿主复用正在运行的服务。第一次从 0.5.x 迁移时，请先退出旧浮窗并升级所有宿主插件：旧版不会连接新服务。

`./dex service status` 不会启动应用；运行时可查看 PID、服务版本、浮窗是否可见、正在执行的操作和等待数量。`./dex float` 显示同一个浮窗。`./dex service stop` 在空闲时关闭服务，下一次操作会按需重启。需要切换服务版本时，先关闭空闲服务，再用目标版本的 CLI 启动。

默认配置与任务保存在 `~/Library/Application Support/DexComputerUse`。运行包缓存位置不会影响服务发现；仅在需要独立实例时才设置不同的绝对路径 `DEX_CONFIG_DIR`。桌面预览、录制和浏览器执行共用内存等待队列，服务退出后不会重放操作；悬浮球提交给宿主的待办则写入磁盘，重启后仍可领取。

也可以用本地构建的 0.6.0 离线运行包安装：

```sh
export DEX_RUNTIME_ARCHIVE="$PWD/output/release/dex-runtime-0.6.0-macos-arm64.tar.gz"
./scripts/install trae  # 换成实际宿主
```

支持 Apple Silicon 和 macOS 15 及以上。安装插件时会预取约 50 MB 的运行包，直接注册市场则在首次启动 MCP 时下载。四个宿主共用本机缓存。包内有 `dex`、`dex-mcp`、Dex.app、Node 和 Playwright Core。无需全局安装 CLI、Python 或 Xcode。浏览器 case 需要 Google Chrome，视频合并和音频检查需要 FFmpeg 与 ffprobe。

### Codex、Claude Code、TRAE

从 [v0.6.0 发布页](https://github.com/aninstein/dex-computer-use/releases/tag/v0.6.0) 下载 [轻量插件包](https://github.com/aninstein/dex-computer-use/releases/download/v0.6.0/dex-computer-use-plugins-0.6.0.tar.gz) 和 [SHA256SUMS](https://github.com/aninstein/dex-computer-use/releases/download/v0.6.0/SHA256SUMS)。在下载目录核验后解压，保留该目录供宿主使用。

```sh
grep '  dex-computer-use-plugins-0.6.0.tar.gz$' SHA256SUMS | shasum -a 256 -c - &&
mkdir -p "$HOME/.dex/0.6.0" &&
tar -xzf dex-computer-use-plugins-0.6.0.tar.gz -C "$HOME/.dex/0.6.0"
```

按所用宿主选择一行。已有源码仓库也可以直接用 `./scripts/install 宿主名`。

```sh
"$HOME/.dex/0.6.0/dex-plugins/install" codex
"$HOME/.dex/0.6.0/dex-plugins/install" claude
"$HOME/.dex/0.6.0/dex-plugins/install" trae
```

Codex 和 Claude Code 注册本地市场 `dex-local` 中的 `dex-computer-use`。TRAE CLI 安装本地插件。分别用 `codex mcp list`、`claude mcp list` 或 `traecli mcp list` 检查 dex。如果使用 TRAE IDE，在受信任项目根目录执行 `"$HOME/.dex/0.6.0/dex-plugins/install" trae-ide`，再在 IDE 中确认项目 MCP。它向 `.trae/mcp.json` 添加服务并写入四份项目技能，遇到同名冲突会停止。项目配置含本机路径，勿提交。

### DeepSeek Harness（DSH）

单独下载 [DSH 插件包](https://github.com/aninstein/dex-computer-use/releases/download/v0.6.0/dsh-dex-computer-use-0.6.0.tgz) 和同一份 SHA256SUMS。把 sdk 换成使用中的配置名，保留 tgz 供包管理器复装。重启该配置，在首次工具调用时自动下载运行包。

```sh
grep '  dsh-dex-computer-use-0.6.0.tgz$' SHA256SUMS | shasum -a 256 -c - &&
dsh plugin --profile sdk add "$PWD/dsh-dex-computer-use-0.6.0.tgz"
dsh plugin --profile sdk list
```

### 在新会话里使用

> 用 Dex 先检查运行环境，然后复跑插件里的库存 case。指到输入框，圈出回执，再用魔法画板讲清为什么申请 10 件会失败，申请 8 件就能通过。先给我预览。

宿主按任务读取 [示教学习](skills/dex-teach/SKILL.md)、[浏览器](skills/dex-browser/SKILL.md)、[指针与画板](skills/dex-explain/SKILL.md)、[录制合并](skills/dex-produce/SKILL.md)。Codex、Claude Code、TRAE 通过 stdio MCP 调用 `dex_computer_use`。DSH 注册同名原生工具，共用参数校验和 CLI 执行逻辑。先传 `{"op":"status"}`，再按需传 `{"op":"settings","tab":"voice"}` 或 `{"op":"check","file":"/绝对路径/lesson.json"}`。参数表见 [tool.mjs](bridge/tool.mjs)。0.6.0 起 UI 调用返回服务回执；示教的 confirmationRequested 仅表示已请求用户确认。首次录制和探索需屏幕录制权限，真实点击还需要辅助功能权限。

插件从本仓库 GitHub Release 下载运行包，按插件内 runtime.lock 固定的 SHA-256 校验，检查应用签名和版本后放入 `~/Library/Application Support/DexComputerUse/runtime`。临时签名，尚未通过 Apple 公证。若 macOS 阻止启动，请保留安全设置并核对来源。可用 `DEX_RUNTIME_HOME` 设置独立缓存，或将 `DEX_RUNTIME_ARCHIVE` 设为同版运行包的本地绝对路径再运行安装器，离线也会校验。启动 MCP 超时时先单独运行插件目录下的 `./dex status` 完成下载，再重连。使用插件前请核对宿主和语音服务的数据处理范围。

## 源码开发

macOS 15+、Xcode Command Line Tools、Python 3.10+。合成与旁白时长检查需要 FFmpeg 和 ffprobe。浏览器 case 另需 Node.js 20+、npm 和 Google Chrome。首次录制和探索需要系统屏幕录制权限，真实点击还需要辅助功能权限。

```sh
./dex check examples/cache.json
./dex preview examples/cache.json
./dex produce examples/cache.json output/cache-01
open output/cache-01/final.mp4
```

首次启动自动编译 Swift。预览时可听已有旁白。普通成片录制不采集麦克风、系统声音或系统鼠标，旁白在合成时加入。没有 audio 的示例为字幕版。按住 Esc 或在终端按 Ctrl+C 退出，未完整录制的目录不会自动合成。

## OpenSkydive 原生界面

执行 `./dex build` 生成本地签名的 `.build/Dex.app`。双击应用或运行 `./dex settings`。首次打开时显示原版降落伞悬浮球。单击展开输入栏，右上角箭头切换多行编辑，拖动球调整位置。右键可打开设置、语音、权限、画板、任务日志和 Live 识别。默认快捷键为 ⌃⌥空格。关闭窗口后，菜单栏的降落伞仍可恢复窗口或退出 Dex。

```sh
./dex settings              # 桌面显示、快捷键、跑马灯、语音、画板和权限
./dex settings voice        # 语音转文字、回复朗读
./dex settings permissions  # 辅助功能、屏幕录制、麦克风、语音识别
./dex settings models       # 模型管理，包含 Live 识别配置、模型推荐和官方链接
./dex settings board        # 屏幕画板，包含屏幕外观预览、指针、字幕和悬浮说明
./dex settings tasks        # 任务日志
./dex float                 # 只打开常驻悬浮球
./dex board                 # 直接打开可编辑的透明画板
./dex config                # 读取讲解外观和已选模型，不含密钥
```

旧命令 `settings live` 和 `settings appearance` 仍可用，分别打开「模型管理」和「屏幕画板」。已打开 Dex 时从菜单栏或球的右键菜单切换。紫色专用于手把手示教。预览、成片录制、画板和识别使用绿色。预览时点球暂停或继续，录制时点停止按钮中止当次录制。录制整个主屏前可隐藏浮窗。屏幕外观保存后下次预览或录制生效，关闭画面字幕仍会生成 SRT。原生偏好由 macOS 保存，脚本外观和 Live 选项保存在 `~/Library/Application Support/DexComputerUse/settings.json`，任务和台词记录保存在同目录的 `tasks/`。

本机听写使用 macOS 已有的语音能力。语音转文字、回复朗读可独立选择本机、豆包或 MOSS。选择云端后会把录音或朗读文本发给对应服务，可能产生费用。语音服务密钥存放在登录钥匙串。画板云端旁白另有开关。普通录屏仍使用指令链中明确提供的旁白。

浮窗中的文字和听写指令提交后进入本机任务日志，可在处理前撤回。Dex 不在后台启动模型。让当前宿主使用 dex-explain 读取 `./dex inbox`，核对范围，运行 `./dex claim <id>` 并保存返回的 token；领取成功后执行，再用 `./dex complete <id> "结果" <token>` 回填。不执行时用 `./dex release <id> <token>` 归还；领取有效期为 30 分钟。任务记录可能含个人信息，请勿输入密码和密钥。

## 手把手教 AI

在已启用插件的宿主中说「用 dex-teach 学我检查库存。我演示一遍，你看完录屏和口述后沉淀成技能」。宿主先查看 inbox，再调用 teach，示教结束后按新待办 ID 调用 learn。直接运行 CLI 时，`./dex teach "检查库存"` 会等待示教结束并返回学习材料。也可以从设置、菜单栏或悬浮球右键选择「手把手教 AI」。

1. 确认主题和语音来源，隐藏无关及敏感内容，点「开始示教」。允许屏幕录制和麦克风，较旧系统还可能需要语音识别权限。启动失败或中途锁屏会中断示教。
2. 看到紫色状态条就可以开始演示。Dex 持续录制整个主屏、系统指针和麦克风原声，同步显示计时和讲解文字。点击、滚动和前台应用切换作为定位线索。键盘只检查距上次操作的时间，不记录键值或输入内容。连续 10 秒没有鼠标操作、键盘操作和新增转写文字时自动结束，最后 3 秒显示倒计时。移动鼠标、点击、滚动、按键或出现新的听写文字都能重新计时。音量变化和重复听写不会延长录制。画面仍可能包含输入的敏感信息。
3. 点红色停止按钮或等待空闲自动结束。两种方式都会收尾转写和保存视频。全程未识别出口述时，素材保留在本机待核对，不提交给宿主学习。默认使用 macOS 本机普通话听写，支持边说边修订。选择豆包或 MOSS 时分句上传音频，文字在服务返回后出现。示教不调用 Live 页面识别，不录系统声音。
4. 当前宿主通过 [dex-teach](skills/dex-teach/SKILL.md) 阅读时间线并检查操作前后画面，提炼参数、判断规则、步骤、结果检查和异常恢复方法。材料仅保存在本机，使用联网宿主时请先核实数据范围。没有连接宿主时，材料留在任务日志等待学习。可在那里查看文件或撤回待办。撤回不会删除原始文件。
5. 下次让宿主「用之前学过的库存检查技能复刻」，宿主通过 `./dex learned` 查找并读取对应的 SKILL.md，在当前页面重新定位。保存的技能标记为待复跑，复跑结果要独立核对。

### 宿主交接

```sh
./dex teach "检查库存"             # 宿主发起，停止后返回证据路径
./dex learn --wait                # 或在用户从浮窗开始前等待下一场
./dex inbox                       # 查找已结束的 teach 待办
./dex learn "$id"                 # 取回该次示教的学习材料
./dex remember "$id" recipe.json  # 保存宿主提炼的技能并回填日志
./dex learned                     # 查看技能库
```

示教目录为 `~/Library/Application Support/DexComputerUse/lessons/<ID>/`。screen.mp4、voice.caf 分别保存画面与原声，session.json 记录音频起点相对视频的偏移。live.json 存当前听写，transcript.json 和 events.json 记录分句与动作的毫秒时间线。麦克风听写标注为 `source: microphone`，每句 startMs、endMs 相对录屏开始计算。宿主收到的时间线、字幕和技能引用均区分麦克风转写与画面证据。session.json 中 stopReason 为 manual 或 idleTimeout。提取证据需要 FFmpeg 和 ffprobe。evidence/ 下的 timeline.json、speech.srt 和最多 96 张采样画面可供宿主阅读，长流程需要回看原始视频。提取与保存均不启动额外模型。

技能保存在同级 `learned/<名称及编号>/` 下的 SKILL.md 和 recipe.json，插件升级时保留。由 dex-teach 按需读取，不修改其他插件或全局 Skill。手动清理时请同时核对任务日志、录屏、文字、音频和已生成的技能。

### 可选的 Live 页面识别

默认关闭。只提供支持图片输入和文字输出的在线实时模型。推荐页仅列出 [GPT-Realtime-2.1 mini](https://developers.openai.com/api/docs/models/gpt-realtime-2.1-mini) 和 [GPT-Realtime-2.1](https://developers.openai.com/api/docs/models/gpt-realtime-2.1) 的用途、ID 与官方链接。无本地模型、下载接口、聊天模型或自动操作权限。

在 Live 页面选择模型并保存。密钥在 macOS 钥匙串中，环境变量 `DEX_OPENAI_API_KEY` 优先。不要将密钥写入指令链或发给宿主。独立使用 OpenAI API 可能产生费用。

- 右键点击悬浮球，选择「Live 页面识别」，确认预览图中没有敏感信息后再发送。每次只识别一张主屏截图。取消时不发送。
- 在 CLI 中，只有明确授权在线识别该图片后才使用 `./dex recognize output/before/page.png --online`。该命令直接发送指定 PNG/JPEG 的缩放副本，返回只读的 model 和 observation。没有连续视频上传。服务端协议参见 [Realtime 图片输入和文本输出](https://developers.openai.com/api/docs/guides/realtime-conversations)。
- 常规 explore、preview、record、produce 不会调用模型。识别结果可能出错，不得将返回文本直接当成指令链执行。

## 从探索到交付

### 浏览器 case

```sh
npm ci --ignore-scripts
./dex web examples/stock.case.json output/run-1
./dex web output/run-1/case.json output/run-2 --headed
./dex produce output/run-2/lesson.json output/page-take
./dex produce examples/stock-board.json output/logic-take
./dex join output/lesson output/page-take output/logic-take
```

[库存示例](examples/stock.case.json) 使用同目录的独立 HTML 文件。访问授权页面时将 fixture 换为 url。web 会实际执行 case，包括点击和填写，使用新的临时 Chrome 上下文。只运行可信 case，避免重放有外部副作用的操作。不要写入凭据。可通过 DEX_NODE 指定 Node 可执行文件。

- show 展示，fill 填写 value，click 点击。按 role 和精确 name 定位。expect 等待唯一可见对象并核对 text 全文，最后一步必须为 expect。
- 每步提供 say，按需加短 label、note 和 seconds。events.json 保存目标框和验证结果。点击记录操作前截图，填写记录操作后截图。目标缺失、重复、超出视口或回执不一致时停止。
- 复跑 case 会实际操作网页。播放 lesson.json 只在魔法画板上讲解截图。讲解片不包含两张截图之间的浏览器实时过渡。

### 桌面探索和悬浮指针

```sh
./dex explore output/before
./dex draft output/lesson.json output/before
```

explore 保存主屏 page.png、应用和可见窗口几何信息 frame.json。draft 按传入的一个或多个目录生成截图页，宿主读图后补全空白 say、坐标及标记。默认仅录讲解窗口。含 desktop 页面时，整段都会录制主屏，包括可能出现的其他窗口和通知。跨应用、截图和业务资料都应限定在授权范围内。

桌面示例中 app 必须是当前正在运行的唯一目标应用的 bundle ID。切换到另一个应用时下一步填写它的 app。应用切换不负责移动窗口，先确认目标在主屏可见。

```json
{
  "version": 1,
  "title": "查看详情",
  "pages": {"live":{"kind":"desktop"}},
  "steps": [
    {"page":"live","app":"local.dex.fixture","say":"查看详情按钮在这里。","seconds":3,
     "point":[0.5,0.5],"label":"查看详情"}
  ]
}
```

- 带 app 的预览和录制需要 --switch。录主屏需要 --desktop。preview 从不发送点击。
- 要执行真实点击，在对应步骤写入 click 字段，值为相对脚本路径的探索目录，例如 "before"。record 或 produce 再加 --control。真实点击只允许在 desktop 步骤并指定 point。到达目标后核对应用、进程、主屏、窗口身份与边界，以及落点周围 128×64 区域，异常则中止。点击动画只在发出输入时出现。
- 画面比较只用于防止明显漂移，不能验证业务身份。控件动态变化时重新探索。切换应用或点击后由宿主读取实际结果，动态流程建议按每次交互分段。窗口遮挡、切换空间和页面在校验后瞬间变化仍可能影响操作。不要用来做不可逆提交。

### 指令链

参考 [缓存示例](examples/cache.json)。页面由名字引用，位置使用左上角为原点的归一化坐标，范围为 0 到小于 1。截图按原图比例居中，按原图像素宽高换算坐标。桌面使用主屏。

| 字段 | 用法 |
| --- | --- |
| pages | board 需要 title 和 nodes，每个节点有 at、label 和可选 detail，edges 使用从零开始的节点下标对。image 用 image 指定 PNG/JPEG。desktop 透出真实桌面 |
| steps | 每一步给 page、say 和 seconds，单步 1.4 至 180 秒。短句每步最多 54 字，复杂判断拆开讲 |
| point、label、note | 指针尖、跟随指针的说明和独立悬浮说明。连续目标之间自动绘制轨迹 |
| marks | 每项含 kind 和 points。ring 用包围框两个对角点，arrow 与 pen 用连续折线。标记随步骤更新 |
| audio | 本地 WAV、AIFF、M4A、MP3 或 FLAC 单音轨路径。可省略 seconds，时长自动覆盖旁白并留出 0.25 秒。可使用已有录音或宿主授权生成的逐句旁白 |

### 合成与复核

record 只录制。produce 连续执行 record 和 merge。merge 读取录制目录的 capture.mp4、chain.json、timing.json 和旁白副本，按实测时间重新生成 final.mp4 和 captions.srt，不会再次操作页面。join 按顺序拼接至少两个原始录制目录，保留比例并统一为 1280×720、30 fps。每段的画面内步号独立计数，SRT 连续。创建录制或拼接目录时使用新名字。

```sh
./dex record examples/cache.json output/raw
./dex merge output/raw
```

## 测试与打包

```sh
python3 -m unittest discover -s tests -v
bash tests/web.sh
bash tests/settings.sh
```

`bash tests/teaching.sh` 在已解锁、允许录屏、已安装普通话听写的 macOS 26+ 录制独立的库存示例窗口，用系统合成语音测试本机转写和证据提取。该测试不使用物理麦克风或整个桌面。

另有显式真机测试 `bash tests/desktop.sh`，会在主屏运行两个临时测试应用、录屏、点击测试按钮、切换应用并验证旧截图被拒绝。只在允许操作的空闲桌面运行。

构建发布包需 Apple Silicon、Xcode Command Line Tools、Homebrew Python 3.13、PyInstaller 6.16、Node 20+ 和 Homebrew 的 openssl@3、expat、mpdecimal、xz。依次执行 `npm ci --ignore-scripts`、`scripts/runtime.sh`、`python3 scripts/plugins.py`、`node tests/plugins.mjs --hosts`。脚本会更新 runtime.lock 和插件目录，产物位于 output/release。每次发布使用新版本，提交同步后的文件并将同一次构建的三个包和校验清单附到对应 GitHub Release。不要覆盖已发布的运行包。

## 指针和画板的复用

[原生指针](native/AgentCursor.swift) 统一绘制桌面、截图、流程图和画板相机的轨迹、渐变箭头与按压反馈。网页不注入第二支光标。OpenSkydive 官方执行器中给模型输入图补光标的逻辑没有引入。

- 自由讲解用 [ScreenInk](native/ScreenInk.swift) 和原版 [画板工具栏](resources/ScreenInk.html)，支持图形、文字、手绘、连线、图表和截图。空白处默认穿透，可调整背景和元素底色。点左上角 × 关闭画板和旁白。
- `./dex board examples/flow.json` 播放带语音的流程讲解。这个命令接收单个画板计划，使用当前画板语音设置。先确认语音提供方和内容适合外发。
- 要复跑与录制时，用 [Scene](native/Scene.swift) 在指令链中描述页面、圈选、箭头、悬浮说明、台词和时间。自由绘制不会自动转换成指令链。桌面录制限 macOS 主屏，目前没有 Windows、移动设备控制或跨设备同步。

[GPL-3.0-only](LICENSE) · [源码来源和第三方声明](NOTICE.md)
