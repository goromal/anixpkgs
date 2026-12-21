{
  config,
  pkgs,
  lib,
  ...
}:
with import ../dependencies.nix;
{
  imports = [ ../pc-base.nix ];

  config = {
    machines.base = {
      machineType = "x86_linux";
      cloudDirs = [
        {
          name = "configs";
          cloudname = "dropbox:configs";
          dirname = "configs";
        }
        {
          name = "secrets";
          cloudname = "dropbox:secrets";
          dirname = "secrets";
        }
        {
          name = "games";
          cloudname = "dropbox:games";
          dirname = "games";
        }
        {
          name = "data";
          cloudname = "box:data";
          dirname = "data";
        }
        {
          name = "wiki";
          cloudname = "box:notes-wiki";
          dirname = "notes-wiki";
          excludes = [ "/public_html/data/cache/**" ];
        }
        {
          name = "documents";
          cloudname = "drive:Documents";
          dirname = "Documents";
        }
      ];
    };
    # The scheduled backups below report success to systemd however the
    # transfer ends; these checks surface a stalled backup or a full remote.
    services.bitd.checks = [
      "backup_freshness"
      "cloud_quota"
    ];
    services.bitd.plugins = {
      backup_freshness.settings.targets = [
        { dir = "configs"; }
        { dir = "wiki"; }
      ]
      ++
        map
          (subdir: {
            dir = "data";
            inherit subdir;
          })
          [
            "tacticald"
            "vikunja"
            "navidrome"
            "la-quiz-web"
            "tester"
            "disciple"
            "gmail"
            "folio"
          ];
      cloud_quota.settings.files =
        map (remote: "${config.machines.base.homeDir}/.local/state/rcrsync/about-${remote}.json")
          [
            "box"
            "dropbox"
          ];
    };
    machines.features = {
      desktop.enable = false;
      quickshellDesktop.enable = false;
      development.enable = true;
      recreation.enable = false;
      headsetAudio.enable = false;
      externalDrives.enable = true;
      homeVpn.enable = false;
      agentUi.enable = true;
      upgradeUi.enable = true;
      rcrsyncUi.enable = true;
      nexus.enable = true;
      fileServers.enable = true;
      metrics.enable = true;
      notesWiki.enable = true;
      orchestrator.enable = true;
      auth.enable = true;
      budget.enable = true;
      assistant.enable = true;
      languageQuiz.enable = true;
      music.enable = true;
      tester.enable = true;
      disciple.enable = true;
      tasks.enable = true;
      videoDownload.enable = true;
      brom.enable = false;
      intake.enable = true;
      mail.enable = true;
      plex.enable = true;
      vikunja.enable = true;
      gameStreaming.enable = false;
      drone.enable = false;
      gpu.enable = false;
      notebooks.enable = false;
      imageGeneration.enable = false;
      aiArt.enable = false;
      localLlm.enable = false;
      folio.enable = true;
      tactical.enable = true;
      agents.frameworks = [
        "claude"
        "codex"
      ];
      folio.role = "hub";
      metrics.role = "hub";
      orchestrator.jobs = [
        {
          name = "ats-triaging";
          jobShellScript = pkgs.writeShellScript "ats-triaging" ''
            authm refresh --headless || { >&2 logger -t authm "authm refresh error!"; exit 1; }
            rcrsync sync configs || { >&2 logger -t authm "configs sync error!"; exit 1; }
            goromail --wiki-user "$(cat $HOME/secrets/wiki/u.txt)" --wiki-pass "$(sread $HOME/secrets/wiki/p.txt.tyz)" --wiki-url http://${config.networking.hostName}.local --headless annotate-triage-pages ${anixpkgs.redirects.suppress_all}
            if [[ ! -z "$(cat $HOME/goromail/annotate.log)" ]]; then
              logger -t ats-triaging "Triaged notion pages"
            fi
          '';
          timerCfg = {
            OnCalendar = [ "*-*-* 00:00:00" ];
            Persistent = true;
          };
        }
        {
          name = "ats-mailman";
          execStartPre = pkgs.writeShellScript "ats-mailman-fix-perms" ''
            for f in /var/mail/goromail/new/*; do
              [ -e "$f" ] || exit 0
              chmod 660 "$f"
            done
          '';
          jobShellScript = pkgs.writeShellScript "ats-mailman" ''
            if [ -z "$( ls -A '/var/mail/goromail/new' )" ]; then
              exit
            fi
            DIAG_LOG="$HOME/goromail/mailman-diag.log"
            mkdir -p "$HOME/goromail"
            authm refresh --headless >> "$DIAG_LOG" 2>&1 || { logger -t ats-mailman "authm refresh error!"; exit 1; }
            rcrsync sync configs >> "$DIAG_LOG" 2>&1 || { logger -t ats-mailman "configs sync error!"; exit 1; }
            goromail --wiki-user "$(cat $HOME/secrets/wiki/u.txt)" --wiki-pass "$(sread $HOME/secrets/wiki/p.txt.tyz)" --wiki-url http://${config.networking.hostName}.local --headless postfix >> "$DIAG_LOG" 2>&1
            if [[ ! -z "$(cat $HOME/goromail/postfix.log)" ]]; then
              logger -t ats-mailman "Processed mail"
              if grep -qi "notion" $HOME/goromail/postfix.log; then
                goromail --wiki-user "$(cat $HOME/secrets/wiki/u.txt)" --wiki-pass "$(sread $HOME/secrets/wiki/p.txt.tyz)" --wiki-url http://${config.networking.hostName}.local --headless annotate-triage-pages >> "$DIAG_LOG" 2>&1
              fi
            fi
          '';
          timerCfg = {
            OnBootSec = "5m";
            OnUnitActiveSec = "60m";
          };
        }
        {
          name = "ats-workout-planner";
          jobShellScript = pkgs.writeShellScript "ats-workout-planner" ''
            authm refresh --headless || { logger -t authm "Authm refresh UNSUCCESSFUL"; >&2 echo "authm refresh error!"; exit 1; }
            rcrsync sync configs || { logger -t authm "Configs sync UNSUCCESSFUL"; >&2 echo "configs sync error!"; exit 1; }
            workout-planner --enable-logging generate
            logger -t ats-workout-planner "💪 Daily workout plan generated and published"
          '';
          timerCfg = {
            OnCalendar = [ "*-*-* 05:30:00" ];
            Persistent = true;
          };
        }
        {
          name = "ats-disciple-report";
          jobShellScript = pkgs.writeShellScript "ats-disciple-report" ''
            disciple-report --db-path $HOME/data/disciple/disciple.db || { >&2 logger -t ats-disciple-report "disciple report error!"; exit 1; }
            logger -t ats-disciple-report "🕮 Disciple study result reported to tactical server"
          '';
          timerCfg = {
            OnCalendar = [ "*-*-* 05:00:00" ];
            Persistent = true;
          };
        }
        {
          name = "ats-learning-report";
          jobShellScript = pkgs.writeShellScript "ats-learning-report" ''
            PATH=${pkgs.git}/bin:${pkgs.openssh}/bin:$PATH
            rc=0
            tester-report --db-path $HOME/data/tester/tester.db || { >&2 logger -t ats-learning-report "tester report error!"; rc=1; }
            # Recheck a week so reading on a spoke can be credited after its DB
            # returns to the hub. Tactical keeps the highest result per day.
            for offset in 1 2 3 4 5 6 7; do
              folio_day=$(date -d "$offset days ago" +%F)
              if folio_credit=$(${anixpkgs.folio-backend}/bin/folio-reading-report --db-path /var/lib/folio/folio.db --report-date "$folio_day"); then
                if [ "$folio_credit" = partial ]; then
                  IFS=- read -r fy fm fd <<< "$folio_day"
                  ${anixpkgs.aapis-grpcurl}/bin/aapis-grpcurl -plaintext -d "{\"result\": {\"year\": $((10#$fy)), \"month\": $((10#$fm)), \"day\": $((10#$fd)), \"survey_name\": \"Well-Roundedness\", \"results\": [{\"question_name\": \"Lifelong learning\", \"result\": \"SURVEY_QUESTION_RESULT_TYPE_PARTIAL_CREDIT\"}]}}" \
                    localhost:60060 aapis.tactical.v1.TacticalService/SubmitSurveyResult \
                    || { >&2 logger -t ats-learning-report "folio credit submit error for $folio_day!"; rc=1; }
                fi
              else
                >&2 logger -t ats-learning-report "folio report error for $folio_day!"
                rc=1
              fi
            done
            sb=$HOME/sources/second-brain
            day=$(date -d yesterday +%F)
            if git -C $sb fetch -q origin main \
              && credit=$(git -C $sb show origin/main:tools/sb | ${pkgs.python3}/bin/python3 - --root $sb credit $day --ref origin/main); then
              echo "second-brain learning credit for $day: $credit"
              case $credit in
                full) result=SURVEY_QUESTION_RESULT_TYPE_FULL_CREDIT ;;
                partial) result=SURVEY_QUESTION_RESULT_TYPE_PARTIAL_CREDIT ;;
                *) result= ;;
              esac
              if [ -n "$result" ]; then
                IFS=- read -r y m d <<< "$day"
                ${anixpkgs.aapis-grpcurl}/bin/aapis-grpcurl -plaintext -d "{\"result\": {\"year\": $((10#$y)), \"month\": $((10#$m)), \"day\": $((10#$d)), \"survey_name\": \"Well-Roundedness\", \"results\": [{\"question_name\": \"Lifelong learning\", \"result\": \"$result\"}]}}" \
                  localhost:60060 aapis.tactical.v1.TacticalService/SubmitSurveyResult \
                  || { >&2 logger -t ats-learning-report "second-brain credit submit error!"; rc=1; }
              fi
            else
              >&2 logger -t ats-learning-report "could not read second-brain learning credit!"
              rc=1
            fi
            [ $rc -eq 0 ] && logger -t ats-learning-report "🎓 Learning activity reported to tactical server"
            exit $rc
          '';
          timerCfg = {
            OnCalendar = [ "*-*-* 05:00:00" ];
            Persistent = true;
          };
        }
        {
          name = "ats-oura-sleep-report";
          jobShellScript = pkgs.writeShellScript "ats-oura-sleep-report" ''
            oura_sleep_report report || { >&2 logger -t ats-oura-sleep-report "oura sleep report error!"; exit 1; }
            logger -t ats-oura-sleep-report "😴 Oura sleep result reported to tactical server"
          '';
          timerCfg = {
            OnCalendar = [
              "*-*-* 10:00:00"
              "*-*-* 20:00:00"
            ];
            Persistent = true;
          };
        }
        {
          name = "ats-task-migrator";
          # This job's `logger -t` tag does not match its name; without the
          # override the derived log panel would query a tag nothing emits.
          logTags = [ "ats-grader" ];
          jobShellScript = pkgs.writeShellScript "ats-task-migrator" ''
            authm refresh --headless || { logger -t authm "Authm refresh UNSUCCESSFUL"; >&2 echo "authm refresh error!"; exit 1; }
            tmpdir=$(mktemp -d)
            echo "🧹 Daily Task Cleaning 🧹" > $tmpdir/out.txt
            echo "" >> $tmpdir/out.txt
            current_year=$(date +"%Y")
            task-tools clean --start-date "''${current_year}-01-01" >> $tmpdir/out.txt
            logger -t ats-grader "$(cat $tmpdir/out.txt)"
            rm -r $tmpdir
          '';
          timerCfg = {
            OnCalendar = [ "*-*-* 06:00:00" ];
            Persistent = true;
          };
        }
        {
          name = "ats-prov-tasker";
          jobShellScript = pkgs.writeShellScript "ats-prov-tasker" ''
            authm refresh --headless || { logger -t authm "Authm refresh UNSUCCESSFUL"; >&2 echo "authm refresh error!"; exit 1; }
            providence-tasker --wiki-url http://${config.networking.hostName}.local 7 ${anixpkgs.redirects.suppress_all}
            logger -t ats-prov-tasker "📖 Happy Sunday! Providence-tasker has deployed for the coming week ✅"
          '';
          timerCfg = {
            OnCalendar = [ "Sun *-*-* 08:00:00" ];
            Persistent = false;
          };
        }
        {
          name = "ats-wiki-backup";
          jobShellScript = pkgs.writeShellScript "ats-wiki-backup" ''
            rcrsync override wiki || { logger -t authm "Backup UNSUCCESSFUL"; >&2 echo "backup error!"; exit 1; }
            logger -t ats-wiki-backup "Backup successful!"
            if rclone --config ${config.machines.base.homeDir}/.config/rclone/rclone.conf lsf --dirs-only box:data | ${pkgs.gnugrep}/bin/grep -qx "notes-wiki/"; then
              logger -t ats-wiki-backup "WARNING: stale wiki copy reappeared at box:data/notes-wiki"
              >&2 echo "stale wiki copy in box:data!"; exit 1
            fi
          '';
          timerCfg = {
            OnCalendar = [ "*-*-* 00:00:00" ];
            Persistent = false;
          };
        }
        {
          name = "ats-tactical-backup";
          jobShellScript = pkgs.writeShellScript "ats-tactical-backup" ''
            rcrsync override data tacticald || { logger -t authm "Tacticald Backup UNSUCCESSFUL"; >&2 echo "backup error!"; exit 1; }
            logger -t ats-tactical-backup "Backup successful!"
          '';
          timerCfg = {
            OnCalendar = [ "*-*-* 00:00:00" ];
            Persistent = false;
          };
        }
        {
          name = "ats-vikunja-backup";
          # Snapshot as root before submitting the upload. NixOS re-applies the
          # vikunja user's homeMode (700) to its data dir on every activation, so
          # andrew cannot read it; and a plain cp of the WAL-mode database misses
          # every change since the last checkpoint. sqlite's .backup runs as
          # vikunja so any -wal/-shm files it touches stay vikunja-owned.
          execStartPre = pkgs.writeShellScript "ats-vikunja-snapshot" (
            let
              vikunjaDir = config.services.vikunja-ats.dataDir;
              asVikunja = "${pkgs.util-linux}/bin/runuser -u vikunja --";
              sqlite = "${pkgs.sqlite}/bin/sqlite3";
            in
            ''
              set -euo pipefail
              snap=${vikunjaDir}/backup/vikunja.db
              ${asVikunja} ${pkgs.coreutils}/bin/mkdir -p ${vikunjaDir}/backup
              ${asVikunja} ${pkgs.coreutils}/bin/rm -f "$snap"
              ${asVikunja} ${sqlite} ${vikunjaDir}/vikunja.db ".backup '$snap'"
              # Self-contained copy: no -wal/-shm sidecars to carry along.
              ${asVikunja} ${sqlite} "$snap" "PRAGMA journal_mode=DELETE;" >/dev/null
              [[ "$(${asVikunja} ${sqlite} "$snap" "PRAGMA integrity_check;")" == ok ]]
              ${pkgs.coreutils}/bin/install -D -o andrew -g dev -m 644 "$snap" ${config.machines.base.homeDir}/data/vikunja/vikunja.db
            ''
          );
          jobShellScript = pkgs.writeShellScript "ats-vikunja-backup" ''
            rcrsync override data vikunja || { logger -t ats-vikunja-backup "Vikunja Backup UNSUCCESSFUL"; >&2 echo "backup error!"; exit 1; }
            logger -t ats-vikunja-backup "Backup successful!"
          '';
          timerCfg = {
            OnCalendar = [ "*-*-* 00:00:00" ];
            Persistent = false;
          };
        }
        {
          name = "ats-navidrome-backup";
          jobShellScript = pkgs.writeShellScript "ats-navidrome-backup" ''
            rcrsync override data navidrome || { logger -t ats-navidrome-backup "Navidrome Backup UNSUCCESSFUL"; >&2 echo "backup error!"; exit 1; }
            logger -t ats-navidrome-backup "Navidrome backup successful!"
          '';
          timerCfg = {
            OnCalendar = [ "*-*-* 00:00:00" ];
            Persistent = false;
          };
        }
        {
          name = "ats-la-quiz-backup";
          jobShellScript = pkgs.writeShellScript "ats-la-quiz-backup" ''
            rcrsync override data la-quiz-web || { logger -t authm "LA Quiz Backup UNSUCCESSFUL"; >&2 echo "backup error!"; exit 1; }
            logger -t ats-la-quiz-backup "LA Quiz backup successful!"
          '';
          timerCfg = {
            OnCalendar = [ "*-*-* 00:00:00" ];
            Persistent = false;
          };
        }
        {
          name = "ats-tester-backup";
          jobShellScript = pkgs.writeShellScript "ats-tester-backup" ''
            rcrsync override data tester || { logger -t ats-tester-backup "Tester Backup UNSUCCESSFUL"; >&2 echo "backup error!"; exit 1; }
            logger -t ats-tester-backup "Tester backup successful!"
          '';
          timerCfg = {
            OnCalendar = [ "*-*-* 00:00:00" ];
            Persistent = false;
          };
        }
        {
          name = "ats-disciple-backup";
          jobShellScript = pkgs.writeShellScript "ats-disciple-backup" ''
            rcrsync override data disciple || { logger -t ats-disciple-backup "Disciple Backup UNSUCCESSFUL"; >&2 echo "backup error!"; exit 1; }
            logger -t ats-disciple-backup "Disciple backup successful!"
          '';
          timerCfg = {
            OnCalendar = [ "*-*-* 00:00:00" ];
            Persistent = false;
          };
        }
        {
          name = "ats-gmail-archive-backup";
          jobShellScript = pkgs.writeShellScript "ats-gmail-archive-backup" ''
            mkdir -p $HOME/data/gmail
            rcrsync mirror data gmail || { logger -t ats-gmail-archive-backup "GMail archive backup UNSUCCESSFUL"; >&2 echo "backup error!"; exit 1; }
            logger -t ats-gmail-archive-backup "GMail archive backup successful!"
          '';
          timerCfg = {
            OnCalendar = [ "*-*-* 00:00:00" ];
            Persistent = false;
          };
        }
        {
          name = "ats-tactical-dailies";
          jobShellScript = pkgs.writeShellScript "ats-tactical-dailies" ''
            authm refresh --headless || { >&2 logger -t authm "authm refresh error!"; exit 1; }
            tactical --wiki-user "$(cat $HOME/secrets/wiki/u.txt)" --wiki-pass "$(sread $HOME/secrets/wiki/p.txt.tyz)" --wiki-url http://${config.networking.hostName}.local journal
            tactical --wiki-user "$(cat $HOME/secrets/wiki/u.txt)" --wiki-pass "$(sread $HOME/secrets/wiki/p.txt.tyz)" --wiki-url http://${config.networking.hostName}.local quote
            tactical --wiki-user "$(cat $HOME/secrets/wiki/u.txt)" --wiki-pass "$(sread $HOME/secrets/wiki/p.txt.tyz)" --wiki-url http://${config.networking.hostName}.local vocab
            tactical --wiki-user "$(cat $HOME/secrets/wiki/u.txt)" --wiki-pass "$(sread $HOME/secrets/wiki/p.txt.tyz)" --wiki-url http://${config.networking.hostName}.local wiki-url
          '';
          timerCfg = {
            OnCalendar = [ "*-*-* 00:30:00" ];
            Persistent = false;
          };
        }
        {
          name = "ats-survey-update";
          jobShellScript = pkgs.writeShellScript "ats-survey-update" ''
            authm refresh --headless || { >&2 logger -t authm "authm refresh error!"; exit 1; }
            rcrsync copy configs && surveys_report upload-results
          '';
          timerCfg = {
            OnCalendar = [
              "*-*-* 00:30:00"
              "*-*-* 18:30:00"
            ];
            Persistent = false;
          };
        }
        {
          name = "ats-itns-nudge";
          jobShellScript = pkgs.writeShellScript "ats-itns-nudge" ''
            authm refresh --headless || { >&2 logger -t authm "authm refresh error!"; exit 1; }
            rcrsync sync configs || { >&2 logger -t authm "configs sync error!"; exit 1; }
            output=$(goromail itns-nudge)
            logger -t ats-itns-nudge "$output"
          '';
          timerCfg = {
            OnCalendar = [ "Mon 12:00" ];
            Persistent = false;
          };
        }
        {
          name = "ats-gmail-clean";
          jobShellScript = pkgs.writeShellScript "ats-gmail-clean" ''
            sleep 5
            authm refresh --headless || { >&2 logger -t authm "authm refresh error!"; exit 1; }
            sleep 5
            gmail-manager clean --num-messages 2000
            logger -t ats-gmail-clean "GMail cleaning complete"
          '';
          timerCfg = {
            OnCalendar = [ "Sat 23:00" ];
            Persistent = false;
          };
        }
        {
          name = "ats-gmail-rules";
          jobShellScript = pkgs.writeShellScript "ats-gmail-rules" ''
            sleep 5
            authm refresh --headless || { >&2 logger -t authm "authm refresh error!"; exit 1; }
            sleep 5
            gmail-manager process --config $HOME/configs/mail-clean.csv --archive-root $HOME/data/gmail --num-messages 1000 > /dev/null || { logger -t ats-gmail-rules "GMail rules processing UNSUCCESSFUL"; >&2 echo "process error!"; exit 1; }
            logger -t ats-gmail-rules "GMail rules processing complete"
          '';
          timerCfg = {
            OnCalendar = [ "Sun 18:00" ];
            Persistent = false;
          };
        }
        {
          name = "ats-folio-backup";
          jobShellScript = pkgs.writeShellScript "ats-folio-backup" ''
            DEST="$HOME/data/folio"
            mkdir -p "$DEST"
            ${pkgs.sqlite}/bin/sqlite3 /var/lib/folio/folio.db ".backup '$DEST/folio.db'" \
              || { logger -t ats-folio-backup "DB backup UNSUCCESSFUL"; >&2 echo "backup error!"; exit 1; }
            rcrsync override data folio \
              || { logger -t ats-folio-backup "folio backup UNSUCCESSFUL"; >&2 echo "backup error!"; exit 1; }
            logger -t ats-folio-backup "Backup successful!"
          '';
          timerCfg = {
            OnCalendar = [ "*-*-* 00:00:00" ];
            Persistent = false;
          };
        }
      ];
      orchestrator.extraPackages = [
        anixpkgs.wiki-tools
        anixpkgs.task-tools
        anixpkgs.workout-planner
        anixpkgs.goromail
        anixpkgs.sread
        anixpkgs.gmail-parser
        anixpkgs.providence-tasker
        anixpkgs.daily_tactical_server
        anixpkgs.surveys_report
        anixpkgs.oura_sleep_report
        anixpkgs.disciple
        anixpkgs.self-tester-app
      ];
    };
    users.users.andrew.hashedPassword = lib.mkForce "$6$Kof8OUytwcMojJXx$vc82QBfFMxCJ96NuEYsrIJ0gJORjgpkeeyO9PzCBgSGqbQePK73sa13oK1FGY1CGd09qbAlsdiXWmO6m9c3K.0";
    security.sudo.extraConfig = "Defaults timestamp_timeout=0";
  };
}
