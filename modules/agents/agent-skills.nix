{
  self,
  inputs,
  lib,
  ...
}: let
  piHome = ".pi/agent";

  # pi takes only skills from agent-skills. Its instructions, agents, and own skills come from
  # pi-extensions (modules/agents/pi), and a skill of the same name there replaces the shared one.
  ownSkills = builtins.attrNames (builtins.readDir "${inputs.pi-extensions}/skills");
  skills = lib.subtractLists ownSkills inputs.agent-skills.lib.entries.pi.personal.skills;
in {
  flake.lib = {inherit piHome;};

  shared.modules.workstation = {pkgs, ...}: let
    tree = inputs.agent-skills.packages.${pkgs.stdenv.hostPlatform.system}.pi-personal;
  in {
    # pi writes inside these directories itself, so hjem owns the entries, never the directory.
    hjem.users.${self.lib.facts.userName}.files =
      {
        ${piHome} = {
          type = "directory";
          permissions = "0700";
        };
        "${piHome}/skills".type = "directory";
        "${piHome}/agents".type = "directory";
      }
      // lib.listToAttrs (map (skill: lib.nameValuePair "${piHome}/skills/${skill}" {source = "${tree}/skills/${skill}";}) skills);
  };

  # The home holds OAuth tokens: persisted, never in the backup allowlist.
  nixos.modules.workstation.persistence.data.directories = [
    {
      directory = piHome;
      mode = "0700";
    }
  ];
}
