{
  aspects.homeManager.workstation =
    {
      inputs,
      lib,
      pkgs,
      ...
    }:
    let
      # 直接使用上游 packages，不加 overlay，保留 cache.numtide.com 命中。
      llmAgents = inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system};
      aiCatalog = import ./_ai-catalog.nix {
        inherit lib;
        modelsDev = inputs.models-dev;
      };
    in
    {
      # 各 agent 映射文件共用的数据与包只在这里构造一次。
      _module.args = {
        inherit aiCatalog llmAgents;
        gatewayProviders = import ./_gateway-providers.nix { inherit aiCatalog lib; };
      };

      home.packages = [
        llmAgents.skills
        llmAgents.agent-browser
      ];

      # 浏览器版本随 Nix（Linux 上 wrapper 指定的 Chromium）或 Homebrew（macOS 的 Chromium.app）更新。
      # 版本检查每次启动都劝 agent 跑 `agent-browser install`：下载的 Chrome 在 Linux 上被 wrapper 跳过，在 macOS 上会盖过 Homebrew 版且不再更新。
      home.sessionVariables.AGENT_BROWSER_NO_VERSION_CHECK = "1";
    };
}
