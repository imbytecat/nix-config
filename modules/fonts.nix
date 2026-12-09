let
  terminal =
    { pkgs, ... }:
    {
      fonts.packages = with pkgs; [
        maple-mono.NF-CN-unhinted
        nerd-fonts.symbols-only
      ];
    };
in
{
  aspects.darwin.desktop = terminal;

  # 字体是工作站加上去的：服务器用不到，base 不带 NixOS 默认开着的 fontconfig。
  aspects.nixos.base =
    { lib, ... }:
    {
      fonts.fontconfig.enable = lib.mkDefault false;
    };

  # 无头工作站同样需要：Chromium 按 fontconfig 回退，缺字体时 agent 截图里的中文和 emoji 都是方框。
  # Noto 覆盖各文字，与 macOS 自带字体看齐；SC 字族需排在默认 Noto 前，避免 en_US 选到日文字形。
  aspects.nixos.workstation =
    { pkgs, ... }:
    {
      fonts = {
        fontconfig.enable = true;

        packages = with pkgs; [
          noto-fonts
          noto-fonts-cjk-sans
          noto-fonts-cjk-serif
          noto-fonts-color-emoji
        ];

        fontconfig.defaultFonts = {
          sansSerif = [
            "Noto Sans"
            "Noto Sans CJK SC"
          ];
          serif = [
            "Noto Serif"
            "Noto Serif CJK SC"
          ];
          emoji = [ "Noto Color Emoji" ];
        };
      };
    };

  aspects.nixos.desktop =
    { pkgs, lib, ... }:
    {
      imports = [ terminal ];

      fonts = {
        packages = with pkgs; [
          sarasa-gothic
          lxgw-wenkai
          inter
          ttf-ms-win10 # WPS 需要 Windows 具名字体；来源取舍见 pkgs/ttf-ms-win10。
        ];

        fontconfig.defaultFonts = {
          sansSerif = lib.mkBefore [ "Inter" ];
          monospace = lib.mkBefore [
            "Maple Mono NF CN"
            "Sarasa Mono SC"
          ];
        };
      };
    };
}
