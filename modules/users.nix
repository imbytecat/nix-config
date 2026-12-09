{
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

      security.sudo.wheelNeedsPassword = false;
    };

  # 服务器的登录用户是 root，shell 与工作站的账户一致；它的 HM 环境在 modules/home.nix 绑定。
  aspects.nixos.server =
    { pkgs, ... }:
    {
      users.users.root.shell = pkgs.zsh;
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
