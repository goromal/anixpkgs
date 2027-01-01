{ config, lib, ... }:
let
  inherit (lib) mkOption types;
  catalog = import ./catalog.nix;
  script = types.coercedTo (types.either types.path types.package) toString types.str;
in
{
  options.machines.features =
    lib.recursiveUpdate
      (lib.mapAttrs (_: description: {
        enable = mkOption {
          type = types.bool;
          description = "Whether to enable ${description}. Must be selected explicitly by the profile.";
        };
      }) catalog)
      {
        agents.frameworks = mkOption {
          type = types.listOf (
            types.enum [
              "claude"
              "codex"
            ]
          );
          description = "Agent CLIs to install and configure; explicitly use [] for none.";
        };
        orchestrator = {
          jobs = mkOption {
            type = types.listOf (
              types.submodule (
                { config, ... }:
                {
                  options = {
                    name = mkOption {
                      type = types.str;
                      description = "Systemd job name.";
                    };
                    jobShellScript = mkOption {
                      type = script;
                      description = "Script submitted to the orchestrator.";
                    };
                    timerCfg = mkOption {
                      type = types.attrsOf types.anything;
                      description = "Systemd timerConfig; Unit is supplied automatically.";
                    };
                    readWritePaths = mkOption {
                      type = types.listOf types.str;
                      default = [ "/" ];
                      description = "Writable paths for the job unit.";
                    };
                    execStartPre = mkOption {
                      type = types.either script (types.listOf script);
                      default = [ ];
                      description = "Commands run after the blacklist guard and before submitting the job.";
                    };
                    logTags = mkOption {
                      type = types.listOf types.str;
                      default = [ config.name ];
                      description = "Journal tags used by this job's Grafana panels.";
                    };
                  };
                }
              )
            );
            default = [ ];
            description = "Scheduled jobs; inactive when orchestrator.enable is false.";
          };
          extraPackages = mkOption {
            type = types.listOf types.package;
            default = [ ];
            description = "Additional packages on the orchestrator's PATH.";
          };
          blacklistDir = mkOption {
            type = types.str;
            default = "/var/lib/orchestrator/blacklist.d";
            description = "Host-local directory of job-name marker files that block those jobs from running.";
          };
        };
        remoteUnlock = {
          port = mkOption {
            type = types.port;
            default = 2222;
            description = "Initrd SSH port; distinct from stage-2 SSH so clients keep separate host keys.";
          };
          macAddress = mkOption {
            type = types.nullOr types.str;
            default = null;
            description = "Wired interface to configure with DHCP in the initrd; null configures every Ethernet interface.";
          };
          kernelModules = mkOption {
            type = types.listOf types.str;
            default = [ ];
            description = "Extra initrd modules, such as NIC, fan, and thermal drivers the initrd needs.";
          };
          hostKeyPath = mkOption {
            type = types.str;
            default = "/etc/secrets/initrd/ssh_host_ed25519_key";
            description = "Initrd SSH host key, copied into the initrd at bootloader installation.";
          };
          authorizedKeys = mkOption {
            type = types.listOf types.str;
            default = config.users.users.andrew.openssh.authorizedKeys.keys;
            defaultText = lib.literalExpression "config.users.users.andrew.openssh.authorizedKeys.keys";
            description = "Public keys allowed to log in to the initrd as root.";
          };
          https = {
            enable = mkOption {
              type = types.bool;
              default = false;
              description = "Serve the early-boot HTTPS unlock page and API (fde-unlockd) alongside initrd SSH.";
            };
            port = mkOption {
              type = types.port;
              default = 443;
              description = "HTTPS port of the unlock page; port 80 redirects to it.";
            };
            certFile = mkOption {
              type = types.str;
              default = "/etc/secrets/initrd/unlock-https.crt";
              description = "Certificate copied into the initrd; create a local-CA-signed one with fde-unlock-cert.";
            };
            keyFile = mkOption {
              type = types.str;
              default = "/etc/secrets/initrd/unlock-https.key";
              description = "Private key for certFile, copied into the initrd (on the unencrypted ESP).";
            };
            allowedOriginHosts = mkOption {
              type = types.listOf types.str;
              default = [ ];
              description = ''
                Extra host names whose HTTPS pages may call the unlock API from a browser,
                in addition to this machine's and the Nexus hub's names (with and without .local).
                Nexus delivers a passphrase entered at Reboot this way.
              '';
            };
            allowPrivateIpOrigins = mkOption {
              type = types.bool;
              default = true;
              description = "Also allow HTTPS pages served from private, link-local or loopback IP addresses (Nexus reached by IP).";
            };
          };
        };
        nexus = {
          role = mkOption {
            type = types.enum [
              "hub"
              "spoke"
            ];
            default = "spoke";
            description = "A spoke advertises itself over mDNS; a hub also runs the Nexus UI.";
          };
          hubHost = mkOption {
            type = types.str;
            default = "ats.local";
            description = "Hub hostname linked from a spoke's landing page.";
          };
        };
        metrics = {
          role = mkOption {
            type = types.enum [
              "hub"
              "spoke"
            ];
            default = "spoke";
            description = "A spoke forwards UI usage to the hub; the hub stores and charts every host's usage.";
          };
          hubHost = mkOption {
            type = types.str;
            default = "ats.local";
            description = "Hub hostname a spoke forwards UI usage to.";
          };
        };
        folio = {
          role = mkOption {
            type = types.enum [
              "hub"
              "spoke"
            ];
            default = "spoke";
            description = "Database ownership role.";
          };
          hubHost = mkOption {
            type = types.str;
            default = "ats.local";
            description = "Hub hostname used by a spoke.";
          };
          desktop = mkOption {
            type = types.bool;
            default = config.machines.features.desktop.enable;
            description = "Install the Folio desktop shell alongside the backend.";
          };
        };
      };

  # Force every selection even if a backend happens not to use it on this
  # architecture. This also gives CI one complete, typed feature inventory.
  config.assertions = [
    {
      assertion = builtins.deepSeq (lib.mapAttrs (
        name: _: config.machines.features.${name}.enable
      ) catalog) (builtins.deepSeq config.machines.features.agents.frameworks true);
      message = "Every profile must explicitly select all machine capabilities.";
    }
    {
      assertion =
        !config.machines.features.gameStreaming.enable
        || (config.machines.features.desktop.enable && config.machines.base.machineType == "x86_linux");
      message = "Game streaming requires an x86 desktop.";
    }
  ];
}
