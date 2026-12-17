{
  lib,
  pkgs,
  username,
  ...
}:

{
  imports = [ ./hardware-configuration.nix ];

  # just install（nixos-anywhere）用这里的 device；Live 上的 disko-install 只认命令行 --disk main <path>。
  disko.devices.disk.main = {
    device = lib.mkDefault "/dev/disk/by-id/nvme-HS-SSD-C2000Pro_1024G_AA000000000000001070";
    content.partitions.ESP.size = "1G";
  };

  boot.kernelPackages = pkgs.linuxPackages_latest;

  # 从默认 0xfff7bfff 仅清除 GFXOFF 位 0x8000，绕过 Navi 33 熄屏功耗异常（drm/amd#3549）。
  boot.kernelParams = [
    "amdgpu.ppfeaturemask=0xfff73fff"
    "consoleblank=0"
  ];

  # Xorg 自带的空白屏计时器独立于 DPMS，登录前的 LightDM 也用这组设置。
  services.xserver = {
    videoDrivers = [ "amdgpu" ];
    serverFlagsSection = ''
      Option "BlankTime" "0"
      Option "StandbyTime" "0"
      Option "SuspendTime" "0"
      Option "OffTime" "0"
    '';
  };
  hardware.enableRedistributableFirmware = true;
  hardware.amdgpu.initrd.enable = true;

  environment.systemPackages = [ pkgs.nvtop ];

  systemd.sleep.settings.Sleep = {
    AllowSuspend = false;
    AllowHibernation = false;
    AllowHybridSleep = false;
    AllowSuspendThenHibernate = false;
  };

  # 登录后 Xfce 会重新设置 Xorg 的 DPMS。
  home-manager.users.${username}.xfconf.settings.xfce4-power-manager = {
    "xfce4-power-manager/dpms-enabled" = false;
    "xfce4-power-manager/inactivity-on-ac" = {
      type = "uint";
      value = 0;
    };
  };

  system.stateVersion = "26.05";
}
