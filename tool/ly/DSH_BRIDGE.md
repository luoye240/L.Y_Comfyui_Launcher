# DSH 接入：配对一次，在工作台开关会话

此连接适用于 Windows 的 DeepSeek Harness 等支持 **stdio MCP** 的客户端。不要把工作台令牌粘贴给模型。配对只允许本机当前 Windows 用户的桥连接，**不自动开会话，不增加生成额度，不扩大工作流权限**。

## 首次设置

1. 工作台「设置 → 系统与存储 → 外部 Agent 控制」，为当前安装位置显式配对。
2. 在 DSH 的 MCP 管理界面添加一个本地 stdio 服务器，名称如 `ly`。使用工作台随附的 Node 和 `tools\ly\ly.mjs`，按以下示例分别填入**可执行文件和三个参数**，而不是填入 PowerShell 命令字符串。不需要配置环境变量，不需要 `LY_TOKEN`、`LY_PORT` 或管理员权限。
3. 在工作台设置范围、预算并开启本次会话。DSH 可以先测试连接、列出工具，再调用 `ly_status`。某些 DSH 视图把它显示为 `mcp__ly__ly_status`。

以本工作台日常目录为例，DSH 上游插件的配置形式如下（若从管理界面保存，不要重复手动添加）。首次注册是否需要重载，取决于客户端使用的接入方式。

```yaml
- id: mcp-ly-workbench
  name: '@deepseek-ai/dsh-mcp-client'
  config:
    serverName: ly
    transport: stdio
    command: 'E:\comfyui\comfyAgent\ComfyUI-Workflow-Lora-Results\Windows-Release\tools\nai-agent\node.exe'
    args:
      - 'E:\comfyui\comfyAgent\ComfyUI-Workflow-Lora-Results\Windows-Release\tools\ly\ly.mjs'
      - mcp
      - --paired
```

## 日常操作

- 在同一 DSH 进程里保持原连接；工作台结束 A 后开 B，**无需重启 DSH、不占 PowerShell 窗口**。先调用 `ly_status` 看新授权，再继续操作，旧任务 ID、预览和预算不继承。桥不会把失败的生成请求自动重放到新会话。
- 对已经配对但没有活动会话的客户端，工具发现仍可成功，但实际调用返回 `bridge_offline`。未配对（或已解除配对）返回 `bridge_not_paired`。出现 `session_changed_check_status`，必须先查当前状态。出现 `bridge_unavailable` 请检查运行包是否包含两份桥接 helper；若 Windows 管理策略不允许本地脚本，请联系管理员，不要绕过组织策略。
- 使用受保护的本地会话票据，单次桥接授权最长 12 小时；过期请在工作台结束并重新开启会话。换了工作台安装位置需重新配对。停会话立即使旧后端授权失效；解除配对后下次也不再发布新会话。旧手动 CLI 和 `ly.mjs mcp` 环境变量用法独立保留。
- 票据按 Windows 当前用户、当前工作台安装位置隔离，以 DPAPI（CurrentUser）加密保存在当前用户独占 ACL 的目录。传给工作台 helper 的敏感字段只通过本地管道，票据不会出现在 DSH 配置/命令行/日志/剪贴板。只有向固定的回环地址发送已鉴权请求，不接受可变远程 URL。这里的信任边界是**本机 Windows 用户和受信的工作台安装文件**，不能抵御已在同一用户名下运行的恶意程序，不能保证同一 Windows 用户内的 DSH 进程独占；不同信任域请用不同系统账户。
- 若出现 `bridge_other_session`，同一安装目录已有另一活动发布者；不要抢占，先结束另一个会话。

## 无模型的验收

Windows 可用以下命令运行**隔离测试**（必须在源码目录，测试脚本不随日常版安装）：

```powershell
node tool/ly/bridge-test.mjs 'D:\Program Files\deepseek_harness'
```

它使用 DSH 安装包的 MCP 主机探针和 stdio 客户端库，测试工具发现、同一桥进程的会话 A → 离线 → B、换会话必须先查状态以及解除配对。只提交本地合成状态查询，绝不要求 DSH 模型发消息或生成图片；也不读改 DSH 的用户配置。此测试不等于在用户 DSH 主窗口安装或授权。
