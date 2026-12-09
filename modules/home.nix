{ config, inputs, ... }:

let
  inherit (config) aspects;

  integration =
    { lib, pkgs, ... }:
    {
      home-manager = {
        useGlobalPkgs = true;
        useUserPackages = true;
        # 配置以 Nix 为准：与托管文件冲突的已有文件直接删除再链接，不留 .bak。
        backupCommand = "${lib.getExe' pkgs.coreutils "rm"} -f";
        extraSpecialArgs = { inherit inputs; };
      };
    };

  workstationUser =
    { username, ... }:
    {
      home-manager = {
        extraSpecialArgs = { inherit username; };
        users.${username}.imports = [
          aspects.homeManager.base
          aspects.homeManager.workstation
        ];
      };
    };

  desktopUser =
    { username, ... }:
    {
      home-manager.users.${username}.imports = [ aspects.homeManager.desktop ];
    };
in
{
  aspects.nixos.base = {
    imports = [
      inputs.home-manager.nixosModules.home-manager
      integration
    ];
    # root 在每台 NixOS 上都有 base：服务器直接登录它，工作站经 sudo -i 或 root SSH。
    home-manager.users.root.imports = [ aspects.homeManager.base ];
  };

  aspects.darwin.base.imports = [
    inputs.home-manager.darwinModules.home-manager
    integration
  ];

  # 工作站的账户在 base 上再叠 workstation（与 desktop）。
  # 服务器不传 username 和密钥，base 里的模块一旦依赖工作站才有的参数，eval-<host> 就会失败。
  aspects.nixos.workstation = workstationUser;
  aspects.darwin.workstation = workstationUser;

  aspects.nixos.desktop = desktopUser;
  aspects.darwin.desktop = desktopUser;

  # username 与 homeDirectory 由 HM 的 OS 集成从 users.users 推导。
  aspects.homeManager.base = {
    home.stateVersion = "26.05";
    xdg.enable = true;
  };
}
