{
  aspects.nixos.desktop =
    { pkgs, username, ... }:
    {
      services.xserver = {
        enable = true;
        displayManager.lightdm.enable = true;
        desktopManager.xfce = {
          enable = true;
          enableScreensaver = false;
        };
      };
      services.displayManager.defaultSession = "xfce";
      environment.xfce.excludePackages = with pkgs; [
        mousepad
        parole
        ristretto
      ];

      # 在已登录的 X11 会话中给 agent 提供键鼠和截图。
      environment.systemPackages = with pkgs; [
        xdotool
        scrot
      ];

      hardware.graphics.enable = true;
      security.rtkit.enable = true;
      services.pipewire = {
        enable = true;
        pulse.enable = true;
      };

      networking.networkmanager.enable = true;
      # 禁用会探测并抢占 /dev/ttyUSB* 的 ModemManager。
      networking.modemmanager.enable = false;
      users.users.${username}.extraGroups = [
        "networkmanager"
        "dialout"
      ];

      services.avahi = {
        enable = true;
        nssmdns4 = true;
        openFirewall = true;
      };

      hardware.bluetooth = {
        enable = true;
        powerOnBoot = true;
      };
    };
}
