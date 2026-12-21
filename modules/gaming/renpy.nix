_: {
  # Persist and back up saved Ren'Py games across reboots.
  nixos.modules.gaming = {
    persistence.data.directories = [".renpy"];
    backups.persist.homePaths = [".renpy"];
  };
}
