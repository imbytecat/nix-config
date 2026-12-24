# 原生模块接管情况（2026-12-24）

核对范围包括 `modules/`、五台主机、`pkgs/`、`overlays/`、`scripts/`、justfile 和 flake 工具链。
判断依据是本仓 `flake.lock` 锁定的模块实现。若迁移会覆盖额外文件、丢失运行时状态或改变硬件行为，保留现有做法。

## 已迁移

| 功能 | 交由谁管理 | 核对结果 |
| --- | --- | --- |
| Mac 输入法 | Homebrew 官方 `doubaoime` + nix-darwin `CustomUserPreferences` | 删除 C 程序和激活钩子。生成的键盘列表只有 ABC 和豆包拼音，保留字符面板、长按等非键盘条目。已核对 cask 包内的输入模式 ID。在 macOS 27.0.1 登录会话实测：豆包写在 `com.apple.HIToolbox` 不会启用，须写入 `com.apple.inputsources` 的 `AppleEnabledThirdPartyInputSources` |
| Mac 网络卷 | `system.defaults.desktopservices.DSDontWriteNetworkStores` | 原有域、键名与布尔值不变 |
| Codex | `programs.codex.mutableSettings` | 内置合并器取代手动禁用软链和自定义合并步骤。临时目录实测新文件权限为 0600，重复合并保留项目信任、hook 状态，声明值覆盖同名旧值 |
| Pi | `programs.pi-coding-agent` | 继续用 `llmAgents.pi`。Linux 上模型、设置和 MCP 三份 JSON 逐字节一致，`checks.pi-default` 用模块生成的文件验证实际会话 |
| Bun、uv、jq | 各自的 `programs.*` | 保持原包，Bun 关闭额外的 Git 集成。三台工作站的软件包集合、文件目标、会话 PATH、zsh 初始化内容不变 |

## 保留的例外

| 位置 | 原生机制的边界 |
| --- | --- |
| `modules/darwin/defaults.nix` | HM 的 `targets.darwin.currentHostDefaults` 用 `defaults import` 导入整个域。这里只写屏保的一个键。快捷键只改 64、65 并立即刷新，整份覆盖会影响用户其他快捷键 |
| `hosts/awesome-macbook-air` | nix-darwin 的 `power.sleep.computer` 走 `systemsetup`，设为永不休眠会干扰合盖睡眠。保留 `pmset` |
| `modules/dev/languages.nix`、`modules/shell/tools.nix` | 试开 Go 模块后，Linux 多出 `.config/go/env`、Mac 多出 `Library/Application Support/go/env`，会挡住 `go env -w`。Ruff 模块即使空配置也生成文件，Pandoc 模块会包装命令并追加 `--defaults` |
| `modules/desktop/input-method.nix` | Linux 用 NixOS 的 Fcitx5 模块装框架，HM 只管理三个文件。HM 的 Fcitx5 模块会接管整个配置目录，NixOS 的设置则写系统级 XDG 目录 |
| `modules/ssh.nix` | HM 生成 SSH 配置，激活时复制为用户所有的 0600 文件。仅映射当前 UID 的用户命名空间里，OpenSSH 会拒绝指向 store 的配置 |
| `modules/agents/` | Pi 模块没有 MCP 选项，通用 MCP 模块写入另一目录。OMP 仍用 HM 生成 YAML。Paseo 的上游服务会重写运行时配置，保留 HM 合并器。登录凭据同步、旧插件迁移和权限行为见 [ai-agents](../../.agents/skills/ai-agents/SKILL.md) |
| `modules/secrets.nix`、`scripts/`、`modules/flake/` | SOPS 和 nixos-anywhere 负责解密和安装。调用端仍需核对目标、校验并原子送达密钥或订阅、确保建阵列的内核与目标兼容。锁定的 disko 仍引用 `stdenv.isDarwin` |
| `hosts/ovh-server/backup.nix` | 定时、快照、保留和检查由 restic 模块管理。容器内 PostgreSQL 的发现、逻辑导出及导出失败后仍做快照再报错由钩子实现 |
| `modules/gateway/` | 原生 Mihomo、networkd、nftables 和 systemd 已接管各自服务。订阅白名单、运行验证、异常中断恢复和回滚见 [mihomo](../../.agents/skills/mihomo/SKILL.md) |
| `modules/catppuccin.nix`、`modules/_source-at-eval.nix`、`pkgs/` | 主题与源码处理兼顾跨平台求值禁用 IFD 和网关官方缓存限制。两个 nixpkgs 输入均未找到覆盖现有 Windows 10 中文字体集合的同等包 |
