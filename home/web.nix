{ config, pkgs, lib, ... }:

# The one nginx. Owns port 443 and serves everything with a name.
#
# WHY IT LIVES HERE AND NOT IN THE sites STACK
#
# nginx used to be a process in `nix run .#sites`, started by hand and gone when
# zellij closed. That was fine when it only served dev sites. It is not fine now
# that it fronts Forgejo, which is always-on infrastructure: HTTPS to your git
# server should not depend on a terminal being open. So nginx is a systemd user
# service, and php-fpm stays in the dev stack where it belongs.
#
# The consequence is deliberate: when the dev stack is down, nginx is still up
# and a dev site returns 502. That is the honest answer ("php is not running")
# rather than connection refused, and Forgejo is unaffected.
#
# WHY ONE NGINX AND NOT TWO
#
# A listener on 0.0.0.0:443 blocks every specific-IP bind on the box. Verified,
# not assumed: binding 100.68.26.36:443 while nginx held 0.0.0.0:443 returned
# EADDRINUSE. So port 443 has exactly one owner, and splitting by address only
# works if nothing takes 0.0.0.0. Since dev sites want loopback and the home lab
# names want the Tailscale address, one nginx on 0.0.0.0 serving both is simpler
# than two nginxes negotiating over addresses.
#
# THE TWO NAMING SCHEMES
#
#   <site>.test                     -> dnsmasq, 127.0.0.1, self-signed cert
#   <site>.home.samuelstidham.me    -> cloudflare, 100.68.26.36, real wildcard
#
# Both serve the same files out of ~/sites/<site>. .test stays because it works
# with no internet at all, which the .home. names cannot: they need a real DNS
# lookup. .home. exists because it can do two things .test never will, namely
# carry a real certificate and be reachable from the MacBook. No CA will ever
# issue for .test, and 127.0.0.1 means nothing on another machine.
#
# forgejo. and atlantis. are the same scheme, they just proxy instead of serving
# files. Tailscale gives a machine one MagicDNS name; this is what turns that
# into as many service names as we want.

let
  siteRoot = "${config.home.homeDirectory}/sites";
  # KEEP IN SYNC with flake.nix's runDir (perSystem). Two independent bindings for
  # one path in different eval contexts. nginx's fastcgi_pass here and php-fpm's
  # listen socket in flake.nix both derive from it, so a change on one side must be
  # mirrored on the other or the php-fpm connection silently breaks.
  runDir = "${config.home.homeDirectory}/.local/share/dev-services";
  certDir = "${runDir}/certs";
  homeDomain = "home.samuelstidham.me";
  # The grocerylist test instance. nginx proxies grocerylist.test/api to it and
  # `make deploy` in the frontend repo restarts it, so both sides must agree on
  # the binary path and the port. The binary is deploy output under siteRoot,
  # never a checkout path, so the unit survives the repo moving. The database
  # sits outside the site directory because deploy recreates that directory
  # whole, and test data should outlive a deploy.
  grocerylistTest = {
    bin = "${siteRoot}/grocerylist/bin/grocerylist";
    db = "${config.home.homeDirectory}/.local/share/grocerylist/test.sqlite";
  };
  # Dwindle, served at dwindle.${homeDomain}. The nginx block, the launcher, and
  # the unit below all read this binding, so the port appears exactly once.
  # 8471 to 8474 belong to grocerylist. Two bindings for one port would let the
  # proxy and the listener drift apart. The only symptom would be a 502.
  #
  # The deploy directory holds only what scripts/deploy.sh in the Dwindle repo
  # writes. That is the binary, public/, resources/views/, an empty storage/
  # tree, and a marker file. The marker proves that the script wrote the
  # directory. Every deploy replaces the directory whole. So no state and no
  # secret may live there. The database sits outside it for that reason, the
  # same trade grocerylistTest makes.
  #
  # staged is where that script builds the next deploy before it goes live.
  # The script derives the same path from the name of its target, a dot in
  # front and `.next` behind. It refuses to run when the launcher below holds
  # another path, so the two spellings cannot drift unseen.
  dwindle = rec {
    host = "dwindle.${homeDomain}";
    port = "8481";
    dir = "${siteRoot}/dwindle";
    staged = "${siteRoot}/.dwindle.next";
    bin = "${dir}/bin/dwindle";
    data = "${config.home.homeDirectory}/.local/share/dwindle";
    db = "${data}/database.sqlite";
  };

  # Shared serving logic for a dev site, included by every vhost that serves
  # files. The driver picks the document root: public/ (Laravel, Symfony 4+,
  # Bedrock), then web/ (Symfony 2/3, older Drupal), else the site root
  # (WordPress, plain PHP, static HTML).
  siteBody = pkgs.writeText "nginx-site-body.conf" ''
    set $base ${siteRoot}/$site;
    set $sroot $base;
    if (-d $base/public) { set $sroot $base/public; }
    if (-d $base/web)    { set $sroot $base/web; }
    root $sroot;

    index index.php index.html index.htm;
    charset utf-8;

    location / {
      try_files $uri $uri/ /index.php?$query_string;
    }
    location ~ \.php$ {
      # php-fpm lives in the dev stack. When that is down this socket does not
      # exist and nginx returns 502, which is the correct and legible failure.
      fastcgi_pass unix:${runDir}/php-fpm/php-fpm.sock;
      fastcgi_index index.php;
      include ${pkgs.nginx}/conf/fastcgi_params;
      fastcgi_param SCRIPT_FILENAME $document_root$fastcgi_script_name;
      fastcgi_param PATH_INFO $fastcgi_path_info;
      fastcgi_param HTTPS $https if_not_empty;
    }
    location ~ /\.(?!well-known).* { deny all; }
  '';

  # Shared proxy headers.
  #
  # X-Forwarded-Proto: without it Forgejo believes the request arrived over plain
  # http and redirects https clients back to http, which loops.
  #
  # Upgrade/Connection: websockets. Atlantis streams live plan and apply output
  # to /jobs/<id> over a websocket, and nginx does not forward an upgrade unless
  # told to. Without these the page loads and stays blank forever, which looks
  # like atlantis is broken rather than the proxy dropping the socket. HTTP/1.1
  # is required too, since proxy_http_version defaults to 1.0 and 1.0 has no
  # upgrade mechanism.
  proxyHeaders = pkgs.writeText "nginx-proxy-headers.conf" ''
    proxy_set_header Host              $host;
    proxy_set_header X-Real-IP         $remote_addr;
    proxy_set_header X-Forwarded-For   $proxy_add_x_forwarded_for;
    proxy_set_header X-Forwarded-Proto https;
    proxy_http_version 1.1;
    proxy_set_header Upgrade           $http_upgrade;
    proxy_set_header Connection        $connection_upgrade;
    proxy_read_timeout 300s;
  '';

  nginxConf = pkgs.writeText "nginx.conf" ''
    daemon off;
    pid ${runDir}/nginx/nginx.pid;
    error_log ${runDir}/nginx/error.log;
    events { worker_connections 1024; }
    http {
      include ${pkgs.nginx}/conf/mime.types;
      default_type application/octet-stream;
      access_log ${runDir}/nginx/access.log;
      client_body_temp_path ${runDir}/nginx/tmp/client_body;
      proxy_temp_path ${runDir}/nginx/tmp/proxy;
      fastcgi_temp_path ${runDir}/nginx/tmp/fastcgi;
      uwsgi_temp_path ${runDir}/nginx/tmp/uwsgi;
      scgi_temp_path ${runDir}/nginx/tmp/scgi;

      # Websocket plumbing. Connection: upgrade only when the client actually
      # asked for an upgrade, otherwise close. Sending "upgrade" unconditionally
      # breaks ordinary requests.
      map $http_upgrade $connection_upgrade {
        default upgrade;
        ""      close;
      }

      # ---- forgejo ----------------------------------------------------------
      server {
        listen 443 ssl;
        http2 on;
        server_name forgejo.${homeDomain};
        ssl_certificate     ${certDir}/${homeDomain}.crt;
        ssl_certificate_key ${certDir}/${homeDomain}.key;
        ssl_protocols TLSv1.2 TLSv1.3;

        # git pushes objects through here. The default 1m would fail a large
        # push with a 413, which looks like a git bug and is not.
        client_max_body_size 0;

        location / {
          proxy_pass http://127.0.0.1:3000;
          include ${proxyHeaders};

          # git's smart HTTP is a streaming, chunked protocol, and nginx's
          # defaults fight it. Removing the size limit above is not enough.
          #
          # proxy_request_buffering: nginx otherwise spools the ENTIRE push to
          # disk before forwarding a single byte. On a large push that is a long
          # silence with no progress, which reads as a hang rather than as
          # buffering. Off means it streams straight to forgejo.
          #
          # proxy_buffering: same in reverse. A fetch or clone would be
          # accumulated instead of streamed, so git's progress output stalls and
          # then arrives at once.
          #
          # Both need proxy_http_version 1.1, set in the shared headers, since
          # 1.0 has no chunked transfer encoding at all.
          proxy_request_buffering off;
          proxy_buffering off;
          # A big push over a slow link should not be killed mid-transfer.
          # proxy_read_timeout comes from the shared headers; setting it again
          # here is a duplicate directive and nginx refuses to start.
          proxy_send_timeout 600s;
        }
      }

      # ---- atlantis ---------------------------------------------------------
      server {
        listen 443 ssl;
        http2 on;
        server_name atlantis.${homeDomain};
        ssl_certificate     ${certDir}/${homeDomain}.crt;
        ssl_certificate_key ${certDir}/${homeDomain}.key;
        ssl_protocols TLSv1.2 TLSv1.3;
        location / {
          proxy_pass http://127.0.0.1:4141;
          include ${proxyHeaders};
        }
      }

      # ---- grocerylist, production ------------------------------------------
      # The installed grocerylist daemon (~/code/samuel-stidham/grocery-list-frontend,
      # `make install`). Same shape as forgejo and atlantis. The core nutrient API
      # on 8471 is not proxied: only this daemon talks to it.
      server {
        listen 443 ssl;
        http2 on;
        server_name grocerylist.${homeDomain};
        ssl_certificate     ${certDir}/${homeDomain}.crt;
        ssl_certificate_key ${certDir}/${homeDomain}.key;
        ssl_protocols TLSv1.2 TLSv1.3;
        # A database restore uploads the whole app.sqlite.
        client_max_body_size 256m;
        location / {
          proxy_pass http://127.0.0.1:8472;
          include ${proxyHeaders};
        }
      }

      # ---- dwindle ----------------------------------------------------------
      # The Dwindle release build, run by the dwindle unit below. Same shape as
      # grocerylist production. The app serves its own assets out of public/,
      # so nginx proxies everything and reads no file. No body size override.
      # The largest request is a pasted list of names, far under the 1m default.
      #
      # The app answers only for the host in APP_HOST and returns 400 for any
      # other. The launcher exports APP_HOST from the same binding as
      # server_name. The shared headers send Host as $host, which is the bare
      # name with no port. The app accepts that form.
      #
      # The shared headers set no X-Forwarded-Host. A client's own copy passes
      # through untouched. The app answers 400 unless every such value names
      # the site. The app trusts forwarded headers from loopback only, and
      # this proxy connects from loopback.
      #
      # No add_header for HSTS, on purpose. The app sends
      # Strict-Transport-Security itself in production. A second one from
      # nginx would reach the browser as a duplicate. The rehearsal on
      # 2026-12-24 counted one per response.
      #
      # No dwindle.test block, on purpose. Dwindle signs in with passkeys only,
      # and the owner ruled that name out because every .test certificate here
      # is self-signed. The page could load there and never sign in. The name
      # still reaches the .test file vhost below, which finds only public/.
      server {
        listen 443 ssl;
        http2 on;
        server_name ${dwindle.host};
        ssl_certificate     ${certDir}/${homeDomain}.crt;
        ssl_certificate_key ${certDir}/${homeDomain}.key;
        ssl_protocols TLSv1.2 TLSv1.3;
        location / {
          proxy_pass http://127.0.0.1:${dwindle.port};
          include ${proxyHeaders};
        }
      }

      # ---- grocerylist.test, the test site -----------------------------------
      # Static build written by `make deploy` into ~/sites/grocerylist/public.
      # /api goes to the grocerylist-test unit below on 8473, never to the
      # daemon, so a test build cannot touch production data. 502 only before
      # the first `make deploy`, the same honest failure the PHP dev sites give.
      # try_files is the SPA fallback the file driver cannot give.
      server {
        listen 80;
        listen 443 ssl;
        server_name grocerylist.test;
        ssl_certificate     ${certDir}/$ssl_server_name.crt;
        ssl_certificate_key ${certDir}/$ssl_server_name.key;
        ssl_protocols TLSv1.2 TLSv1.3;
        root ${siteRoot}/grocerylist/public;
        client_max_body_size 256m;
        location /api/ {
          proxy_pass http://127.0.0.1:8473;
          include ${proxyHeaders};
        }
        location / {
          try_files $uri /index.html;
        }
        location ~ /\.(?!well-known).* { deny all; }
      }

      # ---- dev sites, real cert, reachable from the mac ---------------------
      # One vhost for every site in ~/sites. forgejo and atlantis are matched by
      # the exact-name servers above, which win over this regex, so they never
      # fall through to here.
      server {
        listen 443 ssl;
        http2 on;
        server_name ~^(?<site>.+)\.home\.samuelstidham\.me$;
        ssl_certificate     ${certDir}/${homeDomain}.crt;
        ssl_certificate_key ${certDir}/${homeDomain}.key;
        ssl_protocols TLSv1.2 TLSv1.3;
        include ${siteBody};
      }

      # ---- dev sites, .test, offline ----------------------------------------
      # If secure_sites has made a cert for this host, force HTTPS. Otherwise
      # serve over HTTP, so an unsecured site still works.
      server {
        listen 80;
        server_name ~^(?<site>.+)\.test$;
        if (-f ${certDir}/$host.crt) {
          return 301 https://$host$request_uri;
        }
        include ${siteBody};
      }

      server {
        listen 443 ssl;
        server_name ~^(?<site>.+)\.test$;
        ssl_certificate     ${certDir}/$ssl_server_name.crt;
        ssl_certificate_key ${certDir}/$ssl_server_name.key;
        ssl_protocols TLSv1.2 TLSv1.3;
        include ${siteBody};
      }

      # ---- anything else ----------------------------------------------------
      # A request for a name we do not serve. Refuse it rather than silently
      # handing over the first vhost, which is nginx's default and makes
      # misrouting invisible.
      server {
        listen 80 default_server;
        server_name _;
        return 404;
      }
      server {
        listen 443 ssl default_server;
        server_name _;
        ssl_certificate     ${certDir}/${homeDomain}.crt;
        ssl_certificate_key ${certDir}/${homeDomain}.key;
        return 421;
      }
    }
  '';

  # nginx loads the wildcard cert at startup and refuses to start when the file is
  # missing. On a fresh box home-certs.sh has not run yet, and nothing orders this
  # unit after it, so nginx would crash-loop under Restart=on-failure until the
  # first issuance. Mint a self-signed placeholder for the home domain if the real
  # cert is absent, so nginx always starts. home-certs.sh later overwrites it with
  # the real Let's Encrypt cert and reloads. Only the ${homeDomain} pair is named
  # by STATIC ssl_certificate paths (forgejo, atlantis, the wildcard vhost, the 443
  # default), so only it aborts startup; the .test vhosts resolve certs per-name.
  certInit = pkgs.writeShellScript "nginx-cert-init.sh" ''
    set -eu
    mkdir -p ${runDir}/nginx/tmp ${certDir}
    if [ ! -e ${certDir}/${homeDomain}.crt ] || [ ! -e ${certDir}/${homeDomain}.key ]; then
      ${pkgs.openssl}/bin/openssl req -x509 -newkey rsa:2048 -nodes \
        -keyout ${certDir}/${homeDomain}.key \
        -out ${certDir}/${homeDomain}.crt \
        -days 3650 -subj "/CN=*.${homeDomain}" \
        -addext "subjectAltName=DNS:*.${homeDomain},DNS:${homeDomain}"
      chmod 600 ${certDir}/${homeDomain}.key
    fi
  '';

  # The Dwindle launcher. The unit runs it bare to serve. The owner runs it with
  # arguments for console commands, such as `dwindle migrate --force` and
  # `dwindle admin:create`. Both get the same environment from here, so a
  # console command always reaches the database that is being served.
  #
  # WHY THE CONFIGURATION IS HERE AND NOT IN A .env FILE
  #
  # The framework reads .env from its working directory. That directory is the
  # deploy directory, which every deploy replaces whole. A .env there would hold
  # the application key in plaintext and vanish on the next deploy. Process
  # variables win over .env, per the framework's configuration guide. So the
  # launcher exports everything, and the deploy directory stays free of state.
  # APP_KEY is the only secret below. Every other value is safe in this repo.
  #
  # DWINDLE_STAGED RUNS THE NEXT BUILD, FOR CONSOLE COMMANDS ONLY
  #
  # scripts/deploy.sh in the Dwindle repo stages each build at dwindle.staged
  # and migrates with it there. Only a migrated build moves into the live
  # directory. With DWINDLE_STAGED=1 the launcher runs the staged binary, in
  # the staged directory, with the same environment and the served database.
  #
  # Until 2026-12-24 deploy.sh replaced the live directory first and then ran
  # `dwindle migrate --force`. A scratch rehearsal failed that migration on
  # purpose. The process that was still serving answered 404 for
  # /build/assets/AppLayout-DxPKUIGf.js, because its directory was gone. The
  # new binary sat at the live path, ready for the next start of the unit. It
  # had never migrated that schema.
  #
  # The obvious fix has deploy.sh run the staged binary itself. That fails,
  # because the binary has no configuration without this launcher. deploy.sh
  # would need a copy of every export below, and the Dwindle repo must not
  # name this host. So the launcher learned one switch.
  #
  # The trade is a contract across two repos. deploy.sh reads the launcher
  # path from the unit's ExecStart line. It then looks for the `staged=` line
  # below, whole, with the path it derived. A launcher from before the switch
  # has no such line. It would ignore DWINDLE_STAGED, run the live binary, and
  # report nothing to migrate. So deploy.sh refuses without the line. Keep the
  # line whole and at the left margin.
  #
  # The switch refuses a bare start, which is how the unit serves. It exits 78
  # there, so the unit can never serve the staged build.
  #
  # Rehearsed in scratch on 2026-12-24 with the new order. A real migration
  # failed beside a served build. /login and that asset still answered 200,
  # the live binary kept its hash, and a later start ran the same binary.
  #
  # ONE SITE, NAMED ONCE
  #
  # The app is bound to one host name. APP_HOST is required, and the bare
  # binary refuses to start without it: "`APP_HOST` is required, but isn't
  # set". The value is the bare name, with no scheme and no port. The app
  # derives its origin, its passkey relying party, and every URL from it. For
  # this host the origin is https://dwindle.${homeDomain}. So APP_HOST comes
  # from the dwindle binding, the one nginx uses for server_name. A second
  # spelling could drift, and the only symptom would be a 400 on every request.
  #
  # APP_URL, WEBAUTHN_RP_ID and WEBAUTHN_RP_ORIGIN were exported here until
  # 2026-12-24. The app stopped reading them when it became multi-tenant. The
  # binary no longer holds either WEBAUTHN name. Exporting them would suggest
  # three places can move the origin. Only APP_HOST can.
  #
  # An APP_URL inherited from the calling shell is NOT cleared, on purpose.
  # The framework still reads that name, in url_from_env of laravel-rust-core
  # 0.5.0. src/config/site.rs in the Dwindle repo then replaces the value with
  # the origin derived from APP_HOST. In the rehearsal a stray APP_URL changed
  # nothing. `dwindle enrollment:link` still printed a link on this host. An
  # unset here would guard nothing.
  #
  # SIGNUP_OPEN is the opposite case, so it IS set, to false. The app obeys
  # it, and a true inherited from the calling shell would open signup here.
  # The owner ruled that this instance leaves signup closed. The unit's
  # environment is bare and the app's default is false, so the export changes
  # nothing there. It matters for a launcher run by hand. The rehearsal set
  # SIGNUP_OPEN=true in the calling shell, and /signup still answered 404.
  # The same launcher text without this export answered 200.
  #
  # ADMIN_EMAIL is absent, on purpose. `dwindle admin:create` reads it, and
  # the owner's address must NEVER enter a repository. The launcher clears no
  # variable, so the calling shell supplies it for that one command:
  # `ADMIN_EMAIL=... dwindle admin:create`. The unit never needs it.
  #
  # WHY THE KEY COMES FROM THE VAULT AT EVERY START
  #
  # APP_KEY encrypts the session cookie, and .agents/rules.md keeps it out of
  # every file. global/dwindle-app-key is a reference and is safe to write down.
  # DWINDLE_APP_KEY wins when it is set, so a shell that already loaded the
  # vault does not decrypt it a second time. The unit never has that variable,
  # for the reason scripts/home-certs.sh gives, so the vault is the fallback.
  #
  # The vault entry's environment name is DWINDLE_APP_KEY and must NEVER be
  # APP_KEY. The fish profile exports every vault entry that has a name. An
  # exported APP_KEY would beat the development checkout's own .env. That
  # checkout would then run on the production key without saying so.
  #
  # reveal, not get, and the same pipeline as home-certs.sh. Its comment there
  # explains why get silently yields nothing.
  #
  # EXIT 78
  #
  # A missing deploy, a missing key, and a missing vault tool all exit 78, the
  # sysexits code for a configuration error. The unit below does not restart on
  # that code. Retrying cannot store a key, and every retry decrypts the vault.
  # scripts/deploy.sh reads the same code. On 78 it reports that no migration
  # started, where any other failure is a failed migration.
  #
  # The advice after a missing key depends on who asked. A bare start is the
  # unit, a deploy is live, and a restart is right. A console command is told
  # to run again, and to rerun deploy.sh if that script ran it. Until
  # 2026-12-24 both cases printed the restart. On a first deploy that was
  # wrong. deploy.sh had stopped before its migration, and the restart started
  # the app on an empty database. /login answered 500 in the rehearsal, and
  # the log said "no such table: sessions".
  #
  # THE DATABASE URL HAS THREE SLASHES
  #
  # The framework strips `sqlite://` and keeps the rest as the path. An absolute
  # path therefore brings its own leading slash. parse_sqlite_url in
  # laravel-rust-database 0.5.0 is the source for that. mode=rwc creates the
  # file but not its directory, hence the mkdir. Only that parameter changes
  # anything. Without it a first migration in the rehearsal failed with
  # "unable to open database file".
  #
  # journal_mode, synchronous and busy_timeout restate what 0.5.0 does anyway.
  # SqliteOptions::new in laravel-rust-core sets a busy timeout of 5 seconds.
  # open_sqlite in laravel-rust-database turns on WAL and synchronous NORMAL
  # for a writable file database. A launcher copy without the three served in
  # the rehearsal. sqlite3 read its journal mode as wal, and a migrate against
  # the served database exited 0. They stay as a pin. A framework upgrade that
  # changes a default then cannot change this database without a diff here.
  # WAL is what lets reads continue during a write.
  #
  # Until 2026-12-24 this comment said busy_timeout kept a migration from
  # failing with "database is locked" beside the served instance. Nobody had
  # seen that failure. The default timeout is the same 5 seconds, so the
  # parameter prevents nothing.
  #
  # umask 077 because the database holds live session rows. Without it SQLite
  # created the file mode 644 in the scratch rehearsal. Any local account that
  # can reach the path could read it. With the umask the file is 600 and its
  # directory 700.
  #
  # THE VAULT GUIDANCE USES openssl AND NOT key:generate
  #
  # The framework's own generator is `key:generate --show`, and it cannot run
  # here without a key. The launcher refuses first. The bare binary refuses too:
  # "`APP_HOST` is required, but isn't set". The key is `base64:` followed
  # by 32 random bytes in base64, per generate_key in laravel-rust-core 0.5.0.
  # openssl makes the same shape. The app served with such a key in the
  # rehearsal.
  dwindleLauncher = pkgs.writeShellApplication {
    name = "dwindle";
    # jq parses safetybox's JSON and coreutils provides mkdir. passage and
    # safetybox come from PATH, as in home-certs.nix. They are profile tools.
    runtimeInputs = with pkgs; [ jq coreutils ];
    text = ''
      # scripts/deploy.sh in the Dwindle repo greps for the next line, whole.
      staged="${dwindle.staged}"

      dir="${dwindle.dir}"
      if [ "''${DWINDLE_STAGED:-}" = 1 ]; then
        if [ "$#" -eq 0 ]; then
          echo "dwindle: DWINDLE_STAGED=1 runs console commands only and never serves." >&2
          exit 78
        fi
        dir="$staged"
      fi
      bin="$dir/bin/dwindle"

      if [ ! -x "$bin" ]; then
        echo "dwindle: no build at $bin" >&2
        if [ "$dir" = "$staged" ]; then
          echo "DWINDLE_STAGED=1 is for scripts/deploy.sh in the Dwindle repo, which stages a build there." >&2
        else
          echo "Run scripts/deploy.sh in the Dwindle repo first." >&2
        fi
        exit 78
      fi

      key="''${DWINDLE_APP_KEY:-}"
      if [ -z "$key" ]; then
        for tool in passage safetybox; do
          if ! command -v "$tool" >/dev/null 2>&1; then
            echo "dwindle: $tool not on PATH, cannot read global/dwindle-app-key" >&2
            exit 78
          fi
        done
        key="$(safetybox reveal global/dwindle-app-key --json \
                 --passphrase-file <(passage show safetybox/passphrase) 2>/dev/null \
               | jq -r '.value // empty' 2>/dev/null || true)"
      fi
      if [ -z "$key" ]; then
        echo "dwindle: no application key. Store a new one in the vault, once:" >&2
        echo "  printf 'base64:%s' \"\$(openssl rand -base64 32)\" | safetybox set global/dwindle-app-key --env-name DWINDLE_APP_KEY" >&2
        if [ "$#" -eq 0 ]; then
          echo "Then: systemctl --user restart dwindle" >&2
        else
          echo "Then run the same command again. If scripts/deploy.sh ran it, run that script again." >&2
        fi
        echo "If the entry exists, the vault did not open. Check: passage show safetybox/passphrase >/dev/null" >&2
        exit 78
      fi

      umask 077
      mkdir -p "${dwindle.data}"

      export APP_NAME=Dwindle
      export APP_ENV=production
      export APP_DEBUG=false
      export APP_HOST="${dwindle.host}"
      export SIGNUP_OPEN=false
      export SERVER_HOST=127.0.0.1
      export SERVER_PORT="${dwindle.port}"
      export DB_CONNECTION=sqlite
      export DATABASE_URL="sqlite://${dwindle.db}?mode=rwc&journal_mode=wal&synchronous=normal&busy_timeout=5000"
      export SESSION_DRIVER=database
      export CACHE_STORE=database
      export LOG_CHANNEL=stderr
      export APP_KEY="$key"

      cd "$dir"
      exec "$bin" "$@"
    '';
  };
in
{
  systemd.user.services.nginx = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
    Unit = {
      Description = "nginx: *.test and *.home.samuelstidham.me";
      # No After=network.target: this is a USER unit, and network.target lives in
      # the system manager, not the user one, so ordering against it is a silent
      # no-op. nginx binds lazily and Restart=on-failure covers a not-yet-up
      # address, so no user-level network ordering is needed.
    };
    Service = {
      Type = "simple";
      ExecStartPre = "${certInit}";
      ExecStart = "${pkgs.nginx}/bin/nginx -c ${nginxConf} -p ${runDir}/nginx";
      ExecReload = "${pkgs.nginx}/bin/nginx -c ${nginxConf} -p ${runDir}/nginx -s reload";
      Restart = "on-failure";
      RestartSec = "5s";
    };
    Install.WantedBy = [ "default.target" ];
  };

  # The grocerylist test instance behind grocerylist.test/api. The production
  # daemon on 8472 is installed by `grocerylist install` from the frontend repo
  # and is not managed here. This one is, because it runs whatever `make deploy`
  # last wrote into ~/sites/grocerylist, and the site should serve on its own
  # without a `make run` left open in a terminal. ConditionPathExists keeps a
  # machine without a deploy quiet: the unit is skipped at login, not failed,
  # and the first `make deploy` starts it with a plain restart. It talks to the
  # TEST core on 8474 (`make run` in the core checkout), never the production
  # core on 8471. With that core down the app shows its core banner and keeps
  # serving its own data. stderr goes to the journal:
  # `journalctl --user -u grocerylist-test`.
  systemd.user.services.grocerylist-test = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
    Unit = {
      Description = "grocerylist test instance for grocerylist.test";
      ConditionPathExists = grocerylistTest.bin;
    };
    Service = {
      Type = "simple";
      ExecStart = "${grocerylistTest.bin} serve --listen 127.0.0.1:8473 --db ${grocerylistTest.db} --core-url http://127.0.0.1:8474";
      Restart = "on-failure";
      RestartSec = "2s";
    };
    Install.WantedBy = [ "default.target" ];
  };

  # The launcher on PATH, the owner's console. `dwindle migrate --force` runs
  # the migrations of the live build. A deploy needs no such call. Since
  # 2026-12-24 scripts/deploy.sh in the Dwindle repo migrates by itself, with
  # the staged build. It takes the launcher from the unit and not from PATH,
  # where another `dwindle` could come first.
  # `ADMIN_EMAIL=... dwindle admin:create` makes the admin account and prints a
  # one-time enrollment link. `dwindle enrollment:link <email>` prints a fresh
  # link for one account. That is the recovery path when every passkey is lost.
  # passkeys:clear held that role until 2026-12-24. It removed every passkey so
  # that first-visitor setup opened again. The multi-tenant app has no setup,
  # and the owner replaced the command with a link for one account.
  home.packages = lib.optionals pkgs.stdenv.hostPlatform.isLinux [ dwindleLauncher ];

  # The Dwindle release build behind dwindle.${homeDomain}. Same shape as
  # grocerylist-test above. ConditionPathExists keeps a machine without a deploy
  # quiet, and the first scripts/deploy.sh starts the unit with a plain restart.
  # ExecStart is the launcher's store path, never a checkout path. stderr goes
  # to the journal: `journalctl --user -u dwindle`.
  #
  # The unit sets PATH because the launcher calls passage and safetybox, and a
  # user unit gets a minimal PATH. home-certs.nix does the same for its script.
  #
  # RestartPreventExitStatus=78 stops the loop the launcher would otherwise
  # cause. With no key in the vault, every start fails the same way, and
  # Restart=on-failure alone would retry forever. systemd's default limit of
  # five starts in ten seconds never trips at this pace. The trade is one
  # manual step after the key is stored. With a deploy live, that step is
  # `systemctl --user restart dwindle`. On a first deploy it is NOT. No build
  # is live yet, so the unit has nothing to start. scripts/deploy.sh ran the
  # launcher for its migration, and the step is to run that script again. The
  # launcher prints the right step for each case.
  # RestartSec is 5s where grocerylist-test uses 2s, because each start reads
  # the vault before the app can fail.
  #
  # A crash that is not exit 78 still restarts forever, as it does for
  # grocerylist-test. One case stays invisible to systemd. A key of the wrong
  # shape lets the app boot, and then every request answers 500. Seen in the
  # scratch rehearsal on 2026-12-24. The journal names the key as the cause.
  #
  # No TimeoutStopSec. The framework drains requests for
  # SERVER_SHUTDOWN_TIMEOUT, 20 seconds by default, and systemd waits 90 before
  # SIGKILL. Checked with `systemctl --user show -p DefaultTimeoutStopUSec`,
  # which printed 1min 30s. In the rehearsal SIGTERM logged "Waiting up to 20s"
  # and the process exited 0.
  systemd.user.services.dwindle = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
    Unit = {
      Description = "Dwindle release build for ${dwindle.host}";
      ConditionPathExists = dwindle.bin;
    };
    Service = {
      Type = "simple";
      ExecStart = "${dwindleLauncher}/bin/dwindle";
      Environment = [
        "PATH=${config.home.profileDirectory}/bin:/usr/bin:/bin"
      ];
      Restart = "on-failure";
      RestartSec = "5s";
      RestartPreventExitStatus = 78;
    };
    Install.WantedBy = [ "default.target" ];
  };
}
