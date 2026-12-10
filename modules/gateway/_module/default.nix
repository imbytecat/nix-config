# 单臂透明代理网关：Mihomo 接管经它转发的 TCP/UDP 与 DNS；订阅定时拉取，净化、校验后才生效，起不来就回滚。
# 自足的 NixOS 模块，只依赖 nixpkgs：导入后启用，再把订阅地址写进 environmentFile。
# 启用后整台机器按网关配置：networkd、resolved 与 nftables 归本模块，NixOS 防火墙关闭。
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
        含凭据的 dotenv 文件，使用者唯一要提供的东西：

        - `CONFIG_URL`：订阅地址。
        - `SECRET`：external-controller API 与面板（`http://<网关>:9090/ui`）的访问密钥。

        模块只读取这个文件，不创建也不改权限：手写，或交给 sops-nix、agenix、部署工具放置，
        保持仅 root 可读。文件被改写或替换后自动重新拉取订阅；新装的网关在文件放好之前以直连的兜底配置运行。
      '';
    };
  };
}
