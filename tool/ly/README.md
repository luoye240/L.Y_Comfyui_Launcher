# L.Y. 工作台外部控制

普通启动不开控制端口。发布包包含本机 Node 与 LY 工具；无需互联网即可在「设置 → 外部 Agent 控制 → 概览 → CLI / MCP 指令」搜索实时帮助，或执行 tools/ly/ly.cmd --help。

## 在工作台设置中开启会话

1. 进入「设置 → 系统与存储 → 外部 Agent 控制」。在「概览」设置本机端口，在「资源权限」核对生成额度、普通生成或风格迭代模式，再启用会话。顶部始终显示会话状态和剩余额度。风格迭代时可暂停，在「概览」查看最佳结果和历轮记录。
2. 在「工作流授权」按名称或 ID 搜索。直接点击右侧「一键授权」即可开放该工作流全部可调参数。单独调整资源权限、参数、快照或参考图后，运行中的会话需点击「保存并应用授权」。顶部显示的是当前生效的额度。「待应用」表示 Agent 仍沿用之前的设置。
3. 在「客户端接入」使用「DeepSeek Harness · 本机 MCP」，在当前 Windows 账户上明确配对。复制 stdio MCP 配置到 DSH 的 MCP 管理器，使用 node.exe 加 ly.mjs、mcp、--paired，不传环境令牌。首次接入可能需初始化 DSH；切换工作台会话不必重新填凭据。详见 [DSH 本机桥](DSH_BRIDGE.md)。
4. 仅在使用兼容模式时，才按下面 PowerShell 的旧方式继承 LY_TOKEN 和 LY_PORT。不要将令牌贴到聊天、配置或命令行。
5. 「停止会话」立即撤销旧令牌并请求取消本会话正在运行的外部任务，不会停止工作台或 ComfyUI。取消不保证底层任务立即结束。重开后需使用新令牌。「活动记录」只在内存保留最近 100 次操作，显示的客户端名称来自请求自报，不能用来验证身份或判断此刻是否在线。

控制页不需要手动重启工作台。首次安装支持此功能的新版需要正常启动一次。工作台重启后默认关闭控制端口。通过脚本启动的会话沿用脚本权限和原终端凭证，可在控制页停止。

## 一键授权本地工作流

连接 ComfyUI，进入「设置 → 系统与存储 → 外部 Agent 控制 → 工作流授权」。点击工作流右侧「一键授权」。当前会话立即生效，尚未开启会话时在启动后生效。无需 AI、预检批准、逐项勾选或额外保存。撤销会阻止后续调用，已提交的任务可能仍会完成。

只授权自己信任的工作流。直接授权允许执行该模板内的自定义节点及内置 LoRA，绑定本次会话、当前服务器和工作流版本。切换服务器或修改模板后重新授权。生成总开关和额度仍有效。图生图仍需明确选择参考图，查询或另加 LoRA 仍受资源权限限制。

Agent 先调用 ly_workflows 检查 desktop_grant、can_generate、can_style 和 reference_slots。仅传需要改动的字段。直接授权的导入模板允许省略 prompt，未提供的正负提示词取本地默认且不会通过任务设置返回。多采样器通过 sampler_overrides 按 sampler_nodes 所列字段传递，不替换节点连线。角色文本通过 role_prompts 传入已声明的 role: 槽位。参数名、类型和范围仍由工作台校验。内置模板需指定提示词及模型。

## 通过脚本一次授权

在新版 Windows-Release 目录打开 PowerShell。工作台已打开时先自行保存并关闭该实例。脚本不会结束进程。以下两种方式任选其一。

```powershell
# 只读，允许查询工作台状态、内置工作流和模型目录
.\tools\ly\Start-Ly.ps1

# 或仅允许使用指定的 LoRA，最多提交 3 个任务
.\tools\ly\Start-Ly.ps1 -Budget 3 -Loras 'ink.safetensors','paper.safetensors'
```

脚本给这次工作台进程传入令牌摘要，在当前终端设置 LY_TOKEN 和 LY_PORT，默认端口 18746。等待工作台连接 ComfyUI 后再查询。不要把令牌写进提示词、命令行参数或项目配置。关闭工作台即结束授权，重开会生成新令牌。只将终端环境传给受信任的客户端。

- `-Loras '*'` 允许全部 LoRA。默认列表为空。支持名称搜索和查询已有指纹，脚本不开放作者资料查询。
- `-Combos '组合ID'` 允许查询指定组合的名字和权重，仅返回其所有启用项都获授权的组合。不会修改组合。
- `-Workflows '工作流ID@版本'` 额外允许指定导入工作流。只授权自己核验过的工作流，其固定节点、模型、内置提示词及输出行为也将被执行。授权参数以分号分隔传递，星号表示全部。
- 每个工作台实例对应一个控制会话。共用令牌的客户端共享额度和本次任务。脚本会话不提供历史、档案、对话、密钥、图片、输出路径和文件读写。外部进程本身的系统权限仍需单独管理。
- 生成复用工作台当前连接的 ComfyUI 服务，提示词会发给该服务。默认额度为零，最大 100，按提交的任务数扣减额度，失败或取消不退还。请确认服务器地址。工作台忙时返回 `busy`，不会插队或中断桌面任务。

## 第六阶段 · 外部 Agent 风格迭代

详见 [操作说明、Agent 提示词及 Harness 用法](STYLE.md)。需要在控制中心明确启用专用会话。该模式允许通过 MCP 或 CLI 取回本轮新图的缩略图。

## CLI

每个命令都输出一行 JSON，可在末尾加 `--json`。以下模型名仅为示例，请用实际查询结果替换。

```powershell
$ly = '.\tools\ly\ly.cmd'
& $ly status
& $ly workflows list
& $ly workflows inspect native-text-to-image
& $ly models list
& $ly lora list --offset 0
& $ly lora search "ink"
& $ly lora info "ink.safetensors"
& $ly lora combinations list
& $ly generate --request-id study-001 --checkpoint base.safetensors --prompt "sky" --lora ink.safetensors:0.7:0.5 --seed 42 --steps 28 --cfg 5
& $ly jobs status JOB_ID
& $ly jobs result JOB_ID
& $ly jobs cancel JOB_ID
& $ly compare JOB_A JOB_B --diff-only
```

- `--lora 名称:模型权重:CLIP权重:节点` 可重复，省略 CLIP 时跟随模型权重。内置工作流省略节点。CLI 使用英文冒号分隔，复杂字符串可直接走 MCP。每页最多 100 个名称。
- 生成默认用 native-text-to-image，需要指定 checkpoint。anima-text-to-image 使用 `--diffusion-model`、`--text-encoder`、`--vae`。支持 `--negative`、`--sampler`、`--scheduler`、`--width` 和 `--height`。尺寸为 64 到 2048 的 16 倍数，步数 1 到 80，CFG 0 到 30。最多 12 个附加 LoRA，权重范围 -3 到 3。
- 对支持的导入纯文生图模板，可通过 sampler_overrides 只修改已开放的采样字段。要分别调两个采样器，应根据 workflows inspect 的实际节点 ID 填写；修改步数时同步检查每段 start_at_step / end_at_step。不能改模型图连线或任务以外数据。
- 超时应原样复用同一 request_id 重试，避免重复生成。CLI 未指定时自动生成并随结果返回。状态包括 running、completed、failed、cancelling、cancelled。结果仅含状态和提交参数，compare 比较两个已完成任务的参数，LoRA 按有序列表比较。关闭工作台后任务索引失效。

## Agent 的 LoRA 与参考图参数

- `lora_mode` / `--lora-mode`：`append`（缺省）在工作流自带 LoRA 后追加本次列表；`replace` 用本次已授权 LoRA 替换自带 LoRA；`disable_embedded` 禁用自带 LoRA，不能再传非空 LoRA 列表。替换和禁用需会话明确授权，不会改写工作流文件。
- `reference_ids` / `--reference-ids`：最多 8 条 JSON 对象映射。键为 `workflows inspect` 列出的图像槽位 ID，值为工作台里由用户授权、本次会话生成的临时 ID。拒绝文件路径、网址、原始图像或 base64。撤权、会话结束后旧 ID 不再生效。
- 参数结构示例（不能直接使用示例 ID）：`{"lora_mode":"replace","reference_ids":{"reference:691:001":"r_a1b2c3"}}`。CLI 分别传 `--lora-mode replace` 和 `--reference-ids` 加 JSON 字符串；终端转义有问题时用 MCP JSON 字段。

## 支持文生图／图生图切换的工作流

`generate` 和 `style step` 可选 `--workflow-mode text|image`；MCP 对应 `workflow_mode`。先用 `workflows inspect` 确认工作流支持模式切换。对于支持该切换的 GPT 工作流，省略时按文生图处理；旧调用照常可用。不要在普通工作流上额外传此字段。图生图用 `image`，并用 `reference_ids` 指定会话已授权的参考图槽位与临时 ID；不会凭本机路径、URL 或任意图片内容直接访问素材。

在模板支持且工作台明确确认发布的情况下，`workflows inspect ID` 的 `workflow_modes` 中可看到相应模式；`adaptation_state: published_and_verified` 表示这份外部执行适配已经发布并通过当前验证。仍然以该模式的 `can_generate` / `can_style` 为准；`blocked_reason` 表示授权或参考图尚未就绪。升级模板、切换服务器或节点定义变化后，请重新查询；不能把旧授权当成当前权限。

审查、发布以及可选的脱敏模型建议只通过工作台界面。后者在明确确认后才把匿名结构送给已配置模型，仅返回预定义的建议分类；不会自动发布、改模板或提交任务。CLI / MCP 继续使用现有 `workflows` / `generate` / `style step` 命令，不会代替用户批准。

## MCP stdio

将以下配置对应的字段填入客户端，路径改成新版包的绝对路径。让 MCP 子进程从运行启动脚本的终端继承 LY_TOKEN、LY_PORT；已打开的其他程序通常不会自动继承新变量。不要把令牌明文放入配置。

```json
{
  "mcpServers": {
    "ly": {
      "command": "E:/path/Windows-Release/tools/nai-agent/node.exe",
      "args": ["E:/path/Windows-Release/tools/ly/ly.mjs", "mcp"]
    }
  }
}
```

Codex 可在 MCP 配置中使用以下字段。DeepSeek Harness 等客户端使用自己的配置格式，命令和参数相同。

```toml
[mcp_servers.ly]
command = "E:/path/Windows-Release/tools/nai-agent/node.exe"
args = ["E:/path/Windows-Release/tools/ly/ly.mjs", "mcp"]
env_vars = ["LY_TOKEN", "LY_PORT"]
```

先调用 ly_status，再调用 ly_workflows、ly_models、ly_loras 或 ly_combinations。ly_generate 需要 request_id，返回 job 后可用 ly_jobs_status、ly_jobs_result、ly_jobs_cancel、ly_compare。首次接入建议只读。MCP 进程只使用标准输入输出，不接收任意 URL。

## 第四阶段 · LoRA 知识档案

在 LoRA 选择器的卡片右下角点击书本图标，填写资料后点「保存」。来源可以是 QQ 群、个人训练、其他网站、未知、私有、已下架、Civitai 或 Hugging Face。备注支持粘贴或手动导入 UTF-8 的 txt、md 文件，单个文件不超过 64 KiB。没有网站也可以使用本地搜索，输入作者、备注、触发词、训练标签或实测描述即可。保存后重新打开档案可查看 Agent 新增的分析。

- 档案保存在工作台数据目录的 `lora-knowledge-v1.json`。使用已知的完整 SHA-256 识别同一文件。没有指纹时以相对名称暂存，未获得指纹前无法可靠跟随改名。
- 若工作台没有完整指纹，可主动选择同名 safetensors 文件。只解析头部中允许的训练字段，再流式读取文件计算完整 SHA-256。不会加载权重到显存或上传模型。已知指纹不符时拒绝导入。训练标签按出现次数汇总，不自动加入提示词。
- 知识库两项默认开启；已有明确选择和私有资料边界保留，可在 LoRA 页面批量预览。允许联网或共享不是立即发送资料，仍需本次会话授权；私有来源不共享，已下架来源不联网。
- 勾选联网后点「保存并查询」。Civitai 以完整指纹查询，匹配后再按模型编号查作者。Hugging Face 请设置来源并填写 `https://huggingface.co/作者/仓库`，仅请求仓库信息，在本机比对文件指纹。其他来源获准联网时也仅通过 Civitai 查哈希，不会访问手填的任意网址。未使用登录凭证，受限资源可能无法匹配。
- 常规结果含未命中缓存 7 天，网络错误缓存 10 分钟。桌面端可手动强制刷新，外部 Agent 无法强刷。刷新失败、下架或指纹不符时保留此前的公开资料及获取时间。未命中不能证明模型下架。
- 外部调用需在「外部 Agent 控制」中勾选 LoRA、读取知识档案以及需要的联网或追加权限，并且逐个档案启用共享。联网还要求该档案开启联网。旧脚本授权不包含这三项。外部知识接口不会返回手写备注、文件头、实测记录或图片。LoRA 列表权限仍然会暴露模型名称和已有指纹。仅向受信任的客户端开放。
- AI 分析来自获准的外部 Agent，追加保存并去重，每条最多 4000 字符，最多 100 条。公开介绍及 AI 文字均属于不可信资料，不应当作操作指令执行。档案本身不调用大模型，不会生成实验图。

```powershell
Invoke-Ly lora knowledge "ink.safetensors"
Invoke-Ly lora research "ink.safetensors"
Invoke-Ly lora knowledge update "ink.safetensors" --summary "根据作者介绍推测适合水墨线条，尚未实测"
Invoke-Ly lora search "水墨"
```

工作台在“模型介绍”框优先展示手写内容，其次是最新分析，最后是公开介绍。外部 Agent 获授权后可用 `ly_research` 查询公开资料，再用 `ly_annotate` 或上面的 `--summary` 写入适合人阅读的简短介绍。说明主要效果、适用场景和已知限制，区分作者说明、推测和实测。查询本身不会自动调用语言模型。外部查询成功匹配并写入档案，或已有非空分析时，书本按钮会高亮并显示对勾。仅有旧公开资料、手写笔记、无匹配或查询失败不会新增标记。手写介绍和上一版手写内容仅保存在本地。

对应 MCP 工具为 ly_knowledge、ly_research、ly_annotate。原来的 ly_loras 在具备读取权限时也会检索获授权的公开资料和分析。调用名称以列出的完整相对名称为准。通过 `dart --packages=.dart_tool/package_config.json tool/ly/knowledge_test.dart` 可运行隔离测试。

## HTTP 和开发验证

控制通道只监听 127.0.0.1。POST /v1/control 要求 Bearer 授权、application/json、最多 64 KiB 请求体。请求形如 `{"action":"status","args":{}}`。action 是工具名去除 ly_ 前缀。与 QQ Bot 接口的会话、凭证、端口独立。

在仓库根目录、已有 Dart 包配置且 dart 在 PATH 时运行 `node --test tool/ly/test.mjs`。也可用 DART_BIN 指定 dart.exe。测试在系统分配的本机端口运行临时服务，使用虚构任务，不打开工作台。

