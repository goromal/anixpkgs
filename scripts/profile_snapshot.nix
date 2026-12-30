# Evaluate externally visible profile behavior without building the system.
{
  configuration ? null,
  evaluated ? null,
}:
let
  system = if evaluated != null then evaluated else import <nixpkgs/nixos> { inherit configuration; };
  inherit (system) config pkgs;
  inherit (pkgs) lib;
  services = [
    "agent_ui"
    "anix-upgrade-ui"
    "assistant_ui"
    "authui"
    "brom"
    "budget_ui"
    "comfyui"
    "disciple"
    "folio-backend"
    "homeVpnNode"
    "intake_ui"
    "la-quiz-web"
    "launchpad"
    "mailNode"
    "mail_ui"
    "metricsNode"
    "navidrome-ats"
    "nginx"
    "notes-wiki"
    "ollama"
    "orchestrator_ui"
    "orchestratord"
    "plexNode"
    "rankserver"
    "stampserver"
    "sunset"
    "sunshine"
    "tacticald"
    "tasks_ui"
    "tester"
    "vdlserver"
    "vikunja-ats"
    "z-pages"
  ];
in
{
  failedAssertions = map (a: a.message) (lib.filter (a: !a.assertion) config.assertions);
  features = lib.mapAttrs (name: _: config.machines.features.${name}.enable) (
    import ../pkgs/nixos/features/catalog.nix
  );
  frameworks = config.machines.features.agents.frameworks;
  enabledServices = lib.filter (name: config.services.${name}.enable) services;
  units = builtins.attrNames (lib.filterAttrs (_: unit: unit.enable) config.systemd.services);
  timers = builtins.attrNames config.systemd.timers;
  tcpPorts = config.networking.firewall.allowedTCPPorts;
  routes = lib.mapAttrs (
    _: host: builtins.attrNames host.locations
  ) config.services.nginx.virtualHosts;
  webServices = map (s: { inherit (s) name path port; }) config.machines.base.webServices;
  jobs = map (job: job.name) config.machines.features.orchestrator.jobs;
  # Force scripts as well as names so derivation/path coercion is checked.
  jobScripts = map (job: {
    inherit (job) jobShellScript execStartPre;
  }) config.machines.features.orchestrator.jobs;
  jobPanels = map (panel: panel.title) (
    lib.filter (panel: panel.group == "Job Logs") config.services.metricsNode.panels
  );
  tmpfiles = config.systemd.tmpfiles.rules;
  determinateConfig = config.environment.etc."determinate/config.json".text;
  cuda = config.machines.cudaNode.enable;
  folioHub = config.services.folio-backend.isHub;
  folioDesktop = config.services.folio-backend.desktop;
  claudePlugins = config.machines.claude.plugins;
  appState = lib.mapAttrs (_: e: {
    inherit (e)
      subdir
      liveDir
      units
      backupJobName
      ;
  }) config.machines.appState;
  restoreRequiredBy = lib.mapAttrs (_: unit: unit.requiredBy) (
    lib.filterAttrs (name: _: lib.hasPrefix "anix-state-restore-" name) config.systemd.services
  );
  bitdChecks = config.services.bitd.checks;
  syncChecks = lib.mapAttrs (_: p: { inherit (p.settings) remote local rcrsync_args; }) (
    lib.filterAttrs (name: _: lib.hasPrefix "sync_" name) config.services.bitd.plugins
  );
  homeCoverage = config.services.bitd.plugins.home_coverage.settings or { };
  freshnessTargets = config.services.bitd.plugins.backup_freshness.settings.targets or [ ];
  drillTargets = config.services.bitd.plugins.restore_drill.settings.targets or [ ];
}
