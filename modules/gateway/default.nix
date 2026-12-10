{ config, inputs, ... }:

let
  module = ./_module;

  # 只有网关模块的最小系统：除了 toplevel 求值必需的机器事实，什么都不加。
  standalone = inputs.nixpkgs.lib.nixosSystem {
    system = "x86_64-linux";
    modules = [
      config.flake.nixosModules.mihomo-gateway
      {
        services.mihomo-gateway.enable = true;
        boot.loader.grub.device = "nodev";
        fileSystems."/" = {
          device = "/dev/vda";
          fsType = "ext4";
        };
        system.stateVersion = "26.05";
      }
    ];
  };
in
{
  # _module 是准备单独公开的 NixOS 模块：只依赖 nixpkgs，不认识本仓的 inputs、specialArgs、overlay 和 aspect。
  # 本仓怎么接它都写在这个文件：导出、挂到 gateway aspect 并启用。订阅 env 由 scripts/gateway-env.sh 在部署时送达，
  # 落点读的是这里启用后的 environmentFile。
  flake.nixosModules.mihomo-gateway = module;

  aspects.nixos.gateway = {
    imports = [ module ];
    services.mihomo-gateway.enable = true;
  };

  perSystem =
    { pkgs, ... }:
    {
      # 给模块引入仓内依赖，本仓的主机照样求值得过，别人却用不了；所以放进最小系统里单独求值一次。
      checks.eval-gateway-module = pkgs.runCommand "eval-gateway-module" { } ''
        echo ${builtins.unsafeDiscardOutputDependency standalone.config.system.build.toplevel.drvPath} > $out
      '';
    };
}
