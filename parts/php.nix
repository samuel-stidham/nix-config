# Shared PHP builds with a curated, non-conflicting extension set. Imported by
# both home/languages.nix (the CLI php and composer) and flake.nix (the php-fpm
# process behind nginx), so the served apps and the CLI share one PHP.
#
# TWO INTERPRETERS, ONE DEFAULT. This file returns `default`, `alt`, and
# `altCli`. `default` is the PHP that owns the bare `php` and `composer` names
# and runs php-fpm. `alt` is the other interpreter, and `altCli` exposes it under
# version-suffixed names so both sit in one profile. See the bottom of the file.
#
# The caching stack is apcu, opcache (default), memcached, and redis, which
# coexist. memcache (old) is dropped since it clashes with memcached. igbinary is
# broken in nixpkgs for php85, so msgpack covers serialization. imap and pspell
# are left out. Extensions with no nixpkgs package are dropped: oauth, raphf,
# xmlrpc, zmq, interbase. odbc maps to pdo_odbc and sybase to pdo_dblib.
#
# pdo_dblib is Linux-only here. It is broken for php85 on darwin, and this build
# is imported into the unguarded home.packages in home/languages.nix, which is on
# the aarch64-darwin homeConfigurations path, so an unconditional pdo_dblib aborts
# the darwin eval. Guarding all of languages.nix would leave darwin with no PHP at
# all, so the guard belongs here, on the one broken extension. Linux keeps it.

pkgs:
let
  # A source build of PHP 8.5.12 lived here from 2026-10-22 and is deliberately
  # gone. It carried two php-fpm remote code execution fixes ahead of a
  # nixos-unstable that still had 8.5.11. It was self retiring behind a version
  # probe, and the lock reached 8.5.13 on 2026-11-21, so the probe went true
  # and the block had nothing left to do. If a security release outruns
  # nixpkgs again, override the one package. Do not pin the whole flake to a
  # small-channel commit. That was tried and it started compiling Chromium.

  # The extension set, by name, so it can be filtered per interpreter.
  wanted = [
    "apcu" "memcached" "redis" "msgpack"
    "xdebug"
    "pgsql" "pdo_pgsql" "mysqli" "pdo_mysql" "pdo_odbc" "pdo_sqlite" "sqlite3"
    "intl" "gd" "bcmath" "bz2" "gmp" "ldap" "soap" "xsl" "zip" "tidy" "calendar"
    "exif" "ffi" "sodium"
    "gettext" "dba" "enchant" "snmp" "sockets" "pcntl"
    "amqp" "ast" "ds" "imagick" "mailparse" "mongodb" "uuid" "yaml" "smbclient"
  ] ++ pkgs.lib.optional (!pkgs.stdenv.hostPlatform.isDarwin) "pdo_dblib";

  # WHY dropBroken EXISTS. PHP 8.6.0 went GA in November 2026 and nixpkgs
  # still marks eight of the extensions above broken for php86: xdebug, redis,
  # memcached, msgpack, amqp, ds, yaml, and smbclient. One broken extension
  # aborts the eval of the whole env:
  #
  #   xdebug.broken = "warn"; # or "ignore"
  #
  # The obvious fix is that handler, and it cannot work. The extensions are
  # marked broken because they do not compile against 8.6 yet, so allowing them
  # trades an eval error for a build error.
  #
  # dropBroken asks each extension whether its derivation evaluates and leaves
  # out the ones that do not. It is a probe and holds no list, so an extension
  # returns on the first lock bump after nixpkgs unbreaks it.
  #
  # The trade is that the drop is SILENT, which is why only `alt` gets it. The
  # default build stays strict. A lock bump that breaks one of its extensions
  # must fail the eval, because a default PHP that quietly lost redis would be
  # trusted for weeks.
  mkEnv = { php, dropBroken ? false }:
    php.buildEnv {
      extensions = { all, enabled }:
        let
          usable = name:
            !dropBroken || (builtins.tryEval all.${name}.drvPath).success;
        in
        enabled ++ map (name: all.${name}) (builtins.filter usable wanted);
      # date.timezone applies to every SAPI built from this php, so the CLI and the
      # php-fpm behind nginx share it. Store all datetimes as UTC in the database and
      # let this timezone drive display and offset math.
      #
      # Xdebug 3 uses port 9003, not the old 9000 that clashed with php-fpm and
      # MinIO. Trigger mode means no overhead until you start a session, so it is
      # safe to leave on. Point your IDE listener at 127.0.0.1:9003.
      #
      # The [xdebug] keys are harmless on a build that dropped xdebug. PHP ignores
      # ini directives no loaded extension registers.
      extraConfig = ''
        memory_limit = 512M
        date.timezone = America/Kentucky/Monticello

        [xdebug]
        xdebug.mode = develop,debug
        xdebug.client_host = 127.0.0.1
        xdebug.client_port = 9003
        xdebug.start_with_request = trigger
        xdebug.discover_client_host = false
      '';
    };

  # THE FLIP. Exchange pkgs.php85 and pkgs.php86 below to make 8.6 the
  # default. Do it once `php86 -m` lists every extension that `php -m` does.
  # At that point the probe is dropping nothing, so the strict build of 8.6
  # evaluates.
  default = mkEnv { php = pkgs.php85; };
  alt = mkEnv { php = pkgs.php86; dropBroken = true; };

  # Both envs ship bin/php and bin/composer, so installing both collides in the
  # profile. The alt interpreter gets suffixed names instead, php86 and
  # composer86 today. The suffix is read off the interpreter's version, so
  # after the flip these become php85 and composer85 with no edit here.
  suffix = builtins.replaceStrings [ "." ] [ "" ]
    (pkgs.lib.versions.majorMinor alt.version);
  altCli = pkgs.runCommand "php${suffix}-cli" { } ''
    mkdir -p "$out/bin"
    ln -s ${alt}/bin/php "$out/bin/php${suffix}"
    ln -s ${alt.packages.composer}/bin/composer "$out/bin/composer${suffix}"
  '';
in
{ inherit default alt altCli; }
