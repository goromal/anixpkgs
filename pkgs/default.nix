final: prev:
with prev.lib;
let
  flakeInputs = final.flakeInputs;
  anixpkgs-version = (builtins.readFile ../ANIX_VERSION);
  unstable = (import ./nixos/dependencies.nix).unstable;
  ros-pkgs = (import ./nixos/dependencies.nix).ros-pkgs;
  service-ports = import ./nixos/service-ports.nix;
  aapis-fds = prev.stdenvNoCC.mkDerivation {
    name = "aapis-fds";
    nativeBuildInputs = [ prev.protobuf ];
    src = "${flakeInputs.aapis}/protos";
    buildPhase = ''
      includes=$(find ${prev.protobuf}/include/google/protobuf/*.proto)
      files=$(find -name '*.proto')
      protoc -I ${prev.protobuf}/include -I ./. --descriptor_set_out=./aapis.protoset $files $includes
    '';
    installPhase = ''
      mv aapis.protoset $out  
    '';
  };

  addDoc =
    pkg-attr:
    let
      # TODO: maybe remove the (Auto-Generated) qualifier when the functionality has proven out
      sub-cmds = if builtins.hasAttr "subCmds" pkg-attr.meta then pkg-attr.meta.subCmds else [ ];
      has-description = builtins.hasAttr "description" pkg-attr.meta;
      has-auto-usage =
        has-description
        && builtins.hasAttr "autoGenUsageCmd" pkg-attr.meta
        && pkg-attr.meta.autoGenUsageCmd != null;
      static-doc = prev.writeText "package-doc-static" (
        if has-description then
          ''
            ${pkg-attr.meta.description}

            ${pkg-attr.meta.longDescription}${optionalString has-auto-usage "\n## Usage\n"}
          ''
        else
          ''
            No package documentation currently provided.
          ''
      );
      usage-doc =
        if has-auto-usage then
          prev.callPackage ./bash-packages/bash-utils/genusagedoc.nix {
            packageAttr = pkg-attr;
            helpCmd = pkg-attr.meta.autoGenUsageCmd;
            subCmds = sub-cmds;
          }
        else
          null;
    in
    pkg-attr
    // {
      doc = prev.runCommand "doc" { } ''
        mkdir -p $out
        cat ${static-doc} > $out/doc.txt
        ${optionalString has-auto-usage ''
          cat ${usage-doc} >> $out/doc.txt
          printf '\n\n' >> $out/doc.txt
        ''}
      '';
    };

  minJRE = prev.jre_minimal.override {
    modules = [
      "java.base"
      "java.logging"
    ];
  };
  baseJavaArgs = {
    jre = minJRE;
  };

  baseModuleArgs = {
    pkgs = final;
    config = final.config;
    lib = final.lib;
  };

  makeMachines = name: {
    sitl = import (./nixos + (("/" + name) + "/sitl.nix")) baseModuleArgs;
    # TODO add list arg for hardware names
  };

  pythonOverridesFor =
    superPython:
    fix (
      python:
      superPython.override (
        {
          packageOverrides ? _: _: { },
          ...
        }:
        {
          self = python;
          packageOverrides = composeExtensions packageOverrides (
            pySelf: pySuper: {
              aapis-py = addDoc (
                pySelf.callPackage ./python-packages/aapis-py {
                  apis-fds = aapis-fds;
                  pkg-src = flakeInputs.aapis;
                }
              );
              budget_report = addDoc (pySelf.callPackage ./python-packages/budget-report { });
              grafana_dash = addDoc (pySelf.callPackage ./python-packages/grafana-dash { });
              surveys_report = addDoc (pySelf.callPackage ./python-packages/surveys-report { });
              oura_sleep_report = addDoc (pySelf.callPackage ./python-packages/oura-sleep-report { });
              easy-google-auth = addDoc (
                pySelf.callPackage ./python-packages/easy-google-auth {
                  pkg-src = flakeInputs.easy-google-auth;
                }
              );
              gmail-parser = addDoc (
                pySelf.callPackage ./python-packages/gmail-parser {
                  pkg-src = flakeInputs.gmail-parser;
                }
              );
              gmail-mcp = pySelf.callPackage ./python-packages/gmail-mcp {
                pkg-src = flakeInputs.gmail-parser;
              };
              google-slides-mcp = pySelf.callPackage ./python-packages/google-slides-mcp { };
              jetson-stats = addDoc (
                pySelf.callPackage ./python-packages/jetson-stats {
                  pkg-src = flakeInputs.jetson-stats;
                }
              );
              spandrel = pySelf.callPackage ./python-packages/spandrel {
                pkg-src = flakeInputs.spandrel-src;
              };
              segment-anything = pySelf.callPackage ./python-packages/segment-anything { };
              # aarch64 (Jetson): nixpkgs' from-source kornia-rs is
              # badPlatforms=aarch64-linux (rustc SIGSEGV); use the prebuilt
              # wheel so kornia (and thus comfyui) builds. See
              # ./python-packages/kornia-rs/default.nix. x86 is untouched.
              kornia-rs =
                if final.stdenv.hostPlatform.isAarch64 then
                  pySelf.callPackage ./python-packages/kornia-rs { }
                else
                  pySuper.kornia-rs;
              comfy-kitchen = pySelf.callPackage ./python-packages/comfy-kitchen { };
              comfy-aimdo = pySelf.callPackage ./python-packages/comfy-aimdo { };
              comfy-angle = pySelf.callPackage ./python-packages/comfy-angle { };
              comfyui-frontend-package = pySelf.callPackage ./python-packages/comfyui-frontend-package { };
              comfyui-workflow-templates-json =
                pySelf.callPackage ./python-packages/comfyui-workflow-templates-json
                  { };
              comfyui-workflow-templates-media-assets-01 =
                pySelf.callPackage ./python-packages/comfyui-workflow-templates-media-assets-01
                  { };
              comfyui-workflow-templates-media-assets-02 =
                pySelf.callPackage ./python-packages/comfyui-workflow-templates-media-assets-02
                  { };
              comfyui-workflow-templates-core =
                pySelf.callPackage ./python-packages/comfyui-workflow-templates-core
                  { };
              comfyui-workflow-templates-media-api =
                pySelf.callPackage ./python-packages/comfyui-workflow-templates-media-api
                  { };
              comfyui-workflow-templates-media-video =
                pySelf.callPackage ./python-packages/comfyui-workflow-templates-media-video
                  { };
              comfyui-workflow-templates-media-image =
                pySelf.callPackage ./python-packages/comfyui-workflow-templates-media-image
                  { };
              comfyui-workflow-templates-media-other =
                pySelf.callPackage ./python-packages/comfyui-workflow-templates-media-other
                  { };
              comfyui-workflow-templates = pySelf.callPackage ./python-packages/comfyui-workflow-templates { };
              comfyui-embedded-docs = pySelf.callPackage ./python-packages/comfyui-embedded-docs { };
              jupyter-mimetypes = pySelf.callPackage ./python-packages/jupyter-mimetypes { };
              jupyter-kernel-client = pySelf.callPackage ./python-packages/jupyter-kernel-client { };
              jupyter-server-client = pySelf.callPackage ./python-packages/jupyter-server-client { };
              jupyter-nbmodel-client = pySelf.callPackage ./python-packages/jupyter-nbmodel-client { };
              jupyter-mcp-tools = pySelf.callPackage ./python-packages/jupyter-mcp-tools { };
              jupyter-server-nbmodel = pySelf.callPackage ./python-packages/jupyter-server-nbmodel { };
              jupyter-mcp-server = addDoc (pySelf.callPackage ./python-packages/jupyter-mcp-server { });
              goromail = addDoc (pySelf.callPackage ./python-packages/goromail { });
              symforce = addDoc (pySelf.callPackage ./python-packages/symforce { });
              fqt = addDoc (pySelf.callPackage ./python-packages/fqt { });
              find_rotational_conventions = addDoc (
                pySelf.callPackage ./python-packages/find_rotational_conventions {
                  pkg-src = flakeInputs.find_rotational_conventions;
                }
              );
              geometry = addDoc (
                pySelf.callPackage ./python-packages/geometry {
                  pkg-src = flakeInputs.geometry;
                }
              );
              pyceres = addDoc (
                pySelf.callPackage ./python-packages/pyceres {
                  pkg-src = flakeInputs.pyceres;
                }
              );
              pyceres_factors = addDoc (
                pySelf.callPackage ./python-packages/pyceres_factors {
                  pkg-src = flakeInputs.pyceres_factors;
                }
              );
              pysignals = addDoc (
                pySelf.callPackage ./python-packages/pysignals {
                  pkg-src = flakeInputs.pysignals;
                }
              );
              pysorting = addDoc (
                pySelf.callPackage ./python-packages/pysorting {
                  pkg-src = flakeInputs.pysorting;
                }
              );
              python-dokuwiki = addDoc (
                pySelf.callPackage ./python-packages/python-dokuwiki {
                  pkg-src = flakeInputs.python-dokuwiki;
                }
              );
              book-notes-sync = addDoc (
                pySelf.callPackage ./python-packages/book-notes-sync {
                  pkg-src = flakeInputs.book-notes-sync;
                }
              );
              daily_tactical_server = addDoc (
                pySelf.callPackage ./python-packages/flasks/tactical {
                  inherit service-ports;
                  pkg-src = flakeInputs.flasks;
                }
              );
              task-tools = addDoc (
                pySelf.callPackage ./python-packages/task-tools {
                  pkg-src = flakeInputs.task-tools;
                }
              );
              workout-planner = addDoc (
                pySelf.callPackage ./python-packages/workout-planner {
                  pkg-src = flakeInputs.workout-planner;
                }
              );
              photos-tools = addDoc (
                pySelf.callPackage ./python-packages/photos-tools {
                  pkg-src = flakeInputs.photos-tools;
                }
              );
              wiki-tools = addDoc (
                pySelf.callPackage ./python-packages/wiki-tools {
                  pkg-src = flakeInputs.wiki-tools;
                }
              );
              notion-tools = addDoc (
                pySelf.callPackage ./python-packages/notion-tools {
                  pkg-src = flakeInputs.notion-tools;
                }
              );
              mavlog-utils = addDoc (
                pySelf.callPackage ./python-packages/mavlog-utils {
                  pkg-src = flakeInputs.mavlog-utils;
                }
              );
              indi-harness = addDoc (
                pySelf.callPackage ./python-packages/indi-harness {
                  pkg-src = flakeInputs.indi-harness;
                }
              );
              mesh-plotter = addDoc (
                pySelf.callPackage ./python-packages/mesh-plotter {
                  pkg-src = flakeInputs.mesh-plotter;
                }
              );
              makepyshell = addDoc (
                pySelf.callPackage ./python-packages/makepyshell {
                  pkg-src = flakeInputs.makepyshell;
                }
              );
              norbert = addDoc (pySelf.callPackage ./python-packages/norbert { });
              orchestrator = addDoc (
                pySelf.callPackage ./python-packages/orchestrator {
                  mp4 = final.mp4;
                  mp4unite = final.mp4;
                  scrape = final.scrape;
                  inherit service-ports;
                  pkg-src = flakeInputs.orchestrator;
                }
              );
              rcdo = addDoc (
                pySelf.callPackage ./python-packages/rcdo {
                  pkg-src = flakeInputs.rcdo;
                }
              );
              scrape = addDoc (
                pySelf.callPackage ./python-packages/scrape {
                  pkg-src = flakeInputs.scrape;
                }
              );
              spleeter = addDoc (pySelf.callPackage ./python-packages/spleeter { });
              trafficsim = addDoc (
                pySelf.callPackage ./python-packages/trafficsim {
                  pkg-src = flakeInputs.trafficsim;
                }
              );
              ichabod = addDoc (pySelf.callPackage ./python-packages/ichabod { });
              imutils-cv4 = addDoc (pySelf.callPackage ./python-packages/imutils-cv4 { });
              vidstab-cv4 = addDoc (pySelf.callPackage ./python-packages/vidstab-cv4 { });
              syrupy = addDoc (pySelf.callPackage ./python-packages/syrupy { });
              flask-hello-world = addDoc (pySelf.callPackage ./python-packages/flasks/hello-world { });
              flask-url2mp4 = addDoc (
                pySelf.callPackage ./python-packages/flasks/url2mp4 {
                  wget-pkg = prev.wget;
                }
              );
              flask-mp4server = addDoc (pySelf.callPackage ./python-packages/flasks/mp4server { });
              flask-mp3server = addDoc (pySelf.callPackage ./python-packages/flasks/mp3server { });
              flask-smfserver = addDoc (pySelf.callPackage ./python-packages/flasks/smfserver { });
              flask-oatbox = addDoc (pySelf.callPackage ./python-packages/flasks/oatbox { });
              rankserver = addDoc (
                pySelf.callPackage ./python-packages/flasks/rankserver { pkg-src = flakeInputs.flasks; }
              );
              stampserver = addDoc (
                pySelf.callPackage ./python-packages/flasks/stampserver { pkg-src = flakeInputs.flasks; }
              );
              authui = addDoc (
                pySelf.callPackage ./python-packages/flasks/authui { pkg-src = flakeInputs.flasks; }
              );
              budget_ui = addDoc (
                pySelf.callPackage ./python-packages/flasks/budget_ui { pkg-src = flakeInputs.flasks; }
              );
              assistant_ui = addDoc (
                pySelf.callPackage ./python-packages/flasks/assistant_ui { pkg-src = flakeInputs.flasks; }
              );
              orchestrator_ui = addDoc (
                pySelf.callPackage ./python-packages/flasks/orchestrator_ui {
                  pkg-src = flakeInputs.flasks;
                }
              );
              la_quiz_web = addDoc (
                pySelf.callPackage ./python-packages/flasks/la-quiz-web { pkg-src = flakeInputs.flasks; }
              );
              disciple = addDoc (
                pySelf.callPackage ./python-packages/flasks/disciple { pkg-src = flakeInputs.flasks; }
              );
              anix_upgrade_ui = addDoc (
                pySelf.callPackage ./python-packages/flasks/anix-upgrade-ui {
                  pkg-src = flakeInputs.flasks;
                }
              );
              nexus_ui = addDoc (
                pySelf.callPackage ./python-packages/flasks/nexus { pkg-src = flakeInputs.flasks; }
              );
              agent_ui = addDoc (
                pySelf.callPackage ./python-packages/flasks/agent_ui {
                  pkg-src = flakeInputs.flasks;
                }
              );
              sunset = addDoc (
                pySelf.callPackage ./python-packages/flasks/sunset { pkg-src = flakeInputs.flasks; }
              );
              rcrsync_ui = addDoc (
                pySelf.callPackage ./python-packages/flasks/rcrsync_ui { pkg-src = flakeInputs.flasks; }
              );
              bit_ui = addDoc (
                pySelf.callPackage ./python-packages/flasks/bit_ui { pkg-src = flakeInputs.flasks; }
              );
              self-tester-app = addDoc (
                pySelf.callPackage ./python-packages/flasks/tester { pkg-src = flakeInputs.flasks; }
              );
              folio-backend = pySelf.callPackage ./python-packages/folio-backend {
                pkg-src = flakeInputs.folio;
              };
              folio-mcp = pySelf.callPackage ./python-packages/folio-mcp {
                pkg-src = flakeInputs.folio;
              };
              tasks_ui = addDoc (
                pySelf.callPackage ./python-packages/flasks/tasks_ui { pkg-src = flakeInputs.flasks; }
              );
              chat_ui = addDoc (
                pySelf.callPackage ./python-packages/flasks/chat_ui { pkg-src = flakeInputs.flasks; }
              );
              intake_ui = addDoc (
                pySelf.callPackage ./python-packages/flasks/intake_ui { pkg-src = flakeInputs.flasks; }
              );
              mail_ui = addDoc (
                pySelf.callPackage ./python-packages/flasks/mail { pkg-src = flakeInputs.flasks; }
              );
              wormhole = addDoc (
                pySelf.callPackage ./python-packages/flasks/wormhole { pkg-src = flakeInputs.flasks; }
              );
              cozy = addDoc (pySelf.callPackage ./python-packages/flasks/cozy { pkg-src = flakeInputs.flasks; });
              vdlserver = addDoc (
                pySelf.callPackage ./python-packages/flasks/videodl {
                  yt-dlp = unstable.yt-dlp;
                  pkg-src = flakeInputs.flasks;
                }
              );
              media2notes = addDoc (
                pySelf.callPackage ./python-packages/flasks/media2notes {
                  yt-dlp = unstable.yt-dlp;
                  # SDL only serves the mic/stream examples; it drags ~1 GB of GUI deps.
                  whisper-cpp = prev.whisper-cpp.override { withSDL = false; };
                  pkg-src = flakeInputs.flasks;
                }
              );
              brom = addDoc (
                pySelf.callPackage ./python-packages/flasks/brom {
                  pkg-src = flakeInputs.flasks;
                }
              );
              pinned-mavproxy = addDoc (pySelf.callPackage ./python-packages/mavproxy { });
            }
          );
        }
      )
    );
in
rec {
  pkgsSource =
    {
      local ? false,
      rev ? null,
      ref ? null,
    }:
    let
      meta-info = if rev == null then ref else rev;
    in
    prev.stdenvNoCC.mkDerivation {
      name = "anixpkgs-src";
      src =
        if rev == null then
          (builtins.fetchTarball "https://github.com/goromal/anixpkgs/archive/${ref}.tar.gz")
        else
          (builtins.fetchGit {
            url = "https://github.com/goromal/anixpkgs";
            inherit rev;
            allRefs = true;
          });
      nativeBuildInputs = [ prev.git ];
      buildPhase = (
        if local then
          ''
            sed -i 's|local-build = false;|local-build = true;|g' "pkgs/nixos/dependencies.nix"
          ''
        else
          ""
      );
      installPhase = ''
        mkdir -p $out
        echo -n "${meta-info}" > ANIX_META
        cp -r * $out/
      '';
    };
  pkgData = prev.callPackage flakeInputs.anixdata { };

  writeArgparseScriptBin =
    pkgname: usagestr: opts: script:
    (
      let
        argparse = prev.callPackage ./bash-packages/bash-utils/argparse.nix {
          usage_str = usagestr;
          optsWithVarsAndDefaults = opts;
        };
      in
      prev.writeShellScriptBin pkgname ''
        ${argparse}
        ${script}
      ''
    );

  # Navidrome migrates its database forward on startup and cannot run against a
  # schema from a newer release. The DB was migrated by 0.64.0 (nixos-26.05
  # branch), while the 26.05 tag ships 0.61.2, which fails to scan the now
  # nullable bpm/bit_depth columns.
  navidrome =
    let
      pkg = flakeInputs.nixpkgs-26-05-branch.legacyPackages.${prev.stdenv.hostPlatform.system}.navidrome;
    in
    assert assertMsg (versionAtLeast pkg.version "0.64.0")
      "navidrome ${pkg.version} would downgrade a database already migrated by 0.64.0";
    pkg;

  php74 = flakeInputs.phps.packages.${builtins.currentSystem}.php74;

  python310 = pythonOverridesFor prev.python310;
  python311 = pythonOverridesFor prev.python311;
  python313 = pythonOverridesFor prev.python313;

  aapis-py = final.python313.pkgs.aapis-py;
  budget_report = final.python313.pkgs.budget_report;
  grafana_dash = final.python313.pkgs.grafana_dash;
  surveys_report = final.python313.pkgs.surveys_report;
  oura_sleep_report = final.python313.pkgs.oura_sleep_report;
  makepyshell = final.python313.pkgs.makepyshell;
  mavlog-utils = final.python313.pkgs.mavlog-utils;
  indi-harness = final.python313.pkgs.indi-harness;
  mavproxy = final.python313.pkgs.pinned-mavproxy;
  fqt = final.python313.pkgs.fqt;
  ichabod = final.python313.pkgs.ichabod;
  norbert = final.python313.pkgs.norbert;
  geometry = final.python313.pkgs.geometry;
  pyceres = final.python313.pkgs.pyceres;
  pyceres_factors = final.python313.pkgs.pyceres_factors;
  pysorting = final.python313.pkgs.pysorting;
  pysignals = final.python313.pkgs.pysignals;
  mesh-plotter = final.python313.pkgs.mesh-plotter;
  scrape = final.python313.pkgs.scrape;
  # spleeter = final.python38.pkgs.spleeter;
  find_rotational_conventions = final.python313.pkgs.find_rotational_conventions;
  trafficsim = final.python313.pkgs.trafficsim;
  flask-hello-world = final.python313.pkgs.flask-hello-world;
  flask-url2mp4 = final.python313.pkgs.flask-url2mp4;
  flask-mp4server = final.python313.pkgs.flask-mp4server;
  flask-mp3server = final.python313.pkgs.flask-mp3server;
  flask-smfserver = final.python313.pkgs.flask-smfserver;
  flask-oatbox = final.python313.pkgs.flask-oatbox;
  daily_tactical_server = final.python313.pkgs.daily_tactical_server;
  imutils-cv4 = final.python313.pkgs.imutils-cv4;
  vidstab-cv4 = final.python313.pkgs.vidstab-cv4;
  symforce = final.python313.pkgs.symforce;
  rankserver = final.python313.pkgs.rankserver;
  rcdo = final.python313.pkgs.rcdo;
  stampserver = final.python313.pkgs.stampserver;
  authui = final.python313.pkgs.authui;
  budget_ui = final.python313.pkgs.budget_ui;
  assistant_ui = final.python313.pkgs.assistant_ui;
  orchestrator_ui = final.python313.pkgs.orchestrator_ui;
  la_quiz_web = final.python313.pkgs.la_quiz_web;
  disciple = final.python313.pkgs.disciple;
  anix_upgrade_ui = final.python313.pkgs.anix_upgrade_ui;
  nexus_ui = final.python313.pkgs.nexus_ui;
  agent_ui = final.python313.pkgs.agent_ui;
  sunset = final.python313.pkgs.sunset;
  rcrsync_ui = final.python313.pkgs.rcrsync_ui;
  bit_ui = final.python313.pkgs.bit_ui;
  self-tester-app = final.python313.pkgs.self-tester-app;
  folio-backend = final.python313.pkgs.folio-backend;
  folio-mcp = final.python313.pkgs.folio-mcp;
  folio-frontend = addDoc (
    final.callPackage ./js-packages/folio-frontend {
      pkg-src = flakeInputs.folio;
      # Its own store path, so other flasks changes don't rebuild the frontend.
      agent-shared-src = builtins.path {
        name = "flasks-agent-shared";
        path = "${flakeInputs.flasks}/shared";
      };
    }
  );
  folio-desktop = addDoc (
    final.callPackage ./js-packages/folio-desktop {
      electron = final.electron-bin;
      pkg-src = flakeInputs.folio;
      folioPort = service-ports.folio.internal;
    }
  );
  tasks_ui = final.python313.pkgs.tasks_ui;
  chat_ui = final.python313.pkgs.chat_ui;
  intake_ui = final.python313.pkgs.intake_ui;
  mail_ui = final.python313.pkgs.mail_ui;
  wormhole = final.python313.pkgs.wormhole;
  cozy = final.python313.pkgs.cozy;
  vdlserver = final.python313.pkgs.vdlserver;
  media2notes = final.python313.pkgs.media2notes;
  brom = final.python313.pkgs.brom;
  easy-google-auth = final.python313.pkgs.easy-google-auth;
  task-tools = final.python313.pkgs.task-tools;
  workout-planner = final.python313.pkgs.workout-planner;
  photos-tools = final.python313.pkgs.photos-tools;
  python-dokuwiki = final.python313.pkgs.python-dokuwiki;
  wiki-tools = final.python313.pkgs.wiki-tools;
  notion-tools = final.python313.pkgs.notion-tools;
  book-notes-sync = final.python313.pkgs.book-notes-sync;
  gmail-parser = final.python313.pkgs.gmail-parser;
  gmail-mcp = final.python313.pkgs.gmail-mcp;
  google-slides-mcp = final.python313.pkgs.google-slides-mcp;
  jetson-stats = final.python313.pkgs.jetson-stats;
  spandrel = final.python313.pkgs.spandrel;
  segment-anything = final.python313.pkgs.segment-anything;
  comfy-kitchen = final.python313.pkgs.comfy-kitchen;
  comfy-aimdo = final.python313.pkgs.comfy-aimdo;
  comfy-angle = final.python313.pkgs.comfy-angle;
  comfyui-frontend-package = final.python313.pkgs.comfyui-frontend-package;
  comfyui-workflow-templates-json = final.python313.pkgs.comfyui-workflow-templates-json;
  comfyui-workflow-templates-media-assets-01 =
    final.python313.pkgs.comfyui-workflow-templates-media-assets-01;
  comfyui-workflow-templates-media-assets-02 =
    final.python313.pkgs.comfyui-workflow-templates-media-assets-02;
  comfyui-workflow-templates-core = final.python313.pkgs.comfyui-workflow-templates-core;
  comfyui-workflow-templates-media-api = final.python313.pkgs.comfyui-workflow-templates-media-api;
  comfyui-workflow-templates-media-video =
    final.python313.pkgs.comfyui-workflow-templates-media-video;
  comfyui-workflow-templates-media-image =
    final.python313.pkgs.comfyui-workflow-templates-media-image;
  comfyui-workflow-templates-media-other =
    final.python313.pkgs.comfyui-workflow-templates-media-other;
  comfyui-workflow-templates = final.python313.pkgs.comfyui-workflow-templates;
  comfyui-embedded-docs = final.python313.pkgs.comfyui-embedded-docs;
  comfyui =
    let
      # ComfyUI only needs CUDA for torch. Keep its opencv (and onnxruntime, via
      # ultralytics) CPU-only so a CUDA package set doesn't rebuild them with
      # CUDA. Scoped here so other consumers, e.g. launchpad, still get CUDA.
      py = final.python313.override (old: {
        self = py;
        packageOverrides = composeExtensions (old.packageOverrides or (_: _: { })) (
          pySelf: pySuper: {
            opencv4 = pySuper.opencv4.override { enableCuda = false; };
            onnxruntime = pySuper.onnxruntime.override (oldOrt: {
              onnxruntime = oldOrt.onnxruntime.override { cudaSupport = false; };
            });
          }
        );
      });
      pyPkgs = py.pkgs;
    in
    prev.callPackage ./python-packages/comfyui {
      python313 = py;
      torch = pyPkgs.torch;
      torchsde = pyPkgs.torchsde;
      torchvision = pyPkgs.torchvision;
      # The full upstream suite exceeds the memory available on GitHub's
      # standard runner. Keep the package's import check, but omit pytest for
      # this unmodified runtime dependency of ComfyUI.
      torchaudio = pyPkgs.torchaudio.overridePythonAttrs (_: {
        nativeCheckInputs = [ ];
      });
      numpy = pyPkgs.numpy;
      einops = pyPkgs.einops;
      transformers = pyPkgs.transformers;
      tokenizers = pyPkgs.tokenizers;
      sentencepiece = pyPkgs.sentencepiece;
      safetensors = pyPkgs.safetensors;
      aiohttp = pyPkgs.aiohttp;
      yarl = pyPkgs.yarl;
      pyyaml = pyPkgs.pyyaml;
      pillow = pyPkgs.pillow;
      scipy = pyPkgs.scipy;
      tqdm = pyPkgs.tqdm;
      psutil = pyPkgs.psutil;
      alembic = pyPkgs.alembic;
      sqlalchemy = pyPkgs.sqlalchemy;
      requests = pyPkgs.requests;
      pydantic = pyPkgs.pydantic;
      pydantic-settings = pyPkgs.pydantic-settings;
      kornia = pyPkgs.kornia;
      spandrel = pyPkgs.spandrel;
      av = pyPkgs.av;
      comfy-kitchen = pyPkgs."comfy-kitchen";
      comfy-aimdo = pyPkgs."comfy-aimdo";
      comfy-angle = pyPkgs."comfy-angle";
      comfyui-frontend-package = pyPkgs.comfyui-frontend-package;
      comfyui-workflow-templates = pyPkgs.comfyui-workflow-templates;
      comfyui-embedded-docs = pyPkgs.comfyui-embedded-docs;
      ultralytics = pyPkgs.ultralytics;
      opencv4 = pyPkgs.opencv4;
      dill = pyPkgs.dill;
      scikit-image = pyPkgs."scikit-image";
      piexif = pyPkgs.piexif;
      matplotlib = pyPkgs.matplotlib;
      gitpython = pyPkgs.gitpython;
      segment-anything = pyPkgs."segment-anything";
      filelock = pyPkgs.filelock;
      simpleeval = pyPkgs.simpleeval;
      blake3 = pyPkgs.blake3;
      pyopengl = pyPkgs.pyopengl;
      pkg-src = flakeInputs.comfyui-src;
    };
  jupyter-mcp-server = final.python313.pkgs.jupyter-mcp-server;
  goromail = final.python313.pkgs.goromail;
  orchestrator = final.python313.pkgs.orchestrator;
  anix-llm = addDoc (prev.callPackage ./python-packages/anix-llm { });
  aiart = addDoc (prev.callPackage ./python-packages/aiart { pkg-src = flakeInputs.aiart; });
  cozy-workflows = prev.runCommand "cozy-workflows" { } ''
    cp -r ${flakeInputs.aiart}/cozy-workflows $out
  '';

  authm = addDoc (prev.callPackage ./bash-packages/authm { python = python313; });
  manage-gmail = addDoc (
    prev.callPackage ./bash-packages/manage-gmail {
      python = final.python313;
    }
  );
  local-ssh-proxy = addDoc (prev.callPackage ./bash-packages/local-ssh-proxy { });
  ssht = addDoc (prev.callPackage ./bash-packages/ssht { });
  gantter = addDoc (
    prev.callPackage ./bash-packages/gantter {
      python = final.python313;
      blank-svg = pkgData.img.blank-svg;
    }
  );
  la-quiz = addDoc (prev.callPackage ./bash-packages/la-quiz { python = final.python313; });
  play = addDoc (prev.callPackage ./bash-packages/play { });
  playabc = addDoc (prev.callPackage ./bash-packages/playabc { });
  aapis-grpcurl = addDoc (prev.callPackage ./bash-packages/aapis-grpcurl { apis-fds = aapis-fds; });
  strings = addDoc (prev.callPackage ./bash-packages/bash-utils/strings.nix { });
  redirects = addDoc (prev.callPackage ./bash-packages/bash-utils/redirects.nix { });
  color-prints = addDoc (prev.callPackage ./bash-packages/color-prints { });
  ckfile = addDoc (prev.callPackage ./bash-packages/ckfile { });
  cpp-helper = addDoc (prev.callPackage ./bash-packages/cpp-helper { inherit anixpkgs-version; });
  py-helper = addDoc (prev.callPackage ./bash-packages/py-helper { inherit anixpkgs-version; });
  rust-helper = addDoc (
    prev.callPackage ./bash-packages/rust-helper {
      inherit anixpkgs-version;
    }
  );
  dirgroups = addDoc (prev.callPackage ./bash-packages/dirgroups { });
  dirgather = addDoc (prev.callPackage ./bash-packages/dirgather { });
  sread = addDoc (prev.callPackage ./bash-packages/srw/sread.nix { });
  swrite = addDoc (prev.callPackage ./bash-packages/srw/swrite.nix { });
  git-cc = addDoc (prev.callPackage ./bash-packages/git-cc { });
  git-shortcuts = addDoc (prev.callPackage ./bash-packages/git-shortcuts { });
  md2pdf = addDoc (prev.callPackage ./bash-packages/converters/md2pdf.nix { });
  mp4unite = addDoc (prev.callPackage ./bash-packages/mp4unite { });
  mp3unite = addDoc (prev.callPackage ./bash-packages/mp3unite { });
  mp3separate = addDoc (prev.callPackage ./bash-packages/mp3separate { });
  mp4separate = addDoc (prev.callPackage ./bash-packages/mp4separate { });
  notabilify = addDoc (prev.callPackage ./bash-packages/converters/notabilify.nix { });
  make-title = addDoc (prev.callPackage ./bash-packages/make-title { });
  pb = addDoc (prev.callPackage ./bash-packages/pb { });
  code2pdf = addDoc (prev.callPackage ./bash-packages/converters/code2pdf.nix { });
  abc = addDoc (prev.callPackage ./bash-packages/converters/abc.nix { });
  doku = addDoc (prev.callPackage ./bash-packages/converters/doku.nix { });
  epub = addDoc (prev.callPackage ./bash-packages/converters/epub.nix { });
  gif = addDoc (prev.callPackage ./bash-packages/converters/gif.nix { });
  md = addDoc (prev.callPackage ./bash-packages/converters/md.nix { });
  mp3 = addDoc (prev.callPackage ./bash-packages/converters/mp3.nix { });
  mp4 = addDoc (prev.callPackage ./bash-packages/converters/mp4.nix { });
  pdf = addDoc (prev.callPackage ./bash-packages/converters/pdf.nix { });
  png = addDoc (prev.callPackage ./bash-packages/converters/png.nix { });
  svg = addDoc (
    prev.callPackage ./bash-packages/converters/svg.nix {
      scour = final.python313.pkgs.scour;
    }
  );
  zipper = addDoc (prev.callPackage ./bash-packages/converters/zipper.nix { });
  backup = addDoc (prev.callPackage ./bash-packages/backup { });
  fix-perms = addDoc (prev.callPackage ./bash-packages/fix-perms { });
  setupws = addDoc (prev.callPackage ./bash-packages/setupws { });
  listsources = addDoc (prev.callPackage ./bash-packages/listsources { });
  pkgshell = addDoc (prev.callPackage ./bash-packages/pkgshell { });
  devshell = addDoc (prev.callPackage ./bash-packages/devshell { });
  providence = addDoc (prev.callPackage ./bash-packages/providence { });
  providence-tasker = addDoc (prev.callPackage ./bash-packages/providence/tasker.nix { });
  fixfname = addDoc (prev.callPackage ./bash-packages/fixfname { });
  nix-deps = addDoc (prev.callPackage ./bash-packages/nix-tools/nix-deps.nix { });
  nix-diffs = addDoc (prev.callPackage ./bash-packages/nix-tools/nix-diffs.nix { });
  anix-version = addDoc (prev.callPackage ./bash-packages/nix-tools/anix-version.nix { });
  anix-upgrade = addDoc (prev.callPackage ./bash-packages/nix-tools/anix-upgrade.nix { });
  anix-changelog-compare = addDoc (prev.callPackage ./bash-packages/anix-changelog-compare { });
  flake-update = addDoc (prev.callPackage ./bash-packages/nix-tools/flake-update.nix { });
  rcrsync = addDoc (prev.callPackage ./bash-packages/rcrsync { });
  facet = addDoc (
    prev.callPackage ./bash-packages/facet {
      pkg-src = flakeInputs.facet;
      logo = final.pkgData.img.ajt-logo-white.data;
    }
  );
  generate-local-ssl-certs = prev.callPackage ./bash-packages/generate-local-ssl-certs { };
  tor-ephemeral = addDoc (prev.callPackage ./bash-packages/tor-ephemeral { });
  getres = addDoc (prev.callPackage ./bash-packages/getres { });
  drone-sitl = addDoc (prev.callPackage ./bash-packages/drone-sitl { });
  aptest = addDoc (
    prev.callPackage ./bash-packages/aptest {
      python = python313;
      mavproxy = python313.pkgs.pinned-mavproxy;
    }
  );

  aapis-cpp = addDoc (
    prev.callPackage ./cxx-packages/aapis-cpp {
      pkg-src = flakeInputs.aapis;
    }
  );
  arducopter =
    (prev.callPackage ./cxx-packages/arducopter {
      python = python313;
    }).copter;
  # The autopilot gateway's ROS 2 interfaces, in the nix-ros-overlay jazzy
  # scope so they share the rmw of the ROS 2 environment on drone machines.
  autopilot-gateway-interfaces =
    ros-pkgs.rosPackages.jazzy.callPackage ./rust-packages/autopilot-gateway/interfaces.nix
      {
        pkg-src = flakeInputs.autopilot-gateway;
      };
  manif-geom-cpp = addDoc (
    prev.callPackage ./cxx-packages/manif-geom-cpp {
      pkg-src = flakeInputs.manif-geom-cpp;
    }
  );
  quad-sim-cpp = addDoc (
    prev.callPackage ./cxx-packages/quad-sim-cpp {
      pkg-src = flakeInputs.quad-sim-cpp;
    }
  );
  mscpp = addDoc (prev.callPackage ./cxx-packages/mscpp { pkg-src = flakeInputs.mscpp; });
  orchestrator-cpp = addDoc (
    prev.callPackage ./cxx-packages/orchestrator-cpp {
      pkg-src = flakeInputs.orchestrator-cpp;
    }
  );
  ceres-factors = addDoc (
    prev.callPackage ./cxx-packages/ceres-factors {
      pkg-src = flakeInputs.ceres-factors;
    }
  );
  signals-cpp = addDoc (
    prev.callPackage ./cxx-packages/signals-cpp {
      pkg-src = flakeInputs.signals-cpp;
    }
  );
  secure-delete = addDoc (
    prev.callPackage ./cxx-packages/secure-delete {
      pkg-src = flakeInputs.secure-delete;
    }
  );
  sorting = addDoc (
    prev.callPackage ./cxx-packages/sorting {
      pkg-src = flakeInputs.sorting;
    }
  );
  rankserver-cpp = addDoc (
    prev.callPackage ./cxx-packages/rankserver-cpp {
      pkg-src = flakeInputs.rankserver-cpp;
    }
  );
  crowcpp = addDoc (
    prev.callPackage ./cxx-packages/crowcpp {
      pkg-src = flakeInputs.crowcpp;
    }
  );
  mfn = addDoc (
    prev.callPackage ./cxx-packages/mfn {
      pkg-src = flakeInputs.mfn;
      model-proto = pkgData.models.gender.proto.data;
      model-weights = pkgData.models.gender.weights.data;
    }
  );

  evil-hangman = addDoc (
    prev.callPackage ./java-packages/evil-hangman (
      baseJavaArgs // { pkg-src = flakeInputs.evil-hangman; }
    )
  );
  spelling-corrector = addDoc (
    prev.callPackage ./java-packages/spelling-corrector (
      baseJavaArgs // { pkg-src = flakeInputs.spelling-corrector; }
    )
  );
  simple-image-editor = addDoc (
    prev.callPackage ./java-packages/simple-image-editor (
      baseJavaArgs // { pkg-src = flakeInputs.simple-image-editor; }
    )
  );

  manif-geom-rs = addDoc (
    prev.callPackage ./rust-packages/manif-geom-rs {
      pkg-src = flakeInputs.manif-geom-rs;
    }
  );
  bit-rs = addDoc (
    prev.callPackage ./rust-packages/bit-rs {
      pkg-src = flakeInputs.bit-rs;
      aapis-src = flakeInputs.aapis;
    }
  );
  # msrs depends on cu29, whose MSRV (1.95) is newer than this nixpkgs pin's
  # rustc; build it with unstable's rustPlatform until the pin catches up.
  # The gateway links ROS 2 (nix-ros-overlay's nixpkgs) and needs cu29's Rust
  # 1.95+, so it uses ros-pkgs' stdenv with unstable's compiler.
  autopilot-gateway = addDoc (
    ros-pkgs.callPackage ./rust-packages/autopilot-gateway {
      pkg-src = flakeInputs.autopilot-gateway;
      inherit (unstable) cargo rustc;
      rosEnv = ros-pkgs.rosPackages.jazzy.buildEnv {
        paths = with ros-pkgs.rosPackages.jazzy; [
          ros-core
          std-msgs
          geometry-msgs
          nav-msgs
          tf2-msgs
          final.autopilot-gateway-interfaces
        ];
      };
      # Generated from the firmware's own message definitions (custom
      # FLAT_SETPOINT and INDI_CONTROLLER_STATUS included).
      mavlink-definitions = "${flakeInputs.ardupilot}/modules/mavlink/message_definitions/v1.0";
    }
  );
  drone-logs = addDoc (prev.callPackage ./python-packages/drone-logs { });
  msrs = addDoc (
    prev.callPackage ./rust-packages/msrs {
      pkg-src = flakeInputs.msrs;
      rustPlatform = unstable.rustPlatform;
    }
  );
  xv-lidar-rs = addDoc (
    prev.callPackage ./rust-packages/xv-lidar-rs {
      pkg-src = flakeInputs.xv-lidar-rs;
    }
  );
  sunnyside = addDoc (
    prev.callPackage ./rust-packages/sunnyside {
      pkg-src = flakeInputs.sunnyside;
    }
  );
  nix-exporter = addDoc (
    prev.callPackage ./rust-packages/nix-exporter {
      pkg-src = flakeInputs.nix-exporter;
    }
  );
  rtk = addDoc (
    prev.callPackage ./rust-packages/rtk {
      pkg-src = flakeInputs.rtk;
    }
  );
  fde-unlockd = addDoc (prev.callPackage ./go-packages/fde-unlockd { });

  nixos-machines = rec {
    personal = makeMachines "personal";
  };
  run-sitl-machine = prev.callPackage ./bash-packages/run-sitl {
    writeShellScriptBin = prev.writeShellScriptBin;
    callPackage = prev.callPackage;
    color-prints = prev.callPackage ./bash-packages/color-prints { };
    machines = [
      {
        name = "personal";
        description = "Personal Linux machine for the day-to-day.";
      }
    ];
  };

  multirotor-sim = prev.callPackage ./nixos/multirotor/run.nix baseModuleArgs;
}
