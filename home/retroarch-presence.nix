{ pkgs, lib, ... }:

# retroarch-presence, managed. The package rationale is in
# ../parts/retroarch-presence.nix.
#
# REPLACES a hand-installed pair: the `go install` binary at
# ~/go/bin/retroarch-presence, and a copy of the repo's
# contrib/systemd/retroarch-presence.service in ~/.config/systemd/user. The unit
# below carries the same settings as that file. Only ExecStart differs. It names
# the store path, where the contrib unit names %h/go/bin.
#
# ONE MANUAL STEP ON A MACHINE THAT HAD THE HAND INSTALL. home-manager will not
# replace a regular file it does not own, so the switch stops at the old unit
# file until it is gone. Remove the old pair first:
#   systemctl --user disable --now retroarch-presence
#   rm ~/.config/systemd/user/retroarch-presence.service ~/go/bin/retroarch-presence
# Leaving the binary in ~/go/bin keeps package-audit reporting it.
#
# THE CONFIG IS NOT MANAGED HERE. The daemon reads
# ~/.config/retroarch-presence/config.toml and needs application_id from it.
# That file is still written by hand from the repo's config.example.toml. On a
# fresh machine the service exits 78 until it exists, and systemd does not
# restart it. That is a known parity gap, left for a later change.
#
# Linux only. The daemon talks to Discord over a unix socket under
# XDG_RUNTIME_DIR, and the unit is systemd.

let
  retroarchPresence = import ../parts/retroarch-presence.nix pkgs;
in
{
  home.packages = lib.optionals pkgs.stdenv.hostPlatform.isLinux [
    retroarchPresence
  ];

  systemd.user.services.retroarch-presence = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
    Unit.Description = "Discord presence for RetroArch";

    Service = {
      ExecStart = lib.getExe retroarchPresence;
      Restart = "on-failure";
      RestartSec = 10;
      # 78 is a config error. Restarting cannot fix it, so systemd stops and the
      # reason stays at the top of journalctl --user -u retroarch-presence.
      RestartPreventExitStatus = 78;
    };

    Install.WantedBy = [ "default.target" ];
  };
}
