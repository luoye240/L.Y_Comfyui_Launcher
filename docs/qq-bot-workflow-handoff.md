# QQ 机器人工作流查询与选择 · 给机器人端 Agent 的交接指南

工作台基线为 Git 提交 `2bc99416`。本次只改机器人端。先完成查询和按次选用，保留现有生图、群聊隔离和原图发送行为。无需编译工作台。

## 1. 故障和目标

用户问“有哪些工作流”，机器人只报总数和当前一采、二采。原因是现有 `workbench_get_state` 只调用 `GET /api/v1/state`。该接口的 `workflows_count` 是总数，`pass1_workflow` 和 `pass2_workflow` 是桌面状态摘要。二采名称可能带显示前缀和版本，不能直接作为工作流名称回传。

工作台另有 `GET /api/v1/workflows`，并已支持在 `POST /api/v1/generate` 中指定两采的工作流。当前 MCP 未注册列表工具，生图工具也没有传这些字段。先在实际运行的 MCP 上检查工具清单，防止改到旧副本。

## 2. 修改位置

项目根目录为 `E:\a_my_files\03_Services\QQ_bot`。

| 相对路径 | 操作 |
|---|---|
| `mcp-server/src/tools_workbench.py` | 在 `register_workbench_tools` 中增加查询工具，扩展 `workbench_generate_image` |
| `mcp-server/src/server.py` | 已调用上述注册函数，核对即可，无需重复注册 |
| `mcp-server/tests/test_server.py` | 更新工具清单、禁用场景和模拟网关测试 |
| `astrbot/data/plugins/astrbot_plugin_workbench_bridge/main.py` | 更新注入模型的工作台使用说明，沿用现有会话 ID 和图片处理 |
| `astrbot-plugins/astrbot_plugin_workbench_bridge/main.py` | 如为部署源，先比对版本，再同步本次说明改动，避免今后部署回退。不要整目录覆盖 |

工作台只读参考位于 `E:\comfyui\comfyAgent\W.O.F_NAI_Launcher\lib\presentation\screens\comfyui_workbench`。在 `comfyui_workbench_bot_server.dart` 搜索上述接口、`_resolveWorkflow` 和 `WORKFLOW_NOT_FOUND`，在 `comfyui_workbench.dart` 查看 `listWorkflows` 和 `submitGeneration`。

## 3. 接上完整目录

在现有注册函数中，紧邻 `workbench_get_state` 增加以下工具。沿用已有网关地址、令牌、超时和错误处理。

```python
    @mcp.tool()
    async def workbench_list_workflows(session_id: str = "default") -> dict[str, Any]:
        """列出工作台全部已导入工作流，含名称、版本、唯一 key、参数槽和 LoRA 节点编号。只读，不会切换或生成。"""
        return await _call_workbench(
            get_settings(), "GET", "/api/v1/workflows",
            params={"session_id": _normalize_session_id(session_id)},
            timeout=10.0,
        )
```

列表是全局只读目录，网关目前不按 session_id 过滤。用现有权限控制可查询的用户和群。成功响应的数组在 `data.workflows`，不要取根级 `workflows`。示例仅为模拟数据。

```json
{
  "ok": true,
  "data": {
    "active_pass1_key": "demo@1",
    "active_pass2_key": null,
    "workflows": [
      {
        "key": "demo@1", "id": "demo", "name": "示例工作流", "version": 1,
        "is_current_pass1": true, "is_current_pass2": false,
        "slots": ["positive", "width", "height", "steps"],
        "lora_nodes": ["12"], "remembered": {"steps": "20", "cfg": "4.5"}
      }
    ]
  }
}
```

- 查询名称时，按数组逐项列出名称、版本和当前一采/二采标记。保留同名的不同版本。数量以本次列表长度为准，不写死 12，不把两采当成额外两项。
- 若模型上下文会截断，默认返回所有条目的精简目录，另按完整 key 从同一接口筛选单项摘要。避免静默截断。不要让模型猜 key。
- `slots` 只有已映射的参数名称。`lora_nodes` 只有可加载 LoRA 的节点编号，不代表已启用 LoRA。`remembered` 可缺失，可能含宽高、步数、CFG、采样器、调度器及 LoRA 数量。缺失显示“未返回”，不可补成零，也不可称为实际运行值。
- 当前工作台的 `uses_diffusion_models` 来源是当前界面状态，不能用于逐项判断模型类型。不要据此自动选模型。
- 全量节点、连线、原始参数、每个 LoRA 的名称和权重，现有 QQ 网关均未完整提供。不要虚构详情接口，不扫描用户工作流或读取私人文件。若需要完整图结构，另请工作台端增加受控只读接口。

## 4. 指定本次生图工作流

在 `workbench_generate_image` 原参数末尾追加以下可选参数，保持旧调用兼容。

```python
        workflow_key: str | None = None,
        workflow_name: str | None = None,
        pass2_workflow_key: str | None = None,
        pass2_workflow_name: str | None = None,
```

推荐先解析名称，最后仅发送目录返回的完整 key。

1. 用户没有指定工作流时，原请求保持不变，省略以上字段。不要发送空字符串或 null，网关会把显式空值解释为清除该次选择。
2. 当用户指定工作流时，从目录核对完整 key。若只有名称，去首尾空白后按名称精确匹配，忽略大小写。若同名有多个版本，列出候选并让用户选择。传入的 key 和名称不一致时停止。不要用数组序号、裸 id 或带“二采 ·”的显示名代替完整 key。
3. 保留原有 `dual_pass=False` 默认值。显式给了二采工作流却未开启二采时，返回明确提示，不静默忽略。明确请求二采时传 true。网关允许在桌面二采未就绪时显式指定二采工作流，不能只看 `pass2_ready` 就拒绝，也不要承诺任意工作流都适合二采。
4. 在原有 payload 上按需补 `workflow_key` 和 `pass2_workflow_key`，保留 session_id、提示词、尺寸、LoRA 组合、超时、队列、冷却和图片回传逻辑。仅本次指定时不要调用 settings，不要改变桌面选择。
5. 失败时区分鉴权失败、网关不可达、目录接口不存在、`WORKFLOW_NOT_FOUND`、`PASS2_NOT_CONFIGURED`。查不到目录不等于工作流为零。工作流失效可刷新目录提示重选，不能自动换默认工作流或重复提交生图。

模拟双采请求的关键字段如下，真实 key 由目录返回。

```json
{"session_id":"test_session","positive":"landscape","dual_pass":true,"workflow_key":"demo@1","pass2_workflow_key":"refine@2"}
```

可选的会话设置功能使用 `POST /api/v1/settings`。仅当用户明确要求“以后这个会话都用”时调用，传真实 session_id 和要变更的完整 key。只清除指定项时显式传该项 null。通过 `GET /api/v1/state` 的 `data.bot_session` 核对，不要把桌面选中项当作会话设置。现有生图工具总会发送 dual_pass，若要继承会话双采偏好需另行区分“未指定”和“明确关闭”。不要承诺跨重启保存。

## 5. AstrBot 使用说明及验收

建议在桥接插件已有规则中补充以下内容，保留原有生图授权和群聊隔离规则。

> 查询工作流目录、比较或选择工作流时，先调用 workbench_list_workflows。只问连接状态才用 workbench_get_state。选用目录原样返回的完整 key。未返回的参数如实说明。仅查询时不生成、不切换、不保存。用户明确要求生图时才提交。

先使用模拟网关跑测试。不要为验证目录而真实生图、向 QQ 群发消息或输出密钥。改完按机器人项目现有方式提交 Git，重新加载 MCP 服务与桥接插件，刷新 AstrBot 的工具清单，确认当前使用的模型或人格允许调用新工具。无需重启工作台或 ComfyUI。

| 验收 | 预期 |
|---|---|
| MCP tools/list | 包含新工具，原生图工具参数表包含新增字段 |
| “列出所有工作流，只列名称和版本” | 调用列表接口，模拟 12 条应返回 12 条，含未选中的 10 条，无写请求 |
| “查看其中一条的参数” | 正确展示已映射项和可用记忆值，未返回项不编造 |
| 同名多版本、空列表、401、404、超时 | 分别提示，无错误回退或重复生成 |
| 模拟指定单采、双采、未指定工作流 | 请求分别携带一个 key、两个 key、零个 key，原会话和其他参数保持不变 |
| 两个会话分别指定不同工作流 | 互不串用，不改桌面状态 |
| 实机只读复核 | 对比同一时刻 state 总数、目录长度与机器人列出的数量。只报告数量和工具调用结果即可 |

交付时请说明修改文件、提交号、测试结果、实际加载的工具名称，以及仍需要工作台端补充的详细节点能力。
