{
  pkgs,
  config,
  lib,
  ...
}:
with (import ../dependencies.nix).forSystem pkgs.stdenv.hostPlatform.system;
let
  cfg = config.mods.codex;
  agentLib = import ./agent-lib.nix { inherit pkgs lib; };
  codexPkg = anixpkgs.flakeInputs.llm-agents.packages.${pkgs.system}.codex;

  mcpServersAttr = builtins.listToAttrs (
    map (s: {
      name = s.name;
      value = {
        command = s.command;
        args = s.args;
        env =
          s.env
          // s.secretsEnv
          // lib.optionalAttrs (s.secretsEnvVar != null) {
            ${s.secretsEnvVar} = s.secretsPath;
          };
      }
      // lib.optionalAttrs (s.startupTimeoutSec != null) {
        startup_timeout_sec = s.startupTimeoutSec;
      };
    }) cfg.mcpServers
  );

  codexSettings = {
    model = cfg.model;
    model_provider = cfg.modelProvider;
    approval_policy = cfg.approvalPolicy;
    sandbox_mode = cfg.sandboxMode;
    mcp_servers = mcpServersAttr;
  }
  // cfg.extraSettings;

  codexSetup = pkgs.writeShellScriptBin "codex-setup" ''
    set -e
    if ! command -v codex &> /dev/null; then
      echo "Error: codex not found in PATH" >&2
      exit 1
    fi
    echo "Installing Codex plugins..."
    ${lib.concatMapStringsSep "\n    " (
      marketplace: "codex plugin marketplace add ${lib.escapeShellArg marketplace}"
    ) cfg.marketplaces}
    ${lib.concatMapStringsSep "\n    " (
      plugin: "codex plugin add ${lib.escapeShellArg plugin}"
    ) cfg.plugins}
    echo "Done! Verify installed plugins with 'codex plugin list'"
    echo "codex config is managed declaratively via ~/.codex/config.toml"
    if [ -t 0 ]; then
      read -p "Run 'codex login' now? (y|n) " -n 1 -r
      echo
      if [[ $REPLY =~ ^[Yy]$ ]]; then
        codex login || true
      fi
    else
      echo "Non-interactive session; skipping codex login."
    fi
  '';

  codexUpdate = pkgs.writeShellScriptBin "codex-update" ''
    echo "codex is pinned via nix (llm-agents.nix). Version: $(codex --version 2>/dev/null || echo unknown)"
    echo "Updating Codex marketplaces..."
    codex plugin marketplace upgrade
    echo "Updating Codex plugins..."
    ${lib.concatMapStringsSep "\n    " (
      plugin: "codex plugin add ${lib.escapeShellArg plugin}"
    ) cfg.plugins}
    echo "Done! Restart Codex for updates to take effect."
  '';

  skillTargets = lib.concatMap (
    skill:
    map (root: "${config.home.homeDirectory}/${root}/${skill.name}") [
      ".agents/skills"
      ".codex/skills"
    ]
  ) cfg.skills;
in
{
  imports = [ ./upgrade-hooks.nix ];

  options.mods.codex = {
    marketplaces = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "List of Codex plugin marketplaces to install";
    };
    plugins = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "List of Codex plugins to install";
    };
    model = lib.mkOption {
      type = lib.types.str;
      default = "gpt-6-astra";
    };
    modelProvider = lib.mkOption {
      type = lib.types.str;
      default = "openai";
    };
    approvalPolicy = lib.mkOption {
      type = lib.types.str;
      default = "on-request";
    };
    sandboxMode = lib.mkOption {
      type = lib.types.str;
      default = "danger-full-access";
    };
    extraSettings = lib.mkOption {
      type = lib.types.attrs;
      default = { };
    };
    skills = lib.mkOption {
      type = lib.types.listOf (
        lib.types.submodule {
          options = {
            name = lib.mkOption {
              type = lib.types.str;
              description = "Skill directory name under the Codex skill roots";
            };
            file = lib.mkOption {
              type = lib.types.path;
              description = "Path to the SKILL.md file for this skill";
            };
          };
        }
      );
      default = [ ];
      description = "List of Codex skill directories to link into ~/.agents/skills and ~/.codex/skills";
    };
    privateSkills = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "Skill names linked out of the store from privateSkillsDir into ~/.agents/skills and ~/.codex/skills";
    };
    privateSkillsDir = lib.mkOption {
      type = lib.types.str;
      default = "";
      description = "Directory holding private skill folders";
    };
    mcpServers = lib.mkOption {
      type = lib.types.listOf agentLib.mcpServerType;
      default = [ ];
    };
    graphical = lib.mkOption {
      type = lib.types.bool;
      default = false;
    };
  };

  config = {
    home.packages = [
      codexPkg
      codexSetup
      codexUpdate
    ];

    home.activation.migrateCodexSkillLinks = lib.hm.dag.entryBefore [ "linkGeneration" ] (
      lib.concatMapStringsSep "\n" (target: ''
        target=${lib.escapeShellArg target}
        if [ -d "$target" ] && [ ! -L "$target" ] && [ -L "$target/SKILL.md" ]; then
          entry_count="$(${pkgs.findutils}/bin/find "$target" -mindepth 1 -maxdepth 1 | ${pkgs.coreutils}/bin/wc -l)"
          if [ "$entry_count" -eq 1 ]; then
            ${pkgs.coreutils}/bin/rm "$target/SKILL.md"
            ${pkgs.coreutils}/bin/rmdir "$target"
          fi
        fi
      '') skillTargets
    );

    home.file =
      builtins.listToAttrs (
        lib.concatMap (skill: [
          {
            name = ".agents/skills/${skill.name}";
            value = {
              source = builtins.dirOf skill.file;
              force = true;
            };
          }
          {
            name = ".codex/skills/${skill.name}";
            value = {
              source = builtins.dirOf skill.file;
              force = true;
            };
          }
        ]) cfg.skills
      )
      // builtins.listToAttrs (
        lib.concatMap (
          skill:
          map
            (root: {
              name = "${root}/${skill}";
              value = {
                source = config.lib.file.mkOutOfStoreSymlink "${cfg.privateSkillsDir}/${skill}";
                force = true;
              };
            })
            [
              ".agents/skills"
              ".codex/skills"
            ]
        ) cfg.privateSkills
      );

    # NOTE: the Codex VSCode extension (openai.chatgpt) is intentionally deferred.
    # It is a platform-specific bundle shipping native ELF binaries that require
    # autoPatchelf; tabled for a later pass. The `graphical` option is retained
    # for when it lands. See docs/superpowers/plans notes.

    systemd.user.services.codex-settings-update = agentLib.mkAgentSettingsService {
      name = "codex";
      description = "Update Codex config.toml with NixOS configuration";
      targetFile = "$HOME/.codex/config.toml";
      format = "toml";
      settings = codexSettings;
    };
    # The unit above only runs when the user manager starts (a login), so a
    # headless machine never picked up a changed setting (e.g. the model) on
    # deploy. Also merge during home-manager activation, which every deploy runs.
    home.activation.codexSettingsUpdate = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      run ${lib.concatStringsSep " " (lib.toList config.systemd.user.services.codex-settings-update.Service.ExecStart)}
    '';

    mods.upgradeHooks = [
      {
        name = "codex-setup";
        watch = [ codexSetup ];
        command = "${codexSetup}/bin/codex-setup";
        description = "Re-run codex-setup when its script content changes";
      }
    ];
  };
}
