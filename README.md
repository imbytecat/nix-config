# Nix Config

用 Nix Flakes、NixOS、nix-darwin 和 Home Manager 管理个人设备。

## 设备

| Host | 用途 | 平台 |
|------|------|------|
| `home-dev` | 家用图形开发工作站（Xfce / X11） | x86_64-linux |
| `ovh-dev` | OVH 无头开发工作站，Paseo 支持 SSH 和 relay | x86_64-linux |
| `ovh-server` | OVH 业务服务器（root-only、Docker） | x86_64-linux |
| `awesome-macbook-air` | 移动与 Apple 平台构建 | aarch64-darwin |
| `mihomo-gateway` | 单臂透明代理网关 | x86_64-linux |

常驻 Linux 工作站和业务服务器按 `<地点>-<用途>` 命名。两台 OVH 裸机都是 KS-5，分别用于开发和运行服务。Windows 日用机在本仓管理范围之外。flake 目标、`hosts/<host>` 目录和 `networking.hostName` 必须同名。

每台主机的登录用户共用同一套 shell 环境（zsh、提示符、编辑器、常用 CLI）：工作站是 `imbytecat`，业务服务器和网关是 root；NixOS 工作站的 root 也是同一套，`sudo -i` 进去不会换一个环境。`workstation` 再给 Mac、`home-dev` 和 `ovh-dev` 加上 `imbytecat` 账号、开发工具链和 agent；Mac 和 `home-dev` 叠加 `desktop`，只有 Mac 安装日用应用。业务服务器和网关使用 root-only 的 `server` 基线。

## 日常使用

```bash
just switch <host>                 # 构建并激活本机；hostname 不匹配会拒绝
just build <host>                  # 仅构建
just diff <host>                   # 构建并对比当前系统
just check                         # 格式、lint、全部 host eval；Linux 上还跑网关的虚拟机测试

just deploy <host> <remote>        # 更新远程 NixOS
just deploy-boot <host> <remote>   # 仅注册远程下次启动 generation
just up <input>                    # 只更新一个 flake 输入
just update                        # 更新 flake 输入
```

`just` 可查看全部命令。进入仓库后使用 `nix develop` 获取项目工具。

依赖按需手动更新。用 `git diff -- flake.nix flake.lock` 审阅变更，运行 `just check`，再用 `just diff <本机 host>` 构建并查看系统差异，确认后再 switch。
字体和 kexec 引导镜像（`kexec-bootstrap`）的 hash 单独维护。

首次运行 flake 命令若提示忽略仓库 cache，添加 `--accept-flake-config`，或在
`~/.config/nix/nix.conf` 写入：

```conf
accept-flake-config = true
```

### 家用开发机

`home-dev` 通过 LightDM 登录 Xfce，使用 X11。保留终端、文件管理器、中文输入和 Android 模拟器的图形运行库。控制台、登录界面和 Xfce 桌面空闲时均不自动熄屏，主机不挂起、不休眠。

SSH 和 Paseo 启动的任务不依赖图形登录。要操作桌面，先以 `imbytecat` 登录 Xfce，在同一用户的命令中指定该会话的 `DISPLAY`。例如，桌面终端中 `echo "$DISPLAY"` 输出 `:0` 时，可在 SSH 中运行：

```sh
DISPLAY=:0 xdotool getdisplaygeometry
DISPLAY=:0 scrot ~/desktop.png
```

### 中文输入

Mac 通过 Homebrew 官方 cask [doubaoime](https://formulae.brew.sh/cask/doubaoime) 安装豆包输入法。
nix-darwin 在每次 `switch` 时将键盘输入源设为 ABC 和豆包拼音，选中项设为豆包拼音。单击 CapsLock 切换中英。
这会覆盖手动添加的其他输入源。macOS 保护第三方输入法列表，执行 `switch` 的终端需要「完全磁盘访问权限」（系统设置 → 隐私与安全性）。macOS 可能在重新登录后才读取新列表。若仍未生效，在「系统设置 → 键盘 → 输入法 → 编辑」里手动添加豆包，确认可用后移除系统双拼。
豆包应用内的偏好、个人词库和麦克风权限由各台 Mac 自己管理。

`home-dev` 使用 Fcitx5 + [WowType](https://github.com/Gloridust/WowType) 小鹤双拼；单击 CapsLock 切换中英，`nihc` 输入“你好”。
配置在 `modules/desktop/input-method.nix`。`~/.config/fcitx5/conf/wowtype.conf` 由 Nix 强制接管：
设置界面里的改动会在下次 switch 时被覆盖，长期设置写进该模块；自定义词在 `~/.local/share/wowtype/custom.tsv`，不受影响。
词库用万象拼音，配置里只有路径，词库包不归 Nix 管：新装或重装后在「WowType 设置 → 输入 → 词库」里选一次「万象拼音」（约 20 MB），
或运行 `wowtype-config --install-lexicon wanxiang`，几秒后生效，不用重新登录；没下载时自动用自带的雾凇词库。
自动检查更新是关着的，词库包不会自己更新，想更新就再运行一次这条命令。
WowType 跟随上游 `release` 分支，随 `just update` 更新，没有二进制缓存，每次升级都在本地编译。
fcitx5 随 Xfce 登录启动，插件升级后重新登录生效。

### 显卡熄屏功耗

`home-dev` 在 `hosts/home-dev/default.nix` 通过 `amdgpu.ppfeaturemask=0xfff73fff`
关闭 GFXOFF，绕过 [Navi 33 空闲高功耗问题](https://gitlab.freedesktop.org/drm/amd/-/issues/3549)。
掩码由当前默认值 `0xfff7bfff` 仅清除 `0x8000` 得到，不启用其他特性。
这是牺牲深度省电的临时规避：本机熄屏实测由约 130W 降至 26–28W，仍可能正常温控启停风扇。
`just switch home-dev` 后须重启使启动参数生效；上游修复后移除此参数并重启恢复默认。

### Codex 桌面端

Mac 上的 Codex 桌面端是 ChatGPT 桌面应用（`chatgpt` cask；原 `codex-app` 已停止发布）。它与 Codex CLI 共用 `~/.codex` 的配置和网关 API key 登录，不要在应用里改用 ChatGPT 账号登录。新建会话前在左上角切到 Codex；输入框下方的权限不是 Full access 时手动选一次。

## 安装与恢复

### macOS

```bash
curl -sSf -L https://install.lix.systems/lix | sh -s -- install
git clone <repo-url> ~/nix-config
cd ~/nix-config
sudo nix run nix-darwin -- switch --flake .#awesome-macbook-air
```

首次 switch 前先登录 App Store，否则 MAS 应用会安装失败。之后使用：

```bash
just switch awesome-macbook-air
```

### NixOS

目标机先启动 NixOS installer/rescue，联网并开放 root SSH，再从持有本仓的机器运行：

```bash
just install <host> <remote>
```

> `just install` 会按该 host 的磁盘布局重建整盘，目标数据全部丢失。布局在 `modules/nixos/single-disk.nix` 或 `modules/nixos/grub-raid.nix`，设备与差异在 `hosts/<host>/default.nix`。执行前必须核对 host、磁盘型号、容量和序列号。

安装会先用 `ssh-copy-id` 把本机公钥装进目标机（rescue 只有密码时会提示输入），再 kexec 两次：第一次进上游镜像拿到 Nix，第二次进本仓按目标机 LTS 内核构建的镜像，再分区安装。RAID 阵列必须由不比目标新的内核创建，否则目标机组装不了。

安装完成后清除旧 SSH host key：

```bash
ssh-keygen -R <remote>
```

关键机器差异：

- `home-dev`：单盘 UEFI + systemd-boot；磁盘默认使用 `hosts/home-dev/default.nix` 中的 by-id。
- `mihomo-gateway`：默认 `/dev/sda`；装完运行一次 `just deploy`，把订阅 env 送过去（见下）。
- `ovh-server`：两块 NVMe 全盘组成 RAID1；从 OVH Rescue 安装前确认以 UEFI 启动。
- `ovh-dev`：与 `ovh-server` 同款两块 NVMe，但 root 是 RAID0（ESP、`/boot` 仍为 RAID1），且不做备份：坏任一块盘即重装并丢失数据。

### Mihomo 订阅

订阅地址和 API 密钥放在 `secrets/gateway.env`：SOPS 加密的 dotenv，接收者与工作站密钥相同，只有 `CONFIG_URL` 和 `SECRET` 两行，缺一不可。

```bash
just secrets gateway.env                   # 编辑并保存密文
just deploy mihomo-gateway <gateway-ip>    # 在本机解密，内容有变化才写到网关的 /etc/mihomo/env
```

网关上不放解密身份，所以只有 `just deploy` 和 `just deploy-boot` 会更新这个文件，两者都是立即送达。文件变化会自动触发订阅拉取、净化、校验与 Mihomo 重启：拉不到就每 5 分钟重试一次，新配置起不来就退回上一份。新装的网关在第一次 `just deploy` 之前以直连的兜底配置运行。

订阅里只有节点、分组、规则和解析策略生效，监听、API、认证和本机网络一类的键一律忽略；一个节点都没有的内容（比如订阅站回的报错）不会生效。被忽略的键记在日志里：`journalctl -u mihomo-subscribe -o cat | grep Ignoring`。

网关本身是 `modules/gateway/_module` 里一个只依赖 nixpkgs 的 NixOS 模块，本仓导出为 `nixosModules.mihomo-gateway`：别的配置导入后设 `services.mihomo-gateway.enable = true`，再提供同样两行的 env 文件即可。用法和前提写在 `modules/gateway/_module/default.nix` 的文件头；行为由三台虚拟机的测试把关（`nix build -L .#checks.x86_64-linux.gateway`，需要 KVM）。

### Paseo

三台工作站都在后台运行 Paseo，监听 `127.0.0.1:6767`。两台 Linux 开发机开机时由 `paseo.service` 启动，Mac 在用户登录时由 launchd 启动。关闭 GUI 后会话继续运行，可用 `paseo daemon status` 查看状态。

`ovh-dev` 支持官方 relay。运行 `ssh -t ovh-dev 'paseo daemon pair --relay'`，用手机上的 Paseo 扫码，或在客户端打开配对链接。配对设置跨重启和 `switch` 保留。Mac 和 `home-dev` 默认关闭 relay。

两台 Linux 开发机都只运行 Paseo 后台服务和 CLI。用桌面客户端连接时，在 **Settings → Add host** 选 **Remote SSH**，填 `ssh://imbytecat@home-dev` 或 `ssh://imbytecat@ovh-dev`，主机名须能在客户端解析。Mac 上连接本机选 **Direct connection**，填 `127.0.0.1:6767`。

### `ovh-server` 备份与灾难恢复

业务数据放在 `/opt/stacks`。系统每天用 restic 备份该目录、Docker named volumes，并为运行中的 PostgreSQL 容器生成逻辑 dump。

以下内容不进 git，必须保存在 1Password：

- `/root/.ssh/id_ed25519`
- `/etc/restic/repository`
- `/etc/restic/password`

`/etc/restic/repository` 使用 `sftp://user@host:port//abs/path`。恢复已有仓库时先确认能读取历史；服务不会自动创建仓库，避免地址写错后静默备份到新仓库：

```bash
restic-stacks snapshots
systemctl start restic-backups-stacks
```

主机改名不影响已有快照的读取。restic 默认按主机名和路径分别选择父快照、执行保留策略。改名后的首次备份会重新扫描文件，旧主机名下的快照仍按原组保留。恢复前先看 `restic-stacks snapshots` 中的主机、时间和路径，按快照 ID 恢复。

只有首次创建全新空仓库时手动运行 `restic-stacks init`。

重建机器后补回上述文件。选择要恢复的快照，停止 Docker 再恢复 named volumes。

```bash
just install ovh-server <new-ip>

# 以下在目标机上运行，先补回上述文件。
restic-stacks snapshots
systemctl stop docker.service docker.socket
restic-stacks restore <snapshot-id> --target /
systemctl start docker.service
cd /opt/stacks/<name> && docker compose up -d
```

若 PostgreSQL 数据目录无法启动，重建空数据库后回放：

```bash
zstd -dc /opt/stacks/.dumps/<container>.sql.zst \
  | docker compose exec -T db psql -X -U postgres
```

RAID1 不是备份；restic 仓库必须位于异地。

## Agent 密钥

Mac、`home-dev` 和 `ovh-dev` 共用 `secrets/workstation.yaml` 的一个 SOPS 接收者，由日常登录的 Ed25519 私钥派生。持有对应私钥的机器可编辑。三台工作站都把 `agents.env`、`workstation.env` 和 Tea 配置交给 `imbytecat`。两个 env 块保持 shell 和 systemd 均可读取的 dotenv 格式。

```sh
just secrets                         # 编辑并保存密文
just switch awesome-macbook-air      # 在 Mac 上激活；家里的 Linux 工作站用 home-dev
just deploy ovh-dev <remote>         # 从 Mac 或 home-dev 更新无头工作站
```

私有 SSH 主机条目放在同一份密文的 `ssh_config` 字段，运行 `just secrets` 即可增改标准 OpenSSH `Host` 段。工作站激活后，`ssh ovh-dev` 以 `imbytecat` 通过公网 IPv4 登录。

将密文提交到 Git 以便另一台开发机取得更新。新终端会读取新值，已打开的交互 shell 可运行 `exec zsh`。会话密钥更新后，Paseo 服务会重新加载环境，Codex 登录凭据随部署更新。服务重启可能中断正在运行的 agent 会话。

首次 `switch`、`boot` 或 `deploy` 会从调用端的 SSH 私钥派生 age 解密身份，写入目标机的 `/var/lib/sops-nix/key.txt`（root，0600）。远程首次登记会核对 SSH 主机身份和主机名。重装后用同一把私钥重新部署即可。拥有任一目标机的 root 权限即可解密整份密文；请备份原始 SSH 私钥。NixOS 首装后先运行一次 `just deploy`，安装器不携带解密身份。

从 1Password 迁移时，首次部署验证成功后可从 `~/.config/zsh/local.zsh` 删除 `OP_SERVICE_ACCOUNT_TOKEN` 并撤销旧 service account。迁移保留原来的 op-env 缓存和服务器手写 env，旧 generation 回滚时仍可读取。
