# 单臂透明代理网关：Mihomo 接管经它转发的 TCP/UDP 与 DNS；订阅定时拉取，净化、校验后才生效，起不来就回滚。
# 自足的 NixOS 模块，只依赖 nixpkgs（按 nixos-unstable 维护）：导入后启用，再把订阅地址写进 environmentFile。
#
# 启用后整台机器按网关配置，前提是它只接在一个可信的局域网里，没有公网接口：
# - networkd、resolved 与 nftables 归本模块，NixOS 防火墙关闭；
# - 向局域网开放 7890（不认证的代理入口）、9090（API 与面板，凭 SECRET）和 1053（DNS）；
# - 只接管 TCP 与 UDP，ICMP 等其余协议原样转发：订阅用 fake-ip 时，ping 一个域名打到的是假地址，不通是正常的；
# - 只转发 IPv4。局域网里另有路由器下发 IPv6 时，客户端的 IPv6 流量根本不经过网关。Mihomo 的 DNS 不返回 AAAA，
#   客户端的 DNS 查询只要走的是 IPv4，按域名访问的连接就只走 IPv4；路由器若还下发了 IPv6 的 DNS 服务器，
#   客户端可能从那里拿到 AAAA 而绕开网关，这时要在路由器上关掉 IPv6 或它的 DNS 下发。
#
# 网关成立所必需的设置是硬定义，和别的模块冲突时求值报错；随站点而变的偏好（网卡匹配与 DHCP、本机的上游 DNS、
# TCP 调优、面板、拉取与重试间隔、日志保留）是 mkDefault，直接赋值就能改。DNS 上游和 geo 镜像的默认值面向中国大陆。
# test/ 是整套行为的虚拟机测试。
{ lib, ... }:

{
  imports = [
    ./mihomo.nix
    ./network.nix
    ./tproxy.nix
  ];

  options.services.mihomo-gateway = {
    enable = lib.mkEnableOption "Mihomo 单臂透明代理网关";

    environmentFile = lib.mkOption {
      # 凭据不能进 store：只接受 store 之外的绝对路径字符串。
      type = lib.types.externalPath;
      default = "/etc/mihomo/env";
      example = lib.literalExpression ''config.sops.secrets."mihomo.env".path'';
      description = ''
        含凭据的 dotenv 文件，使用者唯一要提供的东西，两个变量缺一不可：

        - `CONFIG_URL`：订阅地址，内容是 Mihomo（Clash）格式的配置。其中只有节点、分组、规则和解析策略生效，
          监听、API、认证和本机网络一类的键一律忽略；一个节点都没有的内容（比如订阅站回的报错）不会生效。
        - `SECRET`：external-controller API 与面板（`http://<网关>:9090/ui`）的访问密钥。

        模块只读取这个文件，不创建也不改权限：手写，或交给 sops-nix、agenix、部署工具放置，
        保持仅 root 可读。文件被改写或替换后自动重新拉取订阅；新装的网关在文件放好之前以直连的兜底配置运行。
      '';
    };
  };
}
