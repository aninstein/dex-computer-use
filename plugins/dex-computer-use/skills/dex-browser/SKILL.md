---
name: dex-browser
description: 用 Playwright 探索浏览器流程、沉淀可复跑的 case、验证状态并生成魔法画板讲解素材。跨应用步骤交给 Dex 悬浮指针。
---

优先调用 MCP 工具 dex_computer_use（DSH 用同名原生工具），先传 {"op":"status"} 检查运行环境。下文 CLI 示例中的子命令对应 op，按工具说明传命名参数，路径用绝对路径，开关按授权传布尔值。仅当宿主没有工具入口且允许执行时才使用插件内的 CLI。不要绕过宿主限制或在工具报错后重复操作。

以本文件上两级为 D。你负责探索、业务判断、操作选择和断言。先确认目标站点、环境、测试数据和授权范围。只读演示可直接使用已有截图。有提交副作用时先确认能安全重放，无法确定时只记录证据，禁止重放。不要保存密码、令牌或个人数据。

1. 浏览器内用 Playwright 探索。查看当前可访问性快照，操作后重读页面。暂时性元素编号仅用于本轮探索。定位优先使用唯一角色与精确可访问名称，歧义先解决。不要在网页中注入第二个演示指针。
2. 参照 examples/stock.case.json 写 case，指定 url 或同目录单文件 fixture。逐步填写 op、role、name、say，必要时给短 label、note、seconds。fill 提供 value，click 记录点击前画面，show 仅展示，expect 用 text 指定唯一可见回执的完整原文。至少用一个 expect 收尾。设计对照场景，断言页面实际变化，不把点击本身等同于结果。
3. 插件已包含 Playwright Core，需要本机安装 Chrome。运行 "$D/dex" web case.json output/run-01，需要看到浏览器时加 --headed。浏览器使用全新临时上下文。登录或权限阻塞时停下，不擅自复制个人浏览器资料。不要将不可信脚本当作 HTML 样例执行。
4. 检查 events.json 和 web*.png，确认目标、页面和回执。保存 case.json 和相关 fixture，只有安全可重复的 case 才用新目录复跑。变更页面后重新探索，不回退到盲点坐标。真实跨应用部分另按 dex-explain 录制。
5. 用 lesson.json 作为魔法画板脚本的起点，依据截图调整圈选和指针，补充逻辑图与旁白。按 dex-produce 录制和合并。交付时说明 Playwright 实际执行的步骤、断言，以及讲解片中哪些是截图回放。
