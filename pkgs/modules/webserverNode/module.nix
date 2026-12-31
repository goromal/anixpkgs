{
  config,
  pkgs,
  lib,
  ...
}:
with (import ../../nixos/dependencies.nix).forSystem pkgs.stdenv.hostPlatform.system;
let
  cfg = config.machines.base;
  cssLocation = asset: {
    alias = asset;
    extraConfig = ''
      default_type text/css;
      add_header Cache-Control "no-cache";
    '';
  };
  themeCssLocation = cssLocation pkgs.pkgData.web.anix-theme.data;
  landingCssLocation = cssLocation pkgs.pkgData.web.landing.data;
  pageControlsCssLocation = cssLocation pkgs.pkgData.web.page-controls.data;
  # No single quotes: nginx wraps each sub_filter replacement in single quotes.
  themeHead = lib.replaceStrings [ "\n" ] [ " " ] ''
    <link rel="stylesheet" href="/anix-theme.css">
    <link rel="stylesheet" href="/anix-page-controls.css">
    <script>(function(){var c=document.cookie.split("; ");var m=c.find(function(v){return v.indexOf("anix-theme=")===0;});var t=m?m.slice(11):null;try{t=t||localStorage.getItem("anix-theme");}catch(e){}if(t!=="light"&&t!=="dark"){t=window.matchMedia&&window.matchMedia("(prefers-color-scheme: dark)").matches?"dark":"light";}document.documentElement.dataset.anixTheme=t;document.documentElement.setAttribute("data-bs-theme",t);})();</script></head>
  '';
  pageControlsHead = ''<link rel="stylesheet" href="/anix-page-controls.css"></head>'';
  pageControls =
    homeBase: showThemeToggle: showHome:
    ''<script>(function(){if(!document.querySelector("meta[name=viewport]")){var mv=document.createElement("meta");mv.name="viewport";mv.content="width=device-width,initial-scale=1";(document.head||document.documentElement).appendChild(mv);}if(!document.body)return;var b=${homeBase};var h=document.createElement("div");h.setAttribute("aria-label","Page controls");h.className="anix-page-controls";${lib.optionalString showThemeToggle ''var t=document.createElement("button");t.type="button";t.className="anix-page-control";function u(){var d=document.documentElement.dataset.anixTheme==="dark";t.textContent=d?"☀":"☾";t.title=d?"Use light theme":"Use dark theme";t.setAttribute("aria-label",t.title);t.setAttribute("aria-pressed",String(d));}t.addEventListener("click",function(){var n=document.documentElement.dataset.anixTheme==="dark"?"light":"dark";document.documentElement.dataset.anixTheme=n;document.documentElement.setAttribute("data-bs-theme",n);document.cookie="anix-theme="+n+"; Path=/; Max-Age=31536000; SameSite=Lax";try{localStorage.setItem("anix-theme",n);}catch(e){}u();});u();h.appendChild(t);''}${lib.optionalString showHome ''var a=document.createElement("a");a.href=b;a.title="Home";a.setAttribute("aria-label","Home");a.className="anix-page-control";var i=document.createElement("img");i.src=b+"icons/house.svg";i.alt="";a.appendChild(i);h.appendChild(a);''}(document.querySelector("body.anix-console nav.shell")||document.body).appendChild(h);})();</script></body>'';
  # UI usage heartbeat, injected only where metricsNode runs to receive it. Every
  # 5s it accrues the time since the last tick, counting only while the page is
  # visible and was used in the last 90s; it reports every 30s accrued, and
  # flushes the remainder when the page is hidden or left. The flush matters for
  # UIs that reload on every click (e.g. rankserver's form POSTs), where a page
  # never lives 30s. Same-origin, so it works on own-port services and over
  # HTTPS without CORS. A touch-only primary pointer means mobile.
  usageScript =
    s:
    lib.optionalString config.services.metricsNode.enable ''<script>(function(){if(!navigator.sendBeacon)return;function now(){return Date.now();}var last=now(),mark=last,acc=0,vis=document.visibilityState==="visible";var d=window.matchMedia&&window.matchMedia("(hover: none) and (pointer: coarse)").matches?"mobile":"desktop";["pointerdown","pointermove","keydown","wheel","scroll","touchstart"].forEach(function(e){window.addEventListener(e,function(){last=now();},{passive:true,capture:true});});function send(n){navigator.sendBeacon("/anix-usage",JSON.stringify({service:${builtins.toJSON s.name},category:${builtins.toJSON s.tag},device:d,seconds:n}));}function accrue(){var n=now();if(vis&&n-last<=90000)acc+=n-mark;mark=n;vis=document.visibilityState==="visible";}function flush(){accrue();var n=Math.floor(acc/1000);acc-=n*1000;while(n>0){var c=Math.min(n,30);send(c);n-=c;}}setInterval(function(){accrue();while(acc>=30000){acc-=30000;send(30);}},5000);document.addEventListener("visibilitychange",function(){if(document.visibilityState==="hidden")flush();else accrue();});window.addEventListener("pagehide",flush);})();</script>'';
  # folio has its own themes, so it gets neither the shared one nor its toggle.
  ownTheme = s: s.name == "folio";
  pageControlsMain = s: pageControls ''"/"'' (!ownTheme s) s.homeButton;
  pageControlsMainHomeOnly = pageControls ''"/"'' false;
  pageControlsOwnPort = pageControls ''window.location.protocol+"//"+window.location.hostname+":${toString cfg.webServerSecurePort}/"'' true;
  ownPortPageControlVhosts = lib.listToAttrs (
    map (s: {
      name = "${config.networking.hostName}.local:${toString s.port}";
      value.extraConfig = ''
        sub_filter </head> '${themeHead}';
        sub_filter </body> '${usageScript s}${pageControlsOwnPort s.homeButton}';
        sub_filter_once on;
        proxy_set_header Accept-Encoding "";
      '';
      value.locations = {
        "= /anix-page-controls.css" = pageControlsCssLocation;
        "= /anix-theme.css" = themeCssLocation;
      };
    }) (lib.filter (s: s.port != null) cfg.webServices)
  );
in
{
  config = lib.mkIf cfg.runWebServer {
    services.nginx = {
      enable = true;
      user = "andrew";
      group = "dev";
      virtualHosts = {
        "${config.networking.hostName}.local" = {
          # Support both HTTP and HTTPS (no forced redirect)
          forceSSL = false;
          addSSL = true;
          sslCertificateKey = "${cfg.homeDir}/secrets/vpn/key.pem";
          sslCertificate = "${cfg.homeDir}/secrets/vpn/chain.pem";
          # Server-level fallback: covers locations without their own sub_filter
          # (e.g. wiki's ~ \.php$ FastCGI location). The pageControlLocations entries
          # define their own sub_filter, which takes precedence per nginx inheritance rules.
          extraConfig = ''
            sub_filter </head> '${themeHead}';
            sub_filter </body> '${pageControls ''"/"'' true true}';
            sub_filter_once on;
          '';
          listen = [
            {
              addr = "0.0.0.0";
              port = cfg.webServerInsecurePort;
            }
            {
              addr = "0.0.0.0";
              port = cfg.webServerSecurePort;
              ssl = true;
            }
          ];

          # Landing page listing all available services + per-service favicon endpoints.
          # Static content is written into a Nix store directory; nginx serves it via
          # root+try_files (avoids alias_traversal gixy warning and return-length limits).
          locations =
            let
              hostname = config.networking.hostName;
              services = lib.sort (a: b: lib.toLower a.name < lib.toLower b.name) cfg.webServices;
              tags = lib.sort (a: b: lib.toLower a < lib.toLower b) (lib.unique (map (s: s.tag) services));
              serviceIcon =
                s:
                if s.icon != "" then
                  ''<span class="service-icon"><img src="/icons/${s.icon}.svg" alt=""></span>''
                else
                  "";
              serviceLinks =
                selectedServices:
                lib.concatMapStringsSep "\n" (
                  s:
                  if s.port != null then
                    ''<li><a href="#" class="service-card" onclick="window.location.href=window.location.protocol+String.fromCharCode(47,47)+window.location.hostname+String.fromCharCode(58)+${toString s.port}+String.fromCharCode(47); return false;">${serviceIcon s}<span class="service-info"><span class="service-name">${s.name}</span><span class="description">${s.description}</span></span></a></li>''
                  else
                    ''<li><a href="${s.path}" class="service-card">${serviceIcon s}<span class="service-info"><span class="service-name">${s.name}</span><span class="description">${s.description}</span></span></a></li>''
                ) selectedServices;
              serviceGroups = lib.concatMapStringsSep "\n" (tag: ''
                <section class="service-group">
                  <h2>${tag}</h2>
                  <ul>
                    ${serviceLinks (lib.filter (s: s.tag == tag) services)}
                  </ul>
                </section>
              '') tags;
              nexusLink =
                lib.optionalString (cfg.nexusUrl != null)
                  ''<a href="${cfg.nexusUrl}" class="nexus-link" title="All LAN machines">Nexus</a><i>/</i>'';
              # Build one directory containing index.html and per-service favicon.svg files
              staticRoot = pkgs.runCommand "nginx-static-${hostname}" { } (
                ''
                  mkdir -p $out
                  cat > $out/index.html << 'HTMLEOF'
                  <!DOCTYPE html>
                  <html>
                  <head>
                    <meta charset="UTF-8">
                    <meta name="viewport" content="width=device-width, initial-scale=1.0">
                    <title>${hostname} Services</title>
                    <link rel="icon" type="image/svg+xml" href="/favicon.svg">
                    <link rel="stylesheet" href="/anix-landing.css">
                  </head>
                  <body class="anix-console">
                    <header><nav class="shell"><b>ANIX</b><i>/</i>${nexusLink}${hostname}</nav></header>
                    <main id="directory" class="shell">
                      <div class="intro">
                        <div><h1>${hostname}</h1><p>${toString (builtins.length services)} services on ${hostname}.local</p></div>
                        <label class="search">
                          <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" aria-hidden="true"><circle cx="10" cy="10" r="7"/><path d="M15 15L22 22"/></svg>
                          <input type="search" placeholder="Find a service" aria-label="Find a service"><kbd>/</kbd>
                        </label>
                      </div>
                      ${serviceGroups}
                      <p id="empty" role="status" hidden>No matching services</p>
                    </main>
                    <script>
                      const search = document.querySelector('.search input');
                      search.oninput = () => {
                        const query = search.value.toLowerCase().trim();
                        for (const group of document.querySelectorAll('.service-group')) {
                          for (const item of group.querySelectorAll('li')) {
                            item.hidden = !Array.from(item.querySelectorAll('.service-info span'), el => el.textContent).join(' ').toLowerCase().includes(query);
                          }
                          group.hidden = !group.querySelector('li:not([hidden])');
                        }
                        document.getElementById('empty').hidden = !!document.querySelector('li:not([hidden])');
                      };
                      document.addEventListener('keydown', event => {
                        if (event.key === '/' && document.activeElement !== search) {
                          event.preventDefault();
                          search.focus();
                        } else if (event.key === 'Enter' && document.activeElement === search) {
                          document.querySelector('li:not([hidden]) a')?.click();
                        }
                      });
                    </script>
                  </body>
                  </html>
                  HTMLEOF
                ''
                +
                  # Copy per-service favicon SVGs
                  lib.concatMapStrings (
                    s:
                    lib.optionalString (s.faviconSvg != null && s.path != "#") (
                      let
                        dir = lib.removePrefix "/" (lib.removeSuffix "/" s.path);
                      in
                      "mkdir -p $out/${dir} && cp ${s.faviconSvg} $out/${dir}/favicon.svg\n"
                    )
                  ) cfg.webServices
                +
                  # Copy root-page icon SVGs from anixdata (deduped by icon name)
                  (
                    let
                      iconNames = lib.unique (
                        lib.filter (n: n != "") (map (s: s.icon) services)
                        ++ lib.optional (cfg.nexusUrl != null) "network-wired"
                      );
                      fa6 = anixpkgs.pkgData.icons.fa6-solid;
                    in
                    "mkdir -p $out/icons\n"
                    + lib.concatMapStrings (name: "cp ${fa6.${name}.data} $out/icons/${name}.svg\n") iconNames
                    + "cp ${fa6.house.data} $out/icons/house.svg\n"
                    + "cp ${fa6.server.data} $out/icons/server.svg\n"
                    + "cp ${fa6.server.data} $out/favicon.svg\n"
                  )
              );
              rootPage = {
                root = "${staticRoot}";
                tryFiles = "/index.html =404";
                extraConfig = "add_header Content-Type text/html;";
              };
              iconsLocation = {
                "= /icons/ajt.png" = {
                  alias = "${pkgs.pkgData.img.ajt-logo-white.data}";
                  extraConfig = "default_type image/png;";
                };
                "/icons/" = {
                  root = "${staticRoot}";
                  tryFiles = "$uri =404";
                  extraConfig = ''add_header Content-Type "image/svg+xml";'';
                };
              };
              faviconLocations = lib.listToAttrs (
                lib.concatMap (
                  s:
                  lib.optional (s.faviconSvg != null && s.path != "#") (
                    let
                      dir = lib.removePrefix "/" (lib.removeSuffix "/" s.path);
                    in
                    {
                      name = "${s.path}favicon.svg";
                      value = {
                        root = "${staticRoot}";
                        tryFiles = "/${dir}/favicon.svg =404";
                        extraConfig = ''add_header Content-Type "image/svg+xml";'';
                      };
                    }
                  )
                ) cfg.webServices
              );
              # Shared theme and controls are defined in the outer let.
              # extraConfig is types.lines so this concatenates with each service's existing config.
              pageControlLocations = lib.listToAttrs (
                lib.concatMap (
                  s:
                  lib.optional (s.path != "#") {
                    name = s.path;
                    value.extraConfig = ''
                      sub_filter </head> '${
                        lib.optionalString (
                          s.faviconSvg != null
                        ) ''<link rel="icon" type="image/svg+xml" href="${s.path}favicon.svg">''
                      }${if ownTheme s then pageControlsHead else themeHead}';
                      sub_filter </body> '${usageScript s}${pageControlsMain s}';
                      sub_filter_once on;
                      proxy_set_header Accept-Encoding "";
                    '';
                  }
                  ++ map (path: {
                    name = path;
                    value.extraConfig = ''
                      sub_filter </head> '${pageControlsHead}';
                      sub_filter </body> '${usageScript s}${pageControlsMainHomeOnly s.homeButton}';
                      sub_filter_once on;
                      proxy_set_header Accept-Encoding "";
                    '';
                  }) s.unthemedPaths
                ) services
              );
              rootFaviconLocation = {
                "= /favicon.svg" = {
                  root = "${staticRoot}";
                  tryFiles = "/favicon.svg =404";
                  extraConfig = ''add_header Content-Type "image/svg+xml";'';
                };
              };
            in
            {
              "= /" = rootPage;
            }
            // iconsLocation
            // rootFaviconLocation
            // {
              "= /anix-theme.css" = themeCssLocation;
              "= /anix-landing.css" = landingCssLocation;
              "= /anix-page-controls.css" = pageControlsCssLocation;
            }
            // faviconLocations
            // pageControlLocations;
        };
      }
      // ownPortPageControlVhosts;
    };
  };
}
