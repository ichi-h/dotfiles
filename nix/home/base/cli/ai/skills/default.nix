targetDirectories:
let
  entries = builtins.readDir ./.;
  isSkillDirectory =
    name: entries.${name} == "directory" && builtins.pathExists (./. + "/${name}/SKILL.md");
  skillNames = builtins.filter isSkillDirectory (builtins.attrNames entries);
in
{
  home.file = builtins.listToAttrs (
    builtins.concatMap (
      targetDirectory:
      map (name: {
        name = "${targetDirectory}/${name}";
        value.source = ./. + "/${name}";
      }) skillNames
    ) targetDirectories
  );
}
