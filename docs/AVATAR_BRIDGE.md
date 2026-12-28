# Avatar Bridge

## 桌面 Harness V1 与语音

公开查询的 `chat.response` 包含 `conversationId`、`turnId`、`foreground`、`channel` 及角色表情和动作。后台回复只归入所属会话。Godot 对单项文字批准附上已展示的票据，多项待办需指定序号。`session.new` 可携带 `requestId`，`session.switched` 回送同一标识。`agent.tool.outcome` 区分待授权、取消、失败及结果未知，活动卡由诊断开关控制。

- `permission.pending` 按 `conversationId` 发布有序 `actions`。`chat.message.confirmation` 绑定已展示的 `action_id`、`revision`、`args_hash`，授权在派发前复核。兼容客户端的文字确认绑定当时展示的票据。
- 手动录音用 `captureId` 与 `conversationId` 关联 `voice.start`、`voice.stop`、`voice.cancel`、状态、识别与提示；切会话或取消使旧录音失效。成功转写回填输入框。常驻模式先播放唤醒应答，采集准备就绪才发 `wake.triggered`，有后续有效转写才进入聊天。
- `read_tool_result` 在本任务内续取已获准的结果，`recall_memory` 检索当前可见事实。三个 `effort` 档沿用相同权限，步数预算为 3/6/9，工具调用预算为 6/12/18。
- 普通播报和已缓存的告别均走 `TianyiSpeech` 总线。`ANIME_AGENT_SPEECH_GAIN_DB` 仅作用于角色声音。播放结果沿用既有 `speech.finished`、`speech.failed` 及 `playbackId`。

Godot 角色运行时通过本地 WebSocket 连接 Agent Core，默认地址是 `ws://127.0.0.1:8765/ws`，可用进程环境变量 `AGENT_CORE_WS_URL` 覆盖；`start-mvp.ps1` 会根据 `.env` 中的 `AGENT_CORE_PORT` 自动设置该地址。连接断开后每 2 秒自动重试，不依赖 React/Tauri 窗口。

## 连接握手

Avatar 连接后发送：

```json
{"type":"client.hello","role":"avatar"}
```

Core 返回 `core.status` 和 `client.ready`。

## Agent 状态

Codex 思考动作第一版：Godot收到从其他状态进入 `thinking` 时，空闲且未录音则播放本地 `think` 一次；重复状态不重启，`speaking`/`working`/`idle` 立即生效而身体完整收势，不阻塞回复。互动菜单直接调用本地 `avatar.think`；它**未加入 Core 的外部命令白名单**，不应假设通过远程 `avatar.command` 可调用。录音倾听和显式手动动作可抢占，完整结束后恢复待机；见 `apps/avatar-runtime/mocap/thinking/README.md`。

Core 只向 `avatar` 和 `ui` 角色发送状态事件：

```json
{"type":"agent.state","state":"thinking"}
```

当前支持 `idle`、`thinking`、`speaking`、`working`、`error`。Godot 目前只做轻量映射：思考/工作使用轻表情，说话时按声音走口型（见下文“口型与说话时的神态”），空闲恢复自然，错误显示困惑表情。

## Agent 工具事件

`ANIME_AGENT_TOOLS` 开启时（默认开启），Core 在聊天回合内以工具调用循环驱动 Provider；每次只读工具执行完毕后向 `avatar` 与 `ui` 广播：

```json
{"type":"agent.tool","tool":"get_time","ok":true,"summary":"{\"ok\": true}","request_id":"..."}
```

`ok=false` 表示工具执行失败，失败结果同样已回填给模型。Godot 将该事件显示在聊天状态行（“已使用工具：…”）。`ANIME_AGENT_TOOLS=0` 可整体停用；端点拒绝 tools 参数（HTTP 400/404/422）时 Core 自动降级为无工具直答并记录 `agent.tools.unsupported` 事件。

工具集包括只读六件套 `get_time`、`read_file`、`list_dir`、`screenshot`、`active_window`、`clipboard_read`，以及 `write_file`、`run_command`、`look_at_screen` 和 MCP 工具 `mcp__<server>__<tool>`。路径工具按 `ANIME_AGENT_TOOLS_ROOTS` 白名单校验。每项任务共享所选 `effort` 档位的轮数和调用预算，具体数值见本页开头。路径根目录以系统路径分隔符分隔。默认单工具超时 15 秒，命令 30 秒，屏幕视觉往返 90 秒。

## 权限与确认（allow/ask/deny）

所有工具调用经 `agent_core/permissions.py` 三档引擎裁决，每次决策落 `permission.decision` 审计事件（events 表，含 rule_id 归因）：

- **allow**：只读六件套等预放行能力直接执行。
- **ask**：`write_file`、`run_command`、`look_at_screen` 与全部 MCP 工具。Core 挂起执行，先以普通回复向用户说明将做什么，等用户在同一会话内用文字确认；确认后执行（写入为原子写）并以角色化口吻汇报结果；拒绝或超时（600 秒）即丢弃；一次性授权防止确认后重复执行。
- **deny**：写白名单外路径、命令白名单外命令、path-safety 违规直接拒绝并回填原因。

`write_file` 受独立写白名单 `ANIME_AGENT_WRITE_ROOTS` 约束（原子写：临时文件 + os.replace，256KB 上限，append 自动补换行）；`run_command` 受 `ANIME_AGENT_ALLOWED_COMMANDS` 命令白名单约束且拒绝 shell 管道/元字符。工作解说：每类新工具首次调用前经 `avatar.speak` 播报一句进行时解说（`ANIME_AGENT_TTS=0` 时跳过）。

## 主动问候（D 期·部分）

Avatar 连接后，Core 可通过 `chat.response` 和 `avatar.speak` 发送启动问候，受 `ANIME_AGENT_QUIET_START`、`ANIME_AGENT_QUIET_END`、`ANIME_AGENT_PROACTIVE_COOLDOWN` 约束。启动后她只在三种时候自己开口：离开至少 `ANIME_AGENT_AWAY_SECONDS`（默认 1800 秒）后回来、连续使用约 100 分钟、当天有记下的约定。两次之间至少隔 `ANIME_AGENT_MOMENT_COOLDOWN`（默认 2700 秒），一天最多四次，没有合适的话就不出声。`ANIME_AGENT_IDLE_THRESHOLD=0` 或设置窗口“陪伴”里的开关都能关掉。播放前复查免打扰和会话状态，决策写入事件表。

## 触摸、记忆与陪伴设置

Avatar 自己先做表情，再告知 Core；Core 空闲且已有配好音的短句时才接话：

```json
{"type":"avatar.interaction","event":"avatar.touched","payload":{"zone":"head"}}
```

`zone` 为 `head`（在头上来回抚摸）或 `poke`（轻点脸）。

| 发送 | 收到 |
| --- | --- |
| `memory.list.request` | `memory.list.response`，`memories` 每项含 `id`、`text`、`kind`（`fact`/`event`/`promise`）、`dueOn`、`past`、`savedOn` |
| `memory.edit`（`id`、`text`）、`memory.delete`（`id`） | 同上；没有改成时附 `problem` |
| `companion.settings.request`、`companion.settings.set`（`proactive`: `on`/`off`） | `companion.settings` |

记忆变化时 Core 也会主动推送 `memory.list.response`。`avatar.command` 新增 `avatar.shy`。带 `diagnostic: true` 的 `core.error` 只供记录，界面不显示，因为她已经用自己的话说明了。带 `Origin` 的 WebSocket 连接只接受本机页面。

## 角色点击与菜单

角色点击后，Avatar 可以发送：

```json
{
  "type":"avatar.interaction",
  "event":"avatar.clicked",
  "payload":{"x":240,"y":360}
}
```

Core 会把它定向路由为 `ui.menu.toggle`。角色内置菜单目前直接由 Godot 承载；未来 Tauri UI 注册为 `ui` 角色后可接管该事件。Core 不会把完整聊天内容广播给不需要的客户端。

## 会话与历史

聊天以会话为单位持久化（SQLite `sessions` 表，`messages.conversation_id` 关联）。Core 不维护进程内对话状态，每条消息按会话即时落库，上下文按会话从库中取最近 20 条。

新建会话：Avatar 发送 `session.new`，Core 建库并广播：

```json
{"type":"session.new"}
{"type":"session.switched","conversationId":2,"title":"新对话"}
```

“新对话”收到首条用户消息时，Core 自动用前 12 个字改名作为即时标题；LLM 回复到达后，模型按提示词在输出 JSON 的 `session_title` 字段给出 4-12 字标题（概括用户的第一个问题），未提供时回退为用户文本前 12 字。标题更新广播：\n\n```json
{"type":"session.title","conversationId":1,"title":"天气与问候"}
```

请求会话列表：Avatar 发送 `session.list.request`，Core 单播返回（按最近活跃倒序）：

```json
{"type":"session.list.request"}
{"type":"session.list.response","sessions":[{"conversationId":1,"title":"初始会话","updatedAt":"2026-08-30 02:10:00.000"}]}
```

请求某个会话的历史：Avatar 发送 `chat.history.request`（`conversationId` 缺省取最近活跃会话），Core 单播返回最近 50 条：

Codex 2026-09-11 启动兼容修正：新数据库没有历史会话时返回 `conversationId:-1, messages:[]`，不用会导致 Godot `int(null)` 错误的空值。`GET /health/live` 是不探测 TTS/LLM 的进程存活接口，返回 `status/service/pid/roles`；原 `/health` 保留为依赖详情接口，不再用于新版本进程生死判定。

```json
{"type":"chat.history.request","conversationId":1}
{"type":"chat.history.response","conversationId":1,"messages":[{"role":"user","text":"你好","createdAt":"2026-08-30 02:10:00"}]}
```

`chat.message` 可携带可选 `conversationId` 指定落库会话，缺省落最近活跃会话；`chat.response` 原样携带 `conversationId`。客户端切换会话时自行清空气泡并按需拉取历史。

`chat.message` 可携带 `effort`（`chill`、`standard`、`deep`），缺省或未知值按 `deep` 处理。三档使用同一工具注册表和 MCP，权限决策仍写入 `permission.decision`。初次建立任务预算后，续办和确认共享剩余轮数及调用次数。每次选择写入 `chat.effort`。

删除会话：Avatar 单击删除并确认后发送 `session.delete`；Core 级联删除该会话的消息与记录并广播 `session.deleted`，随后广播最近活跃会话的 `session.switched`（最后一条会话删除后自动补建新会话）：\n\n```json
{"type":"session.delete","conversationId":2}
{"type":"session.deleted","conversationId":2}
{"type":"session.switched","conversationId":3,"title":"新对话"}
```

## Avatar 命令

任何已连接的本地客户端都可以向 Core 发送：

```json
{
  "type":"avatar.command",
  "event":"avatar.wave",
  "payload":{}
}
```

Core 验证命令白名单后定向发送给 Avatar。支持的命令由 `AVATAR_EVENTS` 和 Godot 的 `handle_agent_event()` 共同定义。

## TTS 语音输出与打断（E 期）

TTS 由独立 sidecar 承载（GPT-SoVITS v2Pro 天依声线，运行于 tianyi-tts 工作区自己的 venv），Core 通过 HTTP 调用并广播音频文件路径给 Godot 播放。`ANIME_AGENT_TTS=0` 保留文字路径；启用时，瞬态合成故障在有界恢复期内重试尚未播放的片段，不以估时结束冒充语音成功。

### Core → avatar/ui：`avatar.speak`

聊天回复产生后，Core 合成语音并广播：

```json
{"type":"avatar.speak","utteranceId":"utt-1a2b3c4d5e6f","playbackId":"unique-part-attempt","text":"如果需要我帮忙，就喊我的名字吧。","audioPath":"D:/.../spool/utt_1735689600000.wav","durationMs":4820,"sampleRate":32000,"requestId":"m1","partIndex":0,"partCount":1}
```

长回复分片流水线合成：短句连成一口气（每片最多约 48 字，第一片约 26 字以便尽快开口），换行必定另起一片，只有标点的片段不合成。Core 每当前一分片确认播放结束才下发下一分片，全部分片共用 `utteranceId`；`partIndex` 从0计数，`partCount` 为总数。每次生成的片段具有独立 `playbackId`。回执丢失时补发同一个ID，Godot保留最近64个结果并重发回执，不重复播放；明确加载失败才重新合成并使用新ID。收到 `avatar.speech.stop` 则停止当前播放和后续分片。

Codex 2026-10-03：Core/Godot必须配套更新。旧的id-only回执在网络边界不再算作成功；Godot仍可播放旧Core的消息，但混用版本不具备本闭环保证。新场景通过Core `_speak_reply` 的统一入口接入，不能自己发一条 `avatar.speak` 后以估时判断成功。

### 口型与说话时的神态

- 语音服务在每个 `<名称>.wav` 旁写一份 `<名称>.mouth.json`，内容是按时间排列的嘴形（元音、闭唇、停顿）。`avatar.speak` 消息不变，Godot 按 `audioPath` 自己去读。文件缺失、损坏或与文字对不上时，退回按音量张嘴。Core 复制告别语和常用短句时，会连同这份文件一起复制、一起清理。
- 嘴张多大由实际播放位置的音量决定，嘴形由时间表决定，所以停顿时一定闭嘴。
- Core 向语音服务 `POST /synthesize` 时可带 `mood`：`bright`（开心、惊喜）、`soft`（难过、害羞）、`asking`（平常或开心时的问句，按每一段话判断）、`lively`（提前录好的招呼和应答）或 `plain`（平常语气：生气时，以及深夜、思考、劝休息的短句）；其余平常说话不带。带 `mood` 时返回里可能有 `clarity`（咬字）和 `liveliness`（句尾有多活泼），只用来在同一句的几遍录音里挑一遍。不认识的值按平常处理，旧版语音服务会忽略它。
- Godot 从 `chat.response` 的情绪和正在念的那句话决定眉眼与嘴角，句子停顿处轻点头或眨眼。正在播放惊讶、生气、流泪等完整表情时不叠加。

### 退出阶段的语音与动画共同完成（Codex，2026-09-13）

Avatar 关闭窗口时发送 `{"type":"avatar.interaction","event":"exiting","requestId":"exit-<本次唯一ID>"}`。Core 保留 zcode 的预合成缓存优先策略，在返回的 `avatar.speak.requestId` 中原样带回该ID，分片字段遵循上文既有契约。缓存文件已失效则重新合成；TTS禁用、合成失败或取消时，向Avatar发送 `{"type":"avatar.farewell.status","requestId":"exit-<本次唯一ID>","state":"unavailable"}`，只结束对应的语音等待。

关闭阶段只接收本次ID、顺序和总数合法的告别分片，丢弃迟到普通语音、重复或乱序分片；正常情况下4.1秒批准动画和最后一段告别语音均完成才退出。缺音频、失败或中断可降级为播完动作；原8秒事件循环截止时间仍会终止过长或卡住的告别，不承诺超过8秒的语音完整播毕。新Core仍接收不带ID的旧Avatar请求；新版共同完成门禁要求Core与Avatar一起更新，不能将混合旧版本视为完整验收。

Codex 2026-10-03告别缓存：Core校验PCM WAV后原子复制到自身数据目录的 `speech-cache/farewell`，不再依赖sidecar的15分钟spool。每条就绪发送 `avatar.farewell.cache`（text/audioPath/durationMs/sampleRate）；Godot提前解码持有资源。关窗优先本地播放并在退出请求带 `speechLocal:true`，Core只打断普通播报，不再重复合成。此路径即使Core暂离线或文件随后消失也能播。未取得有效预载时仍走Core的确认式告别播放；刚冷启动即退出且尚未生成任何音频不保证有告别声音。缓存只放批准的固定台词，不存聊天内容，不修改声线。

### Core → avatar/ui：`avatar.speech.stop`

用户开始说话（`voice.start`）、唤醒词确认、或新消息顶替旧播报时，Core 中断当前播报：

```json
{"type":"avatar.speech.stop","utteranceId":"utt-1a2b3c4d5e6f","reason":"voice"}
```

`reason` 取值：`voice`（用户开始语音输入）、`wake`（唤醒词确认触发新会话）、`superseded`（新一轮回复顶替旧播报）。Godot 停止播放并回报 `speech.finished`（`interrupted=true`）。

### avatar → Core：`speech.finished`

音频播完或被打断后，Godot 回报：

```json
{"type":"speech.finished","utteranceId":"utt-1a2b3c4d5e6f","playbackId":"unique-part-attempt","partIndex":0,"interrupted":false}
```

Core仅接受avatar角色、匹配utteranceId与playbackId的回执。正常完成才记 `speech.completed` 并允许主动提醒进入冷却；`interrupted:true` 属于取消，不是成功。未知或过期回执忽略。加载失败发送 `speech.failed`（同样的ID字段，error=`audio-load-failed`）。每次派发等待 `durationMs + 5s`，最多3次派发；缺回执时补送同一ID，明确失败才换新音频。用尽重试则停止该播报、保留文字并报告故障，绝不把超时记为播放完成。此回执证明播放器完成，不能证明用户硬件未静音或人耳实际听见。

## 验证

先启动 Agent Core，然后在仓库根目录执行；脚本会自行创建临时的 `avatar` 与 `ui` WebSocket 角色，因此真实 Avatar Runtime 可以不启动：

```powershell
.\services\agent-core\.venv\Scripts\python.exe .\scripts\verify-avatar-bridge.py
```

通过时会输出 `"bridge": "ok"`，并确认状态路由、菜单事件、聊天响应和 `avatar.wave` 命令。该脚本会触发一次聊天请求；若当前 Core 配置了真实 Provider，就会产生真实 API 调用，纯本地验证请先显式使用 Mock。
