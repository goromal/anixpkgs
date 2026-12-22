# App-state registry: each app declares where its durable state lives once,
# and this module generates
#   - anix-state-restore-<name>.service, which runs before the app's units and
#     fills an empty state directory from the cloud backup (or adopts existing
#     data) exactly once, recording a marker in <liveDir>/.anix-state/;
#   - the <name>-backup orchestrator job, which refuses to upload until that
#     marker exists, so a fresh machine cannot overwrite a good backup with an
#     app's empty first-start state;
#   - bitd backup_freshness targets and restore_drill targets.
# See docs/src/machines.md ("App State: Backup and Restore").
{
  config,
  pkgs,
  lib,
  ...
}:
let
  inherit (lib) mkOption types;
  base = config.machines.base;
  # The primary user, who owns the rcrsync directories and rclone config.
  user = "andrew";
  features = config.machines.features;
  inherit (import ./runtime.nix { inherit config pkgs lib; }) machine-rcrsync;
  stateRoot = "/var/lib/anix-state";
  rcloneConf = "${base.homeDir}/.config/rclone/rclone.conf";
  cloudDirByName = name: lib.findFirst (d: d.name == name) null base.cloudDirs;
  enabled = lib.filterAttrs (_: e: e.enable) config.machines.appState;
  # Without its cloud directory an entry can be neither backed up nor restored.
  entries = lib.filterAttrs (_: e: cloudDirByName e.cloudDir != null) enabled;
  unbacked = lib.filterAttrs (_: e: cloudDirByName e.cloudDir == null) enabled;
  sqliteEntries = lib.filterAttrs (_: e: e.sqlite != [ ]) entries;
  restoreUnit = name: "anix-state-restore-${name}";
  target = e: { dir = e.cloudDir; } // lib.optionalAttrs (e.subdir != "") { inherit (e) subdir; };

  registry = pkgs.writeText "anix-state.json" (
    builtins.toJSON {
      home = base.homeDir;
      inherit rcloneConf stateRoot;
      apps = lib.mapAttrs (name: e: {
        inherit (e)
          cloudDir
          subdir
          liveDir
          stagedDir
          owner
          group
          units
          sqlite
          include
          mode
          ;
        inPlace = e.liveDir == e.stagedDir;
        restoreUnit = "${restoreUnit name}.service";
        backupJob = "${e.backupJobName}.service";
      }) entries;
    }
  );

  anix-state = pkgs.writeShellScriptBin "anix-state" ''
    set -uo pipefail
    umask 022
    PATH=${
      lib.makeBinPath [
        pkgs.coreutils
        pkgs.findutils
        pkgs.gnugrep
        pkgs.jq
        pkgs.rsync
        pkgs.sqlite
        pkgs.systemd
        pkgs.util-linux
      ]
    }
    REGISTRY=${registry}
    RCRSYNC=${machine-rcrsync}/bin/rcrsync
    HISTORY=${base.homeDir}/.local/state/rcrsync/history.jsonl
    HOME_DIR=$(jq -r .home "$REGISTRY")
    RCLONE_CONF=$(jq -r .rcloneConf "$REGISTRY")
    STATE_ROOT=$(jq -r .stateRoot "$REGISTRY")

    usage() {
      cat <<EOF
    usage: anix-state status
           anix-state restore NAME --force

    Backed-up app state on this machine (machines.appState).

      status            Show each app's restore marker, restore unit, and last backup.
      restore --force   Stop NAME's units, move its live data aside to
                        <liveDir>.pre-restore-<time>, restore it from the cloud,
                        and start the units again. Needs root.

    Internal (systemd): restore-unit NAME, snapshot NAME, retry
    EOF
    }
    die() { echo "anix-state: $*" >&2; exit 1; }
    apps() { jq -r '.apps | keys[]' "$REGISTRY"; }
    load() {
      NAME=$1
      jq -e --arg n "$NAME" '.apps[$n]' "$REGISTRY" >/dev/null || die "unknown app '$NAME' (known: $(apps | tr '\n' ' '))"
      eval "$(jq -r --arg n "$NAME" '.apps[$n] | @sh "
        CLOUD_DIR=\(.cloudDir) SUBDIR=\(.subdir) LIVE=\(.liveDir) STAGED=\(.stagedDir)
        OWNER=\(.owner) GROUP=\(.group) MODE=\(.mode) IN_PLACE=\(.inPlace)
        RESTORE_UNIT=\(.restoreUnit) BACKUP_JOB=\(.backupJob)
        UNITS=(\(.units)) SQLITE=(\(.sqlite)) INCLUDE=(\(.include))"' "$REGISTRY")"
      MARKER="$LIVE/.anix-state/restored"
      SNAPS="$LIVE/.anix-state/snapshots"
      LABEL="$CLOUD_DIR''${SUBDIR:+/$SUBDIR}"
    }
    as_owner() { runuser -u "$OWNER" -- "$@"; }
    # Paths (relative to LIVE) that make up the backup; "." for everything.
    scope() { if (( ''${#INCLUDE[@]} )); then printf '%s\n' "''${INCLUDE[@]}"; else echo .; fi; }
    # Whether LIVE already holds app data (any regular file in scope).
    has_data() {
      local p
      while read -r p; do
        [[ -e "$LIVE/$p" ]] || continue
        if [[ -n "$(find "$LIVE/$p" -path "$LIVE/./.anix-state" -prune -o -path "$LIVE/.anix-state" -prune -o -type f -print -quit)" ]]; then
          return 0
        fi
      done < <(scope)
      return 1
    }
    write_marker() {
      [[ -d "$LIVE" ]] || install -d -o "$OWNER" -g "$GROUP" "$LIVE"
      mkdir -p "$LIVE/.anix-state"
      jq -n --arg how "$1" --arg src "$LABEL" --arg host "$(uname -n)" \
        '{how: $how, source: $src, host: $host, ts: now | floor}' >"$MARKER"
      chown -R "$OWNER:$GROUP" "$LIVE/.anix-state"
      echo "$NAME: $1 ($LABEL)"
    }
    integrity_ok() { [[ "$(sqlite3 -readonly "$1" 'PRAGMA integrity_check;' 2>&1)" == ok ]]; }

    # Runs as root before the app's units: fill an empty LIVE once.
    restore_unit() {
      load "$1"
      if [[ -f "$MARKER" ]]; then
        echo "$NAME: already initialized: $(cat "$MARKER")"
        return 0
      fi
      if has_data; then
        write_marker adopted
        return 0
      fi
      [[ -f "$RCLONE_CONF" ]] || die "$NAME: no rclone config at $RCLONE_CONF yet; run anix-init. The restore retries once it appears."
      install -d -m 0755 "$STATE_ROOT" || die "cannot create $STATE_ROOT"
      # Global: the EXIT trap runs after this function's locals are gone.
      SCRATCH=$(mktemp -d "$STATE_ROOT/restore-$NAME.XXXXXX") || die "cannot create scratch dir"
      trap 'rm -rf "$SCRATCH"' EXIT
      chown "${user}:dev" "$SCRATCH"
      local args=(--local-dir "$SCRATCH/root")
      if (( ''${#INCLUDE[@]} )); then
        local p
        for p in "''${INCLUDE[@]}"; do printf '+ /%s\n+ /%s/**\n' "$p" "$p"; done >"$SCRATCH/filter"
        printf '+ /.anix-state/snapshots/**\n- **\n' >>"$SCRATCH/filter"
        args+=(--filter-from "$SCRATCH/filter")
      fi
      args+=(restore "$CLOUD_DIR")
      [[ -n "$SUBDIR" ]] && args+=("$SUBDIR")
      runuser -u ${user} -- env HOME="$HOME_DIR" "$RCRSYNC" "''${args[@]}"
      case $? in
        0) ;;
        3)
          write_marker fresh
          return 0
          ;;
        *) die "$NAME: downloading $LABEL failed" ;;
      esac
      local root="$SCRATCH/root" db
      for db in "''${SQLITE[@]}"; do
        if [[ -f "$root/.anix-state/snapshots/$db" ]]; then
          mv -f "$root/.anix-state/snapshots/$db" "$root/$db"
          rm -f "$root/$db-wal" "$root/$db-shm" "$root/$db-journal"
        fi
        if [[ -f "$root/$db" ]]; then
          integrity_ok "$root/$db" || die "$NAME: restored $db failed integrity_check; live data left untouched"
        else
          echo "$NAME: warning: backup has no $db" >&2
        fi
      done
      rm -rf "$root/.anix-state"
      # anix-init or a person may have filled LIVE while this downloaded.
      if has_data; then
        write_marker adopted
        return 0
      fi
      mkdir -p "$LIVE"
      cp -a --no-clobber "$root/." "$LIVE/"
      chown -R "$OWNER:$GROUP" "$LIVE"
      write_marker restored
    }

    # Runs as root before the backup job: refuse until restored or adopted,
    # then write consistent SQLite snapshots and stage relocated state.
    snapshot() {
      load "$1"
      if [[ ! -f "$MARKER" ]]; then
        logger -t "''${BACKUP_JOB%.service}" "Refusing to back up $NAME: its state was never restored or adopted (see anix-state status)"
        die "$NAME: no $MARKER; refusing to overwrite the $LABEL backup"
      fi
      local db tmp
      for db in "''${SQLITE[@]}"; do
        [[ -f "$LIVE/$db" ]] || continue
        as_owner mkdir -p "$(dirname "$SNAPS/$db")" || die "cannot create $SNAPS"
        tmp="$SNAPS/$db.tmp"
        as_owner rm -f "$tmp"
        as_owner sqlite3 "$LIVE/$db" ".backup '$tmp'" || die "$NAME: snapshot of $db failed"
        as_owner sqlite3 "$tmp" 'PRAGMA journal_mode=DELETE;' >/dev/null
        integrity_ok "$tmp" || die "$NAME: snapshot of $db failed integrity_check"
        as_owner mv -f "$tmp" "$SNAPS/$db"
      done
      [[ "$IN_PLACE" == true ]] && return 0
      # Relocated state: mirror it into the rcrsync directory, with each
      # database replaced by its snapshot.
      local filters=(--exclude=/.anix-state)
      for db in "''${SQLITE[@]}"; do
        filters+=("--exclude=/$db" "--exclude=/$db-wal" "--exclude=/$db-shm" "--exclude=/$db-journal")
      done
      if (( ''${#INCLUDE[@]} )); then
        local p
        for p in "''${INCLUDE[@]}"; do filters+=("--include=/$p" "--include=/$p/**"); done
        filters+=("--exclude=*")
      fi
      install -d -o ${user} -g dev "$STAGED"
      rsync -a --delete --chown=${user}:dev "''${filters[@]}" "$LIVE/" "$STAGED/" || die "$NAME: staging into $STAGED failed"
      for db in "''${SQLITE[@]}"; do
        [[ -f "$SNAPS/$db" ]] && install -D -o ${user} -g dev -m 644 "$SNAPS/$db" "$STAGED/$db"
      done
      return 0
    }

    # Path-triggered once rclone.conf exists: start restores that failed
    # (usually for lack of it) and the units they held back.
    retry() {
      local app
      for app in $(apps); do
        load "$app"
        systemctl is-active --quiet "$RESTORE_UNIT" && continue
        echo "retrying $RESTORE_UNIT"
        if systemctl start "$RESTORE_UNIT"; then
          (( ''${#UNITS[@]} )) && systemctl start --no-block "''${UNITS[@]}"
        fi
      done
      return 0
    }

    last_backup() {
      [[ -r "$HISTORY" ]] || { echo "-"; return; }
      jq -rRn --arg d "$CLOUD_DIR" --arg s "$SUBDIR" '
        [inputs | (fromjson? // empty)
         | select(.dir == $d and (.subdir // "") == $s and .ok == true
                  and (.op == "override" or .op == "mirror" or .op == "sync"))
         | .ts] | max // empty | todate' "$HISTORY" 2>/dev/null || true
    }
    status() {
      local app how
      printf '%-14s %-10s %-22s %-10s %s\n' APP STATE SINCE RESTORE LAST-BACKUP
      for app in $(apps); do
        load "$app"
        if [[ -r "$MARKER" ]]; then
          how=$(jq -r '"\(.how) \(.ts | todate)"' "$MARKER" 2>/dev/null || echo "unreadable -")
        elif [[ -x "$LIVE" ]]; then
          how="pending -"
        else
          # e.g. /var/lib/vikunja is 0700: only root can see the marker.
          how="no-access (sudo)"
        fi
        printf '%-14s %-10s %-22s %-10s %s\n' "$NAME" "''${how% *}" "''${how#* }" \
          "$(systemctl is-active "$RESTORE_UNIT")" "$(last_backup | grep . || echo never)"
      done
    }

    force_restore() {
      load "$1"
      [[ "''${2:-}" == --force ]] || die "restoring replaces $LIVE; rerun with --force"
      [[ $EUID -eq 0 ]] || die "needs root (sudo anix-state restore $NAME --force)"
      (( ''${#UNITS[@]} )) && systemctl stop "''${UNITS[@]}"
      systemctl stop "$RESTORE_UNIT"
      if [[ -e "$LIVE" ]]; then
        local aside mode
        aside="$LIVE.pre-restore-$(date +%Y%m%d-%H%M%S)"
        mode=$(stat -c %a "$LIVE")
        mv "$LIVE" "$aside" || die "cannot move $LIVE aside"
        install -d -o "$OWNER" -g "$GROUP" -m "$mode" "$LIVE"
        echo "previous data moved to $aside"
      fi
      systemctl start "$RESTORE_UNIT" || die "restore failed; see journalctl -u $RESTORE_UNIT"
      (( ''${#UNITS[@]} )) && systemctl start "''${UNITS[@]}"
      status
    }

    case "''${1:-}" in
      status) status ;;
      restore) shift; [[ $# -ge 1 ]] || { usage; exit 1; }; force_restore "$@" ;;
      restore-unit) restore_unit "$2" ;;
      snapshot) snapshot "$2" ;;
      retry) retry ;;
      -h|--help) usage ;;
      *) usage; exit 1 ;;
    esac
  '';
in
{
  options.machines.appState = mkOption {
    default = { };
    description = ''
      Durable app state that is backed up to an rcrsync cloud directory and
      restored from it on a fresh machine. Feature modules declare the entries
      for the apps they enable.
    '';
    type = types.attrsOf (
      types.submodule (
        { name, config, ... }:
        let
          dir = cloudDirByName config.cloudDir;
          stagedDir =
            if dir == null then
              ""
            else
              "${base.homeDir}/${dir.dirname}${lib.optionalString (config.subdir != "") "/${config.subdir}"}";
        in
        {
          options = {
            enable = mkOption {
              type = types.bool;
              default = true;
            };
            cloudDir = mkOption {
              type = types.str;
              default = "data";
              description = "rcrsync cloud directory (a machines.base.cloudDirs name).";
            };
            subdir = mkOption {
              type = types.str;
              default = name;
              description = "Subdirectory of cloudDir; empty for the whole directory.";
            };
            stagedDir = mkOption {
              type = types.str;
              readOnly = true;
              default = stagedDir;
              description = "Local rcrsync path that is uploaded.";
            };
            liveDir = mkOption {
              type = types.str;
              default = stagedDir;
              description = ''
                Where the app reads and writes its state. When it differs from
                stagedDir (e.g. /var/lib/<app>), the backup job stages a copy.
              '';
            };
            owner = mkOption {
              type = types.str;
              default = user;
            };
            group = mkOption {
              type = types.str;
              default = "dev";
            };
            units = mkOption {
              type = types.listOf types.str;
              default = [ ];
              description = "systemd units that must not start before the state is restored.";
            };
            sqlite = mkOption {
              type = types.listOf types.str;
              default = [ ];
              description = ''
                SQLite databases (relative to liveDir). Backups upload a
                consistent snapshot of each; restores and restore_drill check
                integrity.
              '';
            };
            include = mkOption {
              type = types.listOf types.str;
              default = [ ];
              description = "Relocated state only: top-level paths under liveDir to back up; empty for everything.";
            };
            mode = mkOption {
              type = types.enum [
                "override"
                "mirror"
              ];
              default = "override";
              description = "rcrsync upload command: override keeps cloud files deleted locally, mirror deletes them.";
            };
            schedule = mkOption {
              type = types.attrsOf types.anything;
              default = {
                OnCalendar = [ "*-*-* 00:00:00" ];
                Persistent = false;
              };
              description = "timerConfig of the backup job.";
            };
            backupJobName = mkOption {
              type = types.str;
              default = "${name}-backup";
            };
            postBackup = mkOption {
              type = types.lines;
              default = "";
              description = "Shell run by the backup job after a successful upload.";
            };
          };
        }
      )
    );
  };

  config = lib.mkMerge [
    {
      warnings = lib.mapAttrsToList (
        name: e:
        "machines.appState.${name} is neither backed up nor restored: cloud directory '${e.cloudDir}' is not in machines.base.cloudDirs."
      ) unbacked;
    }
    (lib.mkIf (entries != { }) {
      environment.systemPackages = [ anix-state ];

      systemd.tmpfiles.rules = [ "d ${stateRoot} 0755 root root -" ];

      systemd.services =
        lib.mapAttrs' (
          name: e:
          lib.nameValuePair (restoreUnit name) {
            description = "Restore ${name} state from the cloud on first start";
            wantedBy = [ "multi-user.target" ];
            requiredBy = e.units;
            before = e.units;
            wants = [ "network-online.target" ];
            after = [
              "network-online.target"
              "systemd-tmpfiles-setup.service"
            ];
            unitConfig.RequiresMountsFor = [
              e.liveDir
              stateRoot
            ];
            # Rerunning would only find the marker; restarting it would restart
            # the app units that require it on every deploy.
            restartIfChanged = false;
            serviceConfig = {
              Type = "oneshot";
              RemainAfterExit = true;
              ExecStart = "${anix-state}/bin/anix-state restore-unit ${name}";
              TimeoutStartSec = "6h";
            };
          }
        ) entries
        // {
          anix-state-retry = {
            description = "Retry app-state restores once the rclone config exists";
            serviceConfig = {
              Type = "oneshot";
              # Stay active so the path unit does not retrigger.
              RemainAfterExit = true;
              ExecStart = "${anix-state}/bin/anix-state retry";
            };
          };
        };

      systemd.paths.anix-state-retry = {
        description = "Watch for the rclone config needed by app-state restores";
        wantedBy = [ "multi-user.target" ];
        pathConfig.PathExists = rcloneConf;
      };

      machines.features.orchestrator.jobs = lib.mapAttrsToList (name: e: {
        name = e.backupJobName;
        execStartPre = "${anix-state}/bin/anix-state snapshot ${name}";
        jobShellScript = pkgs.writeShellScript e.backupJobName ''
          rcrsync ${e.mode} ${e.cloudDir} ${e.subdir} || { logger -t ${e.backupJobName} "${name} backup UNSUCCESSFUL"; >&2 echo "backup error!"; exit 1; }
          logger -t ${e.backupJobName} "${name} backup successful!"
          ${e.postBackup}
        '';
        timerCfg = e.schedule;
      }) entries;

      services.bitd = lib.mkIf features.orchestrator.enable {
        checks = [ "backup_freshness" ] ++ lib.optional (sqliteEntries != { }) "restore_drill";
        plugins.backup_freshness.settings.targets = lib.mapAttrsToList (_: target) entries;
        plugins.restore_drill.settings = {
          rcrsync = "${machine-rcrsync}/bin/rcrsync";
          targets = lib.mapAttrsToList (_: e: target e // { inherit (e) sqlite; }) sqliteEntries;
        };
      };
    })
  ];
}
