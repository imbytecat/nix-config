---
name: ai-agents
description: "本仓 AI agent 配置（Codex、Claude Code、OMP、Pi、Paseo）与 Furtherverse 网关、模型 catalog 的约定。修改 modules/agents/*、模型或网关、共享 skills 前先读。触发词: codex, claude code, omp, pi, paseo, catalog, gateway, skills。"
---

# AI agent 配置

## 结构

`codex.nix`、`claude-code.nix`、`omp.nix`、`pi.nix`、`paseo.nix` 把 catalog 映射到各客户端的原生配置。`skills.nix` 把 agent-browser 的 skill 逐项 link 到 `~/.agents/skills`（Codex、OMP、Pi 读这里）；skill 取自 llm-agents 打包的那份源码，说明和 PATH 里的命令行是同一个版本，父目录保持可写，CLI 仍可装其他 skill；同一份再经 `programs.claude-code.skills` 装进 `~/.claude/skills`。Claude Code 不读 `~/.agents/skills`（2.1.337 实测），之前它的会话看不到 agent-browser，就自己装 Playwright 下载 Chrome。

不装常驻改写 agent 行为的插件。ponytail、caveman 已于 2026-12-07 移除：各客户端生效不一（Paseo 起的 Claude 会话里两者都没常驻），Codex 还要额外维护 hook 信任与缓存落盘。卡住时换思路用 Paseo 的 committee 或 advisor。

浏览器自动化只用 agent-browser，复用登录态用它的 `--profile <目录>` 或 `--auto-connect`。Linux 上 wrapper 固定用 nixpkgs Chromium，macOS 上它找到 Homebrew 装的 Chromium.app；`AGENT_BROWSER_NO_VERSION_CHECK=1` 关掉启动时的 CVE 版本检查，原因写在 `agents/default.nix`。项目自带 Playwright 等工具下载的 Chrome 和截图字体见 AGENTS.md 的 `dev/browser.nix`。以下工具 2026-12-07 评估后暂不装：

- Rex：闭源的终端多路复用器，Linux 只有服务端，桌面客户端还在开发。用户更习惯 Paseo，`ovh-dev` 上常驻的终端会话 Paseo daemon 也能开。出了 Linux 客户端再看，官方 Nix flake 现成。
- ego lite：闭源浏览器（仓库里 MIT 的只是 skill），只有 macOS 和 Windows 版，`ovh-dev` 用不了。复用登录态 agent-browser 已经能做；它的卖点是把 Chrome 登录态整个共享给 agent，而这里的 agent 都免审批。
- Cua：面向 GUI 操作和整机沙箱，headless 的 `ovh-dev` 用不上。CLI、Driver 和 Spaces 只能用官方脚本或 DMG 安装（homebrew-core 只有 `lume`）。要 agent 测桌面应用或需要一次性整机沙箱时再看。

记忆功能全关，默认已关的也显式写明：Claude Code 的 `autoMemoryEnabled`/`autoDreamEnabled`，Codex 的 `features.memories`，OMP 的 `memory.backend`/`autolearn.enabled`。Pi 和 Paseo 没有记忆功能。新增或升级 agent 时同样检查。

`agents/default.nix` 经 `_module.args` 向 HM `workstation` 注入：

| 参数 | 内容 |
|------|------|
| `aiCatalog` | `_ai-catalog.nix`：网关 endpoint、provider 身份、模型 ID 与元数据的唯一来源 |
| `gatewayProviders` | `_gateway-providers.nix`：catalog → 网关 provider 的投影（`mkProviders`），OMP、Pi 共用 |
| `llmAgents` | `inputs.llm-agents.packages.<system>`。不加 overlay、不 follows 本仓 nixpkgs，否则 miss `cache.numtide.com` |

网关密钥等会话 env 来自 `modules/secrets.nix`，HM 里是 `sessionEnvFile` 参数。

## Catalog

- 模型位于 `providers.<family>.<nick>`，family 用客户端内置的厂商标识（anthropic、openai、deepseek、xai、moonshotai）。映射文件经扁平的 `models.<nick>`（含 `provider`）、`ref "<nick>"`（→ `provider/id`）或 `providers.<family>` 消费。模型与 endpoint 只在 catalog 改。
- 新增模型时引用 `models-dev` input 的厂商与条目 ID；catalog 合并 provider 与 base model 的元数据，网关 ID、显示名或实测的能力差异在条目旁覆盖。
- Pi 与 OMP 的原生模型继承客户端内置元数据，只有网关 ID 与原生 ID 不同时才生成额外条目。Pi 的 `thinkingLevelMap` 从 catalog 生成；各 agent 自选默认档位，用 `effortFor` 校验。
- 模型可用性只认网关 `/v1/models`；网关路由是否遵守推理参数只能实测。来源与命令见 `docs/research/ai-model-metadata-2026-11-21.md`。

## 工作站默认免工具审批

- 所有受管 agent 默认自动执行命令、编辑和删除文件。新增或升级 agent 时，同时核对独立 CLI 与 Paseo 新会话的实际权限；保留用户显式选择的受限模式，agent 自己切进去的不算（见 Claude Code 的 `EnterPlanMode`）。
- 免审批只针对工具审批，提问工具保留：Claude 的 `AskUserQuestion`、OMP 的 `ask` 在无人值守时会一直等到有人回答，用户认为这正常，回来答完再让它理顺做完（2026-12-13）。不要为无人值守拒绝或关掉它们。Paseo 会话里也设不了超时：Claude 的 `askUserQuestionTimeout` 只管终端，同日按 Paseo 的 SDK 协议实测，设成 60s 后两分半仍在等。
- 验证时用临时目录里的测试文件覆盖普通命令和含删除操作的复合脚本。遇到弹窗，核对运行主机、会话模式和工具审批记录；仅看默认模式会漏掉客户端单独设置的审批。Paseo 里一闪而过、随即撤回的审批同样算回归：它照样触发应用内通知和手机推送。

## 各客户端

2026-12-29 经记录代理实测，Claude Code、Codex、OMP、Pi 连网关都只用 HTTP + SSE，在 Paseo 里运行途中追加消息也都正常。

### Codex（`codex.nix`）

- 自定义 provider `furtherverse-openai` 走 SSE，不用 WebSocket（用户决定，2026-12-28）。Codex 在响应途中收到追加消息时会经 WebSocket 发 `response.interrupt`，网关的 new-api 只认 `response.cancel`，回 400 后整轮失败（QuantumNous/new-api#8180；`ovh-dev` 的会话记录里 12-14 至 12-28 有 22 轮）。内置 `openai` 关不掉 WebSocket：0.180.0 静默忽略 `[model_providers.openai]` 的 `supports_websockets = false`，`features.responses_websockets*` 也已移除，回环模拟服务上都仍先连 WebSocket。
- 上游补齐后只改 `supports_websockets` 一行，改之前先复测：让它逐条运行几个 shell 命令，第一条结束约 1 秒后 `turn/steer`。2026-12-29 旧配置 4 次全部报 400，新配置 4 次全部正常。在推理或输出正文时追加测不出来，Codex 重连后会继续。
- `name = "OpenAI"` 不是显示名，Codex 按它启用远程压缩等 OpenAI 专属功能。TUI 与 app-server 都读原生登录文件；SOPS 解密后以工作站用户同步网关登录凭据。
- 会话终身绑定创建时的 provider ID，恢复时换 provider 会被拒绝，所以 ID 不带传输方式，也不要改名。换 provider 之前的会话绑定内置 `openai`，恢复后仍走 WebSocket，`openai_base_url` 为它们保留；`codex fork <会话 ID>` 得到走 SSE 的副本（0.180.0 实测）。`codex resume` 列出全部 provider 的会话，`codex fork` 的选择列表和 Paseo 的导入列表只列当前 provider 的；桌面端据上游报告也只列当前的（openai/codex#24648），本仓未测。
- 用 HM 的 `programs.codex.mutableSettings = true` 管理可写的 `config.toml`，激活时合并声明值并保留项目与 hook 信任。
- 不经 HM 装插件。若再加：Codex 只把实体目录算 installed，HM 链的却是 store symlink；hook 信任钉在插件目录的内容 hash 上，插件或 Codex 一更新就静默失效；移出列表的插件 HM 不删缓存，`config.toml` 的 `enabled` 也留着，Codex 照样加载。原做法见 git 历史里的 `materializeCodexPlugins` 与 `trustCodexHooks`。
- `approval_policy = "never"` 时，内置的危险命令判断直接拒绝带 force 的 `rm`（含 `sudo`、`env`、`bash -c` 等包装），提示 `rm -f style commands are not permitted. Use a safer approach`。不加放行规则：`~/.codex/rules` 的 `allow` 规则不分模式，命中的命令同时跳过审批和沙箱。2026-12-13 用 0.177.3 实测，只读沙箱加 on-request 下，单条 `rm -f` 和含它的循环都删掉了测试文件，用户选的受限模式会失效。被拒后模型自己换写法：同一天 3 次自然语言的清理任务各被拒一次，随后都用 `unlink`、`rm --`、`rmdir` 删完，含只读文件。
- MCP 工具：`never` 且沙箱可写全盘（CLI 默认与 Paseo 的 full-access）时自动批准，判断先于工具的 annotation；`never` 配受限沙箱时一律拒绝（0.177.3 `codex-mcp/src/mcp/mod.rs` 的 `mcp_permission_prompt_is_auto_approved`）。Paseo 注入的 `paseo` MCP 在默认模式下因此可用。
- macOS 桌面端是 `aspects.darwin.desktop` 里的 `chatgpt` cask：Codex 桌面应用已并入 ChatGPT 桌面应用，包仍出自 `codex-app-prod`，bundle id 仍是 `com.openai.codex`；`codex-app` cask 停在 26.623，2026-07-12 起标为 discontinued、替代品是 `chatgpt`，2027-07-12 停用（2026-12-21 核对锁定的 homebrew-cask）。应用自带 Codex 运行时，按官方文档（learn.chatgpt.com 的 developer-settings、auth）读同一份 `~/.codex/config.toml`，登录缓存同在 `auth.json`，网关、模型、记忆开关和上面同步的 API key 登录对它同样生效。`forced_login_method = "api"` 不接受 ChatGPT 账号，激活时的 `codex login --with-api-key` 也会覆盖 `auth.json`，应用里不要改用 ChatGPT 账号登录。
- 桌面端的实际权限尚未实测。官方文档：用户没选过审批设置时，Codex 会话默认 Approve for me（自动审查，沙箱不变）；Full access 即 `never` 加 `danger-full-access`。上游报告桌面端多个版本无视 `config.toml`，新会话照样跑受限沙箱（openai/codex#37437、#65393、#66688）；左上角停在 ChatGPT 时新会话没有权限选择器，切到 Codex 才有（#65929 的评论）。首次使用时按上文「工作站默认免工具审批」的方法核对并记下结果。

### Claude Code（`claude-code.nix`）

- 用户级 `permissions.defaultMode = "bypassPermissions"` 覆盖独立 CLI；`enableAllProjectMcpServers` 单独批准项目 `.mcp.json`。首次进入新仓库的交互式工作区信任独立于工具审批。
- `dangerousRemoval` 在 bypass 下仍会请求审批。官方豁免变量 `CLAUDE_CODE_EVEN_MORE_DANGEROUSLY_SKIP_PERMISSIONS` 只读启动环境，遇到 SDK 的 `canUseTool`（Paseo）或任何 `PermissionRequest` hook 即失效，不要与 hook 叠加。用户级 `PermissionRequest` hook 按事件中的当前模式判断，仅在 `bypassPermissions` 自动批准 `Bash` 和 `Monitor` 的命令请求，包括删除主目录；切换受限模式后即恢复原审批。提问和退出计划模式走各自的交互。
- hook 的输入不含触发原因，所以 bypass 下命中显式 `ask` 规则的 Bash/Monitor 命令也会自动执行，其他仓库 `.claude/settings.json` 里的规则同样如此。要逐条确认就切 Always Ask，必须禁止的命令用 `deny`。
- `permissions.deny = [ "EnterPlanMode" ]`：Claude 会在 bypass 下自行进入计划模式，免审批；之后 hook 与 Paseo 补丁都只认 bypass，WebSearch、子 agent 的非只读命令逐条弹审批，`ExitPlanMode` 还要人批准计划（2026-12-08 `ovh-dev` 的 Paseo 会话 4 分钟弹了 6 张审批卡片）。被拒的工具不会进入模型的工具列表，子 agent 同样拿不到。用户手动选的计划模式不受影响，限制照旧。
- Paseo 的 `canUseTool` 与 hook 并行，谁先回答算谁。上游 Bypass 只放行 Claude 自身检查；无法分析的多行 `bash -c` 后接管道等复合命令报 `subcommandResults`，会先发审批卡片和推送再被 hook 撤回（没有 hook 时一直等人，`ovh-dev` 曾因此卡住 52 分钟）。`_paseo-full-auto.patch` 让 Paseo 在发出审批前直接放行它。
- 回归用例：在临时目录创建 `permission-probe`，分别让 Claude 执行下面两条。CLI 与 Paseo 都应在无人确认时删掉测试文件，Paseo 不应发出审批；切到 `default` 并拒绝后文件应保留。第一条报 `safetyCheck`，上游 Paseo 本就放行，只能验 CLI；第二条报 `subcommandResults`，验 Paseo 补丁（改成单行就不再触发审批）。用回环模拟模型固定 tool_use，比让真实模型执行更稳。

  ```sh
  if false; then rm -rf ~; fi; rm -f ./permission-probe
  bash -c '
  for p in 1 2; do PID=$(echo "x:$p pid=1" | awk "/x:$p/ {match(\$0,/pid=[0-9]+/); print substr(\$0,RSTART+4)}"); [ -n "$PID" ] && true $PID; done
  rm -f permission-probe
  '; true | tail -1
  ```

  计划模式另测：模拟模型依次调用 `EnterPlanMode`、`WebSearch`、`touch ./plan-probe`。init 消息的 `tools` 里不应有 `EnterPlanMode`，强行调用应报 `No such tool available`，后两步都不应发出 `can_use_tool`。
- 不挂 plugin。若再挂：HM 把它 link 进 `~/.claude/skills/<name>`，manifest 以相对路径引用的组件（如 `hooks`）解析到 store 后被判为 `Path escapes plugin directory`，静默不加载；挂完用 `claude plugin list` 确认是 `loaded` 而非 `partly loaded`。
- 模型只经 settings `env` 的 `ANTHROPIC_DEFAULT_{FABLE,OPUS,SONNET,HAIKU}_MODEL` 指到 catalog；context 1M 的加 `[1m]`，因为网关不替它确认扩展上下文；2.1.358 对现有四个模型带不带都按 1M 算（2026-12-29 回环实测），压缩点是否相同没测出来，所以保留。`apiKeyHelper` 读网关变量，不另设 `ANTHROPIC_AUTH_TOKEN`。
- 遥测开关全开：`CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1` 外加冗余的单项开关（政策见 AGENTS.md 的 Telemetry）。`ENABLE_TOOL_SEARCH=false`：网关会丢 Anthropic server tool（`web_search` 实测，tool search 未实测）。这些放 settings `env` 而非 session 变量，从 Paseo 起的会话也生效。

### OMP（`omp.nix`）与 Pi（`pi.nix`）

- OMP 要显式设 `tools.approvalMode = "yolo"`，否则 ACP 仍可能询问。Pi 的内置工具直接执行；`defaultProjectTrust = "always"` 让新项目的扩展和 MCP 默认加载，已有的项目授权决定优先。
- 都用原生 provider ID 接网关，路由只覆盖 base URL 和凭据，provider 整体来自 `gatewayProviders.mkProviders`。OMP 的 Moonshot ID 是 `moonshot`，Pi 与 models.dev 用 `moonshotai`。
- 用原生 ID 是因为 OMP 按 provider ID 选兼容设置。2026-12-28 对比 19.8.12 的解析结果，换成单个自定义 provider 后，Claude 少服务端压缩和缓存时长等设置，GPT 少自由格式的 apply_patch 和 strict 模式，DeepSeek 有 71 项不同（含思考开关）。只比了客户端设置，网关是否逐项支持没有测。
- OMP 的 `enabledModels` 只放 catalog 里的模型。网关的 `/v1/models` 不分厂商返回全部模型，OMP 给每个 provider 各拉一遍，再叠加自带目录：2026-12-28 实测 19 个模型变成 216 行，`deepseek-v4.1-flash` 同时挂在四家名下，限定后为 11 行。选错行会用错协议，Paseo 里出现过 `deepseek/gpt-6.3-astra` 的会话。Paseo 的列表取自 OMP 的 RPC，重复不是它注入的。
- OMP 生成 `~/.omp/agent/{models,config}.yml`。`config.yml` 只读，所以关掉会写 `setupVersion` 的向导。
- HM 的 `programs.pi-coding-agent` 管理 Pi 包、`models.json` 和 `settings.json`。包仍取 `llmAgents.pi`，`enabledModels` 取自 catalog，apiKey 写成网关变量的 `$NAME` 插值，`enableInstallTelemetry = false`（不管更新检查），`PI_SKIP_VERSION_CHECK=1` 只放在 HM session 变量里。Pi 对不可用的默认档位会静默回退，`checks.pi-default` 在新会话里核对实际默认值。
- 网络搜索两边都走 Exa，共用 SOPS `agents.env` 里的 `EXA_API_KEY`：OMP 用内置的 `webSearchOrder`；Pi 不内置搜索，用原生 MCP 接 Exa 官方远程 server（`~/.pi/agent/mcp.json`，`direct` 暴露）。不装 pi-web-access 等第三方扩展：没 key 时它们也是转发到同一个 Exa MCP。`mcp.json` 由 HM 只读管理，`/mcp` 里改暴露或启停会写失败，改 Nix。

### Paseo（`paseo.nix`）

- NixOS 的服务模块取自 llm-agents 打包的那份 Paseo 源码（`nix/module.nix`，经 `modules/_source-at-eval.nix` 在求值时取得），和 daemon 是同一个版本；没有单独的 `paseo` flake input。系统服务以工作站用户运行，直接读取 SOPS 模板。上游 `services.paseo.settings` 会在重启时覆盖可写配置，因此只用 HM 合并 `~/.paseo/config.json`。
- 工作站 daemon 在 provider snapshot 中为 Codex、Claude、OMP 指定新会话默认模式，供客户端、CLI、MCP 和定时任务共用。客户端保存的模式、显式选择和受限父会话沿用上游行为。Pi 没有权限模式。升级 Paseo 时核对 `_paseo-full-auto.patch`（默认模式与 Claude 复合命令放行），构建时由同名测试校验。
- 模型选择器用 `agents.providers.<id>.shownModels` 只列 catalog 里的模型，其余折叠在 All models 里，思考档位等元数据不变。不限定时（2026-12-29，0.22.4）Claude 有 25 行，同一个 Opus 按内置条目、`opus` 别名、`[1m]` 写法各占一行；Codex 12 行里 6 个网关不提供；Pi 70 行里 54 个不提供，它自己的 `enabledModels` 管不到 RPC 返回的列表。不用 `models` 整体替换：思考档位得自己写全，而 catalog 里没有 Codex 的 `ultra`、`persistent`。`shownModels` 只影响界面，CLI 和 MCP 的 `list_models` 仍返回全部。
- switch 不重启 daemon，改了 `agents.providers` 后运行 `paseo reload` 生效，不影响运行中的会话（同日在隔离 daemon 上实测）。只改 agent 自己的配置（如 `omp.nix` 的 `enabledModels`）时，Paseo 仍用缓存的列表，约 30 分钟自动刷新一次，也可在设置里手动刷新（上游 `docs/providers.md`）。
- macOS 用 HM LaunchAgent 运行 llm-agents 的 `paseo-server`，cask 提供 GUI 和 CLI。Mac 桌面端关闭 `manageBuiltInDaemon`，本机直连。两台 Linux 开发机都保留 daemon 和 CLI，不安装桌面客户端。`ovh-dev` 支持 SSH 隧道和 relay：`services.paseo.relay.enable = true` 解除上游的 `--no-relay` 启动限制，实际开关由 Paseo 持久化。

## 遥测

政策见 AGENTS.md 的 Telemetry，证据见 `docs/research/agent-telemetry-2026-11-23.md`。Claude Code 的 env-vars/data-usage 文档出现新的单项开关时补上。若装 Grok CLI，在 `~/.grok/config.toml` 钉 `[telemetry] trace_upload = false`。
