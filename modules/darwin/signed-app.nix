{
  lib,
  self,
  ...
}: let
  user = lib.escapeShellArg self.lib.facts.userName;
in {
  # Activation text that puts a signed copy of a built app into /Applications. macOS ties
  # an app's permissions to its signature, and an ad hoc one is new with every build. A
  # copy that fails to sign never replaces the app.
  flake.lib.installSignedApp = {
    app,
    identity,
    signArgs ? [],
    onInstall ? "",
  }: let
    name = lib.removeSuffix ".app" (baseNameOf app);
    installed = "/Applications/${name}.app";
  in ''
    if [ "$(cat ${installed}/Contents/Resources/source 2>/dev/null)" != ${app} ]; then
      echo "signing ${installed}..." >&2
      signing=$(mktemp -d)
      cp -R ${app} "$signing/"
      chmod -R u+w "$signing"
      echo ${app} > "$signing/${name}.app/Contents/Resources/source"
      chown -R ${user} "$signing"
      # -H: codesign finds the login keychain through the user's HOME.
      if sudo -H --user=${user} -- ${lib.escapeShellArgs (["codesign" "--force" "--sign" identity] ++ signArgs)} "$signing/${name}.app"; then
        rm -rf ${installed}
        mv "$signing/${name}.app" ${installed}
        ${onInstall}
      else
        echo >&2 "warning: failed to sign ${name}; is the login keychain unlocked?"
      fi
      rm -rf "$signing"
    fi
  '';
}
