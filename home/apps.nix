{ pkgs, lib, ... }:

# Desktop and dev applications that Nix owns. The house rule is Flatpak-first for
# desktop apps, and these are deliberate exceptions or additions to it, chosen
# because Nix has them, no good Flatpak exists, or the native build integrates
# better. Pure desktop apps like calibre, gimp, hexchat, and pidgin still go
# through Flatpak.
#
# The full mapping is not a separate doc. It is this list plus the _vendor_*
# functions in bootstrap.sh. Earlier text cited .agents/install-policy.md, which
# was never written, so the rule is stated inline here instead of pointed at.

{
  # Guarded to Linux. The flake applies this home.nix to aarch64-darwin too, and
  # this list holds packages with no darwin build. wineWow64Packages.stable is a
  # Linux-only WoW64 split by construction. It throws "not available on the
  # requested hostPlatform" and aborts darwin eval once the list is forced.
  # eclipses.eclipse-java was the other such package until 2026-11-02. The rest
  # are Linux desktop and dev apps, and the machine this repo reproduces is Linux,
  # so they belong inside one guard rather than a per-package split. lib.optionals
  # drops the whole list to empty off Linux. Unverified on darwin, no such machine
  # available.
  home.packages = lib.optionals pkgs.stdenv.hostPlatform.isLinux (with pkgs; [
    # Screenshot tool moved to home/flameshot.nix, which manages it through the
    # services.flameshot module (X11 legacy grab + tray daemon).

    # JetBrains IDE manager. Confirmed 3.6.4.86641. It is not on Flathub, so Nix
    # is the cleanest channel. Note it still self-updates the IDEs it installs
    # into ~/.local/share/JetBrains, outside Nix. If you prefer fully
    # declarative IDEs, drop this and use nixpkgs jetbrains.* attributes
    # instead.
    jetbrains-toolbox

    # Octave for scientific work. Confirmed 11.3.0. Replaces the apt octave.
    octave

    # Wine for the MonoGame shader compiler. MonoGame is not packaged in nixpkgs,
    # so it stays a .NET tool and template set installed with the dotnet SDK from
    # languages.nix. mgfxc needs Wine on Linux, and Nix provides it here. Point
    # MGFXC_WINE_PATH at this wine so mgfxc runs the shader compiler through it.
    # There is no MIGRATION.md. It was cited for the fuller steps and never
    # written, so the one step that matters is stated inline above.
    wineWow64Packages.stable

    # Winetricks for scripted Wine prefixes that hold non-game Windows apps.
    # Scrivener 3 is the first case. Its licence check needs real .NET 4.8 in
    # the prefix, and `winetricks dotnet48` is how every working report gets it.
    #
    # The obvious source is Ubuntu's own winetricks, which is 20250102 on 26.04.
    # That is older than the Wine 11 it would drive here. nixpkgs carries
    # 20260125, so the tool and the Wine above come from one lock file.
    #
    # Games do NOT use this. Heroic and Lutris are Flatpaks, see flatpaks() in
    # bootstrap.sh. They bring their own runners and their own 32-bit NVIDIA
    # runtime. /run/opengl-driver holds 64-bit libraries only, so a Nix launcher
    # would hand a 32-bit game no GL driver at all.
    winetricks

    # GUI apps moved off snaps to Nix during de-snap. Versions are newer or on
    # par with the snaps they replace, so exact-version matching is not needed.
    bruno                  # API client
    dbeaver-bin            # SQL GUI. Binary: dbeaver
    # ECLIPSE LEFT NIX 2026-11-02. eclipses.eclipse-java sat here from the
    # de-snap. It ran, and then it could not update. p2 writes into the
    # install and the store is read only. Oomph's startup tasks and Help >
    # Check for Updates both died on .eclipseproduct in the store. The IDE now
    # comes from upstream's tarball through bootstrap.sh eclipse_ide, into
    # ~/.local/opt/eclipse where p2 can write. home/eclipse.nix owns its
    # launcher entry. The error and the rejected alternatives are there.
    ghidra                 # reverse engineering
    halloy                 # IRC client
    keepassxc              # password manager
    obsidian               # notes, Electron and unfree
    racket                 # Racket language and DrRacket
    spotify                # music, Electron and unfree
    # TablePlus was here before as a vendor apt repo, since the nixpkgs build
    # lagged. It is replaced by dbeaver-bin above, which Nix owns and installs
    # the same way on every distro. That removed the TablePlus vendor branch
    # from bootstrap.sh. dbeaver-bin covers the same databases and more.

    # PrismLauncher from Nix, so it reads the Nix JDKs under ~/.local/share/jdks
    # directly with no Flatpak sandbox grant. Replaces the apt prismlauncher.
    # It needs /run/opengl-driver to exist, see the note below.
    prismlauncher
  ]);

  # PrismLauncher needs no wrapper. It needs /run/opengl-driver to exist.
  #
  # Its wrapper hardcodes `--set LD_LIBRARY_PATH /run/opengl-driver/lib:...`,
  # which is the NixOS path for the GPU driver. That directory does not exist on
  # this machine, so Prism found no GLX vendor and died four seconds into a
  # launch with "Fatal: Could not initialize GLX".
  #
  # nixGL cannot fix that, which is worth writing down because it is the obvious
  # thing to reach for and it is a dead end. The wrapper uses --set, not
  # --prefix, so it REPLACES LD_LIBRARY_PATH and discards whatever nixGL exported
  # before the app runs its first instruction.
  #
  # The fix is `./bootstrap.sh nix_opengl_driver`, which symlinks the Ubuntu
  # NVIDIA libs into /run/opengl-driver/lib at boot. It is a system concern, not
  # a per-app one: every Nix GUI app that touches the GPU looks there.
}
