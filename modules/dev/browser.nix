{
  # 项目里的 Playwright、Puppeteer 和 `agent-browser install` 下载通用 Linux 版 Chrome for Testing，经 nix-ld 找库；
  # 下面是它和 headless shell 的直接依赖（libudev 由 nix-ld 默认库提供）。agent-browser 本身走 wrapper 指定的 nixpkgs Chromium。
  # 只保证无头：有头模式还要 GL 和显示，Firefox、WebKit 另需 GTK 等一批库，目前没有项目用到。
  aspects.nixos.workstation =
    { pkgs, ... }:
    {
      programs.nix-ld.libraries = with pkgs; [
        alsa-lib
        at-spi2-core
        cairo
        cups
        dbus
        expat
        glib
        libgbm
        libx11
        libxcb
        libxcomposite
        libxdamage
        libxext
        libxfixes
        libxkbcommon
        libxrandr
        nspr
        nss
        pango
      ];
    };
}
