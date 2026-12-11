<h1 align="center">L.Y_Comfyui_Launcher</h1>

<p align="center">
  <strong>极简桌面端 ComfyUI 工作台启动器 · 双采串联 · 动态对比画布 · AI Agent 双语辅助 · 本地/在线画廊</strong>
</p>

<p align="center">
  <a href="https://github.com/luoye240/L.Y_Comfyui_Launcher/releases/latest"><img src="https://img.shields.io/github/v/release/luoye240/L.Y_Comfyui_Launcher?label=%E4%B8%8B%E8%BD%BD&color=2563EB" alt="下载"></a>
  <img src="https://img.shields.io/badge/Windows-10%20%2F%2011%20x64-0078D4?logo=windows11&logoColor=white" alt="Windows">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-green" alt="MIT"></a>
  <img src="https://img.shields.io/badge/%E4%BB%85%E9%99%90%E4%B8%AA%E4%BA%BA%E4%BD%BF%E7%94%A8-%E4%B8%A5%E7%A6%81%E5%95%86%E7%94%A8-DC2626" alt="仅限个人使用 严禁商用">
</p>

> **重要声明 / 来源与使用限制**
>
> 本项目大量复制、参考并二次修改使用了以下两个开源项目的源码、提示词工程与界面模块：
> 1. **[storyAura/Penna](https://github.com/storyAura/Penna)**（Penna 羽毛笔 · Windows / Linux 桌面端的文生图提示词工作台）
> 2. **[z15087716457-stack/W.O.F_NAI_Launcher](https://github.com/z15087716457-stack/W.O.F_NAI_Launcher)**（W.O.F NAI Studio · NovelAI Windows 桌面创作工作室，Fork 自 [Aaalice233/Aaalice_NAI_Launcher](https://github.com/Aaalice233/Aaalice_NAI_Launcher)，MIT License）
>
> **本项目仅作个人学习、研究与个人创作使用，严禁用于任何商业用途（不得用于商用、售卖或商业分发）。**

---

## 核心特性

### 1. 极简工作台与动态工作流
- **纯工作流驱动**：导入自定义 ComfyUI API 工作流，自动解析提示词、尺寸、步数（`0–100`）、CFG（`0.00–10.00`）、采样器、调度器及 LoRA 链。
- **模型与组件分离**：模型选择框右侧独立齿轮配置编码器（CLIP / Text Encoder）与 VAE。
- **按工作流记忆参数**：切换工作流自动恢复该工作流上次使用的参数与提示词，重启后完整保留草稿状态。

### 2. 双采串联与动态对比画布
- **一采 → 二采自动串联**：一采完成后自动将生成图像上传并注入二采工作流的参考图 / `LoadImage` 槽位。
- **错位堆叠切换卡片**：未选中流向左上角错位露出并带柔和阴影，点击即可平滑动画切换；支持为二采设置柔和浅底色以区分一采纯白卡片。
- **同提示词非破坏锁定**：开启「同提示词」时二采保留原提示词内容仅灰化只读展示，实际生成自动跟随一采。
- **三模式双图画布**：支持鼠标悬停左右动态分割对比（可锁定分割线）、并排双图独立缩放以及单图切换，均支持右键菜单操作。

### 3. LY Agent 智能体助手与 Penna 提示词工作区
- **成稿工作区 + 双采词协同**：支持系列/分页管理、红绿 Diff 审批、中英文 `〔译〕` 双语对照，开启双采时支持「一采词 / 二采词」切换与「同提示词」双向同步。
- **LY Agent（含思考开关与共享二采预设）**：支持 `<options>` 结构化提问（仅一采提问、二采自动推演）、一采/二采共享 Preset 选择、穿甲弹、`Skills` / `MCP` 工具，思考强度支持 **关闭 / 较低 / 中等 / 较高 / 极高** 五档。
- **扩展创作模块与本地反推**：集成区域控制、漫画分镜、角色库、姿势库与本地反推（WD-Tagger / Florence-2 / llama-server），以及「**QQ Bot 网关**」（仅本机回环 + Bearer Token 鉴权的请求级隔离 API）。

### 4. 本地画廊与在线画廊
- **本地画廊**：单行紧凑筛选栏（模型分类、日期、工作流、来源、LoRA），点击图片弹出自适应比例无提示词看图框，背景压暗，缩放拖拽严格限制在框内。
- **在线画廊**：切出时自动清理图像解码缓存节约内存，切回时保留原有页面（如 Danbooru / AI TAG）与滚动位置。

---

## 界面预览

### 主页生成界面（双采串联 + 错位卡片 + AI Agent）
<p align="center">
  <img src="docs/images/readme/01-workbench-main.jpg" alt="主页生成界面" width="100%">
</p>

### 本地画廊页面（单行紧凑筛选 + 瀑布流浏览）
<p align="center">
  <img src="docs/images/readme/02-local-gallery.jpg" alt="本地画廊页面" width="100%">
</p>

### 提示词积木页面
<p align="center">
  <img src="docs/images/readme/03-prompt-blocks.png" alt="提示词积木页面" width="100%">
</p>

### LoRA 积木界面
<p align="center">
  <img src="docs/images/readme/04-lora-combos.png" alt="LoRA 积木界面" width="100%">
</p>

---

## 快速开始（Windows x64 绿色版）

1. 前往 [Releases](https://github.com/luoye240/L.Y_Comfyui_Launcher/releases) 下载 `L.Y_Comfyui_Launcher-win64-v1.0.0.zip`。
2. 解压至任意目录，双击运行 `L.Y_Comfyui_Launcher.exe`（请保持同目录下的 `*.dll`、`data/` 与 `tools/` 完整）。
3. 首次启动后在顶部填入本地或局域网 ComfyUI 服务地址（如 `http://127.0.0.1:8188`）即可连接使用。

---

## 从源码构建

- **环境要求**：Flutter Windows 桌面端工具链、Node.js（用于 `tool/nai_agent`）。
- **构建命令**：
  ```bash
  flutter build windows --release -t lib/comfyui_workbench_main.dart
  ```

---

## 贡献者 / Contributors

- **[@luoye240](https://github.com/luoye240)**：项目发起人、需求设计与工作台核心功能规划
- **Gemini (Google DeepMind / Antigravity Agent)**：全栈架构协助、Penna 工作区与双采流集成、QQ Bot 网关与桌面端开发实现

---

## 致谢、源码来源与使用限制

本项目大量复制并整合改造了以下开源项目的代码与功能模块：

- **[storyAura/Penna](https://github.com/storyAura/Penna)**：提供了成稿工作区（系列/分页管理、红绿 Diff 审批、`〔译〕` 双语对照）、Penna Agent（`<options>` 多模态表单提问、穿甲弹、Skills / 哈吉咪主美知识库 / MCP / PennaSoul）、区域控制工作台、漫画分镜工作台、角色库、姿势图库及本地反推页面与相关协议实现。
- **[z15087716457-stack/W.O.F_NAI_Launcher](https://github.com/z15087716457-stack/W.O.F_NAI_Launcher)**（Fork 自 [Aaalice233/Aaalice_NAI_Launcher](https://github.com/Aaalice233/Aaalice_NAI_Launcher)，MIT License）：提供了 ComfyUI 工作台底座、双采串联、动态对比画布、本地/在线画廊、提示词积木与 LoRA 积木基础设施。

> **再次声明**：本项目仅作个人使用，严禁用于任何商业用途。若有权属或署名展示建议，欢迎通过 GitHub Issue 联系修改。
