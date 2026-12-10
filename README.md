# 情感陪伴机器人demo

随伴是一个鸿蒙原生情感陪伴 App。可以创建不同的伙伴，用文字或语音转写聊天，随手留下文字和照片，再从本地随记里找回旧片段。当前演示版本为 `0.2.5`。

## 像素宠物

点陪伴页顶部头像或侧栏的「更换头像」，预览橘猫、垂耳兔、柴犬、小青蛙、熊猫和企鹅。点「用这个头像」后，当前伙伴的聊天、侧栏和关怀卡会同步更新。创建与编辑伙伴时也可以直接选头像。形象随伙伴保存在本机，不影响名字、说话风格和聊天记录。旧版小禾默认使用橘猫，其他伙伴默认使用垂耳兔。所有图像均可离线使用。

## 整体架构

应用由一个鸿蒙 `entry` 模块组成。`EntryAbility` 加载 ArkUI 页面 `Index.ets`，页面持有导航、表单和交互状态，将显示与操作交给独立的界面组件。应用层负责组装对话请求和协调记忆、存储、服务接口。聊天、转写和朗读分别直连用户配置的服务。

```mermaid
flowchart LR
    subgraph Device[鸿蒙手机]
        Entry[EntryAbility] --> UI[pages / ui]
        UI --> App[application · 对话流程与服务装配]
        App --> Store[infrastructure/storage]
        Store --> Files[(应用私有目录)]
        Store --> Keys[鸿蒙关键资产服务]
        App --> Memory[memory · 摘录 / 混合召回 / 关系图谱 / 滚动摘要]
        App --> Prompt[prompt · 陪伴对话提示词]
        App --> Provider[infrastructure/providers]
    end
    Provider --> Chat[对话模型 API]
    Provider --> Embeddings[语义向量 API · 可选]
    Provider --> ASR[语音转文字 API]
    Provider --> TTS[朗读 API]
    Provider --> Search[360 搜索 / 百度搜索 / 央视网 / 博查 / Tavily]
```

| 代码 | 职责 |
| --- | --- |
| [`pages/Index.ets`](entry/src/main/ets/pages/Index.ets) 与 [`ui/`](entry/src/main/ets/ui) | 页面状态，以及只接收数据和回调的陪伴、随记、回忆、共同回忆与伙伴侧栏组件 |
| [`application/`](entry/src/main/ets/application) | `CompanionServices` 创建并连接实际服务，`ConversationService` 负责消息保存、上下文组装和回复流程 |
| [`memory/`](entry/src/main/ets/memory) | 通过 `MemorySource` 读取领域数据，融合全文检索、向量及关系线索，管理早期摘录和滚动摘要，提供回忆推荐与共同回忆 |
| [`prompt/`](entry/src/main/ets/prompt) | `CompanionPromptComposer` 将陪伴规则、伙伴风格和本轮资料组合成系统提示词。可独立测试 |
| [`models/`](entry/src/main/ets/models) | 伙伴、会话、随记、记忆与接口配置的共享类型 |
| [`infrastructure/storage/`](entry/src/main/ets/infrastructure/storage) | 分别读写对话、随记、长期记忆和服务配置，负责原子写入和关键资产存储 |
| [`infrastructure/providers/`](entry/src/main/ets/infrastructure/providers) 与 [`infrastructure/media/`](entry/src/main/ets/infrastructure/media) | 聊天接口、录音转写、朗读播放、系统相册选择和照片压缩 |

`ConversationService` 用接口接收对话数据、待引用的随记、长期记忆写入器和聊天网关。界面组件不组装模型请求，记忆模块不读取鸿蒙文件或发起网络请求。可以用测试数据源和测试网关单独验证这两层。

## 记忆架构

### 手机上的原始记录

| 数据 | 保存位置与写入规则 |
| --- | --- |
| 伙伴与对话 | `Library/conversation.v1.json`。伙伴各自拥有独立会话。用户消息先写入本地，收到模型回复后再保存回复。消息可保存所引用的随记 ID 或已发送的共同回忆、关怀卡片快照。 |
| 随记 | `Library/Journals/YYYY/MM/YYYY-MM-DD.md`。点 `＋` 时自动记录时间，同一天可保存多条。照片复制到同月的 `attachment/`，随记只保存相对路径。录音转写后保存用户确认的文字。 |
| 手动长期记忆 | `Library/Memory/YYYY-MM.jsonl`。点击「记住」或用「记住：」开头发送消息时写入，保留稳定 ID、来源消息、来源会话和时间。 |
| 派生记忆 | `Library/embeddings.v1.json` 存放最多 80 条可重建的语义向量。`Library/ConversationSummaries/<会话 ID>.v1.json` 存放该会话的摘要和处理游标。图谱由本机候选原句建立。旧版本的数据无需迁移即可使用。 |
| 服务配置 | `providers.v1.json` 保存地址、模型、音色等设置。API Key 存入鸿蒙关键资产服务，关闭同步。 |
| 关怀偏好与频率 | `Library/care.v1.json` 保存开关、频率、每日计数、话题标识、跟进和冷却状态、拒绝次数与用户修改的搜索词。这里不保存搜索结果、网页摘录或摘要。 |

触发检索时，手机从原始记录中计算候选。保存随记后，其正文可以成为聊天记忆的来源，无需另建长期记忆条目。

### 聊天怎么取用记忆

1. **最近对话**保留当前会话最多 18 条原始消息，尽量从完整用户轮次切入。
2. **本会话早期摘录**从窗口以前的用户原话中选最多 5 条，优先保留相关内容和明确要求记住的内容。每条最多 132 字符，摘录在本机生成。
3. **跨会话召回**对当前伙伴的其他会话、共享的手动记忆和随记正文做本机 BM25 和词项向量匹配。启用语义服务时加入模型向量，通过倒数排名融合，再按原始来源去重和做多样性重排。最多选 5 条，缺少相关结果时可以为空。重排在手机上计算。
4. **关系图谱**从「我朋友叫阿宁」「阿宁在松石工作室工作」等明确原句建立关系，带着来源查一跳及有限两跳。相关关系可提升原文排序，或在还有空位时补充一条原句；问句、假设及传闻不建边。关系提取依赖目前支持的明确表达。
5. **模型滚动摘要**在设置开启后，成功聊天时会把滑出最近窗口、游标之后的用户原话分批交给同一个对话模型归纳。下一轮可以使用已保存的旧摘要和相关原话摘录。生成失败时沿用已保存的快照和本机摘录。近期原消息始终保留。

用户主动发送「聊聊这段」「共同回忆」或关怀引用时，该轮使用近期对话和明确引用，跳过早期摘录、滚动摘要和自动召回，也不触发额外的向量或摘要请求。

### 伙伴怎么使用这些资料

系统提示词规定陪伴方式、能力和安全边界。自定义伙伴设定只调整称呼、语气和表达。用户当轮明确纠正的信息优先于旧资料。聊到照片时，伙伴根据当轮可见内容和随记配文回应，避免猜测人物、地点或共同经历。

本轮主动发送的随记和共同回忆有各自的回应规则。之前发过的引用仍作为对话背景，后续可以接着聊。App 为每次对话构建提示词，手机上的原始记录和检索规则沿用同一套存储与记忆模块。

### 回忆页怎么推荐

- **换一个**从本地随记中加权随机抽取，参考当前伙伴的近期聊天、手动记忆和近期随记。相关条目更容易出现，纯照片也能入选。近期已展示的条目会暂时避开。
- **共同回忆**把最近六个自然周的随记按月和周整理为摘录，照片只统计张数。可以先在回忆页预览，再选择「带进对话」。
- **聊聊这段**把随记放进聊天草稿，用户点击发送后才提交原文。支持图片的模型还会收到所选照片的 JPEG 缩图，最长边为 1024 像素，最大为 512 KiB。后续对话可沿用引用的日期、配文和已有回复，图片只在发送或重试对应引用时附带。

### 主动关怀

主动关怀默认开启，只在前台陪伴页显示。没有合适的内容时不占位置，不发系统通知、不安排后台任务。事件跟进、去年或上月今天的随记、久未互动问候都由本机记录生成，无需配置 API。每天最多展示两张本机关怀卡，默认超过 24 小时未聊天才问候。

外部内容默认关闭。开启并配置服务后，近 14 天内至少三条随记或手动记忆重复提到支持的兴趣词，才可能收到兴趣卡。事件跟进、周年和问候优先。点击「为什么看到这条」可核对来源，在「设置 → 关怀 → 话题管理」中可以停用或恢复话题。删除后，仍存在的记录可能让话题再次被识别。

### 数据出手机的时机

随记浏览、回忆推荐和共同回忆预览均在设备上完成。对话提交本轮组装的上下文，转写提交本次录音，朗读提交点选的回复文字。临时录音在处理完成或取消后清理。当前版本以应用私有目录为记忆存储端，跨设备同步未接入。

- **语义向量与摘要**默认关闭。开启语义向量后，普通聊天会向你配置的兼容 `/embeddings` 服务发送本轮问题和最多 8 条待索引的候选文字。每条最多取 480 字符，向量留在手机上并可逐步复用。开启滚动摘要后，较早的用户原话和已有摘要会发给对话模型，结果只写本机。两项都可独立关闭。
- **搜索**。「先问再搜」在点「搜一下」后发送卡片上显示的词，可事先修改或拒绝。确认启用「自动搜索」后，前台出现合适话题时可直接联网。搜索服务收到查询词和检索参数，应用不会另附随记原文、照片或聊天记录。用户自己输入的搜索词也会发送，请勿填写个人信息。
- **整理**。搜索成功后，应用把搜索词和最多五条结果的标题、摘录、日期及编号发给对话服务整理。可点击的链接来自搜索结果，由客户端按模型引用的编号选取。打开原文会通过系统浏览器访问来源网站。
- **引用**。收起卡片不会新增随记或搜索历史。点「聊聊这段」只添加草稿引用，主动发送后才把快照随聊天消息保存并发给对话服务。外部内容快照包含摘要和引用来源，后续聊天可能再次使用。周年卡引用原随记，沿用随记的照片发送规则。

## 服务配置

打开陪伴页右上角「···」进入设置。外部内容需要同时配置搜索与对话服务。

| 服务 | 配置方式 |
| --- | --- |
| 对话 | 默认使用 DeepSeek `https://api.deepseek.com` 和 `deepseek-flash`。填入自己的 Key 后可先测试连接。也支持兼容 `/chat/completions` 的服务。 |
| 语音转文字 | 配置兼容 `/audio/transcriptions` 的地址、模型和凭据。App 录制 M4A 并发送给该服务，识别结果可以编辑。 |
| 朗读 | 豆包语音默认使用 `seed-tts-2.0` 和 Vivi 2.0，可在设置中试听。也支持兼容 `/audio/speech` 的服务。[豆包语音接口](https://docs.volcengine.com/docs/doubao-voice/unidirectional-streaming-text-to-speech-http?lang=zh) |
| 关怀 | 「关怀」中选择搜索服务并测试，选择「先问再搜」或确认「自动搜索」后保存。 |
| 记忆 | 「设置 → 记忆」可开启滚动摘要，复用已有对话 API。需要语义检索时，另填向量服务的地址、模型和凭据，测试后保存。仅使用本机检索时无需另配模型。 |

### 深度思考

在「设置 → 对话」开启深度思考，选择低、高或最高后保存。首次开启默认选高，关闭后保留上次选择。旧配置保持关闭。该项仅对官方 DeepSeek Flash 与 V4 Pro 显示，应用于后续聊天、沟通练习及关怀摘要。更高强度可能增加等待时间和费用。只显示并保存最终回答。[DeepSeek 思考模式说明](https://api-docs.deepseek.com/zh-cn/guides/thinking_mode/)

### 使用真实搜索服务

先在「对话」页配置并测试可用模型。只想体验真实搜索时，可选「360 搜索」或「央视网」，无需申请搜索密钥。已有配置保持不变，未选过服务时默认使用 360 搜索。只有手动切换并保存才会更换服务，失败后不会自动把查询发给其他服务。「测试搜索」会实际搜索“露营”。例如，三条不同的近期随记各提到一次“露营”，且没有更高优先级的卡片时，可在陪伴页核对搜索词、搜索并打开原文。

| 服务 | 默认 API 地址 | 使用条件 |
| --- | --- | --- |
| [360 搜索](https://www.so.com/) | 固定 HTTPS 公开网页搜索 | 免搜索密钥。提取搜索结果中的原始网址、标题和摘要。页面变更或访问限制可能使结果暂时不可用。 |
| [百度搜索](https://cloud.baidu.com/doc/qianfan-api/s/Jmwbl4qxs) | https://qianfan.baidubce.com/v2/ai_search/web_search | 需要百度智能云千帆 API Key，额度和计费以控制台为准。 |
| [博查](https://docs.bocha.cn/api/web-search) | `https://api.bocha.cn/v1/web-search` | 填写博查开放平台的 API Key。 |
| [Tavily](https://docs.tavily.com/documentation/api-reference/endpoint/search) | `https://api.tavily.com/search` | 填写 Tavily API Key。 |
| [央视网](https://search.cctv.com/) | 固定 HTTPS 公开网页搜索 | 免搜索密钥，直接检索央视网的标题、摘录、原文链接和发布日期。页面结构变更可能导致搜索暂时不可用。 |

关怀搜索每日上限默认两次，可调为一至五次。同一话题成功搜索后冷却七天。搜索服务和对话服务分别按各自条款计费，免搜索密钥不代表摘要免费。测试连接也会实际请求服务，摘要格式不合规时会自动重试一次。应用内次数限制无法撤回服务商已收到的请求。

## 构建与测试

使用 Windows、PowerShell 7 和 DevEco Studio。工程目标与兼容版本是 HarmonyOS API 20。将 `DEVECO_HOME` 指向本机 DevEco Studio 安装目录，从仓库根目录运行以下命令。`-Stage` 应指向独立的 ASCII 路径，脚本镜像工程源码目录，并保留该目录已有的本机签名配置。

```powershell
pwsh -File tools/build.ps1 -Stage C:/ohos-build/HarmonyCompanion
```

输出在 `artifacts/`。已配置调试签名时生成 `suiban-debug.hap`，否则生成 `suiban-debug-unsigned.hap`。真机安装需要匹配设备的调试签名。项目仓库包含源码与测试工具，签名材料和构建产物留在本机。

```powershell
$tests = @(Get-ChildItem tools -Filter 'test_*.cjs' | ForEach-Object FullName)
node --test @tests
```

设置 `$env:SUIBAN_LIVE_SEARCH="1"` 后再运行上述测试，会额外直连 360 搜索和央视网搜索“露营”并访问央视网首条原文，不使用密钥、私人记录或对话模型。关怀的事件识别和兴趣词表在本机运行，未覆盖的表达可能无法触发。

记忆和提示词测试使用 DevEco Studio 随附的 TypeScript。测试验证本轮引用、历史资料和照片如何进入实际对话请求。`tools/mock_provider.py` 提供本地对话、转写和朗读模拟接口，`tools/device_ui.py` 用于真机验收。

## 白守上游与许可

随伴参考白守 `931a6e8` 的本地记录格式、上下文窗口与压缩快照、混合检索和关系邻接。鸿蒙 Demo 以本机原始记录为依据，使用轻量规则抽取关系，并通过与供应商分离的向量接口接入语义检索。[上游提交](https://github.com/foxletters-hq/BaiShou/commit/931a6e8c9269be5dec380413f70b9310ed9b2d23) · [上下文窗口](https://github.com/foxletters-hq/BaiShou/blob/931a6e8c9269be5dec380413f70b9310ed9b2d23/packages/ai/src/agent/context-window.builder.ts) · [混合召回](https://github.com/foxletters-hq/BaiShou/blob/931a6e8c9269be5dec380413f70b9310ed9b2d23/packages/ai/src/rag/hybrid-search.ts) · [关系召回](https://github.com/foxletters-hq/BaiShou/blob/931a6e8c9269be5dec380413f70b9310ed9b2d23/packages/core/src/graph/graph-rag.service.ts) · [共同回忆](https://github.com/foxletters-hq/BaiShou/blob/931a6e8c9269be5dec380413f70b9310ed9b2d23/packages/core/src/summary/summary-context.ts)

源码采用 [AGPL-3.0-or-later](LICENSE)。白守的官方美术、角色与商标由上游另行授权。[上游版权声明](https://github.com/foxletters-hq/BaiShou/blob/931a6e8c9269be5dec380413f70b9310ed9b2d23/legal/COPYRIGHT) · [许可说明](https://github.com/foxletters-hq/BaiShou/blob/931a6e8c9269be5dec380413f70b9310ed9b2d23/legal/LICENSE-STRATEGY.md) · [素材许可](https://github.com/foxletters-hq/BaiShou/blob/931a6e8c9269be5dec380413f70b9310ed9b2d23/legal/LICENSE-ASSETS.md) · [商标说明](https://github.com/foxletters-hq/BaiShou/blob/931a6e8c9269be5dec380413f70b9310ed9b2d23/legal/TRADEMARK.md)
