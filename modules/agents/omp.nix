{
  aspects.homeManager.workstation =
    {
      aiCatalog,
      gatewayProviders,
      lib,
      llmAgents,
      pkgs,
      ...
    }:

    let
      yamlFormat = pkgs.formats.yaml { };

      # apiKey 仅记录密钥环境变量名。
      # OMP 的原生 ID 是 moonshot，Pi 和 models.dev 用 moonshotai。
      providerId = family: if family == "moonshotai" then "moonshot" else family;
      ompModels.providers = lib.mapAttrs' (
        family: provider: lib.nameValuePair (providerId family) provider
      ) (gatewayProviders.mkProviders { apiKey = aiCatalog.gateway.apiKeyEnv; });
      ref = model: "${providerId model.provider}/${model.id}";
      role =
        nick: level:
        let
          model = aiCatalog.models.${nick};
        in
        "${ref model}:${aiCatalog.effortFor model level}";

      # config.yml 只读，禁用会尝试写 setupVersion 的向导。
      ompConfig = {
        setupVersion = 1;
        startup.setupWizard = false;
        enableInstallTelemetry = false;
        telemetry.otlpExportEnabled = false;
        dev.autoqa = false;
        # ACP 只有显式配置 yolo 才跳过客户端的工具审批。
        tools.approvalMode = "yolo";
        theme = {
          dark = "dark-catppuccin";
          light = "light-catppuccin";
        };
        symbolPreset = "nerd";
        providers.webSearchOrder = [ "exa" ];
        compaction.thresholdPercent = 75;
        # 记忆按设备存放、不同步；两项默认都关，显式写明防止翻默认。
        memory.backend = "off";
        autolearn.enabled = false;
        # OMP 给每个 provider 各拉一遍网关的 /v1/models，而网关每次都返回全部模型，再叠加自带目录，
        # 同一个模型会挂在好几家名下；Paseo 的列表也取自这里。
        enabledModels = map ref (lib.attrValues aiCatalog.models);
        modelRoles = {
          default = role "opus" "max";
          smol = role "deepseek" "max";
          slow = role "fable" "xhigh";
        };
      };

    in
    {
      home.packages = [ llmAgents.omp ];

      home.file = {
        ".omp/agent/models.yml".source = yamlFormat.generate "omp-models.yml" ompModels;
        ".omp/agent/config.yml".source = yamlFormat.generate "omp-config.yml" ompConfig;
      };
    };
}
