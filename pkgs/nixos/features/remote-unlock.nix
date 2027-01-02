{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.machines.features.remoteUnlock;
  https = cfg.https;
  host = config.networking.hostName;
  homeDir = config.machines.base.homeDir;
  # Pages allowed to call the unlock API cross-origin: this machine (a hub's own
  # Nexus tab during its self-reboot) and the Nexus hub.
  bareName = lib.removeSuffix ".local";
  originHosts = lib.unique (
    lib.concatMap
      (n: [
        (bareName n)
        "${bareName n}.local"
      ])
      [
        host
        config.machines.features.nexus.hubHost
      ]
    ++ https.allowedOriginHosts
  );
  openssl = "${pkgs.openssl}/bin/openssl";
  # Sign the unlock page's certificate with the local CA so trusted browsers
  # (and Nexus) can verify the early-boot server without warnings.
  unlockCert = pkgs.writeShellScriptBin "fde-unlock-cert" ''
    set -euo pipefail
    usage() {
      echo "usage: sudo fde-unlock-cert [--ca-dir DIR] [--ip ADDRESS]"
      echo "Signs ${https.certFile} with the local CA (default ${homeDir}/secrets/vpn)"
      echo "for ${host}, ${host}.local and the reserved address (default from"
      echo "${homeDir}/secrets/${host}/i.txt). Redeploy afterwards so the"
      echo "bootloader copies it into the initrd."
    }
    ca_dir=${homeDir}/secrets/vpn
    ip=""
    while [ $# -gt 0 ]; do
      case "$1" in
        --ca-dir) ca_dir="$2"; shift 2 ;;
        --ip) ip="$2"; shift 2 ;;
        -h|--help) usage; exit 0 ;;
        *) usage; exit 2 ;;
      esac
    done
    if [ -z "$ip" ]; then
      ip=$(tr -d '[:space:]' < ${homeDir}/secrets/${host}/i.txt)
    fi
    [ -r "$ca_dir/rootCA.pem" ] && [ -r "$ca_dir/rootCA-key.pem" ] || { echo "No CA in $ca_dir"; exit 1; }
    tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
    ${openssl} genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out "$tmp/key.pem"
    ${openssl} req -new -key "$tmp/key.pem" -subj "/O=anixpkgs FDE unlock/CN=${host}" -out "$tmp/req.csr"
    printf '%s\n' \
      "subjectAltName=DNS:${host},DNS:${host}.local,IP:$ip" \
      "extendedKeyUsage=serverAuth" \
      "keyUsage=critical,digitalSignature" \
      "basicConstraints=critical,CA:FALSE" > "$tmp/ext.cnf"
    ${openssl} x509 -req -in "$tmp/req.csr" -CA "$ca_dir/rootCA.pem" -CAkey "$ca_dir/rootCA-key.pem" \
      -CAcreateserial -CAserial "$tmp/serial" -days 825 -sha256 -extfile "$tmp/ext.cnf" -out "$tmp/cert.pem" 2>/dev/null
    install -d -m 0700 "$(dirname ${https.keyFile})"
    install -m 0600 "$tmp/key.pem" ${https.keyFile}
    install -m 0644 "$tmp/cert.pem" ${https.certFile}
    ${openssl} x509 -in ${https.certFile} -noout -subject -enddate -ext subjectAltName -fingerprint -sha256
    echo "Redeploy (anix-upgrade) so the new certificate reaches the initrd."
  '';
  # Create the initrd secrets if missing. boot.initrd.secrets are copied when
  # the bootloader is installed, which switch-to-configuration does *before*
  # activation scripts run, and one missing or unreadable secret aborts the
  # install (dropping every secret). So this runs as a pre-switch check.
  prepareSecrets = pkgs.writeShellScript "remote-unlock-prepare-secrets" (
    ''
      set -eu
      # Pre-switch checks run with a minimal PATH.
      export PATH=${lib.makeBinPath [ pkgs.coreutils ]}:$PATH
      if [ ! -e ${cfg.hostKeyPath} ]; then
        install -d -m 0700 "$(dirname ${cfg.hostKeyPath})"
        ${config.programs.ssh.package}/bin/ssh-keygen -q -t ed25519 -N "" \
          -C "initrd-${host}" -f ${cfg.hostKeyPath}
      fi
      # Record the public key in the synced secrets so anix-unlock on other
      # machines can pin it.
      secrets=${homeDir}/secrets/${host}
      if [ -d "$secrets" ]; then
        pub=$(${config.programs.ssh.package}/bin/ssh-keygen -y -f ${cfg.hostKeyPath})
        if [ "$(cat "$secrets/initrd_ssh_host_ed25519_key.pub" 2>/dev/null)" != "$pub" ]; then
          printf '%s\n' "$pub" > "$secrets/initrd_ssh_host_ed25519_key.pub"
          chown --reference="$secrets" "$secrets/initrd_ssh_host_ed25519_key.pub"
          chmod 0644 "$secrets/initrd_ssh_host_ed25519_key.pub"
        fi
      fi
    ''
    + lib.optionalString https.enable ''
      # The bootloader's secret copy cannot follow symlinks.
      for f in ${https.certFile} ${https.keyFile}; do
        if [ -L "$f" ]; then cp --remove-destination "$(readlink -f "$f")" "$f"; fi
      done
      if [ ! -s ${https.keyFile} ] || [ ! -s ${https.certFile} ]; then
        install -d -m 0700 "$(dirname ${https.keyFile})"
        ${openssl} req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 825 \
          -subj "/CN=${host} (self-signed placeholder)" -addext "subjectAltName=DNS:${host},DNS:${host}.local" \
          -keyout ${https.keyFile} -out ${https.certFile} 2>/dev/null
        chmod 0600 ${https.keyFile}
        echo "remoteUnlock: created a self-signed unlock certificate; run fde-unlock-cert to replace it." >&2
      fi
    ''
  );
in
{
  # Every encrypted device waits at its prompt indefinitely, whatever the number
  # of wrong passphrases: systemd-cryptsetup's default is 3 tries (a wrong
  # passphrase also uses one more when it retries the cached value), after which
  # the boot fails and only a power cycle brings the prompt back.
  options.boot.initrd.luks.devices = lib.mkOption {
    type = lib.types.attrsOf (
      lib.types.submodule {
        config.crypttabExtraOpts = [ "tries=0" ];
      }
    );
  };

  config = lib.mkIf cfg.enable (
    lib.mkMerge [
      {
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
        system.preSwitchChecks.remoteUnlockSecrets = "${prepareSecrets}";
        system.activationScripts.remoteUnlockSecrets = "${prepareSecrets}";
      }

      (lib.mkIf https.enable {
        environment.systemPackages = [ unlockCert ];
        boot.initrd.secrets = {
          ${https.certFile} = https.certFile;
          ${https.keyFile} = https.keyFile;
        };
        boot.initrd.systemd.storePaths = [ "${pkgs.fde-unlockd}/bin/fde-unlockd" ];
        boot.initrd.systemd.services.fde-unlockd = {
          description = "Early-boot HTTPS unlock page";
          wantedBy = [ "initrd.target" ];
          after = [
            "network.target"
            "initrd-nixos-copy-secrets.service"
          ];
          before = [ "shutdown.target" ];
          conflicts = [ "shutdown.target" ];
          unitConfig.DefaultDependencies = false;
          serviceConfig = {
            ExecStart = lib.concatStringsSep " " (
              [
                "${pkgs.fde-unlockd}/bin/fde-unlockd"
                "-listen :${toString https.port}"
                "-redirect :80"
                "-host ${host}"
                "-cert ${https.certFile}"
                "-key ${https.keyFile}"
                "-allow-origin-hosts ${lib.concatStringsSep "," originHosts}"
              ]
              ++ lib.optional https.allowPrivateIpOrigins "-allow-private-ip-origins"
            );
            Restart = "always";
            RestartSec = 2;
          };
        };
      })
    ]
  );
}
