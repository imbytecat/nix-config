{ config, ... }:
{
  perSystem =
    {
      lib,
      pkgs,
      system,
      ...
    }:
    let
      host = config.flake.nixosConfigurations.ovh-dev;
      user = host.config.home-manager.users.${host._module.specialArgs.username};
      pi = user.programs.pi-coding-agent;
    in
    {
      checks = lib.optionalAttrs (system == "x86_64-linux") {
        # Pi 对不可用的默认档位会静默回退，直接检查新会话的实际状态。
        pi-default =
          pkgs.runCommand "check-pi-default"
            {
              nativeBuildInputs = [
                pi.package
                pkgs.jq
              ];
              models = user.home.file."${pi.configDir}/models.json".source;
              settings = user.home.file."${pi.configDir}/settings.json".source;
            }
            ''
              set -o pipefail
              export HOME="$TMPDIR" PI_SKIP_VERSION_CHECK=1
              mkdir -p "$HOME/.pi/agent"
              jq '(.providers[].apiKey) = "test-key"' "$models" > "$HOME/.pi/agent/models.json"
              cp "$settings" "$HOME/.pi/agent/settings.json"
              printf '%s\n' '{"id":"default","type":"get_state"}' '{"id":"models","type":"get_available_models"}' \
                | pi --mode rpc --no-session --no-extensions \
                | jq -es --slurpfile settings "$settings" --slurpfile config "$models" '
                    (any(.[]; .id == "default" and .success and
                      ([.data.model.provider, .data.model.id, .data.thinkingLevel] ==
                       ($settings[0] | [.defaultProvider, .defaultModel, .defaultThinkingLevel]))))
                    and
                    (any(.[]; .id == "models" and .success and
                      ([.data.models[] | select(.baseUrl == $config[0].providers[.provider].baseUrl)
                        | "\(.provider)/\(.id)"] as $routed | ($settings[0].enabledModels - $routed) == [])))'
              touch "$out"
            '';
      };
    };

  aspects.homeManager.workstation =
    {
      aiCatalog,
      config,
      gatewayProviders,
      lib,
      llmAgents,
      pkgs,
      ...
    }:
    let
      jsonFormat = pkgs.formats.json { };
      deepseek = aiCatalog.models.deepseek;

      # Pi 会给省略的常规档位补默认值；显式 null 才会从可选档位中排除。
      piEfforts = [
        "minimal"
        "low"
        "medium"
        "high"
        "xhigh"
        "max"
      ];
      piModels.providers = gatewayProviders.mkProviders {
        apiKey = "$" + aiCatalog.gateway.apiKeyEnv;
        aliasFields = model: {
          thinkingLevelMap =
            lib.genAttrs piEfforts (level: if builtins.elem level model.efforts then level else null)
            // {
              off = if model.canDisableThinking then "none" else null;
            };
        };
      };

      piSettings = {
        defaultProjectTrust = "always";
        defaultProvider = deepseek.provider;
        enabledModels = map aiCatalog.ref (builtins.attrNames aiCatalog.models);
        defaultModel = deepseek.id;
        defaultThinkingLevel = aiCatalog.effortFor deepseek "max";
        enableInstallTelemetry = false;
      };

      # Pi 不内置 web search；用 Exa 官方远程 MCP，key 与 OMP 共用会话 env 里的 EXA_API_KEY。
      # 显式 tools 列表会替换 Exa 的默认集，故 search/fetch 也要写上；direct 让模型无需 codemode 即可调用。
      piMcp.mcpServers.exa = {
        url = "https://mcp.exa.ai/mcp?tools=web_search_exa,web_search_advanced_exa,web_fetch_exa";
        headers.x-api-key = "\${EXA_API_KEY}";
        exposure = "direct";
      };
    in
    {
      programs.pi-coding-agent = {
        enable = true;
        package = llmAgents.pi;
        models = piModels;
        settings = piSettings;
      };

      # 版本只随 Nix input 更新，启动时不查上游。
      home.sessionVariables.PI_SKIP_VERSION_CHECK = "1";

      # HM 的 Pi 模块还没有 MCP 选项。
      home.file."${config.programs.pi-coding-agent.configDir}/mcp.json".source =
        jsonFormat.generate "pi-mcp.json" piMcp;
    };
}
