{
  config,
  pkgs,
  lib,
  ...
}:

let
  cfg = config.services.mihomo-gateway;
  constants = import ./constants.nix;
  inherit (constants) tproxyPort mixedPort dnsPort;

  stateDir = "/var/lib/mihomo";
  configFile = "${stateDir}/config.yaml";
  envFile = cfg.environmentFile;

  # 国内可用的 jsDelivr 边缘。
  geoMirror = "https://testingcf.jsdelivr.net/gh/MetaCubeX/meta-rules-dat@release";

  # 订阅是外部输入：只认描述节点、分组、规则与解析策略的键，其余一律丢弃。
  # 监听、API、认证和动本机网络的键（port、listeners、ss-config、tuic-server、tun、iptables、routing-mark、
  # interface-name…）因此进不来，上游以后新增的同类键也一样。留下的键里与 baseConfig 重名的由 baseConfig 盖掉。
  subscriptionKeys = builtins.toJSON [
    "proxies"
    "proxy-groups"
    "proxy-providers"
    "rules"
    "rule-providers"
    "sub-rules"
    "mode"
    "dns"
    "hosts"
    "sniffer"
    "ntp"
    "profile"
    "log-level"
    "experimental"
    "global-client-fingerprint"
    "global-ua"
    "etag-support"
    "keep-alive-idle"
    "keep-alive-interval"
    "disable-keep-alive"
    "geodata-mode"
    "geodata-loader"
    "geosite-matcher"
  ];

  baseConfig = {
    allow-lan = true;
    external-controller = "0.0.0.0:9090";
    tproxy-port = tproxyPort;
    mixed-port = mixedPort;
    find-process-mode = "off";
    ipv6 = false;
    # bbolt 两次 fsync 令首次 A 查询约 26ms；短 TTL 不值得持久化。
    profile.store-fake-ip = false;

    tcp-concurrent = true;
    unified-delay = true;

    # geo 库由 mihomo 自己每 24h 更新，不 pin 进 store。mihomo 默认不更新，所以开关也写在这里，不靠订阅自带；
    # 镜像固定为国内可用的。
    geo-auto-update = true;
    geo-update-interval = 24;
    geox-url = {
      asn = "${geoMirror}/GeoLite2-ASN.mmdb";
      mmdb = "${geoMirror}/country.mmdb";
      geoip = "${geoMirror}/geoip.dat";
      geosite = "${geoMirror}/geosite.dat";
    };

    # HTTPDNS App 常直接连 IP；嗅探 TLS SNI/HTTP Host 恢复域名供规则匹配。
    # override-destination=false，不改实际目标。
    sniffer = {
      enable = true;
      force-dns-mapping = true;
      parse-pure-ip = true;
      override-destination = false;
      sniff = {
        HTTP.ports = [
          80
          "8080-8880"
        ];
        TLS.ports = [
          443
          8443
        ];
        QUIC.ports = [
          443
          8443
        ];
      };
    };
    dns = {
      enable = true;
      listen = "0.0.0.0:${toString dnsPort}";
      ipv6 = false;
      # 直连域名使用 IP 字面量 DoH：无 bootstrap 或明文 UDP，复用后约 7ms。
      # 代理域名由节点解析。
      direct-nameserver = [
        "https://223.5.5.5/dns-query"
        "https://120.53.53.53/dns-query"
      ];

      # bootstrap 同样使用 IP 字面量 DoH，避免泄露端点域名。
      default-nameserver = [
        "https://223.5.5.5/dns-query"
        "https://120.53.53.53/dns-query"
      ];
    };
  };

  # env 放好之前的配置：直连，不开 API（还没有 secret），也用不到 geo。
  fallbackConfig =
    (removeAttrs baseConfig [
      "external-controller"
      "geo-auto-update"
      "geo-update-interval"
      "geox-url"
    ])
    // {
      mode = "direct";
      log-level = "info";
      dns = baseConfig.dns // {
        enhanced-mode = "redir-host";
        nameserver = baseConfig.dns.default-nameserver;
      };
    };

  yamlFormat = pkgs.formats.yaml { };
  baseConfigYaml = yamlFormat.generate "base-config.yaml" baseConfig;
  # fallback 承担首装时的 LAN DNS，并在构建期用 mihomo -t 验证。
  fallbackConfigYaml =
    pkgs.runCommand "mihomo-fallback.yaml"
      {
        src = yamlFormat.generate "fallback.yaml" fallbackConfig;
        nativeBuildInputs = [ pkgs.mihomo ];
      }
      ''
        mihomo -t -f "$src" -d "$(mktemp -d)"
        cp "$src" "$out"
      '';

  subscribe = pkgs.writeShellApplication {
    name = "mihomo-subscribe";
    # 校验与运行必须使用同一 mihomo 包。
    runtimeInputs = [
      pkgs.coreutils
      pkgs.curl
      pkgs.yq-go
      config.services.mihomo.package
      config.systemd.package
    ];
    text = ''
      # 临时文件含节点凭据与 API secret，统一限制为 0600。
      umask 077

      # 这次运行读到的 env。运行期间 path unit 不监视文件，结束时拿它比对（见 finish）。
      envSum="$(sha256sum < "${envFile}")"

      # 清理 SIGKILL 或断电留下的历史凭据临时文件。
      rm -f "${stateDir}"/.mihomo-config.*.yaml

      tmp="$(mktemp -p "${stateDir}" .mihomo-config.XXXXXX.yaml)"
      # root 运行 mihomo -t 必须用独立目录，否则 geo/cache 会写成 root 所有。
      validateDir="$(mktemp -d)"

      # shellcheck disable=SC2329 # 由下面的 trap 调用。
      finish() {
        rm -f "$tmp"
        rm -rf "$validateDir"
        # env 在运行期间被换过：systemd 不会为这次改动再触发，自己再排一遍，不等下一轮定时拉取。
        if [ -e "${envFile}" ] && [ "$(sha256sum < "${envFile}")" != "$envSum" ]; then
          echo "${envFile} changed during this run; running again"
          # restart 先向这次运行发 SIGTERM；这里已经收完尾，忽略它，这一次才按自己的结果退出，不被记成失败。
          trap "" TERM
          systemctl --no-block restart mihomo-subscribe.service || true
        fi
      }
      trap finish EXIT

      # -t 只校验静态配置；轮询 10 秒捕获 RestartSec=5s 的崩溃。
      wait_healthy() {
        for _ in $(seq 10); do
          systemctl is-active --quiet mihomo || return 1
          sleep 1
        done
        return 0
      }

      # 让 mihomo 换上盘上的配置并观察，起不来就退回上一份。
      # 从换上去到出结果，盘上留着 unverified 标记（见下面一段）。
      apply() {
        # 必须忽略 restart 返回值，否则 set -e 会跳过下方回滚。
        systemctl restart mihomo || true
        if wait_healthy; then
          rm -f "${configFile}.unverified"
          return
        fi

        echo "mihomo failed to start with new config"
        if [ ! -f "${configFile}.bak" ]; then
          echo "No previous configuration to roll back to"
          exit 1
        fi
        echo "Rolling back to previous configuration"
        # 在同一目录里写好再改名：打断在半路也不会留下半份配置。
        install -m 0600 "${configFile}.bak" "$tmp"
        mv -f "$tmp" "${configFile}"
        rm -f "${configFile}.unverified"
        systemctl restart mihomo || true
        if wait_healthy; then
          echo "Rolled back; mihomo running on previous configuration"
        else
          echo "Rollback failed too; mihomo is down"
        fi
        exit 1
      }

      # 上一次运行换上了新配置，没等到结果就被打断（部署时重启这个 unit、关机、断电）：先把它验完。
      # 不然同一份订阅再拉下来与盘上的一样，会被当成没有变化放过去，起不来的配置就一直留着。
      if [ -e "${configFile}.unverified" ]; then
        echo "The previous run stopped before its configuration was verified; verifying it now"
        apply
      fi

      # API 监听在局域网上：没有 SECRET 就是一个无认证的控制面，所以两个变量缺一不可。
      for name in CONFIG_URL SECRET; do
        if [ -z "''${!name:-}" ]; then
          echo "$name is not set in ${envFile}"
          exit 1
        fi
      done

      # 软链已有 geo 避免重复下载；新机在临时目录验证。
      for f in "${stateDir}"/*.dat "${stateDir}"/*.mmdb "${stateDir}"/*.metadb; do
        if [ -e "$f" ]; then ln -s "$f" "$validateDir/"; fi
      done

      echo "Fetching subscription..."
      # 地址由 curl 自己从环境变量取，不出现在进程参数里；--globoff 让地址里的 []{} 按字面发出。
      if ! curl -fsSL --globoff --connect-timeout 30 --max-time 120 \
        --retry 3 --retry-delay 2 --retry-all-errors \
        --variable %CONFIG_URL --expand-url '{{CONFIG_URL}}' -o "$tmp"; then
        # 只有拉取失败才重试：上游还没通或订阅站暂时不可达，过一会儿多半就好了。
        # 校验不过或起不来的订阅重试也是同一份，留给定时拉取。
        echo "Fetch failed; retrying until it succeeds"
        systemctl start mihomo-subscribe-retry.timer
        exit 1
      fi
      systemctl stop mihomo-subscribe-retry.timer

      echo "Sanitizing subscription..."
      if [ "$(yq 'tag' "$tmp")" != '!!map' ]; then
        echo "Not a Mihomo configuration: expected a YAML mapping"
        exit 1
      fi
      # 手写的订阅常把模板放在顶层的锚点里再用合并键引用：先展开，下面丢掉模板所在的键之后引用才不会悬空。
      # 合并键按 YAML 规范展开，Mihomo 自己也是这样解析的；yq 的默认行为还不是。
      yq -i --yaml-fix-merge-anchor-to-spec 'explode(.)' "$tmp"
      # 订阅站用 200 回一段报错时（JSON 也是合法的 YAML 映射），净化完只剩 baseConfig：校验能过，
      # 换上去就成了全部直连。一个出站节点都没有的内容不认。
      if [ "$(yq '[.proxies[], .proxy-providers[]] | length' "$tmp")" = 0 ]; then
        echo "Not a usable subscription: it defines no proxies and no proxy-providers"
        exit 1
      fi
      ignored="$(yq 'keys - ${subscriptionKeys} | join(" ")' "$tmp")"
      if [ -n "$ignored" ]; then
        echo "Ignoring subscription keys: $ignored"
      fi
      # `*` 仅让 base 覆盖它声明的键；代理、规则和 dns.nameserver 仍来自订阅。
      # dns.listen 已被 base 盖掉，监听 socket 的路由标记同样不归订阅。
      yq -i '
        pick(${subscriptionKeys}) |
        del(.dns.listen-routing-mark) |
        . * load("${baseConfigYaml}") |
        .secret = strenv(SECRET)
      ' "$tmp"

      echo "Validating configuration..."
      if ! output=$(mihomo -t -f "$tmp" -d "$validateDir" 2>&1); then
        echo "Validation failed:"
        echo "$output"
        exit 1
      fi
      echo "$output"

      if [ -f "${configFile}" ] && [ "$(sha256sum < "$tmp")" = "$(sha256sum < "${configFile}")" ]; then
        echo "No changes; skip restart"
        exit 0
      fi

      if [ -f "${configFile}" ]; then
        install -m 0600 "${configFile}" "${configFile}.bak"
      fi
      touch "${configFile}.unverified"
      mv -f "$tmp" "${configFile}"

      echo "Configuration updated; restarting mihomo"
      apply
    '';
  };
in
{
  config = lib.mkIf cfg.enable {
    services.mihomo = {
      enable = true;
      inherit configFile;
      # 禁用运行时下载的 external-ui-url，改用 nixpkgs pin 的 zashboard。
      webui = lib.mkDefault pkgs.zashboard;
    };

    systemd.tmpfiles.rules = [
      "C ${configFile} 0600 root root - ${fallbackConfigYaml}"
    ];

    systemd.services.mihomo-subscribe = {
      description = "Fetch and validate Mihomo subscription";
      wantedBy = [ "multi-user.target" ];
      after = [
        "network-online.target"
        "mihomo.service"
      ];
      wants = [ "network-online.target" ];
      unitConfig.ConditionPathExists = envFile;
      serviceConfig = {
        Type = "oneshot";
        ExecStart = lib.getExe subscribe;
        EnvironmentFile = [ "-${envFile}" ];

        # root 解析外部 YAML，尽量收紧沙箱。
        ProtectSystem = "strict";
        ReadWritePaths = [ stateDir ];
        ProtectHome = true;
        PrivateTmp = true;
        PrivateDevices = true;
        ProtectKernelTunables = true;
        ProtectKernelModules = true;
        ProtectControlGroups = true;
        RestrictNamespaces = true;
        RestrictRealtime = true;
        RestrictSUIDSGID = true;
        LockPersonality = true;
        NoNewPrivileges = true;
        SystemCallArchitectures = "native";
      };
    };

    systemd.timers.mihomo-subscribe = {
      description = "Periodic Mihomo subscription update";
      wantedBy = [ "timers.target" ];
      # Persistent 对单调 timer 无效；开机拉取由 service wantedBy 负责。
      timerConfig.OnUnitActiveSec = lib.mkDefault "6h";
    };

    # 只在拉取失败之后才是 active：订阅脚本失败时启动它、拉到时停掉它，期间订阅 unit 每次结束后隔这么久再跑一次。
    # 不用 Restart=：处在 auto-restart 等待里的 unit 会把新的 start 请求排到等待结束，改好 env 再部署反而要干等。
    systemd.timers.mihomo-subscribe-retry = {
      description = "Retry a failed Mihomo subscription fetch";
      timerConfig = {
        OnUnitInactiveSec = lib.mkDefault "5min";
        Unit = "mihomo-subscribe.service";
      };
    };

    systemd.paths.mihomo-subscribe = {
      description = "Trigger subscription fetch when env file changes";
      wantedBy = [ "multi-user.target" ];
      pathConfig = {
        PathChanged = envFile;
        Unit = "mihomo-subscribe.service";
      };
    };

    systemd.services.mihomo = {
      after = [
        "network.target"
        "nftables.service"
      ];
      requires = [ "nftables.service" ];

      # 网关是单点，禁用 start limit 并持续重试。
      # 不 fail-open：明文绕过 GFW 比显式断网风险更高。
      startLimitIntervalSec = 0;

      serviceConfig = {
        Restart = "always";
        RestartSec = "5s";

        # 上游 unit 只在 tun 模式下才给 NET_ADMIN、关 PrivateUsers、放行 AF_NETLINK，TPROXY 同样需要。
        # NET_ADMIN 用来设 IP_TRANSPARENT，而且得在主机的用户命名空间里才作数。
        # UDP 回包要绑在原目标的地址和端口上发回去：端口低于 1024 时还要 NET_BIND_SERVICE，
        # 缺了它 QUIC/443、NTP/123 的回包会因 EACCES 丢掉。
        AmbientCapabilities = lib.mkForce [
          "CAP_NET_ADMIN"
          "CAP_NET_BIND_SERVICE"
        ];
        CapabilityBoundingSet = lib.mkForce [
          "CAP_NET_ADMIN"
          "CAP_NET_BIND_SERVICE"
        ];
        PrivateUsers = lib.mkForce false;

        # UDP DIRECT 的 Go route 查询需要 AF_NETLINK；缺失时 TCP 正常但 UDP 静默失败。
        RestrictAddressFamilies = lib.mkForce [
          "AF_INET"
          "AF_INET6"
          "AF_NETLINK"
        ];

        LimitNOFILE = 1000000;
      };
    };

    # info 日志含浏览域名，仅保留短窗口。
    services.journald.settings.Journal = {
      MaxRetentionSec = lib.mkDefault "3day";
      SystemMaxUse = lib.mkDefault "100M";
    };
  };
}
