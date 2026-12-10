# 情感陪伴机器人demo

随伴是一个鸿蒙原生情感陪伴 App。可以创建不同的伙伴，用文字或语音转写聊天，随手留下文字和照片，再从本地随记里找回旧片段。当前演示版本为 `0.2.2`。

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
        App --> Memory[memory · 摘录 / 召回 / 推荐]
        App --> Provider[infrastructure/providers]
    end
    Provider --> Chat[对话模型 API]
    Provider --> ASR[语音转文字 API]
    Provider --> TTS[朗读 API]
```

| 代码 | 职责 |
| --- | --- |
| [`pages/Index.ets`](entry/src/main/ets/pages/Index.ets) 与 [`ui/`](entry/src/main/ets/ui) | 页面状态，以及只接收数据和回调的陪伴、随记、回忆、共同回忆与伙伴侧栏组件 |
| [`application/`](entry/src/main/ets/application) | `CompanionServices` 创建并连接实际服务，`ConversationService` 负责消息保存、上下文组装和回复流程 |
| [`memory/`](entry/src/main/ets/memory) | 通过 `MemorySource` 读取领域数据，处理早期会话摘录、记忆搜索、回忆推荐和共同回忆 |
| [`models/`](entry/src/main/ets/models) | 伙伴、会话、随记、记忆与接口配置的共享类型 |
| [`infrastructure/storage/`](entry/src/main/ets/infrastructure/storage) | 分别读写对话、随记、长期记忆和服务配置，负责原子写入和关键资产存储 |
| [`infrastructure/providers/`](entry/src/main/ets/infrastructure/providers) 与 [`infrastructure/media/`](entry/src/main/ets/infrastructure/media) | 聊天接口、录音转写、朗读播放、系统相册选择和照片压缩 |

`ConversationService` 用接口接收对话数据、待引用的随记、长期记忆写入器和聊天网关。界面组件不组装模型请求，记忆模块不读取鸿蒙文件或发起网络请求。可以用测试数据源和测试网关单独验证这两层。

## 记忆架构

### 手机上的原始记录

| 数据 | 保存位置与写入规则 |
| --- | --- |
| 伙伴与对话 | `Library/conversation.v1.json`。伙伴各自拥有独立会话。用户消息先写入本地，收到模型回复后再保存回复。消息可保存所引用的随记 ID 或已发送的共同回忆快照。 |
| 随记 | `Library/Journals/YYYY/MM/YYYY-MM-DD.md`。点 `＋` 时自动记录时间，同一天可保存多条。照片复制到同月的 `attachment/`，随记只保存相对路径。录音转写后保存用户确认的文字。 |
| 手动长期记忆 | `Library/Memory/YYYY-MM.jsonl`。点击「记住」或用「记住：」开头发送消息时写入，保留稳定 ID、来源消息、来源会话和时间。 |
| 服务配置 | `providers.v1.json` 保存地址、模型、音色等设置。API Key 存入鸿蒙关键资产服务，关闭同步。 |

触发检索时，手机从原始记录中计算候选。保存随记后，其正文可以成为聊天记忆的来源，无需另建长期记忆条目。

### 聊天怎么取用记忆

1. **最近对话**保留当前会话最多 18 条原始消息，尽量从完整用户轮次切入。
2. **本会话早期摘录**从窗口以前的用户原话中选最多 5 条，优先保留相关内容和明确要求记住的内容。每条最多 132 字符，摘录在本机生成。
3. **跨会话召回**对当前伙伴的其他会话、共享的手动记忆和随记正文做本机 BM25 匹配。按原始来源去重，再用多样性重排过滤近重复。最多选 5 条，每条返回命中附近最多 480 字符。缺少相关结果时，这一层可以为空。

用户主动发送「聊聊这段」或「共同回忆」时，该轮保留近期对话和明确引用，跳过早期摘录与自动召回。当前版本以本地全文检索和原文摘录为主。

### 回忆页怎么推荐

- **换一个**从本地随记中加权随机抽取，参考当前伙伴的近期聊天、手动记忆和近期随记。相关条目更容易出现，纯照片也能入选。近期已展示的条目会暂时避开。
- **共同回忆**把最近六个自然周的随记按月和周整理为摘录，照片只统计张数。可以先在回忆页预览，再选择「带进对话」。
- **聊聊这段**把随记放进聊天草稿，用户点击发送后才提交原文。支持图片的模型还会收到所选照片的 JPEG 缩图，最长边为 1024 像素，最大为 512 KiB。后续对话可沿用引用的日期、配文和已有回复，图片只在发送或重试对应引用时附带。

### 数据出手机的时机

随记浏览、回忆推荐和共同回忆预览均在设备上完成。对话提交本轮组装的上下文，转写提交本次录音，朗读提交点选的回复文字。临时录音在处理完成或取消后清理。当前版本以应用私有目录为记忆存储端，跨设备同步未接入。

## 服务配置

打开陪伴页右上角「···」进入设置。三个服务可独立配置。

| 服务 | 配置方式 |
| --- | --- |
| 对话 | 默认使用 DeepSeek `https://api.deepseek.com` 和 `deepseek-flash`。填入自己的 Key 后可先测试连接。也支持兼容 `/chat/completions` 的服务。 |
| 语音转文字 | 配置兼容 `/audio/transcriptions` 的地址、模型和凭据。App 录制 M4A 并发送给该服务，识别结果可以编辑。 |
| 朗读 | 豆包语音默认使用 `seed-tts-2.0` 和 Vivi 2.0，可在设置中试听。也支持兼容 `/audio/speech` 的服务。[豆包语音接口](https://docs.volcengine.com/docs/doubao-voice/unidirectional-streaming-text-to-speech-http?lang=zh) |

## 构建与测试

使用 Windows、PowerShell 7 和 DevEco Studio。工程目标与兼容版本是 HarmonyOS API 20。将 `DEVECO_HOME` 指向本机 DevEco Studio 安装目录，从仓库根目录运行以下命令。`-Stage` 应指向独立的 ASCII 路径，脚本镜像工程源码目录，并保留该目录已有的本机签名配置。

```powershell
pwsh -File tools/build.ps1 -Stage C:/ohos-build/HarmonyCompanion
```

输出在 `artifacts/`。已配置调试签名时生成 `suiban-debug.hap`，否则生成 `suiban-debug-unsigned.hap`。真机安装需要匹配设备的调试签名。项目仓库包含源码与测试工具，签名材料和构建产物留在本机。

```powershell
node --test tools/test_memory_search.cjs
```

记忆测试使用 DevEco Studio 随附的 TypeScript。`tools/mock_provider.py` 提供本地对话、转写和朗读模拟接口，`tools/device_ui.py` 用于真机验收。

## 白守上游与许可

随伴参考了白守 `931a6e8` 的数据格式、对话上下文分层、检索多样性重排与分期回顾。鸿蒙版保留本机原件，使用应用私有文件、设备端摘录和词项检索实现这些机制。[上游提交](https://github.com/foxletters-hq/BaiShou/commit/931a6e8c9269be5dec380413f70b9310ed9b2d23) · [上下文窗口](https://github.com/foxletters-hq/BaiShou/blob/931a6e8c9269be5dec380413f70b9310ed9b2d23/packages/ai/src/agent/context-window.builder.ts) · [多样性重排](https://github.com/foxletters-hq/BaiShou/blob/931a6e8c9269be5dec380413f70b9310ed9b2d23/packages/ai/src/rag/search-rerank.util.ts) · [共同回忆](https://github.com/foxletters-hq/BaiShou/blob/931a6e8c9269be5dec380413f70b9310ed9b2d23/packages/core/src/summary/summary-context.ts)

源码采用 [AGPL-3.0-or-later](LICENSE)。白守的官方美术、角色与商标由上游另行授权。[上游版权声明](https://github.com/foxletters-hq/BaiShou/blob/931a6e8c9269be5dec380413f70b9310ed9b2d23/legal/COPYRIGHT) · [许可说明](https://github.com/foxletters-hq/BaiShou/blob/931a6e8c9269be5dec380413f70b9310ed9b2d23/legal/LICENSE-STRATEGY.md) · [素材许可](https://github.com/foxletters-hq/BaiShou/blob/931a6e8c9269be5dec380413f70b9310ed9b2d23/legal/LICENSE-ASSETS.md) · [商标说明](https://github.com/foxletters-hq/BaiShou/blob/931a6e8c9269be5dec380413f70b9310ed9b2d23/legal/TRADEMARK.md)
