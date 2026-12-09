{
  # root 在每台 NixOS 上都与登录账户同一套 shell：服务器直接登录它，工作站经 sudo -i 或 root SSH。
  # 它的 HM 环境在 modules/home.nix 绑定。
  aspects.nixos.base =
    { pkgs, ... }:
    {
      users.users.root.shell = pkgs.zsh;
    };

  aspects.nixos.workstation =
    {
      pkgs,
      username,
      sshKeys,
      ...
    }:
    {
      users.users.${username} = {
        isNormalUser = true;
        shell = pkgs.zsh;
        extraGroups = [
          "wheel"
          "docker"
        ];
        openssh.authorizedKeys.keys = sshKeys;
      };

      security.sudo = {
        wheelNeedsPassword = false;
        # sudo 默认丢掉 EDITOR，sudo systemctl edit 这类命令会落回 nano；保留它，与 macOS 自带的 sudoers 一致。
        extraConfig = ''
          Defaults env_keep += "EDITOR VISUAL"
        '';
      };
    };

  # nix-darwin 的 homebrew 与用户级 defaults 都依赖 primaryUser，账户因此属于 Darwin base。
  aspects.darwin.base =
    {
      pkgs,
      username,
      sshKeys,
      ...
    }:
    {
      system.primaryUser = username;

      users.knownUsers = [ username ];
      users.users.${username} = {
        home = "/Users/${username}";
        shell = pkgs.zsh;
        uid = 501;
        openssh.authorizedKeys.keys = sshKeys;
      };

      security.sudo.extraConfig = ''
        ${username} ALL=(ALL) NOPASSWD:ALL
      '';

      security.pam.services.sudo_local.touchIdAuth = true;
    };
}
