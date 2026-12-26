{ pkgs, lib, ... }:

# Dev toolchains for every language folder under
# ~/code/personal-projects/language-specific. Nix owns these and they lead on
# PATH. Ubuntu's own gcc and clang stay untouched for the system layer.
#
# Attributes confirmed against github:NixOS/nixpkgs/nixos-unstable on 2026-08-25.
# The resolved versions are stated inline below, per toolchain. There is no
# .agents/languages.md. It was cited here but never written.

let
  # Step 6: latest gcc and clang/llvm from Nix, pinned by version. These lead on
  # PATH for dev work. Ubuntu's gcc 13 and its apt llvm stay for the system.
  # Confirmed on the lock of 2026-12-16: gcc16 is 16.2.0 and
  # llvmPackages_23.clang is 23.1.6. Drop to gcc15 (15.3.0) or llvmPackages_22
  # (clang 22.1.8) here if a newer compiler ever breaks a build.
  #
  # gcc16 IS STILL THE NEWEST GCC. On 2026-12-25 ftp.gnu.org/gnu/gcc listed
  # 16.2.0, dated 2026-08-07, as its newest release. nixpkgs has no gcc17.
  #
  # llvmPackages_23 TAKEN ON 2026-12-25. This binding held llvmPackages_22 until
  # then, on purpose. On 2026-08-25 clang 23 reported 23.1.0-rc1, a release
  # candidate, and the rule written here was "move once the rc suffix is gone".
  # It is gone. Every nixpkgs branch had also stopped at 22.1.8 for the 22
  # series, while 23 still took patch releases.
  #
  # 23.1.6 IS TWO PATCHES BEHIND UPSTREAM. LLVM's newest release that day was
  # 23.1.8, from 2026-12-15, and nixpkgs master carried 23.1.7. The lock is
  # already nixos-unstable HEAD, so no lock bump reaches further. Closing the
  # gap here means compiling LLVM from source. The channel closes it for free.
  gccPinned = pkgs.gcc16;
  llvmPinned = pkgs.llvmPackages_23;

  # gcc and clang both ship generic `cc`, `c++`, and `cpp` names, which collide
  # in the profile. buildEnv priority did not resolve it here, so give clang its
  # own copy with those three generic names removed. gcc then owns `cc`, `c++`,
  # and `cpp`, and clang stays available as `clang` and `clang++`.
  clangNoGeneric = pkgs.symlinkJoin {
    name = "clang-${llvmPinned.clang.version}-nogeneric";
    paths = [ llvmPinned.clang ];
    postBuild = ''
      rm -f "$out/bin/cc" "$out/bin/c++" "$out/bin/cpp"
    '';
  };

  # PHP with a curated extension set, shared with the php-fpm service behind
  # nginx. `default` is 8.5 and owns the bare names. `altCli` is 8.6 as php86
  # and composer86. The full rationale lives in ../parts/php.nix.
  phpBuilds = import ../parts/php.nix pkgs;
  phpWithExt = phpBuilds.default;

  # Go 1.27.5, one patch release AHEAD of the nixpkgs lock. Pinned 2026-12-25.
  #
  # WHY. go.dev listed 1.27.5 as the newest stable that day. The lock carried
  # 1.27.4 as go_1_27 and as its default `go`. nixpkgs-unstable and master
  # already carried 1.27.5.
  #
  # HISTORY. This binding was born on 2026-11-17 at 1.27.4, when every nixpkgs
  # branch stopped at 1.27.3. The lock later reached 1.27.4 by itself. That met
  # the drop condition written here, and the binding became a source build of
  # a compiler the cache already had. Upstream had moved again by the time
  # anyone looked, so the binding moved with it rather than being dropped.
  #
  # THE OBVIOUS FIX THAT DOES NOT WORK is bumping the nixpkgs lock. The lock
  # is nixos-unstable HEAD, 23bf3288 from 2026-12-16, so a bump moves nothing.
  #
  # THE SECOND OBVIOUS FIX is pointing the nixpkgs input at nixpkgs-unstable,
  # which has 1.27.5. That moves every package in the profile onto the less
  # tested channel, to gain one Go patch release.
  #
  # THE THIRD OBVIOUS FIX is an overlay replacing pkgs.go. Every Go package
  # in the profile would then rebuild from source, lego and yq-go included.
  # So this binding is local to the module, the same trade the Rust toolchain
  # below makes. Nothing outside the Go block sees it.
  #
  # THE TRADE. This compiler builds from source here, since no binary cache
  # has this derivation. nixpkgs' own 1.27 recipe and patches are reused
  # unchanged, and only the version and the source tarball differ. The sha256
  # is the one go.dev publishes for go1.27.5.src.tar.gz.
  #
  # DROP THIS once the LOCKED go_1_27 reaches 1.27.5 or later. Put go_1_27
  # back in its place and the tools below can return to their cached builds.
  # Check upstream first. This condition was met once already and missed.
  goPinned = pkgs.go_1_27.overrideAttrs (_: rec {
    version = "1.27.5";
    src = pkgs.fetchurl {
      url = "https://go.dev/dl/go${version}.src.tar.gz";
      sha256 = "72b8bac669666b1a72706f0703babf8936f316183afd4cdc479adb2a59b34779";
    };
  });

  # The builder for the four tools that parse or type-check Go source: gopls,
  # go-tools, gci and impl. Each links the go/types and go/parser of the
  # compiler that BUILT it. On 2026-12-25 the lock built all four with 1.27.4,
  # one release behind goPinned. A tool built by an older Go than the one on
  # PATH rejects newer modules, and nixpkgs' own gopls recipe records that
  # breakage. Building all four with goPinned keeps tool and compiler on one
  # release. The tool versions themselves do not move.
  buildGoPinned = pkgs.buildGo127Module.override { go = goPinned; };

  # Deno 2.9.10, two patch releases AHEAD of nixpkgs. Pinned 2026-12-25.
  #
  # WHY. Deno's GitHub releases named 2.9.10, from 2026-12-22, as the latest
  # that day. nixpkgs carried 2.9.8 on the lock, nixpkgs-unstable and master
  # alike.
  #
  # THIS IS THE OVERLAY flake.nix TOMBSTONES, BROUGHT BACK NARROWER. From
  # 2026-08-25 to 2026-09-07 this same derivation lived there as denoOverlay
  # and replaced pkgs.deno for every package. Here it is a binding local to
  # this module, the same shape as goPinned above. nixpkgs' own deno is
  # untouched. So yt-dlp in home/video-tools.nix keeps its cached build and
  # the 2.9.8 runtime nixpkgs patched into it.
  #
  # THE OBVIOUS FIX NOT TAKEN is overriding version and src on nixpkgs' deno.
  # That compiles deno from source on this machine and needs a new cargoHash
  # on every bump. It was not attempted, so its real cost is unmeasured. The
  # tombstone in flake.nix records why it was unaffordable at 2.9.5.
  #
  # THE TRADE. This is upstream's official binary, patched to run from the
  # store, with ONE output. nixpkgs' deno also ships denort and libdenort, and
  # it carries nixpkgs' patches and its test suite. The deno on PATH loses all
  # of that. `deno compile` has no store denort to use, so it downloads one.
  # Observed 2026-12-25: a first compile left
  # dl/release/v2.9.10/denort-x86_64-unknown-linux-gnu.zip under DENO_DIR, and
  # the compiled binary printed 2.9.10.
  #
  # DROP THIS once the locked nixpkgs deno reaches 2.9.10 or later. Put `deno`
  # back in the list below. Check upstream first, as with goPinned.
  denoPinned = pkgs.stdenvNoCC.mkDerivation (finalAttrs: {
    pname = "deno";
    version = "2.9.10";

    src =
      finalAttrs.passthru.sources.${pkgs.stdenvNoCC.hostPlatform.system}
        or (throw "denoPinned: unsupported system ${pkgs.stdenvNoCC.hostPlatform.system}");

    # autoPatchelfHook is Linux only, and the darwin binary needs no
    # interpreter rewrite, so the hook is guarded rather than the whole
    # binding. cc.cc.lib supplies libgcc_s, the one shared object the linux
    # binary wants that is not libc.
    nativeBuildInputs = [
      pkgs.unzip
      pkgs.installShellFiles
    ]
    ++ lib.optionals pkgs.stdenvNoCC.hostPlatform.isLinux [
      pkgs.autoPatchelfHook
    ];
    buildInputs = lib.optionals pkgs.stdenvNoCC.hostPlatform.isLinux [
      pkgs.stdenv.cc.cc.lib
    ];

    dontConfigure = true;
    dontBuild = true;

    # The zip holds a bare `deno` at its root, so the default unpacker's
    # srcRoot guessing has nothing to descend into.
    unpackPhase = ''
      runHook preUnpack
      unzip "$src"
      runHook postUnpack
    '';

    installPhase = ''
      runHook preInstall
      install -Dm755 ./deno "$out/bin/deno"
      runHook postInstall
    '';

    # COMPLETIONS IN postPatchelf, NOT installPhase. nixpkgs' deno ships bash,
    # zsh and fish completions, and the first draft of the 2.9.5 overlay
    # silently dropped all three. The empty output was visible only as a
    # zero-byte deno-2.9.5-fish-completions in the closure, which is the quiet
    # kind of regression.
    #
    # Regenerating them means RUNNING the binary, and on linux the binary
    # cannot run until autoPatchelfHook has rewritten its interpreter. That
    # hook lands in fixup, after installPhase, so generating there fails.
    # postPhases puts this after it instead. nixpkgs' own bun package solves
    # the identical problem the identical way, see
    # pkgs/by-name/bu/bun/package.nix.
    #
    # The canExecute guard matters for a cross build, where the host binary
    # cannot run on the builder. This flake never crosses, but a silent wrong
    # answer there is worth one conditional.
    postPhases = [ "postPatchelf" ];
    postPatchelf = lib.optionalString
      (pkgs.stdenvNoCC.buildPlatform.canExecute pkgs.stdenvNoCC.hostPlatform) ''
        installShellCompletion --cmd deno \
          --bash <("$out/bin/deno" completions bash) \
          --zsh <("$out/bin/deno" completions zsh) \
          --fish <("$out/bin/deno" completions fish)
      '';

    # Hashes came from `nix store prefetch-file` on each zip, 2026-12-25.
    passthru.sources = {
      "x86_64-linux" = pkgs.fetchurl {
        url = "https://github.com/denoland/deno/releases/download/v2.9.10/deno-x86_64-unknown-linux-gnu.zip";
        hash = "sha256-jOY8DylA0BxW0BwkZph2OY8jCKzph5HwZI6ILgnLK2M=";
      };
      "aarch64-darwin" = pkgs.fetchurl {
        url = "https://github.com/denoland/deno/releases/download/v2.9.10/deno-aarch64-apple-darwin.zip";
        hash = "sha256-yiUcw6PlNy1uPkX+iX9hi4W4EJltIzl9XAfCWB59C4U=";
      };
    };

    meta = pkgs.deno.meta // {
      mainProgram = "deno";
    };
  });
in
{
  home.packages = with pkgs; [
    # C and C++ (c-projects, cpp-projects). Pinned per Step 6.
    gccPinned
    clangNoGeneric
    llvmPinned.lld
    llvmPinned.lldb
    llvmPinned.clang-tools   # clangd, clang-format, clang-tidy, clang-query, etc.
    llvmPinned.llvm          # opt, llc, llvm-ar, llvm-nm, llvm-objdump, llvm-config

    # GNU build and debug tools. Matches build-essential, gdb, cmake, and the
    # autotools from apt. binutils gives ar, as, ld, nm, objdump, readelf, strip.
    gdb
    gnumake
    cmake
    ninja
    autoconf
    automake
    libtool
    pkg-config
    bison
    flex
    binutils
    gperf
    ccache
    meson       # modern build system, confirmed 1.10.2
    go-task     # the `task` runner, confirmed 3.52.0
    bazel       # confirmed 7.6.0

    # C/C++ analysis. valgrind is dynamic (memcheck, helgrind, cachegrind,
    # massif); the rest are static and complement clang-tidy (which ships in
    # clang-tools above and is the module-aware one, driven by clangd). These
    # are standalone tools independent of the compiler version, so clang-analyzer
    # riding clang 21 while the toolchain is clang 23 is fine.
    #
    # RECHECKED AT CLANG 23 ON 2026-12-25. clang-tools 23.1.6 ships scan-view
    # and scan-build-py, and still no scan-build. So the arrangement below
    # holds unchanged. scan-build from clang-analyzer 21.1.8 analysed a C file
    # beside the clang 23 toolchain and reported "No bugs found".
    #
    # LOW PRIORITY SINCE 2026-09-29. The nixpkgs bump to 7a0f122f (2026-09-28)
    # made clang-tools 22.1.8 ship its own bin/scan-view. The profile build then
    # died with "pkgs.buildEnv error: two given paths contain a conflicting
    # subpath" on clang-analyzer-21.1.8/bin/scan-view against clang-tools. The
    # obvious fix, dropping clang-analyzer, loses scan-build, which clang-tools
    # 22 still does not carry. lowPrio lets the scan-view matching the pinned
    # toolchain win and keeps scan-build from here.
    valgrind                # dynamic memory/thread analysis, confirmed 3.27.1
    (lib.lowPrio clang-analyzer)  # scan-build driver, confirmed 21.1.8
    include-what-you-use    # header hygiene (iwyu), confirmed 0.26
    flawfinder              # pattern-based C/C++ security scanner, confirmed 2.0.20

    # Go (go-projects, wails-projects). Confirmed 1.27.5 on 2026-12-25. The
    # compiler is goPinned from the let block above, which explains why it is
    # not nixpkgs' `go`. Dev tools outside nixpkgs live in ~/go/bin.
    #
    # gopls, go-tools, gci and impl are REBUILT with goPinned through
    # buildGoPinned. The other six stay on nixpkgs' cached builds, and the Go
    # that built each is stated beside it, read off the lock on 2026-12-25.
    # All six sit one patch release behind goPinned. Rebuild one the same way
    # if a module ever trips it.
    goPinned
    (gopls.override { buildGoLatestModule = buildGoPinned; })  # confirmed 0.24.0
    delve             # dlv debugger, confirmed 1.27.2, built with go 1.27.4
    golangci-lint     # confirmed 2.16.0, built with go 1.27.4
    gofumpt           # confirmed 0.12.0, built with go 1.27.4
    (go-tools.override { buildGoModule = buildGoPinned; })     # staticcheck, confirmed 2026.2.2
    gosec             # confirmed 2.30.0, built with go 1.27.4
    govulncheck       # confirmed 1.11.0, built with go 1.27.4
    gotests           # confirmed 1.10.0, built with go 1.27.4
    # gci and impl were `go install` binaries in ~/go/bin. Both are in nixpkgs, so
    # they come from the store now and stay reproducible. goplay, glyphs, meteor
    # and nishanths/license are NOT in nixpkgs, so they stay as go installs and are
    # recorded in docs/recorded-packages.txt instead.
    (gci.override { buildGoModule = buildGoPinned; })          # confirmed 0.14.0
    (impl.override { buildGoModule = buildGoPinned; })         # confirmed 1.5.0

    # Rust (rust-projects, tauri-projects). ONE toolchain derivation from
    # rust-overlay REPLACES the five nixpkgs packages that stood here until
    # 2026-11-14: rustc, cargo, rustfmt, clippy and rust-analyzer. The comment
    # above them said "swap in rust-overlay later", and this is that swap.
    #
    # WHY. Rust 1.100.0 shipped on 2026-11-12 and nixpkgs was still on 1.99.x
    # on every branch, master included. See the rust-overlay input in
    # flake.nix. Bumping the nixpkgs lock would have bought 1.99.1 at most.
    #
    # THE OBVIOUS FIX THAT DOES NOT WORK is overriding pkgs.rustc to the new
    # version. Every Rust package in the profile would then rebuild from
    # source against it, after the compiler itself builds from source.
    #
    # THE TRADE. These are upstream's prebuilt binaries, patched to run from
    # the store, where nixpkgs built its own from source. In return the whole
    # set moves as one release. rust-analyzer used to be a dated nixpkgs build
    # (2026-10-26) trailing the compiler. It is now the component shipped with
    # the same release, and rust-src is the std source it reads for completion.
    #
    # stable.latest means the newest stable the LOCKED rust-overlay knows. It
    # does not float. `nix flake update rust-overlay` moves it, and the golden
    # in tests/golden/hm-output.txt records the version that resulted.
    # Confirmed 1.100.0 on 2026-11-14.
    #
    # MOVED TO 1.101.0 ON 2026-12-25 by exactly that lock update. The locked
    # rust-overlay went from 5b87ee05 to d4c16057, and its manifest dates
    # 1.101.0 at 2026-12-24. The profile skipped 1.100.1, which shipped in
    # between and which nixpkgs master carried as its rustc that day.
    (rust-bin.stable.latest.default.override {
      extensions = [ "rust-src" "rust-analyzer" ];
    })
    # rustlings, the guided Rust exercise set. It was a `cargo install rustlings`
    # living in ~/.cargo/bin. Codified here so it comes from the store. ~/.cargo/bin
    # is on PATH now, but the Nix profile leads it (configure_path.fish), so this
    # copy wins. Drop the stray cargo build with `cargo uninstall rustlings`.
    rustlings         # confirmed 6.5.0

    # Scheme. guile, chosen over mit-scheme, which was a real package-parity gap.
    # mit-scheme is absent from Fedora and openSUSE and only ever came from apt on
    # Ubuntu. guile is in nixpkgs and packaged on every distro, so one Nix package
    # gives the same Scheme everywhere and the system layer installs none. See the
    # mit-scheme tombstones in bootstrap.sh for the absence evidence.
    guile             # confirmed 3.0.11

    # Zig (zig-projects). Confirmed 0.16.0, matches the /opt/zig build.
    zig

    # Odin (odin-projects). nixpkgs tracks tagged releases, not the nightly you
    # ran from ~/odin. Pin a version here if you need the nightly.
    odin

    # Crystal (crystal-projects). Replaces the openSUSE apt repo.
    crystal
    shards

    # Elixir and Erlang. No project folder, but both are installed and used.
    # Confirmed elixir 1.18.4 on erlang OTP 28.5.0.5. The top-level attrs are
    # deprecated, so use the beamPackages set.
    beamPackages.elixir
    beamPackages.erlang

    # Clojure. sdkman managed leiningen, which means you use Clojure. Confirmed
    # clojure 1.12.5.1664 and leiningen 2.12.0. Both ride on the default JDK
    # from jdks.nix. babashka is the fast-start scripting runtime, added as a
    # bonus.
    clojure
    leiningen
    babashka

    # Maven. Not installed anywhere before 2026-11-02. Eclipse's embedded m2e
    # was the only Maven on the box. 3.10.0 is the latest release on
    # maven.apache.org that day and the pinned nixpkgs carries the same, so
    # nothing is behind. The wrapper exports JAVA_HOME as a default onto
    # nixpkgs' openjdk-headless 21.0.12.1. That is the same version as the
    # temurin 21 leading on PATH, so mvn and java agree. An override onto
    # temurin-bin-21 would drop the second JDK from the closure. The argument
    # was already renamed once, jdk to jdk_headless, so the override is not
    # worth its breakage. A JAVA_HOME in the environment still wins.
    maven

    # OCaml is NOT from Nix. TOMBSTONE: this list held ocaml, opam, dune_3,
    # ocamlPackages.utop, ocamlPackages.ocaml-lsp and ocamlformat. They are gone on
    # purpose. OCaml development is switch-based, and opam is the toolchain manager
    # the OCaml project itself ships, so a Nix ocaml only ever shadowed or fought
    # the opam switch the work actually used. opam owns the whole toolchain now,
    # installed the way upstream recommends rather than pinned here:
    #   bash -c "sh <(curl -fsSL https://opam.ocaml.org/install.sh)"
    #   opam init
    # dune, utop, ocaml-lsp-server and ocamlformat come from the switch. The `opam
    # env` line in fish/configure_path.fish puts the active switch on PATH, and the
    # `ocaml` section in bootstrap.sh installs the opam binary on a fresh machine.

    # Haskell. Was ghcup at ~/.ghcup. No project folder, but you have it
    # installed. Confirmed ghc 9.10.3, cabal 3.16.1.0, HLS 2.13.0.0, stack 3.9.3.
    ghc
    cabal-install
    haskell-language-server
    stack

    # Julia. Was juliaup at ~/.juliaup. Confirmed julia-bin 1.12.7. julia-bin is
    # the official binary, which avoids a long source build.
    julia-bin

    # JavaScript and TypeScript runtimes.

    # node-projects, electron-projects, tauri, wails. Replaces nvm. Confirmed
    # 26.15.0 on the lock of 2026-12-16. On 2026-12-25 nodejs.org/dist listed
    # 26.15.1, from 2026-12-17, as the newest 26.x. The channel has not reached
    # it yet.
    #
    # 26 SINCE 2026-12-25. THIS LINE TRACKS THE ACTIVE LTS, not the newest
    # major. It held nodejs_24 until then, under the rule "move to nodejs_26
    # after 2026-10-28 and not before". The nodejs/Release schedule.json, read
    # again on 2026-12-25, puts 26 in Active LTS from 2026-10-28 until
    # 2027-10-20. 24 entered maintenance on 2026-10-20.
    #
    # THE NEXT MOVE follows the same rule. Take the next even major once
    # schedule.json puts it in Active LTS, and not while it is Current.
    #
    # WHAT A MAJOR BUMP CAN BREAK. A global npm package whose native addon was
    # compiled for one Node ABI fails to load on the next. On 2026-12-25 the
    # only global package was browse, under ~/.local. Its one addon,
    # bufferutil, ships N-API prebuilds, which hold across majors. Verified
    # that day: browse opened a page and read its text under node 26.15.0.
    nodejs_26

    # bun-projects. Replaces the ~/.bun installer. 1.5.0, the newest release
    # upstream on 2026-12-25. It arrives through bunOverlay in flake.nix. The
    # locked nixpkgs carries 1.4.5 and ships the baseline zip. Read the overlay
    # comment before touching this.
    bun

    # deno-projects. Replaces the ~/.deno installer. 2.9.10, the newest release
    # upstream on 2026-12-25. It is denoPinned from the let block above, which
    # explains why it is not nixpkgs' `deno` and what that costs.
    denoPinned

    typescript

    # PHP 8.5 (php-projects, laravel-projects, symfony-projects, nativephp).
    # Replaces the ondrej/php PPA and both apt php8.4 and php8.5. The extension
    # set is defined as phpWithExt in the let block above. composer rides on it.
    phpWithExt
    phpWithExt.packages.composer
    # PHP 8.6 beside it, as php86 and composer86. It is missing the extensions
    # nixpkgs still marks broken for 8.6. See dropBroken in ../parts/php.nix.
    phpBuilds.altCli

    # Ruby (ruby-projects, rails-projects). Replaces apt ruby and rbenv. ruby
    # already ships bundler, so no separate bundler package. Gems install per
    # project through bundler.
    ruby

    # C# and .NET (csharp-projects). Run 8, 9, 10, and 11 side by side.
    # combinePackages puts all four under one dotnet root. Confirmed 8.0.428,
    # 9.0.321, 10.0.404, and 11.0.100 on 2026-12-23.
    #
    # 11 joined on 2026-12-23. It first arrived through apt, as dotnet-sdk-10.0
    # and dotnet-sdk-11.0 from ppa:dotnet/backports. That built a SECOND dotnet
    # root at /usr/lib/dotnet, and /etc/dotnet/install_location named it. An
    # apphost reads that file, so built binaries would find the apt runtimes
    # and miss this root. The apt 10 was also 10.0.116, older than 10.0.404
    # here. The apt packages and the PPA are purged in favour of this list.
    #
    # A nixpkgs bump does NOT move these versions. nixpkgs-unstable at
    # 27.05pre1144026 carried the same four on that date.
    (with dotnetCorePackages; combinePackages [
      sdk_8_0
      sdk_9_0
      sdk_10_0
      sdk_11_0
    ])

    # Lua and LÖVE (lua-projects, love-projects). Confirmed lua5_5 is 5.5.0,
    # which matches your source build. luajit covers the apt libluajit usage.
    lua5_5
    # luajit CLI dropped. You had none installed, its headers collide with
    # lua5_5, LOVE bundles its own, and the apt libluajit for plugins stays on
    # apt. Add it back isolated if you ever need the standalone luajit.
    lua5_5.pkgs.luarocks   # rocks package manager, built against Lua 5.5
    love

    # TeXstudio. Confirmed 4.9.5. It has no language folder. It is a GUI app, so
    # it is an explicit exception to the Flatpak-first rule. That rule has no
    # separate doc, see the header of home/apps.nix. You chose Nix for it on
    # purpose.
    texstudio

    # Java is handled in jdks.nix, which runs Temurin 8, 11, 17, 21, 25, and 26
    # side by side for PrismLauncher and general JVM work.
  ];
}
