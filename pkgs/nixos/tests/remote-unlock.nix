# On-demand VM test for machines.features.remoteUnlock (not run in CI):
#   nix-build pkgs/nixos/tests/remote-unlock.nix
# Needs x86_64 with KVM; takes a few minutes. The server boots a LUKS2 root
# formatted with anix-install's parameters, and a client unlocks it over the
# initrd SSH server. remote-unlock-keys/ holds throwaway test-only keys.
let
  lock = builtins.fromJSON (builtins.readFile ../../../flake.lock);
  nixpkgsLock = lock.nodes.${lock.nodes.root.inputs.nixpkgs}.locked;
  nixpkgs = fetchTarball {
    url = "https://github.com/NixOS/nixpkgs/archive/${nixpkgsLock.rev}.tar.gz";
    sha256 = nixpkgsLock.narHash;
  };
  pkgs = import nixpkgs {
    system = "x86_64-linux";
    overlays = [ (final: _: { fde-unlockd = final.callPackage ../../go-packages/fde-unlockd { }; }) ];
  };
  keys = ./remote-unlock-keys;
  passphrase = "correct horse battery staple";
  catalog = import ../features/catalog.nix;
in
pkgs.testers.runNixOSTest (
  { lib, ... }:
  {
    name = "anix-remote-unlock";

    nodes = {
      server =
        { pkgs, ... }:
        {
          imports = [
            ../features/options.nix
            ../features/remote-unlock.nix
          ];
          # The pieces of pc-base.nix that the feature options read.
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
                https.enable = true;
              };
            };
            environment.etc."secrets/initrd/ssh_host_ed25519_key" = {
              source = keys + "/ssh_host_ed25519_key";
              mode = "0600";
            };
            # Real files, as fde-unlock-cert writes them: the bootloader's secret
            # copy cannot follow /etc symlinks.
            environment.etc."secrets/initrd/unlock-https.crt" = {
              source = keys + "/unlock-https.crt";
              mode = "0644";
            };
            environment.etc."secrets/initrd/unlock-https.key" = {
              source = keys + "/unlock-https.key";
              mode = "0600";
            };

            virtualisation = {
              memorySize = 4096;
              cores = 4;
              emptyDiskImages = [ 1024 ];
              useBootLoader = true;
              useEFIBoot = true;
              # Booting off the encrypted disk requires an available init script
              mountHostNixStore = true;
            };
            boot.loader.systemd-boot.enable = true;
            environment.systemPackages = [ pkgs.cryptsetup ];

            specialisation.boot-luks.configuration = {
              boot.initrd.luks.devices = lib.mkVMOverride {
                cryptroot.device = "/dev/vdb";
              };
              virtualisation.rootDevice = "/dev/mapper/cryptroot";
            };
          };
        };

      client =
        { pkgs, ... }:
        {
          environment.systemPackages = [ pkgs.curl ];
          environment.etc = {
            knownHosts.text = "[server]:2222 ${lib.readFile (keys + "/ssh_host_ed25519_key.pub")}";
            sshKey = {
              source = keys + "/id_ed25519";
              mode = "0600";
            };
            "unlock-ca.crt".source = keys + "/test-ca.crt";
            "unlock-wrong.json".text = builtins.toJSON { passphrase = "wrong horse"; };
            "unlock-right.json".text = builtins.toJSON { inherit passphrase; };
          };
        };
    };

    testScript =
      { nodes, ... }:
      let
        boot-luks = nodes.server.specialisation.boot-luks.configuration.system.build.toplevel;
        ssh = "ssh -i /etc/sshKey -o UserKnownHostsFile=/etc/knownHosts -o StrictHostKeyChecking=yes -o ConnectTimeout=3 -p 2222 server";
      in
      # python
      ''
        import time

        start_all()
        server.wait_for_unit("multi-user.target")
        client.wait_for_unit("network.target")

        with subtest("provision LUKS2 root with anix-install's parameters"):
            server.succeed(
                "echo -n '${passphrase}' | cryptsetup luksFormat -q --type luks2"
                " --cipher aes-xts-plain64 --key-size 512 --pbkdf argon2id"
                " --pbkdf-memory 1048576 --pbkdf-parallel 4 --pbkdf-force-iterations 4 /dev/vdb -"
            )
            dump = server.succeed("cryptsetup luksDump /dev/vdb")
            assert "Memory:     1048576" in dump and "Threads:    4" in dump and "Time cost:  4" in dump
            server.succeed("echo -n '${passphrase}' | cryptsetup open -q /dev/vdb cryptroot -")
            server.succeed("mkfs.ext4 -q /dev/mapper/cryptroot && mkdir -p /mnt && mount /dev/mapper/cryptroot /mnt && echo canary > /mnt/canary && umount /mnt")
            server.succeed("cryptsetup close cryptroot")
            server.succeed("${boot-luks}/bin/switch-to-configuration boot")
            entry = server.succeed("basename $(grep -l 'boot-luks' /boot/loader/entries/*.conf | head -1)").strip()
            server.succeed(f"bootctl set-default {entry} && sync")

        def initrd_ssh_up(_) -> bool:
            status, _ = client.execute("nc -z server 2222")
            return status == 0

        def prompt_pending(_) -> bool:
            status, _ = client.execute("${ssh} 'ls /run/systemd/ask-password/ask.* >/dev/null 2>&1'")
            return status == 0

        def answer(secret):
            # Answer only a live prompt: while cryptsetup is still running Argon2id
            # on a previous answer there is no request, and the agent would exit.
            retry(prompt_pending)
            client.execute(f"echo '{secret}' | timeout 60 ${ssh} -tt systemd-tty-ask-password-agent --query")

        for boot in ("first cold boot", "second cold boot"):
            with subtest(f"{boot}: waits locked, then unlocks over initrd SSH"):
                server.crash()
                server.start()
                retry(initrd_ssh_up)

                time.sleep(15)
                client.succeed("${ssh} 'test ! -e /dev/mapper/cryptroot'")
                client.succeed("${ssh} '! systemctl is-active --quiet initrd-root-fs.target'")

                answer("wrong passphrase")
                client.succeed("${ssh} 'test ! -e /dev/mapper/cryptroot'")

                answer("${passphrase}")
                server.wait_for_unit("multi-user.target")
                server.succeed("mount | grep -q '/dev/mapper/cryptroot on / type ext4'")
                server.succeed("grep -qx canary /canary")
                client.fail("nc -z -w 3 server 2222")

        curl = "curl -sS --max-time 90 --cacert /etc/unlock-ca.crt"

        with subtest("HTTPS unlock page: PQ-only TLS, wrong then correct passphrase"):
            server.crash()
            server.start()
            retry(lambda _: client.execute("nc -z server 443")[0] == 0)
            retry(prompt_pending)
            status = client.succeed(f"{curl} --curves X25519MLKEM768 https://server/api/status")
            print(status)
            assert '"state":"awaiting"' in status and '"host":"server"' in status
            # Classical-only clients are refused: X25519MLKEM768 is the only group.
            client.fail(f"{curl} --curves x25519 https://server/api/status")
            page = client.succeed(f"{curl} https://server/")
            assert 'id="pass"' in page
            assert "301" in client.succeed("curl -s -o /dev/null -w '%{http_code}' http://server/")
            # Nexus (the hub's HTTPS page) may call the API cross-origin; other pages may not.
            preflight = client.succeed(curl + " -o /dev/null -D - -X OPTIONS -H 'Origin: https://ats.local'"
                + " -H 'Access-Control-Request-Method: POST' https://server/api/unlock").lower()
            assert " 204" in preflight and "access-control-allow-origin: https://ats.local" in preflight, preflight
            foreign = client.succeed(curl + " -o /dev/null -w '%{http_code}' -H 'Origin: https://evil.example'"
                + " -H 'Content-Type: application/json' https://server/api/unlock -d @/etc/unlock-right.json")
            assert foreign == "403", foreign
            assert prompt_pending(None), "a refused origin must leave the prompt untouched"
            post = f"{curl} -H 'Content-Type: application/json' https://server/api/unlock -d @/etc/"
            # Three wrong passphrases: with systemd's default of 3 tries (the
            # cached retry counts too) the boot would fail; tries=0 keeps waiting.
            for attempt in range(3):
                wrong = client.succeed(post + "unlock-wrong.json")
                print(wrong)
                assert '"result":"rejected"' in wrong, (attempt, wrong)
                retry(prompt_pending)
            failed = client.succeed("${ssh} 'systemctl --failed --no-legend'")
            assert "systemd-cryptsetup" not in failed, failed
            ok = client.succeed(post + "unlock-right.json")
            print(ok)
            assert '"result":"accepted"' in ok
            server.wait_for_unit("multi-user.target")
            server.succeed("grep -qx canary /canary")
            client.fail("nc -z -w 3 server 443")
            # The passphrase never reaches the journal (initrd logs included).
            server.fail("journalctl -b --no-pager | grep -F '${passphrase}'")
            server.fail("journalctl -b --no-pager | grep -F 'wrong horse'")

        with subtest("initrd SSH negotiates hybrid post-quantum key exchange"):
            server.crash()
            server.start()
            retry(initrd_ssh_up)
            kex = client.succeed("${ssh} -v true 2>&1 | grep 'kex: algorithm' || true")
            assert "mlkem768x25519-sha256" in kex, kex
            answer("${passphrase}")
            server.wait_for_unit("multi-user.target")
      '';
  }
)
