# 模块的行为测试：三台虚拟机接在同一个局域网里，跑真的 Mihomo、nftables 和 networkd。
#
#   client    192.168.1.1  默认网关指向 gateway，DNS 指向一个并不存在的公网地址
#   gateway   192.168.1.2  只导入并启用本模块；和真机一样只有一个网口，地址由 DHCP 给
#   internet  192.168.1.3  局域网的路由器兼假公网：203.0.113.10 当公网站点，10.99.0.1 当私网里的目的地，
#                          另外给网关当上游 DNS
#
# 假公网回显它看到的对端地址：是 gateway 说明连接由 Mihomo 代发，是 client 说明只是被转发。
# 用法：pkgs.testers.runNixOSTest ./test
{ lib, pkgs, ... }:

let
  inherit (import ../constants.nix) routingMark;

  ip = {
    client = "192.168.1.1";
    gateway = "192.168.1.2";
    internet = "192.168.1.3";
    site = "203.0.113.10";
    private = "10.99.0.1";
    # 这个地址上没有机器：有应答就说明查询被网关接管了。
    resolver = "203.0.113.53";
    # 网关自己的上游 DNS 对任何名字都答这个地址。
    upstream = "203.0.113.77";
  };
  ip6 = {
    internet = "2001:db8:1::3";
    site = "2001:db8:ffff::1";
  };

  # 风格检查交给仓库的 ruff。
  endpoint = pkgs.writers.writePython3Bin "endpoint" { doCheck = false; } (
    builtins.readFile ./endpoint.py
  );

  # 订阅夹带的监听、认证和本机网络设置，净化后配置里不该再有这些键。
  # 漏掉 tun、iptables、interface-name 或 routing-mark 中的任何一个，Mihomo 不是起不来就是连不出去。
  dropped = {
    port = 9998;
    socks-port = 9997;
    bind-address = "127.0.0.1";
    authentication = [ "user:password" ];
    ss-config = "ss://aes-128-gcm:password@:9995";
    listeners = [
      {
        name = "extra";
        type = "socks";
        listen = "0.0.0.0";
        port = 9994;
      }
    ];
    tun.enable = true;
    iptables.enable = true;
    routing-mark = 6666;
    interface-name = "wan0";
  };
  # 这些键配置里仍然有，但值由模块决定。
  overridden = {
    mixed-port = 9996;
    allow-lan = false;
    external-controller = "0.0.0.0:9999";
    secret = "from-subscription";
    sniffer.enable = false;
    dns = {
      listen = "0.0.0.0:5353";
      listen-routing-mark = 6666;
    };
  };
  # 上面两组想开的端口。
  unwantedPorts = [
    5353
    9994
    9995
    9996
    9997
    9998
    9999
  ];

  # 顶层的键逐行写出，值用 JSON（也是合法的 YAML）。开头几行是手写订阅里常见的写法：模板放在顶层的锚点里，
  # 再用合并键引用。净化丢掉 template 这个键之后引用必须还解得开，写明的键也要盖过合并进来的同名键。
  # 节点只是让它算得上一份订阅，没有规则用到它。
  subscription =
    extra:
    pkgs.writeText "subscription.yaml" ''
      template: &template { type: select, proxies: [REJECT] }
      proxies:
        - { name: node, type: socks5, server: 192.0.2.1, port: 1080 }
      proxy-groups:
        - { name: anchored, proxies: [DIRECT], <<: *template }
      ${lib.concatStringsSep "\n" (
        lib.mapAttrsToList (name: value: "${name}: ${builtins.toJSON value}") (
          lib.foldl' lib.recursiveUpdate dropped [
            overridden
            {
              dns = {
                enable = true;
                enhanced-mode = "fake-ip";
                fake-ip-range = "198.18.0.1/16";
                nameserver = [ ip.resolver ];
              };
              hosts."site.test" = ip.site;
              rules = [
                "DOMAIN,blocked.test,REJECT"
                "DOMAIN,anchored.test,anchored"
                "MATCH,DIRECT"
              ];
            }
            extra
          ]
        )
      )}
    '';

  subscriptions = {
    good = subscription { };
    updated = subscription { hosts."new.test" = ip.site; };
    # 引用了不存在的出站，`mihomo -t` 就会拒绝。
    invalid = subscription { rules = [ "MATCH,no-such-proxy" ]; };
    # 订阅站用 200 回的报错：合法的 YAML 映射，净化后也过得了 `mihomo -t`，但一个节点都没有。
    failure = pkgs.writeText "failure.json" (builtins.toJSON { message = "token is error"; });
    # 静态校验能过；gateway 的 ExecStartPre 见到这个标记就让服务起不来。
    crashing = subscription {
      rules = [
        "DOMAIN,fail-at-runtime.test,REJECT"
        "MATCH,DIRECT"
      ];
    };
    # 同样起不来，不过先拖上一阵才失败：这段时间订阅脚本停在「新配置换上了、结果还没出来」。
    stalling = subscription {
      rules = [
        "DOMAIN,stall-then-fail.test,REJECT"
        "MATCH,DIRECT"
      ];
    };
  };
in
{
  name = "mihomo-gateway";

  # 测试机用不到 info 文档。gawk 5.4.1 的 gawknotes.info 没有目录项（5.4.2 已补上），
  # 生成 info 目录时每台节点都报一次 install-info warning。
  defaults.documentation.info.enable = false;

  nodes = {
    client = {
      networking = {
        firewall.enable = false;
        defaultGateway = ip.gateway;
        nameservers = [ ip.resolver ];
      };
      # dig 用 dnsutils 里的：它和每台 NixOS 自带的 host 是同一份 bind。pkgs.dig 加过 meta，是另一份构建，
      # 两份的 man 页在 system-path 里冲突。
      environment.systemPackages = [
        endpoint
        pkgs.dnsutils
      ];
    };

    gateway = {
      imports = [ ../. ];
      services.mihomo-gateway.enable = true;

      # 只留接在局域网上的一个网口，也不让测试框架给它配地址：地址由模块自己的 networkd 配置经 DHCP 拿。
      virtualisation.vlans = [ ];
      virtualisation.interfaces.eth1.vlan = 1;
      virtualisation.qemu.networkingOptions = lib.mkForce [ ];

      # 测试网络里没有 DoT 服务器，本机的上游 DNS 换成 internet 上的明文 dnsmasq。
      services.resolved.settings.Resolve = {
        DNS = ip.internet;
        DNSOverTLS = "no";
      };
      environment.systemPackages = [ pkgs.dnsutils ];

      # 默认 5 分钟后重试，测试里等不起。
      systemd.timers.mihomo-subscribe-retry.timerConfig = {
        OnUnitInactiveSec = "3s";
        AccuracySec = "1s";
      };

      # `mihomo -t` 查不出、运行时才暴露的坏配置：带这两个标记之一的配置让服务起不来，其中一个先拖 10 秒。
      systemd.services.mihomo.serviceConfig.ExecStartPre = pkgs.writeShellScript "refuse-marked-config" ''
        config="$CREDENTIALS_DIRECTORY/config.yaml"
        if grep -q stall-then-fail "$config"; then sleep 10; fi
        ! grep -q -e fail-at-runtime -e stall-then-fail "$config"
      '';
    };

    internet = {
      networking.firewall.enable = false;
      networking.interfaces.eth1 = {
        ipv4.addresses = [
          {
            address = ip.site;
            prefixLength = 32;
          }
          {
            address = ip.private;
            prefixLength = 32;
          }
        ];
        ipv6.addresses = [
          {
            address = ip6.site;
            prefixLength = 128;
          }
        ];
      };

      # 局域网的 DHCP：地址池里只有网关那一个地址，下发的默认路由是本机。兼作网关自己的上游 DNS。
      services.dnsmasq = {
        enable = true;
        resolveLocalQueries = false;
        settings = {
          interface = "eth1";
          dhcp-range = "${ip.gateway},${ip.gateway}";
          no-resolv = true;
          address = "/#/${ip.upstream}";
        };
      };

      systemd.tmpfiles.rules = [ "d /srv 0755 root root -" ];
      systemd.services.endpoint = {
        wantedBy = [ "multi-user.target" ];
        wants = [ "network-online.target" ];
        after = [ "network-online.target" ];
        serviceConfig.ExecStart = "${lib.getExe endpoint} serve /srv ${ip.site}:123 ${ip.site}:40000 ${ip.private}:40000";
      };
    };
  };

  testScript = ''
    import datetime as dt

    CLIENT = "${ip.client}"
    GATEWAY = "${ip.gateway}"
    SITE = "${ip.site}"
    PRIVATE = "${ip.private}"
    UPSTREAM = "${ip.upstream}"
    URL = f"CONFIG_URL=http://{SITE}/sub.yaml"
    JOURNAL = "journalctl -u mihomo-subscribe.service -o cat"


    def expect(actual: str, wanted: str) -> None:
        assert actual.strip() == wanted, f"got {actual!r}, wanted {wanted!r}"


    def whoami(target: str, options: str = "") -> str:
        return client.succeed(f"curl -fsS --max-time 5 {options} http://{target}/whoami")


    def api(secret: str, path: str = "version") -> str:
        return f"curl -fsS --max-time 5 -o /dev/null -H 'Authorization: Bearer {secret}' http://{GATEWAY}:9090/{path}"


    def dig(query: str) -> str:
        return client.succeed(f"dig +short +time=3 +tries=1 @${ip.resolver} {query}").strip()


    def publish(subscription: str) -> None:
        internet.succeed(f"cp {subscription} /srv/incoming && mv /srv/incoming /srv/sub.yaml")


    def put_env(*lines: str) -> None:
        # 和部署脚本一样：在同一目录里写好再改名。
        body = "".join(f"{line}\n" for line in lines)
        gateway.succeed(
            "mkdir -p /etc/mihomo && umask 077 && "
            f"printf %s '{body}' >/etc/mihomo/.incoming && mv /etc/mihomo/.incoming /etc/mihomo/env"
        )


    def settled() -> None:
        # 等这一次拉取结束再做下一步：它还在跑的时候 start 只会并进同一次运行，结果也还没出来。
        gateway.wait_until_succeeds(
            "systemctl show -p ActiveState --value mihomo-subscribe.service | grep -qxE 'inactive|failed'",
            timeout=dt.timedelta(minutes=2),
        )


    def running_config() -> str:
        return gateway.succeed(
            "systemctl show -p MainPID --value mihomo.service; sha256sum /var/lib/mihomo/config.yaml"
        )


    def logged(message: str) -> int:
        return int(gateway.succeed(f"{JOURNAL} | grep -c '{message}' || true"))


    start_all()
    gateway.wait_for_unit("mihomo.service")
    internet.wait_for_unit("endpoint.service")

    with subtest("新装的网关直连转发，不开 API"):
        client.wait_until_succeeds(
            f"curl -fsS --max-time 3 http://{SITE}/whoami", timeout=dt.timedelta(minutes=2)
        )
        expect(whoami(SITE), f"{GATEWAY} {SITE}")
        assert ":9090 " not in gateway.succeed("ss -Hltn")

    with subtest("env 放好后自动拉取订阅"):
        publish("${subscriptions.good}")
        put_env(URL, "SECRET=first")
        client.wait_until_succeeds(api("first"), timeout=dt.timedelta(minutes=2))
        settled()
        gateway.fail("systemctl is-failed mihomo-subscribe.service")
        # 第一次跑过之后，定时拉取才排得上。
        assert gateway.succeed(
            "systemctl show -p NextElapseUSecMonotonic --value mihomo-subscribe.timer"
        ).startswith("6h")

    with subtest("转发的 TCP 与 UDP 由 Mihomo 代发"):
        expect(whoami(SITE), f"{GATEWAY} {SITE}")
        expect(client.succeed(f"endpoint udp {SITE} 40000"), GATEWAY)
        # 目标端口低于 1024 时，回包要绑在原目标的特权端口上发回去。
        expect(client.succeed(f"endpoint udp {SITE} 123"), GATEWAY)

    with subtest("私网目的地址只转发、不代理"):
        expect(whoami(PRIVATE), f"{CLIENT} {PRIVATE}")
        expect(client.succeed(f"endpoint udp {PRIVATE} 40000"), CLIENT)

    with subtest("标记只改从网络进来的包的路由"):
        # 别的软件（Tailscale、wg-quick）会打开 src_valid_mark：反向路径检查从此带着标记查路由。
        gateway.succeed("sysctl -w net.ipv4.conf.all.src_valid_mark=1")
        expect(whoami(SITE), f"{GATEWAY} {SITE}")
        expect(client.succeed(f"endpoint udp {SITE} 40000"), GATEWAY)
        gateway.succeed("sysctl -w net.ipv4.conf.all.src_valid_mark=0")
        # 本机发出的包带着同一个标记时照常从网口出去，不会被送回本机。
        assert "dev eth1" in gateway.succeed(f"ip route get {SITE} mark ${toString routingMark}")

    with subtest("其余协议原样转发，网关不教客户端绕开它"):
        client.succeed(f"ping -c 3 -W 3 {SITE}")
        # 转发的包从进来的网口出去，内核默认会回一个 ICMP redirect；客户端信了它，
        # 之后五分钟里到这个地址的连接都不经网关。到这里 ICMP 和私网流量都转发过了，一个也不该发。
        expect(gateway.succeed("nstat -az IcmpOutRedirects | awk '/^Icmp/ { print $2 }'"), "0")

    with subtest("发往任何服务器的 DNS 查询都由 Mihomo 应答"):
        expect(dig("site.test"), SITE)
        assert dig("unmapped.test").startswith("198.18.")
        assert dig("+tcp unmapped.test").startswith("198.18.")
        # 不给 AAAA：按域名访问的连接只走 IPv4。
        expect(dig("AAAA unmapped.test"), "")
        # 系统解析器走的也是同一条路。
        expect(whoami("site.test"), f"{GATEWAY} site.test")
        # 网关自己的解析不经过 Mihomo：同一个名字，它问到的是上游给的地址。
        expect(gateway.succeed("dig +short +time=3 +tries=1 unmapped.test"), UPSTREAM)
        # 路由器经 DHCP 下发的 DNS 也不采用：网口上一个服务器都没有。
        expect(gateway.succeed("resolvectl dns eth1 | cut -d: -f2-"), "")

    with subtest("订阅改不了监听、API 和本机网络"):
        listening = gateway.succeed("ss -Hltnu")
        for port in [1053, 7890, 7894, 9090]:
            assert f":{port} " in listening, f"{port} is not listening"
        for port in [${lib.concatMapStringsSep ", " toString unwantedPorts}]:
            assert f":{port} " not in listening, f"{port} is listening"
        gateway.fail(
            "grep -E '^(${lib.concatStringsSep "|" (lib.attrNames dropped)}):|listen-routing-mark' /var/lib/mihomo/config.yaml"
        )
        gateway.succeed(f"{JOURNAL} | grep 'Ignoring subscription keys' | grep -q ss-config")
        client.fail(api("from-subscription"))
        client.succeed(api("first", "ui/"))
        expect(whoami(SITE, f"--proxy http://{GATEWAY}:7890"), f"{GATEWAY} {SITE}")

    with subtest("直接连 IP 的请求按嗅探到的域名匹配规则"):
        client.fail(f"curl -fsS --max-time 5 -H 'Host: blocked.test' http://{SITE}/whoami")

    with subtest("订阅里的锚点和合并键照原意展开"):
        # anchored 组写明了走 DIRECT，合并进来的模板里是 REJECT。
        expect(whoami(SITE, "-H 'Host: anchored.test'"), f"{GATEWAY} anchored.test")

    with subtest("IPv6 不经网关转发"):
        link_local = gateway.succeed("ip -6 -o addr show dev eth1 scope link").split()[3].split("/")[0]
        client.succeed(f"ip -6 route add ${ip6.site}/128 via {link_local} dev eth1")
        client.fail("ping -6 -c 1 -W 3 ${ip6.site}")
        # 对照：不经网关就到得了，所以上面到不了是因为网关不转发。
        client.succeed("ip -6 route replace ${ip6.site}/128 via ${ip6.internet} dev eth1")
        client.wait_until_succeeds("ping -6 -c 1 -W 3 ${ip6.site}", timeout=dt.timedelta(seconds=30))

    with subtest("Mihomo 停着时不放行"):
        gateway.succeed("systemctl stop mihomo.service")
        client.fail(f"curl -fsS --max-time 3 http://{SITE}/whoami")
        client.fail(f"endpoint udp {SITE} 40000")
        expect(whoami(PRIVATE), f"{CLIENT} {PRIVATE}")
        # 对照：拿掉规则，同一个请求就从网关直接转发出去了；所以拦住它的是规则。
        gateway.succeed("nft delete table ip mihomo")
        expect(whoami(SITE), f"{CLIENT} {SITE}")
        gateway.succeed("systemctl restart nftables.service && systemctl start mihomo.service")
        client.wait_until_succeeds(
            f"curl -fsS --max-time 3 http://{SITE}/whoami | grep -q '^{GATEWAY} '",
            timeout=dt.timedelta(minutes=1),
        )

    with subtest("原地改写 env 后换上新的 SECRET"):
        gateway.succeed(f"printf '%s\\n' '{URL}' 'SECRET=second' >/etc/mihomo/env")
        client.wait_until_succeeds(api("second"), timeout=dt.timedelta(minutes=2))
        client.fail(api("first"))
        settled()

    with subtest("校验不过的订阅不生效"):
        before = running_config()
        publish("${subscriptions.invalid}")
        gateway.fail("systemctl start mihomo-subscribe.service")
        expect(running_config(), before.strip())

    with subtest("订阅站回的报错不当成订阅"):
        publish("${subscriptions.failure}")
        gateway.fail("systemctl start mihomo-subscribe.service")
        gateway.succeed(f"{JOURNAL} | grep -q 'no proxies'")
        expect(running_config(), before.strip())

    with subtest("新配置起不来就退回上一份"):
        publish("${subscriptions.crashing}")
        gateway.fail("systemctl start mihomo-subscribe.service")
        gateway.succeed(f"{JOURNAL} | grep -q 'Rolled back'")
        expect(running_config().split()[1], before.split()[1])
        client.succeed(api("second"))
        expect(whoami(SITE), f"{GATEWAY} {SITE}")

    with subtest("换到一半被打断，下一次运行接着出结果"):
        publish("${subscriptions.stalling}")
        swaps = logged("restarting mihomo")
        gateway.succeed("systemctl start --no-block mihomo-subscribe.service")
        gateway.wait_until_succeeds(
            f"test $({JOURNAL} | grep -c 'restarting mihomo') -gt {swaps}",
            timeout=dt.timedelta(minutes=1),
        )
        # 新配置已经换上，Mihomo 还没起来：这时候断电。
        gateway.succeed("systemctl kill --signal=KILL mihomo-subscribe.service")
        settled()
        assert running_config().split()[1] != before.split()[1], "the interrupted run had already rolled back"
        # 下一次运行先把盘上那份验完，这时订阅站连不上也一样。
        internet.succeed("rm /srv/sub.yaml")
        gateway.fail("systemctl start mihomo-subscribe.service")
        expect(running_config().split()[1], before.split()[1])
        client.succeed(api("second"))
        expect(whoami(SITE), f"{GATEWAY} {SITE}")

    with subtest("拉取失败后自己重试，直到拉到为止"):
        internet.succeed("rm -f /srv/sub.yaml")
        earlier = logged("Fetching subscription")
        gateway.fail("systemctl start mihomo-subscribe.service")
        # 失败后停在 failed，新的 start 请求随到随跑；重试由 timer 另排。
        expect(gateway.succeed("systemctl show -p ActiveState --value mihomo-subscribe.service"), "failed")
        gateway.succeed("systemctl is-active mihomo-subscribe-retry.timer")
        # 之后没有人再触发它：每一次拉取都是 timer 排上的，等到第三次说明它会一直重试下去。
        gateway.wait_until_succeeds(
            f"test $({JOURNAL} | grep -c 'Fetching subscription') -ge {earlier + 3}",
            timeout=dt.timedelta(minutes=3),
        )
        publish("${subscriptions.updated}")
        client.wait_until_succeeds(
            f"dig +short +time=3 +tries=1 @${ip.resolver} new.test | grep -qx {SITE}",
            timeout=dt.timedelta(minutes=3),
        )
        settled()
        gateway.fail("systemctl is-failed mihomo-subscribe.service")
        # 拉到之后不再重试。
        gateway.fail("systemctl is-active mihomo-subscribe-retry.timer")

    with subtest("拉取期间换掉的 env 不会漏掉"):
        swaps = logged("restarting mihomo")
        put_env(URL, "SECRET=third")
        # 这一次拉取换上配置后要观察 10 秒才结束，这期间 path unit 不监视文件。
        gateway.wait_until_succeeds(
            f"test $({JOURNAL} | grep -c 'restarting mihomo') -gt {swaps}",
            timeout=dt.timedelta(minutes=1),
        )
        put_env(URL, "SECRET=fourth")
        client.wait_until_succeeds(api("fourth"), timeout=dt.timedelta(minutes=1))
        settled()
        gateway.fail("systemctl is-failed mihomo-subscribe.service")
        # 先跑完的那一次按自己的结果收场，没有被接着排上的重启记成失败。
        gateway.fail(f"{JOURNAL} | grep -q 'status=15/TERM'")

    with subtest("env 缺变量时报错，现有配置不动"):
        put_env("SECRET=fifth")
        gateway.wait_until_succeeds(
            "systemctl is-failed mihomo-subscribe.service", timeout=dt.timedelta(minutes=1)
        )
        gateway.succeed(f"{JOURNAL} | grep -q 'CONFIG_URL is not set'")
        client.succeed(api("fourth"))
  '';
}
