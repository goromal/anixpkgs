# NetworkManager takes a router that dies mid-handshake for a wrong password and
# stops auto-connecting to it until a secret agent registers, which no headless or
# Hyprland session does. Registering one briefly lifts only that block, so networks
# disconnected by hand stay that way.
{
  config,
  lib,
  pkgs,
  ...
}:
{
  config = lib.mkIf config.networking.networkmanager.enable {
    systemd.services.wifi-recovery = {
      description = "Retry known Wi-Fi networks while disconnected";
      after = [ "NetworkManager.service" ];
      wantedBy = [ "multi-user.target" ];
      path = [
        config.networking.networkmanager.package
        pkgs.gnugrep
        pkgs.systemd
      ];
      environment.LC_ALL = "C";
      script = ''
        retrying=
        while sleep 60; do
          if nmcli -t -f TYPE,STATE device | grep -qx 'wifi:disconnected'; then
            [[ -n $retrying ]] || echo "Wi-Fi is disconnected; retrying known networks every minute"
            retrying=1
            busctl call --quiet org.freedesktop.NetworkManager \
              /org/freedesktop/NetworkManager/AgentManager \
              org.freedesktop.NetworkManager.AgentManager Register s wifi-recovery || true
          else
            retrying=
          fi
        done
      '';
      serviceConfig.Restart = "on-failure";
    };
  };
}
