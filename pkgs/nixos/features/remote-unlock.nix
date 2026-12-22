{ config, lib, ... }:
let
  cfg = config.machines.features.remoteUnlock;
in
{
  config = lib.mkIf cfg.enable {
    # systemd-cryptsetup asks for the passphrase through systemd's password
    # agents, which initrd SSH sessions answer with `systemd-tty-ask-password-agent`.
    boot.initrd.systemd.enable = true;
    boot.initrd.availableKernelModules = cfg.kernelModules;
    boot.initrd.kernelModules = cfg.kernelModules;

    boot.initrd.network.enable = true;
    boot.initrd.systemd.network = {
      enable = true;
      # Sorts last, so a machine's own initrd network units take precedence.
      networks."99-remote-unlock" = {
        matchConfig =
          if cfg.macAddress != null then { MACAddress = cfg.macAddress; } else { Type = "ether"; };
        networkConfig.DHCP = "yes";
      };
    };

    # The host key is copied into the initrd (on the unencrypted ESP) when the
    # bootloader is installed, so it must exist beforehand and must differ from
    # the stage-2 host key. anix-install creates it; this covers older installs
    # on their next activation.
    boot.initrd.network.ssh = {
      enable = true;
      inherit (cfg) port authorizedKeys;
      hostKeys = [ cfg.hostKeyPath ];
    };
    system.activationScripts.remoteUnlockHostKey = ''
      if [ ! -e ${cfg.hostKeyPath} ]; then
        install -d -m 0700 "$(dirname ${cfg.hostKeyPath})"
        ${config.programs.ssh.package}/bin/ssh-keygen -q -t ed25519 -N "" \
          -C "initrd-${config.networking.hostName}" -f ${cfg.hostKeyPath}
      fi
    '';
  };
}
