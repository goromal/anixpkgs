# fde-unlockd

Early-boot HTTPS page and API for unlocking an encrypted root.

Runs in the initrd of machines with `machines.features.remoteUnlock.https`
and answers systemd-cryptsetup's password request with a passphrase
submitted by a browser or by Nexus. TLS 1.3 with the X25519MLKEM768
hybrid post-quantum key exchange is the only accepted handshake. Wrong
passphrases are rate limited, attempts are serialized, and the
passphrase is never logged, stored, or echoed.

## Usage

```bash
```

