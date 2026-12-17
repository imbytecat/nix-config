{
  # 日用机终端是 Ghostty；SSH 到任何一台 NixOS 都要认识它的 TERM。
  aspects.nixos.base =
    { pkgs, ... }:
    {
      environment.systemPackages = [ pkgs.ghostty.terminfo ];
    };

  aspects.darwin.desktop =
    { username, ... }:
    {
      homebrew.casks = [ "ghostty" ];
      home-manager.users.${username}.programs.ghostty = {
        enable = true;
        package = null;
        settings = {
          font-family = "Maple Mono NF CN";
          font-size = 14;
          shell-integration-features = "cursor,sudo,title,ssh-env,ssh-terminfo";
        };
      };
    };
}
