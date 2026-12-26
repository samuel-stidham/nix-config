{ self, system, pkgs, lib, ... }:

# Command line video tools that sit beside OBS. ffmpeg converts and inspects
# recordings. yt-dlp fetches reference video. whisper.cpp turns speech into
# caption files.
#
# The recordings are HEVC in MKV with several AAC tracks. That is an OBS GUI
# setting, and home/obs.nix declares no encoder setting. FilmCraft cuts those
# recordings. It arrives through the ArtCraft Launcher, outside this repo.
# docs/streaming.md maps the whole chain and names the owner of each piece.
#
# FFMPEG GOES THROUGH nixGLNvidia BECAUSE NVENC IS MISSING WITHOUT IT.
#
# nixpkgs builds h264_nvenc, hevc_nvenc and av1_nvenc into the default ffmpeg.
# The encoders open libnvidia-encode.so.1 at run time. Run bare on 2026-12-24,
# `ffmpeg -c:v hevc_nvenc` exited 255. Its first two lines were these, the
# second wrapped here to fit:
#
#   [hevc_nvenc @ 0x59f3e16a9740] Cannot load libnvidia-encode.so.1
#   [hevc_nvenc @ 0x59f3e16a9740] The minimum required Nvidia driver for
#   nvenc is 530.41.03 or newer
#
# The host driver is 595.112.07, so the second line points the wrong way. The
# cause is the one home/obs.nix records. /run/opengl-driver/lib holds
# libnvidia-encode.so.1 and lacks the libnvcuvid.so.1 that library needs.
#
# Under nixGLNvidia the same command exited 0. The launcher's LD_LIBRARY_PATH
# carries a nix-built copy of the host driver, with both libraries in it.
#
# THE OBVIOUS FIX IS THE DIRECTORY, AND IT BELONGS TO ANOTHER CHANGE.
#
# bootstrap.sh nix_opengl_driver links `lib*nvidia*` and `libcuda.so*` into
# that directory. One more glob, `libnvcuvid.so*`, would serve every Nix
# program at once. Simulated 2026-12-24 with a scratch copy of the directory
# plus that one library on LD_LIBRARY_PATH. Bare ffmpeg then encoded HEVC and
# exited 0.
#
# That function writes a boot unit as root and resolves a library directory
# per distro family. It needs sudo to rerun and its own review. Until it
# lands, the launcher is the fix. After it lands, ffmpeg can leave the
# launcher.
#
# ffprobe stays bare. It reads streams and needs no driver. ffplay goes
# through the launcher for its window. Unverified, no window was opened.
#
# WHISPER FALLS BACK TO THE CPU IN SILENCE.
#
# A Nix Vulkan program finds the host's nvidia_icd.json through XDG_DATA_DIRS.
# It then fails to open the library that manifest names. Bare `vulkaninfo`
# printed these on 2026-12-24, the first wrapped here to fit:
#
#   ERROR: [Loader Message] Code 0 : libGLX_nvidia.so.0: cannot open shared
#   object file: No such file or directory
#   Cannot create Vulkan instance.
#
# whisper-cli does not stop there. Run bare it logged "no GPU found",
# transcribed on the CPU and exited 0. With its -np flag no line names the GPU
# or the backend. That is the silent kind of failure.
#
# Under nixGLNvidia it logged "using Vulkan0 backend" for the RTX 5090. Eleven
# minutes of speech with the base.en model took 5.4 s there and 15.8 s on the
# CPU. nixGL exports no Vulkan variable. Its LD_LIBRARY_PATH is what lets the
# loader open libGLX_nvidia.so.0.
#
# whisper-cpp-vulkan is the GPU build cache.nixos.org holds. The CUDA build is
# `cudaSupport = true`. A dry run answered "these 4 derivations will be built"
# and wanted 669.9 MiB of downloads.
#
# The launcher covers every program in bin except the names in `skip`. A
# binary that upstream adds later gets the GPU by default. An explicit list
# of programs to wrap would leave a new one on the CPU with no error.
#
# A STALE PIN BRINGS THE SILENCE BACK.
#
# The launcher helps only while its driver copy matches the host's kernel
# module. The store still held nixGLNvidia-595.99.02 on 2026-12-24. Under it,
# against the 595.112.07 module, whisper-cli logged "no GPU found" and exited
# 0 again. ffmpeg failed loudly there, with CUDA_ERROR_SYSTEM_DRIVER_MISMATCH.
#
# So a host driver upgrade owes a pin bump and a `home-manager switch`.
# flake.nix records both halves under THE PROFILE GOES STALE, NOT THE PIN.
# When whisper's speed matters, look for "using Vulkan0 backend" in its log.
#
# MODELS STAY OUT OF THE STORE.
#
# whisper needs a ggml model file, 141 MiB for base.en. The package ships
# `whisper-cpp-download-ggml-model`, which fetches one into a directory you
# name. This module declares the tool. The model is data, like a recording.
# docs/streaming.md holds the commands.
#
# YT-DLP NEEDS NO LAUNCHER.
#
# It does no GPU work. The nixpkgs package patches deno in as its JavaScript
# runtime and puts ffmpeg-headless on its own PATH. `yt-dlp -v` printed
# "JS runtimes: deno-2.9.8" and "ffmpeg 9.0.2" on 2026-12-24.
#
# WHAT IS NOT HERE.
#
# LosslessCut is a Flatpak, see flatpaks() in bootstrap.sh. It is a pure
# desktop app, and Flathub carries the same 3.69.0 that nixpkgs does.
#
# There is no video player. Totem 43.2 ships with the desktop. Its GStreamer
# decoded a synthetic four hour test file on 2026-12-24 through nvh265dec,
# with all three AAC tracks. That ran headless. The Totem window itself and a
# real OBS recording are both unverified.
#
# There is no second editor. FilmCraft is the editor. Kdenlive is the fallback
# if FilmCraft fails on real recordings.
#
# There is no Discord. The vendor .deb is installed, and the _vendor_*
# functions in bootstrap.sh name it.
#
# THE GUARD
#
# Linux only through lib.optionals, and NVIDIA only, both as home/obs.nix
# explains. The let bindings are lazy, so darwin never evaluates them.
# Unverified on fedora, suse and darwin, no such machine available.

let
  nixGLNvidia = self.legacyPackages.${system}.nixGLNvidia;

  # Rebuilds a package's bin so each program starts through nixGLNvidia. The
  # glob resolves the versioned launcher at BUILD time, as home/obs.nix does,
  # so the driver version stays pinned in flake.nix alone.
  #
  # A name in `skip` that matches no program fails the build. Upstream renames
  # then surface here, where a stale name would otherwise wrap in silence.
  #
  # readlink takes ONE step, to the file in the source package. `readlink -f`
  # would follow an alias symlink to its end and lose the name the program was
  # called by. No program here is such an alias today.
  viaNixGL =
    {
      name,
      paths,
      skip ? [ ],
    }:
    pkgs.symlinkJoin {
      inherit name paths;
      postBuild = ''
        set -- ${nixGLNvidia}/bin/nixGLNvidia-*
        if [ "$#" -ne 1 ] || [ ! -x "$1" ]; then
          echo "${name}: expected one nixGLNvidia-<version> launcher, got: $*" >&2
          exit 1
        fi
        launcher=$1

        for bare in ${lib.escapeShellArgs skip}; do
          if [ ! -e "$out/bin/$bare" ]; then
            echo "${name}: skip names $bare, which is not in bin" >&2
            exit 1
          fi
        done

        wrapped=0
        for link in "$out"/bin/*; do
          prog=''${link##*/}
          case " ${lib.concatStringsSep " " skip} " in
            *" $prog "*) continue ;;
          esac
          target=$(readlink "$link")
          rm "$link"
          printf '%s\n' \
            "#!${pkgs.runtimeShell}" \
            "# Generated by home/video-tools.nix. See the header comment there." \
            "exec $launcher $target \"\$@\"" \
            > "$link"
          chmod +x "$link"
          wrapped=$((wrapped + 1))
        done

        if [ "$wrapped" -eq 0 ]; then
          echo "${name}: found no program to wrap" >&2
          exit 1
        fi
      '';
    };

  # bin and man are the two outputs home.packages would install for ffmpeg.
  ffmpegGL = viaNixGL {
    name = "ffmpeg-nixgl-${pkgs.ffmpeg.version}";
    paths = [
      pkgs.ffmpeg.bin
      pkgs.ffmpeg.man
    ];
    skip = [ "ffprobe" ];
  };

  # The download helper is a shell script around curl and wget.
  whisperGL = viaNixGL {
    name = "whisper-cpp-vulkan-nixgl-${pkgs.whisper-cpp-vulkan.version}";
    paths = [ pkgs.whisper-cpp-vulkan ];
    skip = [ "whisper-cpp-download-ggml-model" ];
  };
in
{
  home.packages = lib.optionals pkgs.stdenv.hostPlatform.isLinux [
    ffmpegGL
    whisperGL
    pkgs.yt-dlp
  ];
}
