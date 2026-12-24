{
  aspects.homeManager.workstation =
    { config, pkgs, ... }:

    {
      home.packages = with pkgs; [
        # HM 的 Go 模块即使没有配置也会接管 go/env，导致 go env -w 无法写入。
        go
        python3

        bash-language-server
        dockerfile-language-server
        gopls
        just-lsp
        nixd
        typescript-language-server
        yaml-language-server

        biome
        nixfmt
        ruff
        shellcheck
      ];

      programs.bun = {
        enable = true;
        enableGitIntegration = false;
      };
      programs.uv.enable = true;

      programs.mise = {
        enable = true;
        globalConfig.settings = {
          trusted_config_paths = [ "/" ];
          all_compile = false;
        };
      };

      # 交互 zsh 之外（非交互 shell、SSH、Paseo 服务）没有 `mise activate`；shims 按 cwd 取项目锁的版本，项目外回落到 Nix 版本。
      # go install 与 bun add -g 的落点排在 shims 之后。
      home.sessionPath = [
        "${config.xdg.dataHome}/mise/shims"
        "$HOME/go/bin"
        "$HOME/.bun/bin"
      ];
    };

  # rustc 经 PATH 上的 cc 链接，cc crate 也用它编译依赖里的 C/C++；macOS 的 cc 来自 Xcode。
  # 不用 clang：nixpkgs 的 clang 闭包本身就含完整 gcc。make 给 openssl-src 这类 vendored 构建用。
  # rustup 用 nixpkgs 的：它给装下的工具链 patchelf，并让 rust-lld 经 Nix ld wrapper 写 RUNPATH，
  # 官方版的产物缺 RUNPATH（rust-lang/rust#162781）。mise 只在 ~/.cargo/bin/cargo 不存在时复用它。
  aspects.nixos.workstation =
    { pkgs, ... }:
    {
      environment.systemPackages = with pkgs; [
        gcc
        gnumake
        rustup
      ];
    };
}
