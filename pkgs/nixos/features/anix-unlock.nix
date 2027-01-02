{
  config,
  lib,
  pkgs,
  ...
}:
let
  homeDir = config.machines.base.homeDir;
  # Unlocks an encrypted machine over its initrd SSH from any anixpkgs machine,
  # with no dependency on the Nexus hub. The address and the initrd's public host
  # key come from the synced ~/secrets/<host>/ (i.txt, written by the machine's
  # remoteUnlock activation), so the key is pinned rather than trusted on first use.
  anixUnlock = pkgs.writeShellScriptBin "anix-unlock" ''
    set -euo pipefail
    usage() {
      echo "usage: anix-unlock <host> [--ip ADDRESS] [--port PORT] [--url]"
      echo "Answers <host>'s disk passphrase prompt over its early-boot SSH (port 2222)."
      echo "  --ip ADDRESS  address to use (default: ${homeDir}/secrets/<host>/i.txt)"
      echo "  --port PORT   initrd SSH port (default 2222)"
      echo "  --url         print the browser unlock page instead"
    }
    host="" ip="" port=2222 url=0
    while [ $# -gt 0 ]; do
      case "$1" in
        --ip) ip="$2"; shift 2 ;;
        --port) port="$2"; shift 2 ;;
        --url) url=1; shift ;;
        -h|--help) usage; exit 0 ;;
        -*) usage; exit 2 ;;
        *) [ -z "$host" ] || { usage; exit 2; }; host="$1"; shift ;;
      esac
    done
    [ -n "$host" ] || { usage; exit 2; }
    secrets="${homeDir}/secrets/$host"
    if [ -z "$ip" ]; then
      [ -r "$secrets/i.txt" ] || { echo "No address for $host: pass --ip or add $secrets/i.txt" >&2; exit 1; }
      ip=$(tr -d '[:space:]' < "$secrets/i.txt")
    fi
    if [ "$url" = 1 ]; then
      echo "https://$ip/"
      exit 0
    fi
    opts=(-p "$port" -o HostKeyAlias="$host-initrd" -o ConnectTimeout=10)
    key="$secrets/initrd_ssh_host_ed25519_key.pub"
    if [ -r "$key" ]; then
      known=$(mktemp); trap 'rm -f "$known"' EXIT
      printf '%s-initrd %s\n' "$host" "$(cut -d' ' -f1,2 "$key")" > "$known"
      opts+=(-o UserKnownHostsFile="$known" -o StrictHostKeyChecking=yes)
    else
      echo "No recorded initrd host key for $host ($key); confirm the fingerprint on first use." >&2
    fi
    ${config.programs.ssh.package}/bin/ssh "''${opts[@]}" -t "root@$ip" systemd-tty-ask-password-agent --query
  '';
in
{
  environment.systemPackages = [ anixUnlock ];
}
