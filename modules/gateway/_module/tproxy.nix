{ config, lib, ... }:

let
  constants = import ./constants.nix;
  inherit (constants)
    tproxyPort
    dnsPort
    routingMark
    routingTable
    ;
in
{
  config = lib.mkIf config.services.mihomo-gateway.enable {
    boot.kernel.sysctl = {
      "net.ipv4.ip_forward" = 1;

      # 进出同一个网口的转发会让内核发 ICMP redirect，教客户端绕开网关直连下一跳。
      # 生效值是 all 与接口值取或；写 default 会同步到没被单独改过的现有接口。
      "net.ipv4.conf.all.send_redirects" = 0;
      "net.ipv4.conf.default.send_redirects" = 0;

      # 只转发 IPv4。IPv6 转发关着时内核在到达 netfilter 之前就把包丢了，不需要再配规则。
      "net.ipv6.conf.all.forwarding" = 0;
      "net.ipv6.conf.default.forwarding" = 0;

      # 保留空闲长连接的 cwnd，避免突发流量重新慢启动。
      "net.ipv4.tcp_slow_start_after_idle" = lib.mkDefault 0;

      "net.core.default_qdisc" = lib.mkDefault "fq";
      "net.ipv4.tcp_congestion_control" = lib.mkDefault "bbr";
    };

    networking.nftables = {
      enable = true;
      ruleset = ''
        table ip mihomo {
          chain prerouting {
            type filter hook prerouting priority mangle; policy accept;

            ip daddr { 127.0.0.0/8, 10.0.0.0/8, 100.64.0.0/10, 169.254.0.0/16, 172.16.0.0/12, 192.168.0.0/16, 224.0.0.0/4, 240.0.0.0/4 } return
            fib daddr type { local, broadcast, multicast } return
            # DNS 留给 mihomo-dns dstnat；不依赖 TPROXY/NAT 的处理顺序。
            meta l4proto { tcp, udp } th dport != 53 counter \
              tproxy ip to 127.0.0.1:${toString tproxyPort} meta mark set ${toString routingMark} accept
            # TPROXY 找不到透明 socket 时只跳过当前规则，兜底丢弃防止直连泄漏。
            meta l4proto { tcp, udp } th dport != 53 counter drop
          }
        }

        # 只劫持 IPv4 DNS；IPv6 不转发。
        table ip mihomo-dns {
          chain prerouting {
            type nat hook prerouting priority dstnat; policy accept;

            # 只作用于转发进来的查询：本机发出的连接在 output 就定下了 NAT 绑定，回环进来时不再查这条链。
            meta l4proto { tcp, udp } th dport 53 counter redirect to :${toString dnsPort}
          }
        }
      '';
    };

    systemd.network.networks."99-tproxy" = {
      matchConfig.Name = "lo";
      routingPolicyRules = [
        {
          # 标记只改从网络进来的包的路由，本机自己查路由（iif lo）时照常走主表。少了这条：
          # src_valid_mark 开着时（Tailscale、wg-quick 会打开）反向路径检查也带着标记查，查进下面那张表，
          # 被接管的包全被当成伪造源丢掉；本机发出的包碰巧带着同一个标记，也会被送回本机。
          FirewallMark = routingMark;
          IncomingInterface = "lo";
          Table = "main";
          Priority = 99;
        }
        {
          FirewallMark = routingMark;
          Table = routingTable;
          Priority = 100;
        }
      ];
      routes = [
        {
          # fwmark 流量投递回 mihomo TPROXY socket。
          Destination = "0.0.0.0/0";
          Type = "local";
          Table = routingTable;
        }
      ];
    };
  };
}
