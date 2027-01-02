# Machine Management

***These notes are still a work-in-progress and are currently largely for my personal use only.***

## Home-Manager Example

This repo uses [Determinate Nix](https://determinate.systems/nix) for standalone (non-NixOS) machines. Determinate Nix automatically enables flakes and `nix-command`, and manages `/etc/nix/nix.conf`. If Determinate is already installed, keep that installation and skip the installer step; `anix-upgrade` does not reinstall or upgrade Nix.

1. Install Nix (Determinate):
```bash
curl --proto '=https' --tlsv1.2 -sSf -L https://install.determinate.systems/nix | sh -s -- install
```

2. Add cache settings for anixpkgs to Determinate's supported custom configuration file, `/etc/nix/nix.custom.conf`:
```nix
extra-substituters = https://github-public.cachix.org
extra-trusted-public-keys = github-public.cachix.org-1:xofQDaQZRkCqt+4FMyXS5D6RNenGcWwnpAXRXJ2Y5kc=
narinfo-cache-positive-ttl = 0
narinfo-cache-negative-ttl = 0
```

Do not edit Determinate's generated `/etc/nix/nix.conf`. Restart the daemon after changing the custom file:

```bash
sudo systemctl restart nix-daemon.service
```

For an authenticated cache, keep credentials in a stable mutable file such as
`/etc/determinate/netrc.custom`, then add it to the existing
`/etc/determinate/config.json` without discarding any other settings:

```json
{
  "authentication": {
    "additionalNetrcSources": [
      "/etc/determinate/netrc.custom"
    ]
  }
}
```

The source file must exist, must not be in `/nix/store`, and should be readable
only by root. Restart `nix-daemon.service` after changing either file.

3. Bootstrap Home Manager, placing the configuration at
`~/.config/home-manager/home.nix`. `anix-upgrade` subsequently runs the Home
Manager release and Nixpkgs revision pinned by the selected anixpkgs tree, so a
host-installed Home Manager version or channel cannot drift from a current
flake-based target. Older channel-based targets retain the installed Home
Manager command as a compatibility path for downgrades.

Example `home.nix` file for personal use:

```nix
{ config, pkgs, lib, ... }:
let
  user = "andrew";
  homedir = "/home/${user}";
  anixsrc = ./path/to/sources/anixpkgs/.;
  claudeDefaults = import "${anixsrc}/pkgs/nixos/claude-defaults.nix";
in with import "${anixsrc}/pkgs/nixos/dependencies.nix"; {
  home.username = user;
  home.homeDirectory = homedir;
  programs.home-manager.enable = true;

  imports = [
    "${anixsrc}/pkgs/nixos/components/opts.nix"
    "${anixsrc}/pkgs/nixos/components/base-pkgs.nix"
    "${anixsrc}/pkgs/nixos/components/base-dev-pkgs.nix"
    "${anixsrc}/pkgs/nixos/components/claude-agent.nix"  # omit if not using Claude Code
    "${anixsrc}/pkgs/nixos/components/x86-rec-pkgs.nix"
    "${anixsrc}/pkgs/nixos/components/x86-graphical-pkgs.nix"
    "${anixsrc}/pkgs/nixos/components/x86-graphical-dev-pkgs.nix"
    "${anixsrc}/pkgs/nixos/components/x86-graphical-rec-pkgs.nix"
  ];

  mods.opts.standalone = true;
  mods.opts.homeDir = homedir;
  mods.opts.homeState = "23.05";
  mods.opts.browserExec = "google-chrome-stable";

  mods.claude = {
    marketplaces = claudeDefaults.marketplaces;
    plugins = claudeDefaults.plugins;
    permissionsAllow = claudeDefaults.permissionsAllow;
    skills = claudeDefaults.skills;
    mcpServers = [ claudeDefaults.mcpServers.notion claudeDefaults.mcpServers.wiki ];
    graphical = true;
  };
}

```

`*-rec-*` packages can be removed for non-recreational use.

Symlink to `~/.config/home-manager/home.nix`.

Corresponding `~/.bashrc`:

```bash
. "$HOME/.nix-profile/etc/profile.d/hm-session-vars.sh"
# alias code='codium'
# eval "$(direnv hook bash)"
```

Determinate Nix manages the shell environment setup automatically, so the manual `NIX_PATH` export is no longer needed.

### Claude Code status line & on-change upgrade hooks

Machines that import `components/claude-agent.nix` (either via `pc-base.nix` or a
standalone `home.nix` as above) get two extra behaviors for free — no additional
options need to be set:

- **Status line.** The generated `~/.claude/settings.json` sets a
  [status line](https://code.claude.com/docs/en/statusline) (see
  `pkgs/nixos/res/claude-statusline.sh`) showing a colored context-usage bar
  (with a `⚠200k+` marker), 5-hour / 7-day rate-limit warnings when usage climbs,
  and the model, effort level, and session cost. It is written into the
  `statusLine` key by the `claude-settings-update` user service.

- **On-change upgrade hooks.** `claude-agent.nix` registers a `claude-setup`
  hook via the generic `mods.upgradeHooks` mechanism (declared in
  `components/upgrade-hooks.nix`, which `claude-agent.nix` imports itself, so it
  is available even in a standalone `home.nix`). After an `anix-upgrade`, the
  `claude-setup` script re-runs **only if its content changed** (new plugins,
  marketplaces, or MCP servers) — its `gh auth login` prompt is skipped
  automatically when run non-interactively. If no user systemd manager is
  running, Home Manager runs changed hooks during activation instead.

Codex uses the same `marketplaces` and `plugins` list structure through
`machines.codex` (or `mods.codex` in a standalone Home Manager configuration).
`codex-setup` installs the configured plugins after a change, and
`codex-update` refreshes their marketplaces. Both agents install EGM by default;
its skills run when selected in Codex or invoked with `/egm:` in Claude Code.

To add your own hook from any leaf module, append to `mods.upgradeHooks`:

```nix
mods.upgradeHooks = [
  {
    name = "my-hook";               # systemd unit: upgrade-hook-my-hook
    watch = [ someScriptDerivation ]; # store paths whose content, if changed, triggers the hook
    command = "${someScriptDerivation}/bin/do-thing";
    description = "Runs do-thing when someScriptDerivation changes";
  }
];
```

Each hook becomes a `oneshot` user service whose `ExecStart` script embeds every
`watch` store path. Because that script's own store hash then depends on the
watched content, home-manager only re-runs the unit during the
`nixos-rebuild`/`home-manager switch` that `anix-upgrade` performs **when a
watched path actually changed** — no manual diffing. Inspect a run with
`journalctl --user -u upgrade-hook-<name>`.

## Personal Machine Installation Instructions

*Sources*

- https://nixos.wiki/wiki/NixOS_Installation_Guide
- https://alexherbo2.github.io/wiki/nixos/install-guide/

1. Build the installation ISO with `nix build .#nixosConfigurations.installer-personal.config.system.build.isoImage`
2. Plug in a USB stick large enough to accommodate the image.
3. Find the right device with `lsblk` or `fdisk -l`. Replace `/dev/sdX` with the proper device (do not use `/dev/sdX1` or partitions of the disk; use the whole disk `/dev/sdX`).
4. Burn ISO to USB stick with `dd if=result/iso/[...]linux.iso of=/dev/sdX bs=4M status=progress conv=fdatasync`
5. On the new machine, one-time boot UEFI into the USB stick on the computer (will need to disable Secure Boot from BIOS first)
6. Login as the user `andrew`
7. Connect to the internet
8. Within the installer, run `sudo anix-install`
9. If everything went well, reboot
10. On the next reboot, login as user `andrew` again
11. Connect to the internet
12. Run `anix-init` to set up cloud sync and SSH keys, then follow the printed next steps
13. After `anix-upgrade`, run `anix-state status`: app data restores itself (see [App State: Backup and Restore](#app-state-backup-and-restore))
14. Enjoy!

## JetPack Machine Installation Instructions

1. Ensure that the device has UEFI firmware installed. See https://github.com/anduril/jetpack-nixos.
2. Build the installation ISO with `nix build .#nixosConfigurations.installer-jetpack.config.system.build.isoImage`
3. Plug in a USB stick large enough to accommodate the image.
4. Find the right device with `lsblk` or `fdisk -l`. Replace `/dev/sdX` with the proper device (do not use `/dev/sdX1` or partitions of the disk; use the whole disk `/dev/sdX`).
5. Burn ISO to USB stick with `dd if=result/iso/[...]linux.iso of=/dev/sdX bs=4M status=progress conv=fdatasync`
6. Insert the USB drive into the Jetson device. On the AGX devkits, I've had the best luck plugging into the USB-C slot above the power barrel jack. You may need to try a few USB options until you find one that works with both the UEFI firmware and the Linux kernel.
7. Press power / reset as needed. When prompted, press ESC to enter the UEFI firmware menu. In the "Boot Manager", select the correct USB device and boot directly into it.
8. Connect to the internet
9. Within the installer, run `sudo anix-install`
10. If everything went well, reboot
11. On the next reboot, login as user `andrew` again
12. Connect to the internet
13. Run `anix-init` to set up cloud sync and SSH keys, then follow the printed next steps. After `anix-upgrade`, check `anix-state status` (see [App State: Backup and Restore](#app-state-backup-and-restore))
14. Enjoy!

## App State: Backup and Restore

Apps whose data must survive a reinstall declare it in `machines.appState` (see [`pkgs/nixos/app-state.nix`](https://github.com/goromal/anixpkgs/blob/master/pkgs/nixos/app-state.nix)). Feature modules add the entries for the apps they enable, for example in `pkgs/nixos/features/services.nix`:

```nix
machines.appState.tester = {
  liveDir = config.services.tester.dataDir;  # default: ~/<cloud dir>/<subdir>
  units = [ "tester.service" ];              # held back until the state is restored
  sqlite = [ "tester.db" ];                  # snapshotted and integrity-checked
};
```

Each entry is stored at `<cloudDir>/<subdir>` (default `data/<name>`, so `box:data/tester`) and gets:

- **`anix-state-restore-<name>.service`**, which runs before the app's `units` and records the outcome in `<liveDir>/.anix-state/restored`:
  - marker present: nothing to do (every boot after the first);
  - data present but no marker: *adopted* as is (an existing machine);
  - empty: *restored* from the cloud, with each database integrity-checked before it is moved into place;
  - nothing in the cloud: *fresh*, the app starts empty;
  - no rclone config or no network: the unit **fails and the app does not start**, rather than starting empty.
- **`<name>-backup`**, an orchestrator job (midnight by default; `schedule` changes it). It refuses to run until the marker exists, so a fresh machine cannot overwrite a good backup with an app's empty first-start state. It uploads a consistent `sqlite3 .backup` snapshot of each database. State that lives outside the rcrsync directory (`liveDir` such as `/var/lib/vikunja`, limited to `include` paths) is staged into it first.
- bitd targets: `backup_freshness` fails when a backup is more than 36 h old, and the `restore_drill` regression (`bitctl run restore_drill --wait`) downloads every database backup and checks its integrity.

### Cloud Directory Drift

Each `machines.base.cloudDirs` entry gets a bitd health check, `sync_<name>`, that compares it with the cloud every 30 minutes, or every 6 hours for Box, whose request limit a frequent check would use up. It warns (yellow in bitctl and Nexus) when the two differ, naming the files and the `rcrsync` command that loses nothing, if there is one. It never transfers anything. The machine's Health Checks page (`/bit/`) shows every check and can rerun one after a fix. Set `syncCheck = false` for a directory that is not meant to match as a whole, and list the parts that are in `syncCheckSubdirs`; each becomes its own check.

`home_coverage` warns about files in the home directory that no `cloudDirs` entry covers, totalled per top-level entry. Paths that are fine to lose or kept safe elsewhere go in the machine's ignore list, `~/configs/home-coverage/<hostname>/ignore.txt` (one path per line, relative to the home directory). Edit it in that machine's RCRSync UI, which also pushes it to the cloud; the checks reread it on every run, so nothing needs redeploying. The `sync_*` checks skip the same paths, so `secrets/google` leaves that folder out of `sync_secrets`; rcrsync still transfers it. `sync_configs` compares only this machine's list, not the other machines'. `services.bitd.plugins.home_coverage.settings.ignore` holds the entries every machine shares (default: `dev` and `sources`).

### Setting up a new machine

Restores run by themselves once `~/.config/rclone/rclone.conf` exists: before that they fail, holding their apps back, and `anix-state-retry.path` starts them (and the apps) as soon as `anix-init` writes the config. `anix-init` itself never deletes an existing directory; `rcrsync init` only adds the cloud files a directory is missing.

```bash
anix-state status   # per app: restored/adopted/fresh/pending, restore unit, last backup
```

Until a machine's state is restored, its backups fail on purpose and bitd's `backup_freshness` and `systemd_units` checks report it.

### Restoring an app on purpose

```bash
sudo anix-state restore tester --force
```

This stops the app's units, moves the current data aside to `<liveDir>.pre-restore-<time>`, restores the latest backup, and starts the units again. To roll back, stop the units and move the saved directory back.

## Optional: Encrypted Root Disk

Both `anix-install` scripts ask `Encrypt the root disk with LUKS? [y/N]` after partitioning. Answering anything but `y` keeps the plain ext4 root described above.

With `y`:

1. Enter and repeat the disk passphrase at the installer console. It is needed at every boot, so store it somewhere that does not depend on this machine (or ATS) being up.
2. The installer creates a LUKS2 volume (AES-XTS-512, Argon2id with 1 GiB memory, 4 iterations, 4 threads) and refuses to continue if the header does not record exactly those parameters. The ext4 filesystem inside keeps the `NixOS` label, and `nixos-generate-config` writes the `boot.initrd.luks.devices` entry into the hardware file.
3. On each boot the machine waits for the passphrase. Without `machines.features.remoteUnlock`, type it at the local console. With it, unlock over the network (see [Unlocking a locked machine](#unlocking-a-locked-machine)). The initrd has its own SSH host key, so clients see a different key on port 2222 than on port 22.
4. After the first boot, back up the LUKS header to storage off the machine:
   ```bash
   sudo cryptsetup luksHeaderBackup /dev/<root-partition> --header-backup-file <file>
   ```

### Making an encrypted machine remotely unlockable

A freshly encrypted machine unlocks only at its console until it gets `machines.features.remoteUnlock`. To unlock it over the network (Nexus, browser, or SSH):

1. Reserve its wired MAC address in the router's DHCP settings, and put the reserved address in `~/secrets/<host>/i.txt` (synced). The initrd gets its address by DHCPv4, and the unlock certificate names this address.
2. In the machine's configuration (`pkgs/nixos/configurations/<machine>.nix`):
   ```nix
   machines.features.remoteUnlock = {
     enable = lib.mkForce true;
     https.enable = true; # browser and Nexus unlock; SSH works without it
   };
   ```
   If its wired network card needs a driver that is not built into the kernel, add it to `remoteUnlock.kernelModules` (the Jetson profile already lists the Orin NX and AGX drivers).
3. Deploy (`anix-upgrade --local`). The first deploy creates the initrd SSH host key and a self-signed placeholder certificate, and records the initrd's public key in `~/secrets/<host>/`.
4. Sign the unlock page's certificate with the local CA: `sudo fde-unlock-cert`. Then deploy again so the new certificate reaches the initrd.
5. Reboot and unlock it once each way: from Nexus or `https://<its IP>/`, and with `anix-unlock <host>`.

On Jetsons, use remote unlock: their console is the serial port (`ttyTCU0`), so a keyboard and monitor never see the passphrase prompt.

### Encrypting an existing machine in place

An installed machine's root partition can be encrypted without reinstalling, from a one-shot maintenance boot (`machines.fdeMaintenance`). The whole partition is rewritten, used or not, at roughly 200–500 MiB/s. Back up first: an interruption is resumable, but a failing disk is not.

1. Generate a LUKS UUID (`uuidgen`). In the machine's hardware file, add the LUKS device and move root onto it:
   ```nix
   boot.initrd.luks.devices.cryptroot = {
     device = "/dev/disk/by-uuid/<new-uuid>";
     allowDiscards = true;
   };
   fileSystems."/".device = "/dev/mapper/cryptroot";
   ```
2. In its configuration, enable the maintenance entry (and `remoteUnlock` to run the session over SSH; otherwise it runs on `consoleTty`):
   ```nix
   machines.fdeMaintenance = {
     enable = true;
     device = "/dev/disk/by-id/<root-partition>"; # ls -l /dev/disk/by-id
     luksUuid = "<new-uuid>";
     consoleTty = "/dev/tty1"; # "/dev/ttyTCU0" on Jetsons
   };
   ```
3. In one sitting, since an unplanned reboot in between waits for a disk that is not encrypted yet: run `anix-upgrade --local --boot`, set up remote unlock (see above) if wanted, run `sudo bootctl set-oneshot <entry>` with the entry ID of the `fde-maintenance` entry from `bootctl list`, and reboot.
4. In the maintenance initrd, run `ssh -t -p 2222 root@<ip> fde-session` (or use the console). It checks the filesystem read-only, asks for `ENCRYPT`, shrinks the filesystem by 64 MiB, asks for the passphrase twice, and encrypts with a progress line. Detach with `Ctrl-b d`; `Ctrl-C` pauses, and rerunning `fde-session` resumes after asking for the passphrase once. When it finishes, it verifies the header and reboots into the encrypted system.
5. Unlock it, then remove the `machines.fdeMaintenance` block, deploy, and back up the LUKS header to `~/secrets/<host>/` (step 4 of the list above).

### Unlocking a locked machine

A machine with `machines.features.remoteUnlock` (plus `https.enable` for the browser routes) waits at its unlock prompt indefinitely after any boot, including a power cut. Any of these unlocks it:

- **Nexus:** a locked machine shows **awaiting unlock** with an **Unlock** button. Clicking **Reboot** on it offers **Reboot and unlock**, so one passphrase entry covers the whole reboot. The passphrase stays in that browser tab and goes straight to the machine's early-boot page, never through the hub. Nexus must be open over HTTPS, for example `https://192.168.50.194/nexus/`.
- **If the Nexus hub itself is locked:** an already-open Nexus tab notices that the hub stopped answering, checks the encrypted machines' unlock pages directly, and still offers **Unlock** for the hub. A fresh or reloaded tab can't load Nexus then, so use one of the next two routes.
- **Browser:** open the machine's own address, `https://<its IP>/`. While locked, it serves the unlock page (`anix-unlock <host> --url` prints the address). Any device that trusts the local CA works, including phones.
- **SSH:** `anix-unlock <host>` from any anixpkgs machine. It reads the address from `~/secrets/<host>/i.txt` and pins the initrd's host key from `~/secrets/<host>/initrd_ssh_host_ed25519_key.pub`, which the machine records there on every switch. It then runs `systemd-tty-ask-password-agent --query` in the initrd.

Wrong passphrases count against a limit of 5 per 10 minutes on the unlock page; after that it refuses attempts until the window passes. SSH and the console are unaffected.

### Safeguards

`anix-upgrade` refuses an upgrade whose next boot would wait for a disk that is not there:

- A machine booted from an encrypted root is not switched to a configuration without that LUKS device, for example a release that predates its encryption. Override with `ANIX_UPGRADE_ALLOW_NO_LUKS=1`.
- A machine is not switched to a configuration that boots from a LUKS device it does not have, for example a LUKS entry added to an unencrypted machine's hardware file by mistake. The exception is the device that the configuration's `machines.fdeMaintenance` entry is set up to create during an in-place encryption. Override with `ANIX_UPGRADE_ALLOW_MISSING_LUKS=1`.

Each machine always builds its own configuration (`nixosConfigurations.<hostname>`), so one machine never receives another's system.

Every install also creates the initrd SSH host key at `/etc/secrets/initrd/ssh_host_ed25519_key`. `remoteUnlock` needs it whenever a machine's bootloader is installed; machines installed earlier generate it on their next activation (`anix-upgrade` without `--boot`).

## Upgrading NixOS versions with `anixpkgs`

NixOS machines managed via the flake do not require channel updates. The flake's locked inputs (pinned nixpkgs, home-manager) handle all version management automatically.

Simply run:

```bash
anix-upgrade [source specification] --local --boot
```

`anix-upgrade` reads `NIXOS_REBUILD_MODE` from the selected source tree. Current trees set it to `flake` and rebuild the matching hostname from `nixosConfigurations`. Older releases have no marker, so `anix-upgrade` prepares their legacy channels and selects the matching configuration under `pkgs/nixos/configurations/` (falling back to `/etc/nixos/configuration.nix` for nonstandard layouts). This means selecting an older tag or commit remains a supported downgrade path after the migration, including on machines installed without legacy channels or an `/etc/nixos` symlink.

### One-time migration to Determinate Nix

If your machine was set up before the Determinate Nix migration, the first `anix-upgrade` run uses the old script (channel-based rebuild) and installs the new `anix-upgrade` as part of the rebuilt system. **Run `anix-upgrade` a second time** to complete the migration — the new script sees the target tree's `flake` marker, uses `nixos-rebuild --flake`, and applies the Determinate NixOS module.

Determinate manages `/etc/nix/nix.conf`; declarative `nix.settings` are written to
`/etc/nix/nix.custom.conf` and included by the managed file. It also synthesizes
`/nix/var/determinate/netrc`. Existing cache credentials belong in the mutable
`/etc/nix/netrc`, which is registered through
`machines.base.additionalNetrcSources` and merged into the synthesized file.
The default configuration creates an empty root-only file when none exists and
preserves the contents of an existing file.

## Build a JetPack Installer ISO

Cross-compiled from x86_64. Requires `binfmt` support for aarch64 (enabled by default on NixOS with `boot.binfmt.emulatedSystems`).

```bash
nix build .#nixosConfigurations.installer-jetpack.config.system.build.isoImage
```

```bash
dd if=result/iso/[...]linux.iso of=/dev/sdX bs=4M status=progress conv=fdatasync
```

## Build a NixOS ISO Image

Use the flake-based installer target (same as the personal installer above):

```bash
nix build .#nixosConfigurations.installer-personal.config.system.build.isoImage
```

```bash
sudo dd if=result/iso/[...]linux.iso of=/dev/sdX bs=4M conv=fsync status=progress
```

## Local SSL Setup for HTTPS Access

For machines configured with `runWebServer = true` (like ATS), you can enable HTTPS access from devices on your local network (especially phones) to avoid browser security warnings.

### Quick Start

1. **Generate SSL certificates** on the server:
   ```bash
   generate-local-ssl-certs
   ```

   The script will auto-detect your LAN IP address and create certificates in `~/secrets/vpn/`.

   If you need to specify a different IP address:
   ```bash
   generate-local-ssl-certs 192.168.1.100
   ```

2. **Install the CA certificate on your client devices**:

   Transfer `~/secrets/vpn/rootCA.pem` to your phone and install it:

   **Android:**
   - Settings → Security → Encryption & credentials → Install a certificate
   - Choose "CA certificate" and select `rootCA.pem`
   - Give it a name like "ATS Local CA"

   **iPhone/iPad:**
   - Email or AirDrop `rootCA.pem` to your device
   - Open the file to install the profile
   - Settings → General → VPN & Device Management → Install the profile
   - Settings → General → About → Certificate Trust Settings → Enable full trust

3. **Access your server via HTTPS**:
   ```
   https://ats.local:443
   ```

   Or use HTTP if you prefer (no automatic redirect):
   ```
   http://ats.local:80
   ```

### How It Works

- The nginx server listens on **both** HTTP (port 80) and HTTPS (port 443)
- There is **no automatic redirect** from HTTP to HTTPS - both protocols are supported
- The certificates are valid for:
  - `[hostname].local` (e.g., `ats.local`)
  - `*.[hostname].local` (wildcard for subdomains)
  - `localhost`, `127.0.0.1`, and your LAN IP address
- Certificates are stored in `~/secrets/vpn/` and backed up by `rcrsync`
- Certificates expire after ~825 days and can be regenerated anytime

### Regenerating Certificates

If your server IP changes or certificates expire:
```bash
generate-local-ssl-certs [new-ip-address]
```

The script will backup old certificates and create new ones. You won't need to reinstall the CA on your devices if you're replacing server certificates signed by the same CA.

### Troubleshooting

**SSL warnings still appear:**
- Verify you installed `rootCA.pem` (the CA certificate), not `chain.pem`
- On iOS, ensure you enabled full trust in Certificate Trust Settings
- Try clearing browser cache or restarting the browser

**Connection refused:**
- Check firewall allows ports 80 and 443: `sudo iptables -L -n | grep -E '80|443'`
- Verify nginx is running: `systemctl status nginx`

See [Local SSL Setup](./local-ssl-setup.md) for complete documentation.

## Vikunja Task Management (ATS Only)

ATS machines automatically include [Vikunja](https://vikunja.io/), an open-source task management system designed for collaboration between you and Claude Code.

### Accessing Vikunja

Once your ATS machine is running, Vikunja is accessible at:
- **Web UI (HTTPS)**: `https://ats.local:3457/`
- **Web UI (HTTP)**: `http://ats.local:3457/`
- **API**: `https://ats.local/vikunja/api/v1/` or `http://ats.local/vikunja/api/v1/`

The web UI is mobile-friendly and served through nginx on port 3457 with both HTTP and HTTPS support. The API is accessible at `/vikunja/` on the default ports (80/443) due to how the frontend is built in nixpkgs.

**Note**: For HTTPS access to work without certificate warnings, you need to install the SSL certificate on your client devices. See the [Local SSL Setup](#local-ssl-setup-for-https-access) section above.

### Initial Setup

1. **Create your first user** (registration is disabled after first use for security):
   ```bash
   # Open https://ats.local:3457/ in a browser and register
   # After registration, the service will reject new registrations
   ```

2. **Get your API token** for MCP integration:
   - Log in to Vikunja
   - Go to Settings → API Tokens
   - Create a new token and save it securely

3. **Configure Claude Code MCP** (see [MCP Integration](#mcp-integration) section below)

### Using Vikunja with Claude Code

Once you've configured the MCP integration (see below), Claude Code can directly interact with your Vikunja tasks during conversations.

#### Typical Workflow

**You (via Web/Phone)**:
1. Open `https://ats.local:3457/` on your device
2. Create projects for different areas (e.g., "Development", "Personal", "Research")
3. Create tasks with descriptions, priorities, and due dates
4. Review and comment on tasks Claude has worked on

**Claude Code (via MCP)**:
1. Lists your tasks when you start a conversation: "What should I work on?"
2. Creates subtasks as it breaks down complex work
3. Updates task status and adds progress comments
4. Marks tasks complete when finished
5. Creates new tasks for follow-up work or issues discovered

#### Example Interactions

- **You**: "What tasks do I have in the Development project?"
  - Claude lists all tasks with their status, priority, and descriptions

- **You**: "Work on task 42"
  - Claude reads the task details and gets to work
  - Creates subtasks for each step
  - Adds comments with progress updates
  - Marks task complete when done

- **You**: "Create a task to implement user authentication with JWT"
  - Claude creates the task with a detailed description
  - Can immediately start working on it if requested

### MCP Integration

The Vikunja MCP server (`vikunja-mcp-server`) is automatically installed on ATS machines and provides direct integration between Claude Code and Vikunja.

#### Getting Your API Token

1. Log in to Vikunja at `https://ats.local:3457/`
2. Go to Settings → API Tokens
3. Click "Create new token"
4. Copy the generated token (you won't be able to see it again!)

#### Configuring Claude Code

**Option 1: Automatic Configuration (Recommended)**

The easiest way is to store your API token in `~/secrets/vikunja/secrets.json` on the ATS machine:

```json
{
  "token": "your-api-token-here"
}
```

After adding the token, rebuild your system configuration to install the MCP server:
```bash
anix-upgrade --local
```

Then run the `claude-setup` script to register the MCP server:
```bash
claude-setup
```

The setup script will automatically:
- Install Claude Code plugins
- Register the Vikunja MCP server using your token from `~/secrets/vikunja/secrets.json`
- Configure other development tools (gh CLI, etc.)

To verify the MCP server is registered:
```bash
claude mcp list
```

**Manual MCP Configuration**

If you need to manually configure the Vikunja MCP server (without using `claude-setup`), you can use:

```bash
claude mcp add -s user \
  -e VIKUNJA_URL=https://ats.local:3457 \
  -e VIKUNJA_API_TOKEN=your-token-here \
  -- vikunja /run/current-system/sw/bin/vikunja-mcp-server
```

**Note**: Use HTTPS (`https://ats.local:3457`) for the URL to ensure secure API access.

#### Available MCP Tools

Once configured, Claude Code has native access to these Vikunja tools:
- `vikunja_list_projects`, `vikunja_get_project` - Browse and view projects (lists are compact summaries unless `compact=false`)
- `vikunja_create_project` - Create a project, optionally under a parent project
- `vikunja_list_tasks`, `vikunja_get_task` - View tasks; lists cover every page and include related task IDs
- `vikunja_create_task` - Create a task with optional priority, due date, and parent task (subtask)
- `vikunja_create_tasks` - Create a tree of tasks with nested subtasks in one call
- `vikunja_add_task_relation`, `vikunja_delete_task_relation` - Link tasks (subtask, precedes, blocking, related, ...)
- `vikunja_update_task` - Update task fields (title, description, priority, etc.); unspecified fields are preserved
- `vikunja_complete_task` - Mark tasks as done
- `vikunja_delete_task` - Permanently delete a task
- `vikunja_add_comment`, `vikunja_get_comments` - Add and view task comments

New tasks always get an explicit position. Vikunja 2.3.0 fails the 25th
default-position task in a project with a `task_positions` UNIQUE-constraint
500, so tasks created outside the MCP server should also pass `position`.

#### Usage Examples

With the MCP server configured, you can interact with Vikunja directly in Claude Code:

- "What tasks do I have in the Development project?"
- "Create a task in project 5 to implement user authentication"
- "Add a comment to task 42 with the latest progress"
- "Mark task 15 as complete"
- "Update task 23's priority to high"

### Data Location

- **Database**: `/var/lib/vikunja/vikunja.db` (SQLite)
- **Files**: `/var/lib/vikunja/files/`
- **Logs**: `/var/lib/vikunja/logs/`
- **Configuration**: `/etc/vikunja/config.yml`

### Backup

The database and attachments (`vikunja.db`, `files/`) are app state: the nightly `vikunja-backup` job stages a consistent snapshot into `~/data/vikunja` and uploads it to `box:data/vikunja`, and a fresh machine restores them before Vikunja starts. See [App State: Backup and Restore](#app-state-backup-and-restore). Trigger a backup with `sudo systemctl start vikunja-backup.service`.

### Architecture

Vikunja is served through nginx as a reverse proxy with HTTPS support:
- Vikunja serves both the web UI and API from a single service on internal port 3456
- Frontend accessible at `https://ats.local:3457` (HTTPS) or `http://ats.local:3457` (HTTP)
- API accessible at `https://ats.local/vikunja/api/v1/` (HTTPS) or `http://ats.local/vikunja/api/v1/` (HTTP)
- Internal port: 3456 (centrally managed in `service-ports.nix`)
- External ports: 3457 (frontend with HTTPS/HTTP), 80/443 (API via `/vikunja/`)
- SSL certificates: Same self-signed certificates as main web server (`~/secrets/vpn/`)

The nixpkgs Vikunja frontend is built with `/vikunja/` as the hardcoded API base path, so we serve the frontend on port 3457 while also proxying `/vikunja/` on ports 80/443 for API access. Both HTTP and HTTPS are supported without forced redirects.

## Navidrome Music Server (ATS Only)

ATS machines automatically include [Navidrome](https://www.navidrome.org/), a self-hosted music streaming server compatible with the [Subsonic API](https://www.navidrome.org/docs/developers/subsonic-api/).

### Accessing Navidrome

Once your ATS machine is running, Navidrome's web UI is accessible at:
- **Web UI (HTTPS)**: `https://ats.local/navidrome/`
- **Web UI (HTTP)**: `http://ats.local/navidrome/`

It is served through nginx as a reverse proxy on the default ports (80/443) under the `/navidrome` path. The web UI is mobile-friendly.

**Note**: For HTTPS access to work without certificate warnings, you need to install the SSL certificate on your client devices. See the [Local SSL Setup](#local-ssl-setup-for-https-access) section above.

### Initial Setup

On your **first visit** to `https://ats.local/navidrome/`, Navidrome prompts you to create an admin account. Create it, then log in. (There is no separate registration step — the first account becomes the administrator.)

### Adding Music

**Navidrome has no upload button in its web UI** — it is a streaming server that *scans a folder* for music. To add songs you copy files into the music folder on the server, then let Navidrome scan them.

The music folder is `~/data/navidrome/music` on ATS (owned by `andrew:dev`). Copy files into it however is convenient, for example:

```bash
# From your local machine, copy an album or directory over:
rsync -av "My Album/" andrew@ats.local:~/data/navidrome/music/

# Or a single file:
scp song.flac andrew@ats.local:~/data/navidrome/music/
```

Navidrome automatically rescans the folder on a schedule and picks up new files; you can also force an immediate scan from the web UI under **Settings → (gear menu) → Quick Scan / Full Scan**. Supported formats include MP3, FLAC, OGG, M4A/AAC, WAV, and more — metadata (artist/album/track/cover art) is read from the files' tags.

> **Don't add music via the cloud copy.** `~/data` is mirrored to `box:data`, but the nightly backup runs `rcrsync override data navidrome` (local → cloud, overwriting the cloud copy). Files added to the cloud side would be wiped on the next backup. Always add music to the folder on the server itself.

### Connecting Third-Party Client Apps

Because Navidrome implements the **Subsonic API**, you can stream your library from any Subsonic-compatible app instead of (or in addition to) the web UI. Popular clients:

- **Android**: [Symfonium](https://symfonium.app/), [DSub](https://f-droid.org/packages/github.daneren2005.dsub/), [Substreamer](https://substreamerapp.com/), [Tempo](https://github.com/CappielloAntonio/tempo)
- **iOS**: [play:Sub](https://michaelsapps.dk/playsubapp/), [substreamer](https://substreamerapp.com/), [Amperfy](https://github.com/BLeeEZ/amperfy)
- **Desktop / cross-platform**: [Feishin](https://github.com/jeffvli/feishin), [Sonixd](https://github.com/jeffvli/sonixd), [Supersonic](https://github.com/dweymouth/supersonic)

In the client, add a new **Subsonic / Navidrome server** with these settings:

| Setting | Value |
|---|---|
| **Server URL / Address** | `http://ats.local/navidrome` (or `https://ats.local/navidrome`) |
| **Username** | your Navidrome account username |
| **Password** | your Navidrome account password |

Notes:
- Use the base URL **including the `/navidrome` path** — the client appends the Subsonic `/rest/` endpoints itself (the API lives at `http://ats.local/navidrome/rest/`).
- If you use the `https://` URL, the device must trust the ATS self-signed certificate (see [Local SSL Setup](#local-ssl-setup-for-https-access)); the `http://` URL works without it on the LAN.
- `ats.local` is resolved via mDNS, so the client must be on the same LAN as the ATS machine (or have the hostname otherwise reachable).

### Data Location

- **Music library**: `~/data/navidrome/music/`
- **Database & cache**: `~/data/navidrome/` (Navidrome's `navidrome.db` and cache live here)

Both the data folder and the music folder live under `~/data` so they are included in the daily cloud backup.

### Backup

`~/data/navidrome` (music, database, cache) is app state: the nightly `navidrome-backup` job uploads it with `rcrsync override data navidrome`, and a fresh machine restores it before Navidrome starts. See [App State: Backup and Restore](#app-state-backup-and-restore). Trigger a backup with `sudo systemctl start navidrome-backup.service`.

### Architecture

Navidrome is served through nginx as a reverse proxy:
- Runs as the `andrew:dev` user (so the music/data folders live in `~/data` and remain readable by the backup job)
- Internal service listens on `127.0.0.1:4533` (centrally managed in `service-ports.nix`)
- Started with `--baseurl /navidrome` so all URLs are served under the `/navidrome` subpath, proxied on ports 80/443
- SSL certificates: same self-signed certificates as the main web server (`~/secrets/vpn/`)

## Video Downloader (ATS and Jetson)

ATS and Jetson machines include a web UI for downloading videos from YouTube, TikTok, and any other site supported by [yt-dlp](https://github.com/yt-dlp/yt-dlp). Accessible at `https://<hostname>.local/videodl/` (for example, `https://ats.local/videodl/` or `https://jetson-orin-agx.local/videodl/`).

### Cookie Setup (Optional but recommended)

Some sites (including TikTok) require authentication cookies for downloading. YouTube works without cookies for public videos, but cookies may be needed for age-restricted content or to avoid bot-detection.

#### 1. Export cookies from your browser

Use the **Get cookies.txt LOCALLY** browser extension (Chrome/Firefox) to export cookies in Netscape format:

1. Log in to the site (TikTok, YouTube, etc.) in your browser
2. Click the extension icon while on that site
3. Choose **Export** → **Current Site** (or **All Sites** to cover everything at once)
4. Save the file

#### 2. Place cookies.txt on the server

Copy or paste the file contents to:
```
~/configs/VideoDownloader/cookies.txt
```

The directory is created automatically when the service starts. The file is read on each download request, so no restart is needed after updating it.

#### 3. Verify it works

Open `https://<hostname>.local/videodl/` in a browser, paste a video URL, and click **Fetch**.

### Cookie Expiry

Browser cookies expire periodically. When downloads start failing with authentication errors, re-export `cookies.txt` from your browser.

### Architecture

- **Service**: `vdlserver.service` (systemd), port 6060
- **Backend**: `yt-dlp` subprocess, merges to mp4 via ffmpeg
- **Nginx proxy**: `/videodl/` → `http://127.0.0.1:6060/videodl/`
- **Settings**: `~/configs/VideoDownloader/cookies.txt` (syncs via rcrsync)
- **Temp downloads**: `/tmp/ttvd/<token>/` (cleaned up after each transfer)

## Sunshine Game Streaming (Personal Machines)

Personal machines include [Sunshine](https://github.com/LizardByte/Sunshine), a self-hosted game stream host for [Moonlight](https://moonlight-stream.org/) clients. It exposes your `play` games as streamable apps, so you can play them remotely from a phone or tablet.

Sunshine starts automatically with your GNOME graphical session. After a fresh deploy or first boot, a one-time setup is required.

### First-Time Setup

1. **Log out and back in** after the initial deploy. This activates the `input` group membership needed for virtual gamepad/mouse/keyboard input forwarding.

2. **Open the Sunshine web UI** in a browser:
   ```
   https://localhost:47990
   ```
   Accept the self-signed certificate warning.

3. **Create a username and password** when prompted (first launch only).

4. **Pair Moonlight on your phone**:
   - Open Moonlight and select your machine (advertised via Avahi as `atorgesen-panasonic` or `atorgesen-inspiron`)
   - When prompted for a PIN, go to the Sunshine web UI → **PIN** tab and enter it there
   - The pairing completes automatically

5. **Launch a game** from Moonlight. The games from `play` appear as individual apps.
6. **Set up inputs** in Dolphin (by clicking to the controller setup menu). The "Device" to select for "GameCube Controller at Port 1" is *SDL/0/Xbox One S Controller*. You will need to relaunch the game for this to take effect.
7. **Preferred Moonlight Settings**: Low latency is the most important thing:
   1. Resolution: 360p
   2. Frame Rate: 30 FPS
   3. Bitrate: 1.0 Mbps
   4. Touch Mode: Touchpad
   5. On-Screen Controls: Auto
   6. Optimize Game Settings: Yes
   7. Multi-Controller Mode: Single
   8. Swap A/B and X/Y Buttons: No
   9. Play Audio on PC: No
   10. Preferred Codec: Auto
   11. HDR (Beta): No
   12. Frame Pacing Preference: Lowest Latency
   13. Citrix X1 Mouse Support: No
   14. Statistics Overlay: No

### How Memory Card Saving Works

The `play` script handles saves transparently — Sunshine only streams the display, audio, and input. The full save cycle runs on the host as normal:

- Before launch: syncs ROM and memory card from cloud (`rcrsync sync games`)
- After you quit the emulator: copies the memory card back and syncs to cloud

Quitting cleanly (not force-killing) is all that's needed to preserve saves.

### Troubleshooting

**Sunshine not running:**
```bash
systemctl --user status sunshine
systemctl --user start sunshine
journalctl --user -u sunshine -n 50
```

**Moonlight can't find the machine:** Verify Avahi is advertising:
```bash
journalctl --user -u sunshine | grep -i avahi
```
Both devices must be on the same local network.

**Controller input not working:** The `input` group membership requires a fresh login session — log out and back in.

**Display capture errors (`CAP_SYS_ADMIN`):** The NixOS config sets `capSysAdmin = true` which installs a security wrapper on the Sunshine binary. If errors recur after a rebuild, verify:
```bash
getcap $(which sunshine)
# Should show: cap_sys_admin=p
```

## ComfyUI Image Generation (personal-dell)

`personal-dell` runs [ComfyUI](https://github.com/comfyanonymous/ComfyUI), a node-based Stable Diffusion (SDXL) web UI for creating and modifying digital paintings on the GPU. Enabled via `services.comfyui.enable = true` and accessible at:

- **Web UI**: `https://atorgesen-dell.local/comfyui/` (also linked from the services landing page as "ComfyUI")

The service runs in `--lowvram` mode because the RTX 500 Ada has only ~3.7 GB of usable VRAM. SDXL-Turbo / SDXL-Lightning checkpoints are recommended for usable speed; full SDXL base works but is slow.

### Adding Models (manual step — required before first use)

Model checkpoints are **not** packaged in Nix (they are large and user-managed). They live under the service's data directory and must be downloaded manually into the `checkpoints` subfolder:

```bash
mkdir -p /data/andrew/comfyui/models/checkpoints
cd /data/andrew/comfyui/models/checkpoints

# Example: SDXL-Turbo (~6.9 GB), a good fit for low-VRAM
curl -fL -C - -o sd_xl_turbo_1.0_fp16.safetensors \
  "https://huggingface.co/stabilityai/sdxl-turbo/resolve/main/sd_xl_turbo_1.0_fp16.safetensors"
```

ComfyUI rescans the `checkpoints` folder automatically (no service restart needed) — the new model appears in the `Load Checkpoint` node after a page refresh. Other model types go in sibling folders (`models/loras/`, `models/vae/`, `models/controlnet/`, etc.).

### Creating and Modifying Paintings

- **Create**: in the web UI, build (or load) a text→image graph — `Load Checkpoint` → `CLIP Text Encode` (positive/negative) → `KSampler` → `VAE Decode` → `Save Image`. For SDXL-Turbo use `cfg ≈ 1.0`, `steps 1–4`, sampler `euler_ancestral`. Generated images are written to `/data/andrew/comfyui/output/`.
- **Modify**: drop an existing painting into `/data/andrew/comfyui/input/`, then run an img2img or inpaint graph (`Load Image` → `VAE Encode` → `KSampler` with reduced `denoise`).

### Architecture

- **Service**: `comfyui.service` (systemd, user `andrew:dev`), internal port 8188 (centrally managed in `service-ports.nix`)
- **Nginx proxy**: `/comfyui/` → `http://127.0.0.1:8188` (ComfyUI uses relative asset paths, so the subpath works without a dedicated vhost). The location forwards the raw request path (from `$request_uri`, prefix stripped) plus the query string via custom variables, rather than a normal prefix-stripping `proxy_pass`. This preserves the `%2F`-encoded slashes in ComfyUI's `/userdata/{file}` API (e.g. saving `workflows/foo.json`) — a prefix-stripping proxy decodes them and breaks saves with HTTP 405. The path and query are split (`$path?$query`) rather than passing `$request_uri` whole, so the `?` is not percent-encoded into the filename, and `$args` is avoided so the config passes the `gixy` SSRF lint.
- **Data directory**: `/data/andrew/comfyui/` — `models/`, `input/`, `output/`, `custom_nodes/`, `user/` (created automatically via `systemd.tmpfiles`)
- **Asset database**: `/data/andrew/comfyui/user/comfyui.db` (SQLite) — set explicitly with `--database-url` because ComfyUI's default DB path is relative to the read-only Nix store
- **Version**: pinned to ComfyUI **v0.11.0**, the newest release predating the `comfy-aimdo` dependency (a compiled native wheel that does not package cleanly under Nix on Python 3.13). The three frontend asset packages (`comfyui-frontend-package`, `comfyui-workflow-templates`, `comfyui-embedded-docs`) and `spandrel` are packaged in `anixpkgs`.

### Troubleshooting

**Service not running / crash-looping:**
```bash
systemctl status comfyui
journalctl -u comfyui -n 50
```

**Model not showing up:** Confirm the file is in `/data/andrew/comfyui/models/checkpoints/` and refresh the browser. A `comfy_kitchen` import warning in the logs is expected and harmless (fp8/fp4 quantization is disabled; not needed for SDXL).

**Out-of-memory during generation:** Lower the resolution (SDXL-Turbo was trained at 512×512) or batch size; the service already runs `--lowvram`.

## Miscellaneous

### Cloud Syncing

The following mount points are recommended (using [rclone](https://rclone.org/) to set up):

- `dropbox:secrets` -> `rclone copy` -> `~/secrets`
- `dropbox:configs`-> `rclone copy` -> `~/configs`
- `dropbox:Games` -> `rclone copy` -> `~/games`
- `box:data` -> `rclone copy` -> `~/data`
- `box:.devrc` -> `rclone copy` -> `~/.devrc`
- `drive:Documents` -> `rclone copy` -> `~/Documents`

### Music with Tidal

If you haven't already, run:

```bash
install-superdirt
```

Open VSCode, run `sclang` in the terminal (close with `0.exit`), and open up a `.tidal` file and get to work.

Useful commands:

- Install samples with e.g., `tidal-download-samples eddyflux/crate crate`
- When `sclang` is running, associate with the correct audio device with `sc-route-audio`
