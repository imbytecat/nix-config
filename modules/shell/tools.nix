{
  aspects.darwin.workstation.homebrew.brews = [ "mole" ];

  # 手敲命令时的导航、查看与搜索，每台机器的登录用户都有。
  aspects.homeManager.base =
    { lib, pkgs, ... }:

    {
      home.packages = with pkgs; [
        dust
        jq
        sd
        wget
        yq

        ouch
      ];

      programs.fzf = {
        enable = true;
        defaultCommand = "fd --type f --hidden --follow --exclude .git";
        defaultOptions = [
          "--height=40%"
          "--layout=reverse"
          "--border"
          "--info=inline"
        ];
        changeDirWidget.command = "fd --type d --hidden --follow --exclude .git";
        fileWidget.command = "fd --type f --hidden --follow --exclude .git";
        fileWidget.options = [
          "--preview 'bat --color=always --style=numbers --line-range=:200 {} 2>/dev/null || eza -la {}'"
        ];
        # Ctrl-R 交给 Atuin：空字符串禁用 fzf 的 history widget 绑定
        historyWidget.command = "";
      };

      programs.atuin = {
        enable = true;
        settings = {
          enter_accept = true;
          filter_mode = "host";
          filter_mode_shell_up_key_binding = "session";
          style = "compact";
          inline_height = 20;
          show_help = false;
        };
      };

      programs.zoxide = {
        enable = true;
        options = [ "--cmd cd" ];
      };

      programs.bat = {
        enable = true;
        extraPackages = with pkgs.bat-extras; [
          batgrep
          batwatch
        ];
      };

      programs.eza = {
        enable = true;
        git = true;
        icons = "auto";
        extraOptions = [
          "--group-directories-first"
        ];
      };

      programs.btop = {
        enable = true;
        settings = {
          vim_keys = true;
        };
      };

      programs.ripgrep.enable = true;
      programs.fd.enable = true;

      # base 装本体：nixpkgs 默认的那层包装只是带上图像、显卡与桌面探测的可选库，
      # 无头机器上输出相同，却要多 158 MiB。
      programs.fastfetch = {
        enable = true;
        package = lib.mkDefault pkgs.fastfetch-unwrapped;
      };
    };

  # 有图形桌面，那些探测才有内容。
  aspects.homeManager.desktop =
    { pkgs, ... }:
    {
      programs.fastfetch.package = pkgs.fastfetch;
    };

  # 开发和 agent 才用得到的留在工作站。
  aspects.homeManager.workstation =
    { config, pkgs, ... }:

    {
      home.packages = with pkgs; [
        socat
        # agent 查项目里的 SQLite 用；不进 nixos/base：NixOS 系统包连 doc 输出一起装，sqlite 的有 36 MiB。
        sqlite-interactive

        ffmpeg
        pandoc
        libredwg # FreeCAD DWG
      ];

      programs.direnv = {
        enable = true;
        nix-direnv.enable = true;
        config = {
          global = {
            warn_timeout = "120s";
          };
          whitelist = {
            prefix = [
              "${config.home.homeDirectory}/Developer"
              "${config.home.homeDirectory}/nix-config"
            ];
          };
        };
      };
    };
}
