{ inputs, ... }:

let
  module = ./_module;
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

  # 模块自带的虚拟机测试，用不带本仓 overlay 的 nixpkgs 跑：节点上只有 NixOS 和这个模块，
  # 模块一旦依赖仓内的东西，这里就求值不过。
  perSystem =
    { lib, system, ... }:
    {
      checks = lib.optionalAttrs (system == "x86_64-linux") {
        gateway = inputs.nixpkgs.legacyPackages.${system}.testers.runNixOSTest ./_module/test;
      };
    };
}
