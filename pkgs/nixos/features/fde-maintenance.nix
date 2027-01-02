# One-shot FDE maintenance boot for encrypting an existing root partition in
# place. Enabling machines.fdeMaintenance adds a `fde-maintenance` boot entry
# (a specialisation) whose initrd holds before mounting root and provides
# `fde-session`: a tmux session running `fde-encrypt-root`, reachable over the
# remoteUnlock SSH server and on the local console. Disable it once the
# machine's root is encrypted.
{ config, lib, ... }:
let
  cfg = config.machines.fdeMaintenance;
  luksFormatArgs = "--type luks2 --cipher aes-xts-plain64 --key-size 512 --pbkdf argon2id --pbkdf-memory 1048576 --pbkdf-parallel 4 --pbkdf-force-iterations 4";
in
{
  options.machines.fdeMaintenance = {
    enable = lib.mkEnableOption "the one-shot in-place root encryption boot entry";
    device = lib.mkOption {
      type = lib.types.str;
      example = "/dev/disk/by-id/nvme-Samsung_SSD_990_PRO_2TB_S7KHNJ0YB14334D-part2";
      description = "Root partition to encrypt, preferably by stable ID.";
    };
    luksUuid = lib.mkOption {
      type = lib.types.str;
      description = "LUKS UUID to create; must match the machine's boot.initrd.luks.devices entry.";
    };
    plainRootDevice = lib.mkOption {
      type = lib.types.str;
      default = "/dev/disk/by-label/NixOS";
      description = "The unencrypted root filesystem, mounted if maintenance is aborted.";
    };
    inMaintenanceBoot = lib.mkOption {
      type = lib.types.bool;
      default = false;
      internal = true;
      description = "Set inside the fde-maintenance specialisation, which opens no LUKS devices.";
    };
    consoleTty = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = "/dev/tty1";
      description = "Local console that also runs fde-session (null disables it).";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        # The maintenance boot itself inherits this module but opens no LUKS devices.
        assertion =
          cfg.inMaintenanceBoot
          || lib.any (d: lib.hasInfix cfg.luksUuid d.device) (lib.attrValues config.boot.initrd.luks.devices);
        message = "machines.fdeMaintenance.luksUuid must match a boot.initrd.luks.devices entry.";
      }
    ];

    specialisation.fde-maintenance.configuration =
      { config, pkgs, ... }:
      let
        encryptRoot = pkgs.writeShellScriptBin "fde-encrypt-root" ''
          set -euo pipefail
          P=${cfg.device}
          U=${cfg.luksUuid}
          # The console session starts before udev has created device nodes.
          for _ in $(seq 120); do [ -b "$P" ] && break; sleep 1; done
          [ -b "$P" ] || { echo "Refusing: $P did not appear."; exit 1; }
          fstype=$(blkid -o value -s TYPE "$P" || true)
          if [ "$fstype" = crypto_LUKS ]; then
            dump=$(cryptsetup luksDump "$P")
            if ! grep -q "UUID:[[:space:]]*$U" <<<"$dump"; then
              echo "Refusing: $P is LUKS with an unexpected UUID."; exit 1
            fi
            if grep -q online-reencrypt <<<"$dump"; then
              echo "Resuming interrupted encryption of $P (enter the disk passphrase)..."
              cryptsetup reencrypt --resume-only "$P"
            else
              echo "$P is already encrypted."
            fi
          elif [ "$fstype" = ext4 ] && [ "$(blkid -o value -s LABEL "$P")" = NixOS ]; then
            echo "This will encrypt $P in place."
            read -rp "Type ENCRYPT to continue (anything else stops without changes): " answer
            [ "$answer" = ENCRYPT ] || { echo "Stopped; nothing was changed."; exit 1; }
            echo "Checking the filesystem (read-only)..."
            if ! e2fsck -fn "$P"; then
              echo "The filesystem has errors (listed above)."
              read -rp "Type REPAIR to fix them with e2fsck -fy (anything else stops): " answer
              [ "$answer" = REPAIR ] || { echo "Stopped; nothing was changed."; exit 1; }
              rc=0; e2fsck -fy "$P" || rc=$?
              if [ "$rc" -gt 1 ]; then echo "e2fsck -fy exited $rc; stopping."; exit 1; fi
              e2fsck -f -p "$P" || { echo "Filesystem still not clean; stopping."; exit 1; }
            fi
            echo "Shrinking the filesystem by 64 MiB for the LUKS2 header..."
            resize2fs "$P" "$(( $(blockdev --getsize64 "$P") / 1024 - 65536 ))K"
            echo "Encrypting $P in place. Choose the disk passphrase (asked twice)."
            cryptsetup reencrypt --encrypt ${luksFormatArgs} --uuid "$U" \
              --reduce-device-size 32M --verify-passphrase "$P"
          else
            echo "Refusing: $P is neither the NixOS ext4 root nor this LUKS volume."; exit 1
          fi
          dump=$(cryptsetup luksDump "$P")
          for expected in "UUID:" "Memory:     1048576" "Threads:    4" "Time cost:  4" "cipher: aes-xts-plain64"; do
            grep -qF "$expected" <<<"$dump" || { echo "Header check failed: $expected"; exit 1; }
          done
          if grep -q online-reencrypt <<<"$dump"; then echo "Encryption incomplete; rerun fde-encrypt-root."; exit 1; fi
          echo "Encryption complete and verified. Rebooting into the encrypted system in 10 s..."
          sleep 10
          systemctl reboot
        '';
        # tmux needs a UTF-8 locale, and the initrd has no locale data: ship only
        # C.UTF-8. The initrd's terminfo covers vt220 but not xterm.
        locales = pkgs.glibcLocales.override {
          allLocales = false;
          locales = [ "C.UTF-8/UTF-8" ];
        };
        tmuxWrapped = pkgs.writeShellScriptBin "fde-tmux" ''
          exec env LOCALE_ARCHIVE=${locales}/lib/locale/locale-archive \
            LC_ALL=C.UTF-8 TERM=vt220 tmux "$@"
        '';
        # Reboot back into this maintenance entry, e.g. to pause overnight.
        maintReboot = pkgs.writeShellScriptBin "fde-maint-reboot" ''
          bootctl set-oneshot @current
          systemctl reboot
        '';
        session = pkgs.writeShellScriptBin "fde-session" ''
          exec fde-tmux new-session -A -s fde "fde-encrypt-root; exec bash"
        '';
      in
      {
        # The maintenance boot mounts the root as the plain partition it was.
        # Once encryption has started that partition never appears, so wait
        # without a timeout instead of dropping to emergency mode.
        machines.fdeMaintenance.inMaintenanceBoot = true;
        boot.initrd.luks.devices = lib.mkForce { };
        fileSystems."/" = {
          device = lib.mkForce cfg.plainRootDevice;
          options = [ "x-systemd.device-timeout=0" ];
        };
        boot.initrd.systemd.initrdBin = [
          pkgs.cryptsetup
          pkgs.e2fsprogs
          pkgs.util-linux
          pkgs.gnugrep
          pkgs.tmux
          tmuxWrapped
          encryptRoot
          maintReboot
          session
        ];
        boot.initrd.systemd.extraBin.bootctl = "${config.systemd.package}/bin/bootctl";
        boot.initrd.systemd.storePaths = [ "${locales}/lib/locale/locale-archive" ];
        boot.initrd.systemd.services.fde-maint-hold = {
          description = "FDE maintenance: hold before mounting root";
          wantedBy = [ "initrd.target" ];
          before = [ "sysroot.mount" ];
          unitConfig.DefaultDependencies = false;
          serviceConfig = {
            Type = "oneshot";
            TimeoutStartSec = "infinity";
          };
          # `touch /run/fde-maint-proceed` aborts maintenance and boots the plain root.
          script = ''
            until [ -e /run/fde-maint-proceed ]; do sleep 1; done
          '';
        };
        boot.initrd.systemd.services.fde-console = lib.mkIf (cfg.consoleTty != null) {
          description = "FDE maintenance session on the local console";
          wantedBy = [ "initrd.target" ];
          after = [ "systemd-udev-trigger.service" ];
          unitConfig.DefaultDependencies = false;
          serviceConfig = {
            ExecStart = "${session}/bin/fde-session";
            StandardInput = "tty";
            StandardOutput = "tty";
            TTYPath = cfg.consoleTty;
            TTYReset = true;
            TTYVHangup = true;
            Restart = "always";
          };
        };
      };
  };
}
