{
  aspects.homeManager.workstation =
    {
      inputs,
      lib,
      ...
    }:

    let
      skillsIn =
        dir:
        lib.mapAttrs (name: _: "${dir}/${name}") (
          lib.filterAttrs (_: type: type == "directory") (builtins.readDir dir)
        );

      managedSkills = skillsIn "${inputs.agent-browser}/skills";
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
