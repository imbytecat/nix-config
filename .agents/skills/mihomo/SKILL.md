---
name: mihomo
description: "Mihomo (Clash Meta) 代理内核参考。用于 Mihomo 配置、TPROXY 设置、代理规则或订阅管理。触发词: mihomo, clash meta, tproxy, proxy rules, subscription config。"
---

# Mihomo 参考指南

## 官方资源

| 资源     | 地址                                              | 用途           |
| -------- | ------------------------------------------------- | -------------- |
| 文档     | https://wiki.metacubex.one/config/                | 配置参考       |
| 源码     | https://github.com/MetaCubeX/mihomo/tree/Meta     | 实现细节       |
| Alpha 分支 | https://github.com/MetaCubeX/mihomo/tree/Alpha   | 最新特性       |

**注意**: 只使用 Meta 或 Alpha 分支，其他分支可能有问题。

## CLI 用法

```bash
mihomo -h              # 帮助
mihomo -t -f <config>  # 验证配置 (0=成功, 1=失败)
mihomo -d <dir>        # 设置配置目录
mihomo -f <file>       # 指定配置文件
```

## TPROXY 必需字段

```yaml
tproxy-port: 7894      # TPROXY 监听端口
mixed-port: 7890       # HTTP+SOCKS5 混合代理端口
```

**注意**: 本项目不设置 `routing-mark`。因为拦截规则只挂在 PREROUTING（没有 OUTPUT 链），
Mihomo 自己的出站流量不会被拦截。若设置 routing-mark，ip rule 会把出站流量路由回本机，导致死循环。

## 常用模式

### 先验证后应用

```bash
curl -fsSL "$URL" -o /tmp/config.yaml
# 注意本仓服务读的是 /var/lib/mihomo/config.yaml（/etc/mihomo 只放 env）
mihomo -t -f /tmp/config.yaml && mv /tmp/config.yaml /var/lib/mihomo/config.yaml
```

### 强制注入 TPROXY 字段

```bash
yq -i '.tproxy-port = 7894 | .mixed-port = 7890' config.yaml
```

## TPROXY 排查手册

### rp_filter 陷阱（已踩坑并修复）

**症状**: DNS 返回 fakeip 正常，但 TCP 连接超时（ERR_CONN_TIMED_OUT）。nftables TPROXY 规则有计数但 mihomo 无流量。

**根因**: Linux `rp_filter` 有效值 = `max(conf.all, conf.INTERFACE)`。NixOS 内核默认给每个接口 `rp_filter=2`，仅设 `conf.all=0` + `conf.default=0` 无效（`default` 只影响新建接口）。

**为什么 rp_filter 会丢包**: TPROXY 的路由表有 `0.0.0.0/0 local`，反向路径查找返回 `RTN_LOCAL`，但包从 ens18（非 loopback）进入，内核判定 RTN_LOCAL 不应从非 loopback 到达 → 丢弃。丢包位置：`ip_rcv_finish_core`。

**修复**: 通过 systemd-networkd 逐接口禁用：

```nix
# modules/gateway/_module/network.nix — 物理网卡
systemd.network.networks."50-lan".networkConfig.IPv4ReversePathFilter = "no";

# modules/gateway/_module/tproxy.nix — loopback
systemd.network.networks."99-tproxy" = {
  matchConfig.Name = "lo";
  networkConfig.IPv4ReversePathFilter = "no";
  # ... routes & rules
};
```

**不需要 `src_valid_mark`**: `rp_filter=0` 时反向路径检查完全跳过，不需要 `src_valid_mark=1`。

### AF_NETLINK 陷阱（已踩坑并修复）

**症状**: TCP 代理完全正常，但所有 UDP DIRECT 失败。日志刷屏：
```
[UDP] dial DIRECT ... error: route ip+net: netlinkrib: address family not supported by protocol
```
表现为客户端 QUIC、DNS over UDP、NTP、Tailscale/WireGuard、游戏联机全部不通。

**根因**: NixOS 上游 `services.mihomo` 单元默认 `RestrictAddressFamilies="AF_INET AF_INET6"`。Go 的 `net/route.FetchRIB`（UDP DIRECT dialer 用来枚举路由/选接口）依赖 `socket(AF_NETLINK, ...)`。被 seccomp 挡掉后返回 `EAFNOSUPPORT`。TCP DIRECT 走 `net.Dial`，内核直接路由，不触发 netlink 枚举，所以不受影响。

**修复**: 在 `modules/gateway/_module/mihomo.nix` 的 `systemd.services.mihomo.serviceConfig` 里放开 AF_NETLINK：

```nix
RestrictAddressFamilies = lib.mkForce [
  "AF_INET"
  "AF_INET6"
  "AF_NETLINK"
];
```

**定位方法**: `systemctl show mihomo | grep RestrictAddressFamilies` 看当前限制；mihomo 日志里 `netlinkrib` 关键字 = 该问题的指纹。

### CAP_NET_BIND_SERVICE 陷阱（已踩坑并修复）

**症状**: TCP 一切正常，UDP 高端口正常（STUN 3478 通），但**目标端口 <1024 的 UDP 回包全丢**。
日志刷屏：
```
level=error msg="listenLocalConn failed with error: permission denied, packet loss (rAddr=1.2.3.4:443 lAddr=10.24.2.201:57595)"
```
表现为客户端 QUIC/HTTP3（UDP 443）、NTP（123）静默黑洞。App 要等 QUIC 超时才回落
TCP —— 闲鱼/手Q/微信 加载图片"莫名慢一两秒"就是这个。非 CN QUIC 常被规则 REJECT
（快速失败无感），所以**只有国内 App 表现异常**，极易误判。

**根因**: `listener/tproxy/packet.go` 的 `createOrGetLocalConn` 走 UDP 回程时，会新建
socket 并 `bind` 到**原始目标 addr:port** 来伪造回包源地址（客户端必须看到回包来自它
发往的地址）。上游 `services.mihomo` 用 `DynamicUser=yes`，非 root bind <1024 端口需要
`CAP_NET_BIND_SERVICE`，否则 `EACCES`。`IP_TRANSPARENT` 只需 CAP_NET_ADMIN/CAP_NET_RAW，
所以非特权端口的 UDP 一切正常，掩盖了问题。

**修复**: `modules/gateway/_module/mihomo.nix` 里 mkForce 的 caps 必须两个都给：

```nix
AmbientCapabilities = lib.mkForce [ "CAP_NET_ADMIN" "CAP_NET_BIND_SERVICE" ];
CapabilityBoundingSet = lib.mkForce [ "CAP_NET_ADMIN" "CAP_NET_BIND_SERVICE" ];
```

**定位方法**: 客户端做 A/B —— 特权端口 UDP（NTP 123）失败、高端口 UDP（STUN 3478）成功，
即可锁定。`journalctl -u mihomo | grep listenLocalConn` 是该问题的指纹。
`grep CapAmb /proc/$(pgrep -x mihomo)/status` 应为 `1400`（bit 10 + bit 12）。

### geo 数据库属主陷阱（已踩坑并修复）

**症状**: `geo-auto-update: true` + `geo-update-interval: 24`，但 `geoip.metadb`/`GeoSite.dat`
的 mtime 一直停在装机那天（实测停了 3 个月）。日志里没有任何显眼报错，除非手动触发：
```
curl -X POST -H "Authorization: Bearer $SECRET" http://<gw>:9090/configs/geo
# {"message":"can't save GeoSite database file: open /var/lib/private/mihomo/GeoSite.dat: permission denied"}
```

**根因**: 订阅脚本里的 `mihomo -t -f "$tmp" -d "$stateDir"` 是 **root** 跑的，会把 geo
数据落成 `root:root 0644`；mihomo 本体是 `DynamicUser`，更新时对同名文件 `open(O_WRONLY)`
直接 EACCES（目录可写救不了，它不是 rename 而是原地写）。

**后果**: GEOIP/GEOSITE 判定长期用陈旧库。纯 IP 连接全靠 `GEOIP,CN,DIRECT` 兜底，
库一旧就把新增的国内 IP 段判成境外 → 国内流量走代理出国。

**修复**：订阅脚本的 `mihomo -t` 用**独立临时数据目录**（把现有 geo 软链进去，避免重下 24MB），
root 根本不往 state dir 写东西，属主问题从根上消失。

曾用过 `chown --reference="$stateDir"` 把属主对回动态 UID 的补丁，已随之删除 —— 别再写回来，
正确做法是让 root 压根不碰 state dir。

**验证**：手动 POST `/configs/geo` 返回 204，且 state dir 里 geo 数据库文件的 mtime 刷新。

### 排查流程（从上到下）

1. **确认基础设施**:
   - `ip rule show` — 有 `fwmark 0x1a0a lookup 100`
   - `ip route show table 100` — 有 `local default dev lo`
   - `nft list ruleset` — TPROXY 规则存在
   - `ss -tlnp | grep 7894` — mihomo 在监听
   - `lsmod | grep tproxy` — `nft_tproxy`, `nf_tproxy_ipv4` 已加载

2. **确认流量到达 nftables**: 给 TPROXY 规则加 `counter`，看是否有包匹配

3. **确认 mihomo 能力**: `getpcaps $(pidof mihomo)` 需含 `cap_net_admin`

4. **定位丢包点（关键）**:
   ```bash
   perf trace -e skb:kfree_skb --filter 'reason != 0' -a -- sleep 5
   # 或
   cat /sys/kernel/debug/tracing/events/skb/kfree_skb/format  # 查看可用字段
   echo 1 > /sys/kernel/debug/tracing/events/skb/kfree_skb/enable
   cat /sys/kernel/debug/tracing/trace_pipe
   ```
   如果大量丢包在 `ip_rcv_finish_core` → rp_filter 问题。

5. **验证 rp_filter**:
   ```bash
   sysctl net.ipv4.conf.{all,default,lo}.rp_filter net.ipv4.conf.<lan-if>.rp_filter
   # 有效值 = max(all, 接口)，任何接口 >0 都会导致 TPROXY 丢包
   ```

### 关键设计决策

| 决策 | 原因 |
|------|------|
| 不设 `routing-mark` | nftables 只有 PREROUTING 链，无 OUTPUT 链，mihomo 出站不会被拦截。设了反而会死循环 |
| 不设 `src_valid_mark` | rp_filter=0 时不需要 |
| 用 networkd 而非 sysctl 禁 rp_filter | sysctl `default` 只影响新建接口，对已存在接口无效 |
| DNS 劫持用 `dstnat` + `redirect` | 比 TPROXY 简单，DNS 只需改目标端口 |
| 关 `profile.store-fake-ip` | 首见域名要两次 bbolt Batch（各 10ms MaxBatchDelay + fsync），实测首次 A 查询 26ms → 0.2ms |
| 开 `sniffer` + `parse-pure-ip` | 走 HTTPDNS 的 App（闲鱼/手Q）直接用 IP 建连，实测约 1/4 连接无域名，域名规则全失配 |
| ip6 forward 用 `reject` 而非 `drop` | 静默丢包会让客户端 Happy Eyeballs 干等 1~3s 才回落 IPv4 |
| DNS 劫持链首条 `iif lo return` | 本机 stub(127.0.0.53) 的查询也过 prerouting，被劫进 mihomo 会拿到 fake-ip，而本机没有到 fake-ip 的路由 → 网关自己拨不出去（订阅拉取失败） |
| 网关自身用 resolved DoT，不用 mihomo | 既避开 fake-ip，又不让恢复路径依赖 mihomo 存活 |
| `resolved` 必须开 `DNSStubListener` | 关掉时 resolv.conf 直接写上游 IP，glibc 绕过 resolved 明文查询，DoT 形同虚设 |
| 上游 DNS 只用「IP 字面量 DoH」 | 无需 bootstrap（无明文预解析）、不可被 UDP 投毒；实测复用连接后 7ms，与明文 UDP 53 同速 |
| `direct-nameserver` 单独配 | 直连域名（国内 CDN）不必绕订阅给的远端 DoH（28~40ms），且能拿到就近解析 |
| TPROXY 失败时 fail-closed | 找不到透明 socket 时内核返回 `NFT_BREAK`，只跳过当前规则，不会自动丢包；`tproxy.nix` 紧跟同范围的 TCP/UDP 非 53 端口 `drop` 防止直连泄漏。成功接管时前一条 `accept` 已结束处理；私网绕过和 DNS 重定向保持不变，停止服务也不撤掉规则 |
| dashboard 用 `services.mihomo.webui` | 订阅的 `external-ui-url` 会让 mihomo 运行时从 GitHub 下载解压进 state dir：国内不可靠、内容不固定，还挂在 API 端口对外服务。改指 store 里 pin 住的 zashboard |
| 订阅 sanitize 覆盖全部监听/API 字段 | 订阅是外部输入。`external-controller-unix`/`-pipe` 和 `external-doh-server` 都**不校验 secret**，能开监听或放权限的字段一律 del |
| 换配置后校验 `is-active` 并回滚 `.bak` | `mihomo -t` 只查静态语法；端口占用、节点字段组合非法只在运行时暴露。无人值守必须能自己退回上一份 |
| nft 关键规则常驻 `counter` | 本文排查流程第 2 步就要计数器，事后加要改规则、丢现场 |
| `_module/` 是自足的 NixOS 模块 | 用户打算把它单独公开（2026-12-10）。只用 `config`、`lib`、`pkgs`，不认识本仓的 `inputs`、specialArgs、overlay 包、SOPS 和 aspect；本仓的接法（导出为 `nixosModules.mihomo-gateway`、挂到 `gateway` aspect 并启用）都在 `modules/gateway/default.nix`。`eval-gateway-module` 检查把它放进只有它的最小系统里求值：引入仓内依赖时本仓主机照样求值得过，只有这里会失败 |
| 对外只有 `enable` 与 `environmentFile` | 使用者只需要提供订阅。端口、DNS 上游、网卡匹配、面板等都是固定策略，使用者想改就用 `lib.mkForce` 覆盖对应的标准 NixOS 选项；没有真实需求前不加 option，每多一个旋钮就多一种把网关配坏的办法 |
| 常量放 `constants.nix` 纯 attrs | 只被 `mihomo.nix` 与 `tproxy.nix` 直接 import，`check-tproxy.py` 的流程也读它；理由同上，不做成 option |
| `firewall.enable = false` | nftables 规则全部由 `tproxy.nix` 管理 |
| TPROXY 规则排除 `th dport 53` | DNS 只交给 `mihomo-dns` 的 dstnat。不排除也能工作（mangle 先于 dstnat，NAT 改写胜出），但那是实现细节，不是约定 |
| `Restart=always` + `startLimitIntervalSec=0` | 网关是单点；systemd 默认 10 秒 5 次的限制会把崩溃循环的 Mihomo 永久停在 `failed` |
| 不做 fail-open（不在 `ExecStopPost` 拆表） | 明文绕过 GFW 比显式断网更糟 |
| `external-controller = 0.0.0.0:9090` | 单臂网关没有 WAN 口，通配地址就是 LAN；API 要 `SECRET`，桌面经 LAN 用 zashboard。审计常报，属有意决定，不要收窄到 loopback |
| 订阅 env 的真值在 `secrets/gateway.env`，部署时由调用端解密后送达 | 2026-12-10 用户推翻了 2026-07-29「只在机器上手写」的决定：每次重装、每多一台网关都要重做一遍。`just deploy` 调 `scripts/gateway-env.sh`：在发起部署的机器上解密，核对两个变量齐全、目标主机名相符，内容有变化才改写 `environmentFile`，模块的 path unit 随后重新拉取订阅。模块不知道 SOPS，只读那个文件。在 `mihomo-gateway` 的 QEMU 虚拟机里验证过：新装后首推、内容不变、轮换密钥，以及缺变量、缺文件、主机名不符时的拒绝 |
| 网关上不跑 sops-nix，也不放解密身份 | `sops-install-secrets` 不在 nixpkgs，官方缓存和 USTC 镜像都没有；从 Mac 部署时网关自己构建，要联网下载 Go 依赖来编译，过不了下面的重建自给性检查。照 `sops-key.sh` 的流程放上去的身份还能解开 `secrets/workstation.yaml`，而密文在公开仓库里；agenix 同样要在网关上留一把身份 |
| 模块不创建 env 文件所在的目录，也不改它的权限 | 文件归放置它的一方：本仓是部署脚本（自己建目录、写成 0600），别人可能是 sops-nix 的 `/run/secrets`。模块用 tmpfiles 去动一个不归它管的路径，换个放法就会出错 |
| 订阅脚本 `systemctl restart mihomo \|\| true` | 脚本开着 errexit，restart 失败会直接退出，下方回滚永远走不到 |
| `wait_healthy` 轮询约 10 秒 | `RestartSec=5s` 时单次 `is-active` 可能撞上崩溃循环里的 `activating`，误判成功 |
| `mihomo -t` 在独立临时目录跑 | 在 state dir 里以 root 校验会留下 root 所有的 geo/cache.db，`geo-auto-update` 随后失败 |
| 订阅脚本不加 `flock` | systemd 本就串行同一 unit 的 job，timer、path unit 与手动 start 不会重叠 |
| 不调 socket buffer sysctl | 内核已有 4 MiB 上限；订阅出站是 ss/vless，本机不跑 quic-go，不会要 7 MiB。换 hysteria2/tuic 且 journal 真出现告警再说 |
| 网关不进 tailnet | 加固的单点上不跑外部控制面；网关自身出站按设计不走代理，穿 GFW 的 Tailscale 也不稳定。经 LAN 访问 |
| 网关不为主题做任何特殊处理 | 网关自身出站不走代理，从 Mac 部署时由网关自己构建，闭包必须只靠官方缓存（及 USTC 镜像）取齐；主题成品在 `catppuccin.cachix.org`、源码在 GitHub，两头都够不着。解法放在 `modules/catppuccin.nix`，对六台机器一视同仁：源码在求值时下载（store 路径与构建时下载的相同），随 derivation 从发起部署的机器拷来；构建用的 `whiskers` 取 nixpkgs 的包，官方缓存里有。实测只留官方缓存时，网关要自己联网下载的定长输出为 0 个，root 的用户环境与另两台服务器是同一个 derivation。只改网关的做法用过两种，都已换掉，不要改回去：整体关掉 `catppuccin.autoEnable`（网关没有主题）；在 `hosts/mihomo-gateway` 里单独覆盖 `catppuccin.sources`（规则只有网关在用，其余机器仍靠 cachix 和求值时构建） |
| 只加固网关 | 威胁模型不对称：网关面对 GFW（只用加密 DNS、净化外部输入、沙箱化 unit）；日用机以便利为先，不要"加固"它们 |

### 重建自给性检查

给网关或每台机器共用的 `base` 层加任何东西之前、更新 `catppuccin` 输入之后，确认网关仍能只靠官方缓存重建。把 derivation 拷进空 store 做 dry-run，`will be built` 里不能出现 `-source.drv` 这类要联网下载的定长输出，也不能出现 `catppuccin-whiskers` 或 cargo 相关的构建（它应当在 `will be fetched` 里）。HM 生成的配置文件、unit 和 `catppuccin-bat` 这类主题包属于本地构建，不算：

```bash
drv=$(nix eval --raw .#nixosConfigurations.mihomo-gateway.config.system.build.toplevel.drvPath)
store='local?root=/tmp/gateway-empty-store'
nix copy --derivation --to "$store" "$drv"
nix build --dry-run --store "$store" --option substituters https://cache.nixos.org "$drv^out"
```

### 隔离故障回归

`check-tproxy.py` 在三个临时网络命名空间中加载仓库实际规则，验证 TCP/UDP 的正常拦截、无监听及停止监听时阻断、私网绕过和 DNS 重定向；不停止线上 Mihomo，也不改宿主机网络。Linux 仓库根目录执行，需 sudo：

```bash
nix shell nixpkgs#python3 nixpkgs#nftables nixpkgs#iproute2 nixpkgs#util-linux nixpkgs#procps -c bash --noprofile --norc
nix eval --impure --json --expr '
  let f = builtins.getFlake (toString ./.); in {
    ruleset = f.nixosConfigurations.mihomo-gateway.config.networking.nftables.ruleset;
    constants = import ./modules/gateway/_module/constants.nix;
  }
' | sudo env "PATH=$PATH" unshare --net python3 .agents/skills/mihomo/check-tproxy.py
```

内核语义见 [`nft_tproxy_eval_v4`](https://github.com/torvalds/linux/blob/master/net/netfilter/nft_tproxy.c)：socket 缺失或不透明时返回 `NFT_BREAK`，因此只保持 TPROXY 规则常驻不足以保证 fail-closed。

### IP_TRANSPARENT 确认

mihomo 源码 `listener/tproxy/setsockopt_linux.go` 对 TCP 和 UDP 都设置了 `IP_TRANSPARENT`。`tproxy-port` 配置项和 `listeners` 配置项走同一代码路径 —— 这是上游实现背景；本项目只用 `tproxy-port`，订阅里的 `listeners` 会被 sanitize 删掉。

## 查阅方法论

**关键**: 文档和源码需要交叉验证，两者都不完整。

1. **先查文档** - wiki.metacubex.one/config/ 获取配置选项和示例
2. **再查源码** - 验证实际默认值和行为
   - `config/config.go` - 配置结构定义
   - `main.go` - CLI 参数
   - `hub/executor/` - 运行时行为
3. **交叉验证** - 源码显示实际默认值，文档显示推荐用法
