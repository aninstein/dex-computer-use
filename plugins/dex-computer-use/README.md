# Dex 指令链参考


### 浏览器 case

```sh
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
