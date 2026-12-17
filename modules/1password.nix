let
  cli = {
    programs._1password.enable = true;
  };
in
{
  aspects.nixos.workstation = cli;
  aspects.darwin.workstation = cli;

  aspects.darwin.desktop.homebrew.casks = [ "1password" ];
}
