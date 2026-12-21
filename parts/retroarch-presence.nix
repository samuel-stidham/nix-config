# retroarch-presence: a daemon that shows the running RetroArch game as Discord
# rich presence. This is your own tool. It polls RetroArch's network command
# port and talks to the Discord client over its local IPC socket.
#
# WHY IT IS HERE. Until 2026-12-08 it was a `go install` from the checkout, and
# the binary sat at ~/go/bin. package-audit flagged it on 2026-12-06:
#   UNRECORDED (1), neither in Nix nor in the record.
#     go:retroarch-presence
# A line in docs/recorded-packages.txt would have silenced that. It was rejected,
# because that file is for tools kept OUTSIDE Nix, and this one has a service
# that depends on it. A fresh machine would get neither the binary nor the unit.
# The unit lives in ../home/retroarch-presence.nix.
#
# PINNED BY COMMIT, NOT BY TAG. The repo has no release tag yet. The rev below is
# main as of 2026-10-09, its only commit. Once a tag exists, switch to the
# `rev = "v${version}"` shape that safetybox.nix uses. To bump, change rev, then
# take the new hash from:
#   nix flake prefetch github:samuel-stidham/retroarch-presence/<rev>
#
# vendorHash is null because go.mod names no dependency and the repo carries no
# go.sum. The first dependency added upstream turns that into a real hash, and
# the build error prints it.
#
# Plain buildGoModule is enough. go.mod asks for go >= 1.26.7, and the nixpkgs
# default Go was 1.27.4 on 2026-12-08.
pkgs:
pkgs.buildGoModule {
  pname = "retroarch-presence";
  version = "0-unstable-2026-10-09";

  src = pkgs.fetchFromGitHub {
    owner = "samuel-stidham";
    repo = "retroarch-presence";
    rev = "4ed661a79215bf9bf5abe1303b2cd8da411b4504";
    hash = "sha256-2LwRkCeYi2VJ88/yL64FdKGJ0Wc3ZUNCJQymuTD5Gjc=";
  };

  vendorHash = null;

  # The repo holds one command. Naming it keeps a later second command from
  # landing on PATH by accident.
  subPackages = [ "cmd/retroarch-presence" ];

  # No license field. The repo carries no LICENSE file as of the pinned commit.
  meta = {
    description = "Discord rich presence for RetroArch";
    homepage = "https://github.com/samuel-stidham/retroarch-presence";
    mainProgram = "retroarch-presence";
    platforms = pkgs.lib.platforms.linux;
  };
}
