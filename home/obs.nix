{ self, system, pkgs, lib, ... }:

# OBS Studio with four plugins, started through the pinned nixGLNvidia. One
# stream goes to Twitch, Kick and YouTube, encoded once on the GPU.
#
# The module declares the package, the plugins and the launcher. Nothing else.
# Scenes, profiles and encoder settings belong to the OBS GUI. OBS writes them
# under ~/.config/obs-studio, with the stream keys beside them. obs-multi-rtmp
# keeps its own keys in the same tree. No file from that tree belongs in this
# repo, in the store or in a log.
#
# NVENC IS COMPILED IN AND STILL MISSING WITHOUT THE LAUNCHER.
#
# nixpkgs builds the NVENC plugin on every Linux OBS. nv-codec-headers-12 is an
# unconditional buildInput and upstream's ENABLE_NVENC defaults to ON. The store
# path holds lib/obs-modules/core/obs-nvenc.so. That is half of it.
#
# At startup OBS runs its helper, bin/obs-nvenc-test, and offers NVENC only for
# the codecs the helper reports. The helper opens libnvidia-encode.so.1 by
# soname. Its RUNPATH names glibc and gcc, so it finds no driver. Run bare on
# 2026-12-24 it printed:
#
#   Cannot load libnvidia-encode.so.1
#   reason=nvenc_lib
#   nvenc_supported=false
#
# OBS reads that answer and registers no NVENC encoder. By reading, it would
# still start and render. The reason reaches the OBS log alone, through
# `[NVENC] Test process failed` in plugins/obs-nvenc/nvenc-helpers.c. No window
# was opened, so what the GUI shows is unverified. That is the silent kind of
# failure.
#
# THE OBVIOUS FIX IS cudaSupport, AND IT FAILS TWICE.
#
# `obs-studio.override { cudaSupport = true; }` is what the package offers. In
# this lock the flag adds autoAddDriverRunpath and nothing more. That hook runs
# addDriverRunpath on every ELF, so each one carries /run/opengl-driver/lib.
#
# It costs a local compile first. A dry run answered "this derivation will be
# built" for obs-studio, because cache.nixos.org holds the default build only.
#
# It then fails anyway on this machine. /run/opengl-driver/lib holds
# libnvidia-encode.so.1, which needs libnvcuvid.so.1, and that file is absent.
# The helper printed the same three lines with LD_LIBRARY_PATH set to that
# directory. bootstrap.sh nix_opengl_driver links `lib*nvidia*`, and libnvcuvid
# has no "nvidia" in its name. That glob missed libcuda the same way once.
#
# WHAT WORKS IS THE REPO'S OWN nixGLNvidia.
#
# Its LD_LIBRARY_PATH carries a nix-built copy of the exact host driver. That
# copy holds libnvidia-encode, libnvcuvid and libcuda together. The OBS wrapper
# uses --prefix on LD_LIBRARY_PATH, so what nixGL exports survives. Prism's
# wrapper uses --set, which is why nixGL is a dead end in home/apps.nix.
#
# Verified 2026-12-24 with `nixGLNvidia obs-nvenc-test`. It printed
# driver_ver=595.112.07, nvenc_supported=true, and codec_supported=1 under
# [h264], [hevc] and [av1].
#
# The same launcher gives OBS its renderer. OBS 33 has one X11 renderer and it
# is EGL, in libobs-opengl/gl-x11-egl.c. nixGL points
# __EGL_VENDOR_LIBRARY_FILENAMES at the driver copy's ICD json. That is the
# variable ghosttyGL sets in home/terminals.nix.
#
# Ghostty takes that one variable and leaves LD_LIBRARY_PATH alone. OBS cannot,
# because the NVENC libraries reach it through LD_LIBRARY_PATH. The trade is
# that every child inherits the path. OBS's own children are store binaries,
# and they need it. A host program OBS opens, such as the file manager behind
# Show Recordings, inherits it too. Unverified what that does.
#
# BOTH LAUNCH PATHS REACH THE LAUNCHER.
#
# The launcher replaces bin/obs inside a symlinkJoin, as ghosttyGL does. The
# desktop entry, icons and plugin files come along untouched. The entry's Exec
# line is the bare name `obs`. The Cinnamon session PATH lists
# ~/.nix-profile/bin ahead of /usr/bin, read off the running cinnamon process.
# No other obs existed on this machine by apt, snap or flatpak.
#
# The nixGL binary is named after its driver version. The glob below resolves
# it at BUILD time, so the version stays pinned in flake.nix alone. A driver
# bump follows the procedure there, and this launcher follows the pin.
#
# A stale pin loses NVENC again. The store still held nixGLNvidia-595.99.02 on
# 2026-12-24. Under it, against the 595.112.07 module, the helper printed
# reason=cuda_init_803 and nvenc_supported=false. A host driver upgrade owes
# the pin bump and a `home-manager switch` before OBS can encode on the GPU.
#
# WHY NOT programs.obs-studio.
#
# The home-manager module calls pkgs.wrapOBS and puts the result straight on
# home.packages. It leaves no place for a launcher, and a second bin/obs would
# collide. This module makes the same wrapOBS call itself. home-manager's own
# nixGL module is unused here for the reason home/graphics.nix gives. One pin.
#
# wrapOBS exports OBS_PLUGINS_PATH, OBS_LEGACY_PLUGINS_PATH and
# OBS_LEGACY_PLUGINS_DATA_PATH. OBS 33 reads all three with no nixpkgs patch,
# in frontend/plugin-manager/PluginModuleLoader.hpp.
#
# GAME CAPTURE NEEDED ONE LINE REWRITTEN TO REACH A HOST PROGRAM.
#
# obs-vkcapture hooks a game two ways. Vulkan games load an implicit layer.
# OpenGL games get a library through LD_PRELOAD from `obs-gamecapture`.
#
# THE HOOK NEVER LOADED IN MINECRAFT. The nixpkgs script writes the preload
# path with the loader token $LIB. Nix's loader expands it to `lib`, where the
# file is. Ubuntu's loader expands it to `lib/x86_64-linux-gnu`, where nothing
# is. The loader printed this as one line, wrapped here to fit:
#
#   ERROR: ld.so: object '/nix/store/ws5jvyb2p01b1hfknl4nf1432vj9vlgd-obs-
#   vkcapture-1.5.6/$LIB/obs_glcapture/libobs_glcapture.so' from LD_PRELOAD
#   cannot be preloaded (cannot open shared object file): ignored.
#
# The program still exits 0 and runs uncaptured, so nothing looks wrong.
#
# The first version of this comment called Minecraft safe. It said the game's
# Java came from home/jdks.nix and ran on Nix's loader. That was a guess, and
# it was wrong. On 2026-12-24 the instance ran a Java that Prism had downloaded
# into its own data directory, java/java-runtime-delta/bin/java. The
# interpreter of that file is /lib64/ld-linux-x86-64.so.2, the host loader. The
# running game had LD_PRELOAD set and no hook in /proc/<pid>/maps. The Game
# Capture source in OBS stayed empty.
#
# The obvious fix is to point the instance at a Nix JDK. That leaves the trap
# set for every instance that takes a Java Prism downloaded.
#
# The fix is in postBuild below. It rewrites $LIB to `lib` in the launcher.
# Nix's loader made `lib` of the token anyway, so a Nix program sees no change.
# The token serves 32 bit games upstream. nixpkgs ships that hook as a second
# package behind `obs-gamecapture32`, which this module leaves alone. A 32 bit
# host game through that name is unverified.
#
# Loading the hook is half of it. nixpkgs patches the hook to open libGLX and
# libX11 by store path, so capture needs the game on those same copies. Prism's
# wrapper puts both on LD_LIBRARY_PATH. The running game's maps showed the two
# store paths the hook names.
#
# Verified 2026-12-24 with the host's /usr/bin/glxgears, a host-loader program,
# against the running OBS. Under the game's LD_LIBRARY_PATH and the rewritten
# path it printed `opengl capture started`. The OBS log gained
# `Client 1 connected` and `Creating texture from dmabuf 300x300`.
# The same program with an empty environment, on the host's own libGLX, was
# captured too. A Nix `ls` through the launcher printed no loader error.
#
# The Vulkan layer is less tied to the loader. Its manifest lands in
# ~/.nix-profile/share/vulkan/implicit_layer.d, which is on XDG_DATA_DIRS. The
# layer loads only where OBS_VKCAPTURE=1 is set. Its library wants nothing
# newer than GLIBC_2.17, and the host has 2.43. Whether Steam's container
# passes it through to a Proton game is unverified.
#
# The plugin's README wants NVIDIA 515.43.04 or newer and nvidia-drm.modeset=1.
# The driver is 595.112.07. modprobe.d sets `options nvidia-drm modeset=1`, and
# /sys/class/drm lists the card's connectors.
#
# Xcomposite window capture ships with OBS, needs no hook, and is the fallback.
#
# THE GUARD
#
# Linux only, through lib.optionals, as home/graphics.nix does. The same
# home.nix is applied to aarch64-darwin, where there is no nixGL. The let
# bindings are lazy, so darwin never evaluates them. Checked 2026-12-24 with
# isLinux false and every other input stubbed to throw. home.packages came
# back as [ ].
#
# The full darwin configuration evaluates on this machine neither with this
# module nor without it. It stops on a catppuccin build that wants a darwin
# builder.
#
# NVIDIA only as well, like ghosttyGL. On a host with another GPU the pinned
# launcher names a driver that is not there. Unverified on fedora, suse and
# darwin, no such machine available.

let
  nixGLNvidia = self.legacyPackages.${system}.nixGLNvidia;

  # obs-multi-rtmp sends the one stream to Kick and YouTube beside Twitch.
  # obs-pipewire-audio-capture gives the game, Discord and music a source each.
  # obs-vkcapture is the game capture discussed above. input-overlay draws keys
  # and mouse on stream.
  obsWithPlugins = pkgs.wrapOBS {
    plugins = with pkgs.obs-studio-plugins; [
      obs-multi-rtmp
      obs-pipewire-audio-capture
      obs-vkcapture
      input-overlay
    ];
  };

  obsGL = pkgs.symlinkJoin {
    name = "obs-studio-nixgl-${pkgs.obs-studio.version}";
    paths = [ obsWithPlugins ];
    postBuild = ''
      set -- ${nixGLNvidia}/bin/nixGLNvidia-*
      if [ "$#" -ne 1 ] || [ ! -x "$1" ]; then
        echo "obs: expected one nixGLNvidia-<version> launcher, got: $*" >&2
        exit 1
      fi
      launcher=$1

      rm "$out/bin/obs"
      cat > "$out/bin/obs" <<EOF
      #!${pkgs.runtimeShell}
      # Generated by home/obs.nix. See NVENC IS COMPILED IN AND STILL MISSING.
      exec $launcher ${obsWithPlugins}/bin/obs "\$@"
      EOF
      chmod +x "$out/bin/obs"

      # See THE HOOK NEVER LOADED IN MINECRAFT. The check after the sed fails
      # the build if upstream ever changes the line the sed expects.
      capture=$out/bin/obs-gamecapture
      sed 's|/\\\$LIB/obs_glcapture/|/lib/obs_glcapture/|' "$capture" > "$capture.fixed"
      hook=$(sed -n 's|^OBS_GLCAPTURE_LIB="\(.*\)"$|\1|p' "$capture.fixed")
      if [ ! -f "$hook" ]; then
        echo "obs: obs-gamecapture names no hook file, got: $hook" >&2
        exit 1
      fi
      rm "$capture"
      mv "$capture.fixed" "$capture"
      chmod +x "$capture"
    '';
  };
in
{
  home.packages = lib.optionals pkgs.stdenv.hostPlatform.isLinux [ obsGL ];
}
