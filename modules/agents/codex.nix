{ aiCatalog, lib, ... }:
let
  syncLogin =
    config: pkgs: username:
    lib.getExe (
      pkgs.writeShellApplication {
        name = "codex-api-login";
        text = ''
          # shellcheck source=/dev/null
          source ${lib.escapeShellArg config.sops.secrets."agents.env".path}
          printf '%s\n' "''${${aiCatalog.gateway.apiKeyEnv}:?}" |
            ${lib.getExe config.home-manager.users.${username}.programs.codex.package} login --with-api-key
        '';
      }
    );
in
{
  aspects.nixos.workstation =
    {
      config,
      pkgs,
      username,
      ...
    }:
    {
      systemd.services.sops-install-secrets.postStart = ''
        ${pkgs.util-linux}/bin/runuser -u ${lib.escapeShellArg username} -- ${syncLogin config pkgs username}
      '';
    };

  aspects.darwin.workstation =
    {
      config,
      pkgs,
      username,
      ...
    }:
    {
      # sops-nix 在 mkAfter（1500）解密，首次部署也要等新密钥落盘。
      system.activationScripts.postActivation.text = lib.mkOrder 1600 ''
        /usr/bin/sudo -Hu ${lib.escapeShellArg username} ${syncLogin config pkgs username}
      '';
    };

  # Codex 桌面端已并入 ChatGPT 桌面应用（bundle id 仍是 com.openai.codex），codex-app cask 停更并已废弃。
  # 应用自带 Codex 运行时，但与 CLI 共用下面管理的 ~/.codex 配置和登录。
  aspects.darwin.desktop.homebrew.casks = [ "chatgpt" ];

  aspects.homeManager.workstation =
    {
      aiCatalog,
      config,
      lib,
      llmAgents,
      pkgs,
      ...
    }:

    let
      # HM 的 codex 模块只在 preferXdgDirectories 时改用 ~/.config/codex；本仓不开，开了会在下面取 source 时求值失败。
      configDir = ".codex";
      codexHome = "${config.home.homeDirectory}/${configDir}";
      managedConfig = config.home.file."${configDir}/config.toml".source;
      defaultModel = aiCatalog.models.astra;
    in
    {
      programs.codex = {
        enable = true;
        package = llmAgents.codex;

        settings = {
          model_provider = "openai";
          openai_base_url = "${aiCatalog.gateway.endpoint}/v1";
          cli_auth_credentials_store = "file";
          model = defaultModel.id;
          forced_login_method = "api";
          check_for_update_on_startup = false;

          # AA 的 Codex 实测（2026-12-12）：6.3 Astra high 54 分与 xhigh 持平、成本低 36%，max 多 1 分、成本 2.9 倍；
          # OpenAI 的 Terminal-Bench 4.1 曲线上 high 65.5% 也高于 xhigh 64.8%。
          model_reasoning_effort = aiCatalog.effortFor defaultModel "high";
          model_reasoning_summary = "auto";

          approval_policy = "never";
          sandbox_mode = "danger-full-access";

          model_context_window = defaultModel.context;
          model_auto_compact_token_limit = defaultModel.context * 3 / 4;

          history.persistence = "none";
          analytics.enabled = false;
          feedback.enabled = false;
          # 记忆按设备存放、不同步；默认虽关，功能已 stable，显式关掉防止翻默认。
          features.memories = false;
        };
      };

      # Home Manager 默认把 config.toml 链到只读 store，Codex 无法持久化项目与 hook 信任。
      home.file."${configDir}/config.toml".enable = lib.mkForce false;
      home.activation.mutableCodexConfig = lib.hm.dag.entryAfter [ "linkGeneration" ] (
        lib.hm.generators.mkImpureConfigMerger {
          inherit pkgs;
          format = "toml";
          empty = "{}";
          jqOperation = "$dynamic * $static";
          path = "${codexHome}/config.toml";
          staticSettings = managedConfig;
        }
      );

      # 以前经 HM 装过 ponytail、caveman：缓存被复制成实体目录，HM 移除时不删，config.toml 的 enabled 也还在，
      # Codex 会照样加载；删掉缓存即停用（2026-12-07 实测）。各工作站都 switch 过后删掉这段。
      home.activation.removeOldCodexPlugins =
        lib.hm.dag.entryBetween [ "linkGeneration" ] [ "writeBoundary" ]
          ''
            run ${pkgs.coreutils}/bin/rm -rf ${lib.escapeShellArg "${codexHome}/plugins/cache/home-manager"}
          '';
    };
}
