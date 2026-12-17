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

## 本仓的网关模块

`modules/gateway/_module/` 是一个自足的 NixOS 模块，`default.nix` 的文件头就是它的说明书。

| 文件 | 内容 |
| --- | --- |
| `mihomo.nix` | Mihomo 服务与订阅：拉取 → 展开锚点 → 白名单净化 → 合并 `baseConfig` → `mihomo -t` → 换上并观察 10 秒 → 起不来就回滚（中途被打断，下一次运行接着验）；定时拉取与失败重试 |
| `tproxy.nix` | 内核参数、nftables（TCP/UDP 走 TPROXY，DNS 走 dstnat）、策略路由 |
| `network.nix` | networkd 与 resolved（网关自己的解析） |
| `constants.nix` | TPROXY 7894、mixed 7890、DNS 1053、fwmark 6666（0x1a0a）、路由表 100 |
| `test/` | 三台虚拟机的行为测试，即 `checks.gateway` |

运行中的配置是 `/var/lib/mihomo/config.yaml`（`/etc/mihomo` 只放 env）。订阅里只有 `subscriptionKeys` 白名单内的键生效，其中与 `baseConfig` 重名的由 `baseConfig` 盖掉，`secret` 取自 env。被丢掉的键在日志里：

```bash
journalctl -u mihomo-subscribe -o cat | grep 'Ignoring subscription keys'
```

## TPROXY 排查手册

### src_valid_mark 陷阱（旧称 rp_filter 陷阱，2026-12-10 重新实测）

**症状**: DNS 返回 fake-ip 正常，私网直通也正常，但所有被接管的 TCP 超时、UDP 没有回包。nftables 的 TPROXY 规则有计数，mihomo 却看不到流量。

**根因**: `net.ipv4.conf.all.src_valid_mark=1` 时，内核做源地址校验（`fib_validate_source`）也带着包上的 fwmark 查路由。被 TPROXY 规则打过标的包于是查进 100 号表，那里只有一条 `local default`，结果是 `RTN_LOCAL`；`accept_local` 没开，源地址被判成伪造，包被丢掉。这与 rp_filter 的取值无关：有自定义策略规则时，rp_filter=0 也要做这项校验。

谁会打开它：

- Tailscale：netfilter 开着（默认）时固定写 1，见 1.104.7 的 `wgengine/router/osrouter/router_linux.go`；`ovh-dev` 上实测就是 1。
- wg-quick：配置里有默认路由时（`wg-quick` 脚本的 `add_default`）。

**修复**: `tproxy.nix` 在 100 号表的规则前加了一条 `fwmark 0x1a0a iif lo lookup main`（优先级 99）。源地址校验和本机发出的包查路由时 iif 都是 lo，于是走主表；只有真从网口进来、带着标记的包才落到 100 号表。

**实测**（内核 6.18，`test/` 的三机环境，客户端与网关同网段）:

| 条件 | 被接管的 TCP/UDP |
| --- | --- |
| `src_valid_mark=0`；LAN 口、lo、all 的 rp_filter 各取 0/1/2 | 通 |
| `src_valid_mark=1`，没有 99 号规则，rp_filter 取 0 或 2 | 全断 |
| `src_valid_mark=1`，没有 99 号规则，LAN 口 `accept_local=1` | 通（网上流传的解法，代价是放宽源地址校验，没采用） |
| `src_valid_mark=1`，有 99 号规则，rp_filter 取 0/1/2 | 通 |

旧版这一节把原因写成「接口的 rp_filter 大于 0 就会丢 TPROXY 的包」，并据此在 networkd 里逐接口关 rp_filter。这个说法复现不出来：单臂网关上的包从哪个口来就从哪个口回，严格模式也过得去。旧记录里的丢包位置 `ip_rcv_finish_core` 与上面的根因相符，源地址校验失败和 rp_filter 失败都在那里丢。那三处 rp_filter 配置已删，systemd 给接口的默认值是 2。

### ICMP redirect（2026-12-10 实测）

单臂网关转发的包从进来的网口再出去，内核默认会给客户端回一个 ICMP redirect（「下一跳直接找路由器」）。ICMP 不归 TPROXY 管、由网关原样转发，所以客户端只要 ping 过一个公网地址就可能收到 redirect：

```
From 192.168.1.2 icmp_seq=2 Redirect Host(New nexthop: 192.168.1.3)
$ ip route get 203.0.113.10
203.0.113.10 via 192.168.1.3 dev eth1 src 192.168.1.1
    cache <redirected> expires 298sec
```

之后五分钟里客户端到这个 IP 的 TCP/UDP 都绕开网关直连。`tproxy.nix` 把 `send_redirects` 的 `all` 和 `default` 都关掉（生效值是 `all` 与接口值取或）。网关上 `nstat -az IcmpOutRedirects` 应当一直是 0。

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
   - `ip rule show` — 有 `99: from all fwmark 0x1a0a iif lo lookup main` 和 `100: from all fwmark 0x1a0a lookup 100`
   - `ip route show table 100` — 有 `local default dev lo`
   - `nft list ruleset` — 有 `ip mihomo` 和 `ip mihomo-dns` 两张表
   - `ss -tlnp | grep 7894` — mihomo 在监听
   - `lsmod | grep tproxy` — `nft_tproxy`, `nf_tproxy_ipv4` 已加载

2. **看计数器**: `nft list table ip mihomo`。`tproxy` 那条在涨说明流量到了规则；紧跟的 `drop` 在涨说明 Mihomo 没在监听。

3. **确认 mihomo 能力**: `getpcaps $(pidof mihomo)` 需含 `cap_net_admin` 和 `cap_net_bind_service`

4. **定位丢包点（关键）**:
   ```bash
   perf trace -e skb:kfree_skb --filter 'reason != 0' -a -- sleep 5
   # 或
   cat /sys/kernel/debug/tracing/events/skb/kfree_skb/format  # 查看可用字段
   echo 1 > /sys/kernel/debug/tracing/events/skb/kfree_skb/enable
   cat /sys/kernel/debug/tracing/trace_pipe
   ```

5. **丢在 `ip_rcv_finish_core`**: 源地址校验没过。看 `sysctl net.ipv4.conf.all.src_valid_mark` 和第 1 步的 99 号规则在不在，见上面的 src_valid_mark 一节。

### 关键设计决策

每一行都带着依据，方便重新检验。用户的要求（2026-12-10）是旧文档不必强制遵循：拿到新的实测或源码证据就推翻，并把这里改成新的结论，不要让两种说法并存。

| 决策 | 原因 |
|------|------|
| 不设 `routing-mark` | 规则只挂 prerouting，Mihomo 自己的出站本来就不经过；订阅里的 `routing-mark` 不在白名单内。本机发出的包即使带着 6666（比如节点自带 `routing-mark`），99 号策略规则也让它照常走主表 |
| 标记只改从网络进来的包的路由（99 号规则） | 见 src_valid_mark 一节。原先链首的 `meta mark 0x1a0a return` 防的是「本机带标记的包被策略路由送回本机、再被 TPROXY 接住」的环路；有了 99 号规则这种包直接走主表，那条规则跑完整套测试计数为 0，已删 |
| 不配 rp_filter | 实测 0/1/2 都不影响接管，见 src_valid_mark 一节 |
| 关 `send_redirects` | 见 ICMP redirect 一节 |
| 只接管 TCP 与 UDP，其余协议原样转发 | TPROXY 管不了 ICMP、ESP、GRE；原样转发让 ping 真实 IP 和局域网里的 VPN 客户端照常工作。订阅用 fake-ip 时 ping 域名打到假地址，不通是正常的 |
| DNS 劫持用 `dstnat` + `redirect` | 比 TPROXY 简单，DNS 只需改目标端口 |
| DNS 劫持链不需要 `iif lo return` | 本机发出的连接在 output 钩子就定下了 NAT 绑定，回环进 prerouting 时不再查 nat 链。去掉这条规则测试照过；给本机加一条 output 劫持，网关自己才会解析到 fake-ip。旧说法「本机 stub 的查询也过 prerouting 被劫持」不成立，规则已删 |
| 不配 ip6 规则 | `net.ipv6.conf.all.forwarding=0` 时内核在 netfilter 之前就丢弃要转发的 IPv6 包：原来 `ip6 mihomo` 表里的 reject 规则计数始终为 0，已删。网关不发 RA，客户端不会把它当 IPv6 路由；Mihomo 的 DNS 也不返回 AAAA |
| 关 `profile.store-fake-ip` | 首见域名要两次 bbolt Batch（各 10ms MaxBatchDelay + fsync），实测首次 A 查询 26ms → 0.2ms |
| 开 `sniffer` + `parse-pure-ip` | 走 HTTPDNS 的 App（闲鱼/手Q）直接用 IP 建连，实测约 1/4 连接无域名，域名规则全失配 |
| 网关自身用 resolved DoT，不用 mihomo | 既避开 fake-ip，又不让恢复路径依赖 mihomo 存活 |
| 不采用网络下发的 DNS | 路由器给的是明文 DNS。DHCPv4、DHCPv6 和 RA 三个来源的 `UseDNS` 都关；测试只覆盖 DHCPv4，测试网络里没有 RA |
| `resolved` 必须开 `DNSStubListener` | 关掉时 resolv.conf 直接写上游 IP，glibc 绕过 resolved 明文查询，DoT 形同虚设 |
| 上游 DNS 只用「IP 字面量 DoH」 | 无需 bootstrap（无明文预解析）、不可被 UDP 投毒；实测复用连接后 7ms，与明文 UDP 53 同速 |
| `direct-nameserver` 单独配 | 直连域名（国内 CDN）不必绕订阅给的远端 DoH（28~40ms），且能拿到就近解析 |
| TPROXY 失败时 fail-closed | 找不到透明 socket 时内核返回 `NFT_BREAK`（[`nft_tproxy_eval_v4`](https://github.com/torvalds/linux/blob/master/net/netfilter/nft_tproxy.c)），只跳过当前规则，不会自动丢包；`tproxy.nix` 紧跟同范围的 TCP/UDP 非 53 端口 `drop` 防止直连泄漏。成功接管时前一条 `accept` 已结束处理；私网绕过和 DNS 重定向保持不变，停止服务也不撤掉规则 |
| 不为「规则没加载」另做 fail-closed | 规则在构建时已经用 `nft --check` 验过（NixOS 的 `checkRuleset`），`nftables.service` 在网络起来之前加载，切换配置时是原子替换。把转发开关绑到 nftables 上要多一个 unit，防的只剩手动 `systemctl stop nftables` |
| dashboard 用 `services.mihomo.webui` | 订阅的 `external-ui-url` 会让 mihomo 运行时从 GitHub 下载解压进 state dir：国内不可靠、内容不固定，还挂在 API 端口对外服务。改指 store 里 pin 住的 zashboard |
| 订阅净化用白名单 | 订阅是外部输入。旧做法是逐个 `del` 已知的危险键，漏掉了 `ss-config`、`vmess-config`、`tuic-server`（各自能开一个入站监听）和 `iptables`（开了 Mihomo 直接 `os.Exit(2)`），上游每加一个同类键还得跟着补。现在只留描述节点、分组、规则与解析策略的键；`external-controller-unix`/`-pipe`、`external-doh-server` 这些**不校验 secret** 的入口同样进不来 |
| 净化前先展开 YAML 锚点 | 手写的订阅常把模板放在顶层的锚点里（`p: &p {...}`），再用 `<<: *p` 引用。白名单丢掉模板所在的键之后引用悬空，Mihomo 解析不了，整份订阅被拒（2026-12-11 复现）。展开时带 `--yaml-fix-merge-anchor-to-spec`：yq 默认让合并进来的键盖过写明的键，与 YAML 规范相反，也与 Mihomo 用的 go-yaml 相反（`decode.go` 的 `merge` 先把写明的键记进 `mergedFields`） |
| 一个节点都没有的订阅不认 | 订阅站用 200 回一段 JSON 报错时，它是合法的 YAML 映射，净化后只剩 `baseConfig`，`mihomo -t` 能过，换上去网关就成了全部直连的路由器（2026-12-11 复现）。HTML 和空响应本来就过不了「必须是映射」这一关 |
| `CONFIG_URL` 与 `SECRET` 缺一不可 | API 监听在局域网上，没有 secret 就是一个无认证的控制面。缺任何一个订阅脚本都报错退出，现有配置不动 |
| 订阅地址不进进程参数 | 地址里带着订阅 token。curl 用 `--variable %CONFIG_URL --expand-url` 自己从环境变量取，`/proc/<pid>/cmdline` 里看不到；`--globoff` 让地址里的 `[]{}` 按字面发出 |
| geo 自动更新由 `baseConfig` 打开 | Mihomo 的 `geo-auto-update` 默认是 false（源码），以前靠订阅自带这个开关。订阅一条 geo 规则都不用时，state dir 里没有库文件，Mihomo 每次启动记一行 `[GEO] Get GEO database update time error` 就不再管它（测试里的订阅就是这样），无害 |
| 拉取失败用单独的 timer 重试 | 上游还没通或订阅站暂时不可达时，过一会儿多半就好；校验不过或起不来的订阅再拉也是同一份，留给 6 小时一次的定时拉取（它的基准是订阅 unit 上次开始运行的时刻，与成败无关：systemd 262 的 `src/core/timer.c` 取 `inactive_exit_timestamp` 与 `last_trigger` 中较晚的一个，所以失败之后照常排着）。不用 `Restart=`：处在 auto-restart 等待里的 oneshot 会把新的 start 请求排到等待结束，改好 env 再部署要干等。`mihomo-subscribe-retry.timer` 是 `OnUnitInactiveSec`，脚本在拉取失败时启动它、拉到时停掉它 |
| 拉取期间换掉的 env 由脚本结束时自己补一次 | path unit 在它触发的 unit 运行期间不监视文件，结束后对 `PathChanged` 也不补查（systemd 262 的 `src/core/path.c`：`path_enter_waiting` 见到被触发的 unit 在跑就 `path_unwatch`；`path_spec_check_good` 在 `from_trigger_notify` 时不算数）。一次拉取要几秒，订阅站不通时带着 curl 的重试要几分钟，这期间换掉的 env 原本得等下一轮定时拉取。脚本开头记下 env 的 sha256，结束时不一样就 `systemctl --no-block restart` 自己；这一步排在清理之后，打断不了换配置和回滚。restart 会先向这次运行发 SIGTERM，脚本在发出请求前忽略它，这一次才按自己的结果退出：不然 oneshot 被信号结束会记成 `Failed with result 'signal'`（实测）。剩下的空当在两头，各几毫秒：systemd 读完 env 到脚本取摘要之间，脚本比对完到 path unit 重新监视之间 |
| 换配置后校验 `is-active` 并回滚 `.bak` | `mihomo -t` 只查静态语法；端口占用、节点字段组合非法只在运行时暴露。无人值守必须能自己退回上一份 |
| 从换上去到出结果，盘上留着 `config.yaml.unverified` | 观察的 10 秒里运行可能被打断：`just deploy` 先送 env 再切换，env 触发的这一次还没出结果，切换若改到这个 unit 就先停掉它再启动（nixpkgs 的 `switch-to-configuration-ng`，`handle_modified_unit`：状态不是 inactive 的 unit 都这样处理，activating 的 oneshot 也算）；另外还有关机和断电。打断之后盘上是没验过的新配置，下一次拉到同一份、与盘上一样，原先会走「没有变化」的捷径，起不来的配置从此没人回滚（2026-12-11 在测试里复现：再跑一次的日志是 `No changes; skip restart`，订阅 unit 报成功，Mihomo 一直起不来）。标记在备份写完之后、改名之前建，出结果（留下或回滚完）才删；脚本开头见到它，先重启 Mihomo 把盘上那份验完，再做别的，所以不依赖这时订阅站还连得上。回滚也是同目录写好再改名，半路打断留不下半份配置 |
| nft 关键规则常驻 `counter` | 本文排查流程第 2 步就要计数器，事后加要改规则、丢现场 |
| `_module/` 是自足的 NixOS 模块 | 用户打算把它单独公开（2026-12-10）。只用 `config`、`lib`、`pkgs`，不认识本仓的 `inputs`、specialArgs、overlay 包、SOPS 和 aspect；本仓的接法（导出为 `nixosModules.mihomo-gateway`、挂到 `gateway` aspect 并启用、定义 `checks.gateway`）都在 `modules/gateway/default.nix`。测试用不带本仓 overlay 的 nixpkgs 跑，模块一旦依赖仓内的东西就在那里求值失败 |
| 对外只有 `enable` 与 `environmentFile` | 使用者只需要提供订阅。网关成立所必需的设置是硬定义，和别的模块冲突时求值报错；随站点而变的偏好是 `lib.mkDefault`，直接赋值就能改：网卡匹配与 DHCP、本机的上游 DNS、TCP 调优、面板、拉取与重试间隔、日志保留。没有真实需求前不加 option，每多一个旋钮就多一种把网关配坏的办法 |
| `networking.useDHCP = false` 是硬定义 | `nixos-generate-config` 生成的硬件配置里是 `mkDefault true`，写成 `mkDefault false` 两个同级的值会冲突 |
| 常量放 `constants.nix` 纯 attrs | 只被 `mihomo.nix`、`tproxy.nix` 和测试 import；理由同上，不做成 option |
| `firewall.enable = false` | nftables 规则全部由 `tproxy.nix` 管理 |
| TPROXY 规则排除 `th dport 53` | DNS 只交给 `mihomo-dns` 的 dstnat。不排除也能工作（mangle 先于 dstnat，NAT 改写胜出），但那是实现细节，不是约定 |
| `Restart=always` + `startLimitIntervalSec=0` | 网关是单点；systemd 默认 10 秒 5 次的限制会把崩溃循环的 Mihomo 永久停在 `failed` |
| 不做 fail-open（不在 `ExecStopPost` 拆表） | 明文绕过 GFW 比显式断网更糟 |
| `external-controller = 0.0.0.0:9090` | 单臂网关没有 WAN 口，通配地址就是 LAN；API 要 `SECRET`，桌面经 LAN 用 zashboard。审计常报，属有意决定，不要收窄到 loopback |
| 订阅 env 的真值在 `secrets/gateway.env`，部署时由调用端解密后送达 | 2026-12-10 用户推翻了 2026-07-29「只在机器上手写」的决定：每次重装、每多一台网关都要重做一遍。`just deploy`/`deploy-boot` 调 `scripts/gateway-env.sh`：在发起部署的机器上解密，核对两个变量齐全、目标主机名相符，再交给目标端的 `scripts/secret-install.sh`（校验和不符不落盘，内容没变不碰文件，同目录改名替换）；模块的 path unit 随后重新拉取订阅。模块不知道 SOPS，只读那个文件。在 `mihomo-gateway` 的 QEMU 虚拟机里验证过：新装后首推、内容不变、轮换密钥，以及缺变量、缺文件、主机名不符时的拒绝 |
| 网关上不放解密身份 | 用主机 SSH key 当接收者的 agenix 是走得通的（只需要 nixpkgs 里的 age，身份也只解得开发给它的那一份），没走它是因为主机 key 装机时才生成：每次重装都要拿新公钥重新加密，正是用户想去掉的重复劳动；预置主机 key 又等于多保管一份私钥。sops-nix 另有一层障碍：`sops-install-secrets` 不在 nixpkgs，官方缓存和 USTC 镜像都没有，网关给自己构建时要联网下载 Go 依赖，过不了下面的重建自给性检查；照 `sops-key.sh` 的流程放上去的身份还能解开 `secrets/workstation.yaml`，而密文在公开仓库里。调用端送达不需要网关有任何身份，重装后第一次 `just deploy` 就恢复。代价：只有 `just deploy`/`deploy-boot` 会送 env，env 也不随 generation 回滚 |
| 模块不创建 env 文件所在的目录，也不改它的权限 | 文件归放置它的一方：本仓是部署脚本（自己建目录、写成 0600），别人可能是 sops-nix 的 `/run/secrets`。模块用 tmpfiles 去动一个不归它管的路径，换个放法就会出错 |
| 订阅脚本 `systemctl restart mihomo \|\| true` | 脚本开着 errexit，restart 失败会直接退出，下方回滚永远走不到 |
| `wait_healthy` 轮询约 10 秒 | `RestartSec=5s` 时单次 `is-active` 可能撞上崩溃循环里的 `activating`，误判成功 |
| `mihomo -t` 在独立临时目录跑 | 在 state dir 里以 root 校验会留下 root 所有的 geo/cache.db，`geo-auto-update` 随后失败 |
| 订阅脚本不加 `flock` | systemd 本就串行同一 unit 的 job，timer、path unit 与手动 start 不会重叠 |
| 不调 socket buffer sysctl | 内核已有 4 MiB 上限；订阅出站是 ss/vless，本机不跑 quic-go，不会要 7 MiB。换 hysteria2/tuic 且 journal 真出现告警再说 |
| 网关不进 tailnet | 加固的单点上不跑外部控制面；网关自身出站按设计不走代理，穿 GFW 的 Tailscale 也不稳定。经 LAN 访问。Tailscale 打开的 `src_valid_mark` 现在弄不坏接管（99 号规则），但这个决定不变 |
| 网关不为主题做任何特殊处理 | 网关自身出站不走代理，从 Mac 部署时由网关自己构建，闭包必须只靠官方缓存（及 USTC 镜像）取齐；主题成品在 `catppuccin.cachix.org`、源码在 GitHub，两头都够不着。解法放在 `modules/catppuccin.nix`，对所有主机一视同仁：源码在求值时下载（store 路径与构建时下载的相同），随 derivation 从发起部署的机器拷来；构建用的 `whiskers` 取 nixpkgs 的包，官方缓存里有。实测只留官方缓存时，网关要自己联网下载的定长输出为 0 个，root 的用户环境与 `ovh-server` 是同一个 derivation。只改网关的做法用过两种，都已换掉，不要改回去：整体关掉 `catppuccin.autoEnable`（网关没有主题）；在 `hosts/mihomo-gateway` 里单独覆盖 `catppuccin.sources`（规则只有网关在用，其余机器仍靠 cachix 和求值时构建） |
| 只加固网关 | 威胁模型不对称：网关面对 GFW（只用加密 DNS、净化外部输入、沙箱化 unit）；日用机以便利为先，不要"加固"它们 |

### 重建自给性检查

给网关或每台机器共用的 `base` 层加任何东西之前、更新 `catppuccin` 输入之后，确认网关仍能只靠官方缓存重建。把 derivation 拷进空 store 做 dry-run，`will be built` 里不能出现 `-source.drv` 这类要联网下载的定长输出，也不能出现 `catppuccin-whiskers` 或 cargo 相关的构建（它应当在 `will be fetched` 里）。HM 生成的配置文件、unit 和 `catppuccin-bat` 这类主题包属于本地构建，不算：

```bash
drv=$(nix eval --raw .#nixosConfigurations.mihomo-gateway.config.system.build.toplevel.drvPath)
store='local?root=/tmp/gateway-empty-store'
nix copy --derivation --to "$store" "$drv"
nix build --dry-run --store "$store" --option substituters https://cache.nixos.org "$drv^out"
```

### 行为测试（`checks.gateway`）

`_module/test/` 起三台 NixOS 虚拟机（客户端、网关、路由器兼假公网），跑真的 Mihomo、nftables 和 networkd；网关节点只导入并启用模块，和真机一样只有一个网口、地址靠 DHCP。只在 x86_64-linux 上有，需要 KVM，约两分半。`just check` 会带上它，单独跑：

```bash
nix build -L .#checks.x86_64-linux.gateway
```

覆盖的行为，一条一个子测试：env 放好之前直连兜底且不开 API；env 放好后自动拉取；TCP/UDP（含目标端口低于 1024 的 UDP）由 Mihomo 代发；私网目的地址只转发；`src_valid_mark` 打开时照常接管；ICMP 原样转发且不发 redirect；任何服务器的 DNS 查询都被接管（UDP、TCP、fake-ip、无 AAAA）而网关自己的解析不受影响；订阅改不了监听、API 和本机网络；直连 IP 的请求按嗅探到的域名匹配；订阅里的锚点与合并键照原意展开；IPv6 不转发；Mihomo 停着时不放行；原地改 env 换 `SECRET`；校验不过的订阅不生效；订阅站回的报错不当成订阅；起不来就回滚；换到一半被打断，下一次运行接着出结果；拉取失败后自己重试；拉取期间换掉的 env 不会漏掉；env 缺变量时报错。

每条断言都用变异确认过：把模块里对应的那一处改坏，测试必须失败。

| 改坏的地方 | 失败的表现 |
| --- | --- |
| 去掉 `CAP_NET_BIND_SERVICE` | 发往 UDP 123 的包没有回包 |
| 去掉 `AF_NETLINK` | UDP 经 DIRECT 发不出去 |
| 去掉 `PrivateUsers = false` | 第一个子测试就超时：Mihomo 设不上 `IP_TRANSPARENT` |
| 去掉兜底的 `drop` | Mihomo 停着时请求照样通 |
| 去掉 99 号策略规则 | `src_valid_mark=1` 后请求超时 |
| 去掉 `send_redirects = 0` | `IcmpOutRedirects` 读到 4 |
| 给本机加一条 output 的 DNS 劫持 | 网关自己解析到 `198.18.0.4` |
| 白名单放进 `ss-config` | 9995 端口在监听 |
| 去掉展开锚点那一步 | 订阅整份被拒，等不到 API |
| 展开时不带 `--yaml-fix-merge-anchor-to-spec` | 写明走 DIRECT 的分组被模板里的 REJECT 盖掉，请求被拒 |
| 去掉「没有节点就不认」 | 一段 JSON 报错被当成订阅换了上去 |
| 不忽略 DHCP 下发的 DNS | `resolvectl dns eth1` 多出路由器的地址 |
| 不删 `dns.listen-routing-mark` | 客户端的 DNS 查询没有应答 |
| 开头不查 `unverified` 标记 | 被打断后留在盘上的坏配置没有人回滚 |
| 等拉取并校验过了才查 `unverified` 标记 | 订阅站连不上时，那份坏配置照样没有人回滚 |
| 去掉结束时对 env 的比对 | 拉取期间换上的 `SECRET` 一直不生效，API 回 401 |
| 重排之前不忽略 SIGTERM | 先跑完的那一次在日志里记成 `code=killed, status=15/TERM` |

改模块的行为时同步加子测试，并先确认模块没改之前它会失败。一条去掉后测试照过的规则，要么是测试漏了，要么是死规则：`iif lo return`、`ip6 mihomo` 表和 `meta mark … return` 都是这样查出来的。想看内核到底怎么处理，就在测试脚本里临时插一段探针（改 sysctl、读 `nft list table` 的计数、`nstat`），比推理可靠。

### IP_TRANSPARENT 确认

mihomo 源码 `listener/tproxy/setsockopt_linux.go` 对 TCP 和 UDP 都设置了 `IP_TRANSPARENT`。`tproxy-port` 配置项和 `listeners` 配置项走同一代码路径 —— 这是上游实现背景；本项目只用 `tproxy-port`，订阅里的 `listeners` 不在白名单内。

## 查阅方法论

**关键**: 文档和源码需要交叉验证，两者都不完整。

1. **先查文档** - wiki.metacubex.one/config/ 获取配置选项和示例
2. **再查源码** - 验证实际默认值和行为
   - `config/config.go` - 配置结构定义
   - `main.go` - CLI 参数
   - `hub/executor/` - 运行时行为
3. **交叉验证** - 源码显示实际默认值，文档显示推荐用法
