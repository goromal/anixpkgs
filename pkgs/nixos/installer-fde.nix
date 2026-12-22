# Root-disk helpers for the installer ISOs' anix-install scripts (flake.nix).
# Encryption is opt-in; answering "no" formats the root exactly as before.
{ pkgs, ... }:
let
  cryptsetup = "${pkgs.cryptsetup}/bin/cryptsetup";
  # Pin the KDF cost: given only --iter-time, cryptsetup quietly lowers memory
  # and threads to hit its time target on slow or memory-constrained hosts.
  luksFormatArgs = "--type luks2 --cipher aes-xts-plain64 --key-size 512 --pbkdf argon2id --pbkdf-memory 1048576 --pbkdf-parallel 4 --pbkdf-force-iterations 4";
in
{
  environment.systemPackages = [
    pkgs.cryptsetup
    (pkgs.writeShellScriptBin "anix-format-root" ''
      # usage: anix-format-root <root-partition> <filesystem-label>
      set -euo pipefail
      ROOT_PART="$1"
      ROOT_LABEL="$2"

      read -rp "Encrypt the root disk with LUKS? [y/N]: " ENCRYPT
      if [[ "$ENCRYPT" != [yY]* ]]; then
        echo "Formatting root partition as ext4..."
        mkfs.ext4 -L "$ROOT_LABEL" "$ROOT_PART"
        exit 0
      fi

      while true; do
        read -rsp "Disk passphrase: " PASS1; echo
        read -rsp "Repeat passphrase: " PASS2; echo
        [ -n "$PASS1" ] && [ "$PASS1" = "$PASS2" ] && break
        echo "Passphrases were empty or did not match; try again."
      done

      echo "Creating LUKS2 volume (the key derivation takes a few seconds)..."
      printf '%s' "$PASS1" | ${cryptsetup} luksFormat -q ${luksFormatArgs} --key-file - "$ROOT_PART"
      DUMP=$(${cryptsetup} luksDump "$ROOT_PART")
      for expected in "Memory:     1048576" "Threads:    4" "Time cost:  4" "cipher: aes-xts-plain64"; do
        if ! grep -qF "$expected" <<<"$DUMP"; then
          echo "Error: LUKS header is missing '$expected'; refusing to continue."
          exit 1
        fi
      done
      printf '%s' "$PASS1" | ${cryptsetup} open --allow-discards --key-file - "$ROOT_PART" cryptroot
      unset PASS1 PASS2

      echo "Formatting /dev/mapper/cryptroot as ext4..."
      mkfs.ext4 -L "$ROOT_LABEL" /dev/mapper/cryptroot
      echo "Encrypted root ready. nixos-generate-config will add boot.initrd.luks.devices."
      echo "Back up the header after installation: cryptsetup luksHeaderBackup $ROOT_PART --header-backup-file <file>"
    '')
    (pkgs.writeShellScriptBin "anix-install-initrd-key" ''
      # usage: anix-install-initrd-key <mounted-root>
      # remoteUnlock copies this key into the initrd during bootloader
      # installation, so it must exist before nixos-install runs.
      set -euo pipefail
      KEY="$1/etc/secrets/initrd/ssh_host_ed25519_key"
      if [ ! -e "$KEY" ]; then
        install -d -m 0700 "$(dirname "$KEY")"
        ssh-keygen -q -t ed25519 -N "" -C initrd -f "$KEY"
      fi
      ssh-keygen -lf "$KEY.pub"
    '')
  ];
}
