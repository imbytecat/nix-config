{ config, lib, ... }:

{
  config = lib.mkIf config.services.mihomo-gateway.enable {
    networking = {
      useNetworkd = true;
      # 写不成 mkDefault：nixos-generate-config 生成的硬件配置里是 mkDefault true，同级两个值会冲突。
      useDHCP = false;
      # nftables 由 tproxy.nix 管理。
      firewall.enable = false;
    };

    systemd.network.networks."50-lan" = {
      matchConfig.Name = lib.mkDefault "en* eth*";
      networkConfig.DHCP = lib.mkDefault "yes";
      # 不用网络下发的明文 DNS，网关自己只走下面 resolved 里配的 DoT。
      dhcpV4Config.UseDNS = lib.mkDefault false;
      dhcpV6Config.UseDNS = lib.mkDefault false;
      ipv6AcceptRAConfig.UseDNS = lib.mkDefault false;
      linkConfig.RequiredForOnline = lib.mkDefault "routable";
    };

    # 本机解析不能走 mihomo fake-ip，恢复路径也不能依赖 mihomo。
    services.resolved = {
      enable = true;
      settings.Resolve = {
        DNS = lib.mkDefault "223.5.5.5#dns.alidns.com 120.53.53.53#dot.pub";
        DNSOverTLS = lib.mkDefault "yes";
        FallbackDNS = lib.mkDefault "";
        DNSSEC = lib.mkDefault "no";
        # 必须保留 stub；否则 glibc 绕过 resolved 直连上游。
        DNSStubListener = "yes";
      };
    };
  };
}
