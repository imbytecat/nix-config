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
      defaultModel = aiCatalog.models.astra;
      gatewayUrl = "${aiCatalog.gateway.endpoint}/v1";
      # 会话终身绑定 provider ID，恢复时不能换，所以 ID 不带传输方式，也不要再改名。
      # 不复用以前的 furtherverse：config.toml 里还留着它的 env_key，合并后拿不到该变量的进程会报错。
      providerId = "furtherverse-openai";
    in
    {
      programs.codex = {
        enable = true;
        package = llmAgents.codex;
        # Codex 需要把项目与 hook 信任写回 config.toml。
        mutableSettings = true;

        settings = {
          # 内置 openai 固定走 WebSocket 且不能覆盖，而网关的 new-api 不认 Codex 的 response.interrupt，
          # 运行中追加消息会让整轮报错（QuantumNous/new-api#8180），所以另立 provider 走 SSE。
          model_provider = providerId;
          model_providers.${providerId} = {
            # Codex 按这个名字启用远程压缩等 OpenAI 专属功能，与内置 provider 保持一致。
            name = "OpenAI";
            base_url = gatewayUrl;
            requires_openai_auth = true;
            supports_websockets = false;
          };
          # 切换前的会话仍绑定内置 openai，靠它连到网关。
          openai_base_url = gatewayUrl;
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

      # 以前经 HM 装过 ponytail、caveman：缓存被复制成实体目录，HM 移除时不删，config.toml 的 enabled 也还在，
      # Codex 会照样加载；删掉缓存即停用（2026-12-07 实测）。各工作站都 switch 过后删掉这段。
      home.activation.removeOldCodexPlugins =
        lib.hm.dag.entryBetween [ "linkGeneration" ] [ "writeBoundary" ]
          ''
            run ${pkgs.coreutils}/bin/rm -rf ${lib.escapeShellArg "${config.home.homeDirectory}/.codex/plugins/cache/home-manager"}
          '';
    };
}
