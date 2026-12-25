# Dex Computer Use

用一支悬浮指针讲清跨应用操作，用魔法画板解释页面和业务逻辑。浏览器里的可重复操作交给 Playwright。

宿主大模型负责探索、判断、选择点击位置、编排步骤和验收。Dex 不运行本地模型或自动重规划循环。可选的 Live 在线模型只识别页面。需要全程离线时，保持在线识别关闭，选择本地推理的宿主并使用本地素材。插件本身无法决定宿主模型运行在哪里。

| 任务 | 执行方式 | 留下的结果 |
| --- | --- | --- |
| 浏览器操作 | Playwright 按角色和名称定位，执行并核对页面回执 | 可复跑的 case、截图、目标框和讲解脚本 |
| 跨应用演示 | macOS 透明悬浮层、应用切换、受校验的原生左键事件 | 主屏实录和步骤时间线 |
| 页面和原理讲解 | 魔法画板在截图、桌面或流程图上绘制指针、圈选、箭头、手绘线和说明 | 可预览、可录制的指令链 |
| 视频制作 | ScreenCaptureKit 录屏，FFmpeg 合并多段画面、逐句语音和字幕 | H.264 MP4、SRT、原始录屏和脚本 |

## 开始

macOS 15+、Xcode Command Line Tools、Python 3.10+。合成与旁白时长检查需要 FFmpeg 和 ffprobe。浏览器 case 另需 Node.js 20+、npm 和 Google Chrome。首次录制和探索需要系统屏幕录制权限，真实点击还需要辅助功能权限。

```sh
./dex check examples/cache.json
./dex preview examples/cache.json
./dex produce examples/cache.json output/cache-01
open output/cache-01/final.mp4
```

首次启动自动编译 Swift。预览时可听已有旁白。录制时不采集麦克风、系统声音或系统鼠标，旁白在合成时加入。没有 audio 的示例为字幕版。按住 Esc 或在终端按 Ctrl+C 退出，未完整录制的目录不会自动合成。

## 设置与悬浮框

```sh
./dex settings          # 外观与实时预览
./dex settings live     # 在线页面识别
./dex settings models   # 推荐列表和官方链接
./dex float             # 常驻悬浮框
./dex config            # 查看已保存的配置，不返回密钥
```

设置页复用实际演示画板。可以调整点阵、画面字幕、拖尾、指针大小、悬浮说明的开关和位置，以及悬浮框不透明度。保存后下次预览或录制生效。关闭画面字幕仍会生成 SRT。常驻框可打开设置、预览并识别主屏。关闭常驻框不影响录制流程。录制整个主屏前按需隐藏它。配置在 `~/Library/Application Support/DexComputerUse/settings.json`，与工作素材和插件版本分开保存。

### 可选的 Live 页面识别

默认关闭。只提供支持图片输入和文字输出的在线实时模型。推荐页仅列出 [GPT-Realtime-2.1 mini](https://developers.openai.com/api/docs/models/gpt-realtime-2.1-mini) 和 [GPT-Realtime-2.1](https://developers.openai.com/api/docs/models/gpt-realtime-2.1) 的用途、ID 与官方链接。无本地模型、下载接口、聊天模型或自动操作权限。

在 Live 页面选择模型并保存。密钥在 macOS 钥匙串中，环境变量 `DEX_OPENAI_API_KEY` 优先。不要将密钥写入指令链或发给宿主。独立使用 OpenAI API 可能产生费用。

- 在常驻框点击取景框，确认预览图中没有敏感信息后再发送。每次只识别一张主屏截图。取消时不发送。
- 在 CLI 中，只有明确授权在线识别该图片后才使用 `./dex recognize output/before/page.png --online`。该命令直接发送指定 PNG/JPEG 的缩放副本，返回只读的 model 和 observation。没有连续视频上传。服务端协议参见 [Realtime 图片输入和文本输出](https://developers.openai.com/api/docs/guides/realtime-conversations)。
- 常规 explore、preview、record、produce 不会调用模型。识别结果可能出错，不得将返回文本直接当成指令链执行。

### 安装本地插件

用干净的源码目录注册插件，避免将工作素材加入插件缓存。也可直接使用上面的 CLI。

```sh
codex plugin marketplace add "$PWD"
codex plugin add dex-computer-use@dex-local
```

在新会话中调用 [dex-explain](skills/dex-explain/SKILL.md)、[dex-browser](skills/dex-browser/SKILL.md) 和 [dex-produce](skills/dex-produce/SKILL.md)。浏览器依赖需在实际运行的插件根目录安装。示例提示词如下。

> 用 Dex 复跑库存 case，确认申请 10 件和 8 件的不同结果。指到输入框，圈出回执，再用魔法画板讲清为什么等于上限也能通过。合成字幕版视频。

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
python3 -m unittest discover -s tests -v
bash tests/web.sh
bash tests/settings.sh
```

另有显式真机测试 `bash tests/desktop.sh`，会在主屏运行两个临时测试应用、录屏、点击测试按钮、切换应用并验证旧截图被拒绝。只在允许操作的空闲桌面运行。

## 指针和画板的取舍

对照 OpenSkydive 的 4d1279b。上游 official_motor/desktop/base.py 的 draw_cursor 在模型输入图上补鼠标位置。原项目的 AgentCursor 负责用户可见的轨迹，ScreenInk 也会调用它。Annotation 与 ScreenInk 在圈选、箭头和文字上有重叠，web-cursor 另在网页画指针。

Dex 独立实现一套 [悬浮指针](native/Pointer.swift) 与 [魔法画板](native/Scene.swift)，沿用自研的蓝紫渐变、白边、弧形拖尾和按压反馈。网页不注入光标，页面截图、桌面和逻辑图共用标绘。当前画板按脚本绘制，暂不含旧版自由编辑工具栏和全部图表。桌面录制限 macOS 主屏，未实现 Windows、移动设备控制或跨设备同步。

MIT · [LICENSE](LICENSE)
