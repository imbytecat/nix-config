{
  aspects.homeManager.workstation =
    {
      lib,
      llmAgents,
      ...
    }:

    let
      skillsIn =
        dir:
        lib.mapAttrs (name: _: "${dir}/${name}") (
          lib.filterAttrs (_: type: type == "directory") (builtins.readDir dir)
        );

      # skill 取自 PATH 里那个 agent-browser 的源码，说明和命令行是同一个版本。
      managedSkills = skillsIn "${import ../_source-at-eval.nix llmAgents.agent-browser.src}/skills";
    in
    {
      # Codex、OMP、Pi 读这里。逐项链接，保留 ~/.agents/skills 可写供 CLI 安装其他 skill。
      home.file = lib.mapAttrs' (
        name: source:
        lib.nameValuePair ".agents/skills/${name}" {
          inherit source;
        }
      ) managedSkills;

      # Claude Code 只读 ~/.claude/skills，看不到上面那份。
      programs.claude-code.skills = managedSkills;
    };
}
