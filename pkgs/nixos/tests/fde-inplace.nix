# On-demand VM test for machines.fdeMaintenance (not run in CI):
#   nix-build pkgs/nixos/tests/fde-inplace.nix
# Needs x86_64 with KVM; takes about ten minutes. A machine with a plain ext4
# root (vdb stands in for it) installs its LUKS-root configuration as a new
# generation, encrypts the partition in place from the fde-maintenance boot
# entry (interrupted, rebooted into maintenance again, resumed), then boots the
# encrypted root and unlocks it over initrd SSH.
let
  lock = builtins.fromJSON (builtins.readFile ../../../flake.lock);
  nixpkgsLock = lock.nodes.${lock.nodes.root.inputs.nixpkgs}.locked;
  nixpkgs = fetchTarball {
    url = "https://github.com/NixOS/nixpkgs/archive/${nixpkgsLock.rev}.tar.gz";
    sha256 = nixpkgsLock.narHash;
  };
  pkgs = import nixpkgs { system = "x86_64-linux"; };
  keys = ./remote-unlock-keys;
  catalog = import ../features/catalog.nix;
  passphrase = "correct horse battery staple";
  luksUuid = "4d905855-538f-444f-851d-1c9df0da0664";
in
pkgs.testers.runNixOSTest (
  { lib, ... }:
  {
    name = "anix-fde-inplace";

    nodes = {
      server =
        { pkgs, extendModules, ... }:
        {
          imports = [
            ../features/options.nix
            ../features/remote-unlock.nix
            ../features/fde-maintenance.nix
          ];
          options.machines.base.machineType = lib.mkOption {
            type = lib.types.str;
            default = "x86_linux";
          };
          options.machines.base.homeDir = lib.mkOption {
            type = lib.types.str;
            default = "/root";
          };
          config = {
            machines.features = lib.mapAttrs (_: _: { enable = lib.mkDefault false; }) catalog // {
              agents.frameworks = [ ];
              remoteUnlock = {
                enable = true;
                authorizedKeys = [ (lib.readFile (keys + "/id_ed25519.pub")) ];
              };
            };
            environment.etc."secrets/initrd/ssh_host_ed25519_key" = {
              source = keys + "/ssh_host_ed25519_key";
              mode = "0600";
            };
            virtualisation = {
              memorySize = 4096;
              cores = 4;
              emptyDiskImages = [ 8192 ];
              useBootLoader = true;
              useEFIBoot = true;
              mountHostNixStore = true;
            };
            boot.loader.systemd-boot.enable = true;
            environment.systemPackages = [ pkgs.cryptsetup ];

            # The machine's LUKS-root configuration as a separate system, the way
            # it is deployed as a new generation before the encryption session.
            # Its own fde-maintenance specialisation becomes a boot entry.
            system.build.luksVariant =
              (extendModules {
                modules = [
                  {
                    boot.initrd.luks.devices = lib.mkVMOverride {
                      cryptroot.device = "/dev/disk/by-uuid/${luksUuid}";
                    };
                    virtualisation.rootDevice = "/dev/mapper/cryptroot";
                    machines.fdeMaintenance = {
                      enable = true;
                      device = "/dev/vdb";
                      inherit luksUuid;
                      plainRootDevice = "/dev/vdb";
                    };
                  }
                ];
              }).config.system.build.toplevel;
          };
        };

      client = {
        environment.etc = {
          knownHosts.text = "[server]:2222 ${lib.readFile (keys + "/ssh_host_ed25519_key.pub")}";
          sshKey = {
            source = keys + "/id_ed25519";
            mode = "0600";
          };
        };
      };
    };

    testScript =
      { nodes, ... }:
      let
        luks = nodes.server.system.build.luksVariant;
        ssh = "ssh -i /etc/sshKey -o UserKnownHostsFile=/etc/knownHosts -o StrictHostKeyChecking=yes -o ConnectTimeout=3 -p 2222 server";
      in
      # python
      ''
        import time

        start_all()
        server.wait_for_unit("multi-user.target")
        client.wait_for_unit("network.target")

        with subtest("plain root partition with data"):
            server.succeed("mkfs.ext4 -q -L NixOS /dev/vdb && mkdir -p /mnt && mount /dev/vdb /mnt")
            server.succeed("echo canary > /mnt/canary && head -c 300M /dev/urandom > /mnt/blob && sync")
            blob_sum = server.succeed("sha256sum /mnt/blob | cut -d' ' -f1").strip()
            server.succeed("umount /mnt")

        def entry(pattern):
            return server.succeed(f"basename $(ls /boot/loader/entries/*{pattern}*.conf | head -1)").strip()

        with subtest("install the LUKS-root configuration as generation 2"):
            server.succeed(
                "ln -sfn ${luks} /nix/var/nix/profiles/system-2-link"
                " && ln -sfn system-2-link /nix/var/nix/profiles/system"
                " && ${luks}/bin/switch-to-configuration boot"
            )
            print(server.succeed("ls /boot/loader/entries"))
            maint_entry = entry("generation-2-specialisation-fde-maintenance")
            server.succeed(f"bootctl set-oneshot {maint_entry} && sync")

        def initrd_ssh_up(_) -> bool:
            status, _ = client.execute("nc -z server 2222")
            return status == 0

        def pane(_=None) -> str:
            return client.succeed("${ssh} 'fde-tmux capture-pane -p -S -200 -t fde 2>&1; true'")

        def wait_pane(text, timeout=300):
            retry(lambda _: text in pane(), timeout_seconds=timeout)

        def keys(*words):
            for w in words:
                client.succeed(f"${ssh} \"fde-tmux send-keys -t fde '{w}' Enter\"")

        def cryptsetup_gone(_) -> bool:
            status, _ = client.execute("${ssh} 'cat /proc/[0-9]*/comm 2>/dev/null | grep -qx cryptsetup'")
            return status != 0

        with subtest("maintenance boot: console session, ENCRYPT, YES, passphrase, Ctrl-C"):
            server.crash()
            server.start()
            retry(initrd_ssh_up)
            assert client.succeed("${ssh} 'systemctl show -P ActiveState fde-maint-hold.service'").strip() == "activating"
            assert client.succeed("${ssh} 'systemctl show -P ActiveState fde-console.service'").strip() == "active"
            wait_pane("Type ENCRYPT to continue")
            keys("ENCRYPT")
            wait_pane("Type 'yes' in capital letters")
            keys("YES")
            wait_pane("Enter passphrase")
            keys("${passphrase}")
            wait_pane("Verify passphrase")
            keys("${passphrase}")
            wait_pane("Progress:")
            client.succeed("${ssh} 'fde-tmux send-keys -t fde C-c'")
            retry(cryptsetup_gone)
            assert "online-reencrypt" in client.succeed("${ssh} 'cryptsetup luksDump /dev/vdb'")

        with subtest("second maintenance boot (fde-maint-reboot) survives past 90 s, then resumes"):
            client.execute("${ssh} 'fde-maint-reboot'")
            # -no-reboot: the guest powers off instead of rebooting.
            server.wait_for_shutdown()
            server.start()
            retry(initrd_ssh_up)
            assert client.execute("${ssh} 'command -v fde-session'")[0] == 0, "did not boot maintenance"
            time.sleep(100)
            state = client.succeed("${ssh} 'systemctl show -P ActiveState emergency.target'").strip()
            assert state != "active", "maintenance boot dropped to emergency mode"
            wait_pane("Resuming interrupted encryption")
            wait_pane("Enter passphrase")
            keys("${passphrase}")
            wait_pane("Encryption complete and verified", timeout=900)
            server.wait_for_shutdown()
            server.start()

        with subtest("LUKS root boots, unlocks over SSH, data intact"):
            def prompt_pending(_) -> bool:
                status, _ = client.execute("${ssh} 'ls /run/systemd/ask-password/ask.* >/dev/null 2>&1'")
                return status == 0

            retry(prompt_pending)
            client.execute("echo '${passphrase}' | timeout 60 ${ssh} -tt systemd-tty-ask-password-agent --query")
            server.wait_for_unit("multi-user.target")
            server.succeed("mount | grep -q '/dev/mapper/cryptroot on / type ext4'")
            server.succeed("grep -qx canary /canary")
            assert server.succeed("sha256sum /blob | cut -d' ' -f1").strip() == blob_sum
      '';
  }
)
