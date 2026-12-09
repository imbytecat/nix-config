{ lib, pkgs, ... }:

{
  # 首装前按目标磁盘覆盖。
  disko.devices.disk.main.device = lib.mkDefault "/dev/sda";

  nix.settings.substituters = lib.mkBefore [
    "https://mirrors.ustc.edu.cn/nix-channels/store"
  ];

  # 网关自己出站不走代理，从 Mac 部署时由它自己构建，闭包只能靠上面的镜像与官方缓存取齐。
  # catppuccin 主题的成品在 cachix、源码在 GitHub，都够不着。两处改道，主题内容与其它机器相同：
  # 源码在求值时下载（同一个 store 路径），随 derivation 从发起部署的机器拷来，网关只做本地构建；
  # 构建依赖的 whiskers 固定用 nixpkgs 的，官方缓存里有。
  home-manager.users.root =
    { options, ... }:
    {
      # mkDefault 让 shell/starship.nix 对 starship 的覆盖继续生效。
      catppuccin.sources = lib.mapAttrs (_: lib.mkDefault) (
        options.catppuccin.sources.default.overrideScope (
          _: prev: {
            fetchCatppuccinPort =
              args:
              let
                src = prev.fetchCatppuccinPort args;
              in
              src
              // {
                outPath = builtins.fetchTarball {
                  inherit (src) url;
                  sha256 = src.outputHash;
                };
              };
            whiskers = pkgs.catppuccin-whiskers;
          }
        )
      );
    };

  system.stateVersion = "26.05";
}
