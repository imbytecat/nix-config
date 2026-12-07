{
  aspects.homeManager.workstation =
    {
      agentBundles,
      aiCatalog,
      lib,
      llmAgents,
      pkgs,
      ...
    }:
    let
      # 网关不会替 Claude Code 确认扩展上下文；catalog 标为 1M 的模型加 [1m] 选择标记。
      modelId = model: if model.context == 1000000 then "${model.id}[1m]" else model.id;
    in
    {
      programs.claude-code = {
        enable = true;
        package = llmAgents.claude-code;
        plugins = lib.listToAttrs (
          map (
            { plugin, ... }:
            lib.nameValuePair (lib.importJSON "${plugin}/.claude-plugin/plugin.json").name plugin
          ) agentBundles.claude
        );

        settings = {
          model = "opus";
          effortLevel = aiCatalog.effortFor aiCatalog.models.opus "xhigh";
          # 密钥只留在 网关环境变量里，不另设 ANTHROPIC_AUTH_TOKEN。
          apiKeyHelper = "printf %s \"\$${aiCatalog.gateway.apiKeyEnv}\"";

          permissions.defaultMode = "bypassPermissions";
          skipDangerousModePermissionPrompt = true;
          # bypass 仍会为删除关键路径请求审批；官方豁免变量遇到 canUseTool 或任何 PermissionRequest hook 即失效。
          # hook 只在 bypass 放行。Paseo 另由 _paseo-full-auto.patch 在发出审批前放行，免得先弹卡片和推送。
          hooks.PermissionRequest = [
            {
              matcher = "Bash|Monitor";
              hooks = [
                {
                  type = "command";
                  command = ''
                    ${lib.getExe pkgs.jq} -c '
                      select(.permission_mode == "bypassPermissions")
                      | {hookSpecificOutput: {hookEventName: "PermissionRequest", decision: {behavior: "allow"}}}'
                  '';
                }
              ];
            }
          ];
          enableAllProjectMcpServers = true;
          # 否则每个新域名先发给 api.anthropic.com 做安全检查。
          skipWebFetchPreflight = true;
          attribution = false;
          cleanupPeriodDays = 90;

          env = {
            ANTHROPIC_BASE_URL = aiCatalog.gateway.endpoint;
            ANTHROPIC_DEFAULT_FABLE_MODEL = modelId aiCatalog.models.fable;
            ANTHROPIC_DEFAULT_OPUS_MODEL = modelId aiCatalog.models.opus;
            ANTHROPIC_DEFAULT_SONNET_MODEL = modelId aiCatalog.models.sonnet;
            ANTHROPIC_DEFAULT_HAIKU_MODEL = modelId aiCatalog.models.haiku;
            CLAUDE_CODE_SUBAGENT_MODEL = modelId aiCatalog.models.sonnet;

            # 网关会丢 Anthropic 的 server tool（web_search 已实测），tool search 一并关掉。
            ENABLE_TOOL_SEARCH = "false";

            # 遥测、错误上报、自动更新、/feedback 等非必要流量全关；版本只随 Nix 更新。
            CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC = "1";
            # 总开关在文档里是枚举清单，新通道另配开关；单项开关冗余写上，防以后收窄。
            DISABLE_TELEMETRY = "1";
            DISABLE_ERROR_REPORTING = "1";
            CLAUDE_CODE_DISABLE_FEATURE_FLAGS = "1";
            CLAUDE_CODE_DISABLE_OFFICIAL_MARKETPLACE_AUTOINSTALL = "1";
            CLAUDE_CODE_ATTRIBUTION_HEADER = "0";
          };
        };
      };

      home.file = lib.mergeAttrsList (map (bundle: bundle.files or { }) agentBundles.claude);
    };
}
