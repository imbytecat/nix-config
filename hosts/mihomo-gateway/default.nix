{ lib, ... }:

{
  # 首装前按目标磁盘覆盖。
  disko.devices.disk.main.device = lib.mkDefault "/dev/sda";

  nix.settings.substituters = lib.mkBefore [
    "https://mirrors.ustc.edu.cn/nix-channels/store"
  ];

  # 网关自己出站不走代理，从 Mac 部署时由它自己构建，闭包只能靠上面的镜像与官方缓存取齐。
  # catppuccin 各工具的主题源码在 GitHub、成品在 cachix，都不在其内；提示符的调色板来自 flake input，不受影响。
  home-manager.users.root.catppuccin.autoEnable = lib.mkForce false;

  system.stateVersion = "26.05";
}
