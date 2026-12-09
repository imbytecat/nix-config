let
  # 显式 autoEnable 兼容 upstream 26.11 语义，确保 ports 真正启用。
  catppuccin = {
    enable = true;
    autoEnable = true;
    flavor = "mocha";
  };

  # 每台机器的主题都从求值时取来的源码本地构建，不用上游 cachix 里的成品：
  # 网关只够得着官方缓存，而求值时取的源码会随 derivation 从发起部署的机器拷过去。
  # 求值时下载得到的 store 路径与构建时下载的相同，主题内容不变。
  sources =
    { options, pkgs, ... }:
    let
      upstream = options.catppuccin.sources.default;

      ports =
        # 上游给这两个名字改名时在这里报错，而不是悄悄变回构建时下载和自带的 whiskers。
        assert upstream ? fetchCatppuccinPort && upstream ? whiskers;
        upstream.overrideScope (
          _: prev: {
            fetchCatppuccinPort =
              args:
              let
                src = prev.fetchCatppuccinPort args;
              in
              src
              // {
                outPath = builtins.fetchTarball {
                  inherit (src) url;
                  sha256 = src.outputHash;
                };
              };

            # 主题构建要用的模板工具取 nixpkgs 的，官方缓存里有；上游自带的那份版本一领先就得现编 Rust。
            whiskers = pkgs.catppuccin-whiskers;
          }
        );
    in
    {
      catppuccin.sources = ports // {
        # 这两个 port 的模块在求值时读文件：给包就得在求值时构建（IFD），另一平台的机器便求值不了这台主机。给源码路径。
        palette = "${ports.sources.palette}";
        starship = "${ports.sources.starship}/themes";
      };
    };
in
{
  aspects.nixos.desktop =
    { inputs, ... }:
    {
      imports = [
        inputs.catppuccin.nixosModules.catppuccin
        sources
      ];
      inherit catppuccin;
    };

  aspects.homeManager.base =
    { inputs, ... }:
    {
      imports = [
        inputs.catppuccin.homeModules.catppuccin
        sources
      ];
      inherit catppuccin;
    };
}
