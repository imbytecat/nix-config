{ inputs, ... }:
let
  # NixOS 服务模块取自 llm-agents 打包的那份源码，和 daemon 是同一个版本。源码不分平台，取哪个平台的包都一样。
  serviceModule = "${import ../_source-at-eval.nix inputs.llm-agents.packages.x86_64-linux.paseo.src}/nix/module.nix";

  # 0.21.0 仍没有 daemon 级默认模式配置，Bypass 也仍不放行复合命令的删除检查（未打补丁时同名测试失败）。补丁改已打包的 JS，保留上游二进制缓存。
  paseoFor =
    pkgs:
    pkgs.applyPatches {
      src = inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.paseo;
      patches = [ ./_paseo-full-auto.patch ];
      postPatch = ''
        substituteInPlace bin/paseo bin/paseo-server --replace-fail "$src/libexec/paseo" "$out/libexec/paseo"
        ${pkgs.nodejs_22}/bin/node ${./_paseo-full-auto.test.mjs} "$PWD/libexec/paseo"
      '';
    };

  mergeSettings =
    lib: pkgs: path: name: settings:
    lib.hm.dag.entryAfter [ "linkGeneration" ] (
      lib.hm.generators.mkImpureConfigMerger {
        inherit pkgs path;
        format = "json";
        empty = "{}";
        jqOperation = "$dynamic * $static";
        mode = "600";
        staticSettings = (pkgs.formats.json { }).generate name settings;
      }
    );
in
{
  aspects.nixos.workstation =
    {
      config,
      lib,
      pkgs,
      username,
      ...
    }:
    let
      sessionEnv = config.sops.templates."session.env";
    in
    {
      imports = [ serviceModule ];
      services.paseo = {
        enable = true;
        package = paseoFor pkgs;
        user = username;
        group = config.users.users.${username}.group;
        relay.enable = lib.mkDefault false;
        # 上游只加 profile，缺少 HM sessionPath 里的 mise shims。
        inheritUserEnvironment = false;
      };
      systemd.services.paseo = {
        after = [
          "sops-install-secrets.service"
          "home-manager-${username}.service"
        ];
        unitConfig.ConditionPathExists = sessionEnv.path;
        serviceConfig.EnvironmentFile = sessionEnv.path;
        environment.PATH = lib.mkForce (
          import ./_service-path.nix lib config.home-manager.users.${username}.home
        );
      };
      sops.templates."session.env".restartUnits = [ "paseo.service" ];
    };

  aspects.nixos.desktop =
    { pkgs, ... }:
    {
      environment.systemPackages = [
        inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system}.paseo-desktop
      ];
    };

  # macOS cask 同时提供桌面端和 paseo CLI。
  aspects.darwin.desktop.homebrew.casks = [ "paseo" ];

  aspects.homeManager.desktop =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      appData =
        if pkgs.stdenv.hostPlatform.isDarwin then
          "${config.home.homeDirectory}/Library/Application Support"
        else
          config.xdg.configHome;
    in
    {
      home.activation.paseoDesktopClient =
        mergeSettings lib pkgs "${appData}/Paseo/desktop-settings.json" "paseo-desktop-settings.json"
          {
            settings.daemon.manageBuiltInDaemon = false;
          };
    };

  aspects.homeManager.workstation =
    {
      aiCatalog,
      config,
      lib,
      osConfig,
      pkgs,
      withSessionEnv,
      ...
    }:
    {
      launchd.agents.paseo = {
        enable = true;
        config = {
          ProgramArguments = [
            (withSessionEnv "paseo-with-secrets" "exec ${lib.getExe' (paseoFor pkgs) "paseo-server"}")
          ];
          EnvironmentVariables.PATH = import ./_service-path.nix lib config.home;
          RunAtLoad = true;
          KeepAlive = true;
          ProcessType = "Interactive";
        };
      };

      # CLI 和桌面端都要写 config.json，登录信息和其他运行时设置随文件保留。
      home.activation.paseoConfig =
        mergeSettings lib pkgs "${config.home.homeDirectory}/.paseo/config.json" "paseo-config.json"
          {
            daemon.listen = "127.0.0.1:6767";
            # 允许 relay 的主机保留 CLI 写入的配对开关，避免 switch 后又被关闭。
            daemon.relay = lib.optionalAttrs (!(osConfig.services.paseo.relay.enable or false)) {
              enabled = false;
            };
            agents.providers.omp = {
              enabled = true;
              # omp 也会列出网关不提供的模型，默认选用与 omp.nix 相同的 Opus。
              additionalModels = [
                {
                  id = aiCatalog.ref "opus";
                  label = aiCatalog.models.opus.name;
                  isDefault = true;
                }
              ];
            };
          };
    };
}
