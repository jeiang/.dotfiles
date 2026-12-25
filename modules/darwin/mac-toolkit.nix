{inputs, ...}: {
  darwin.modules.workstation = {
    config,
    lib,
    pkgs,
    ...
  }: let
    user = lib.escapeShellArg config.system.primaryUser;
    identity = lib.escapeShellArg config.programs.nanolight.codesignIdentity;
    built = "${inputs.mac-toolkit.packages.${pkgs.stdenv.hostPlatform.system}.mac-toolkit}/Applications/mac-toolkit.app";
    installed = "/Applications/mac-toolkit.app";
  in {
    # macOS ties the login item and both permissions to the signature, and an ad hoc
    # one is new with every build. A copy that fails to sign never replaces the app.
    system.activationScripts.extraActivation.text = ''
      if [ "$(cat ${installed}/Contents/Resources/source 2>/dev/null)" != ${built} ]; then
        echo "signing ${installed}..." >&2
        signing=$(mktemp -d)
        cp -R ${built} "$signing/"
        chmod -R u+w "$signing"
        echo ${built} > "$signing/mac-toolkit.app/Contents/Resources/source"
        chown -R ${user} "$signing"
        # -H: codesign finds the login keychain through the user's HOME.
        if sudo -H --user=${user} -- codesign --force --sign ${identity} "$signing/mac-toolkit.app"; then
          rm -rf ${installed}
          mv "$signing/mac-toolkit.app" ${installed}
          launchctl kickstart -k "gui/$(id -u -- ${user})/${config.launchd.user.agents.mac-toolkit.serviceConfig.Label}" || true
        else
          echo >&2 "warning: failed to sign mac-toolkit; is the login keychain unlocked?"
        fi
        rm -rf "$signing"
      fi
    '';

    launchd.user.agents.mac-toolkit.serviceConfig = {
      ProgramArguments = ["${installed}/Contents/MacOS/mac-toolkit"];
      # libmalloc's compact mode, which macOS gives its own agents.
      EnvironmentVariables.MallocSpaceEfficient = "1";
      RunAtLoad = true;
      LimitLoadToSessionType = "Aqua";
      ProcessType = "Interactive";
    };
  };
}
