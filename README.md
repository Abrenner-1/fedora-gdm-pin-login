# Fedora GDM PIN Login

Add a separate local PIN to Fedora's GNOME login and lock screen while
preserving the normal account password as a fallback.

After installation, GNOME's existing **Password** field accepts either:

- the normal Fedora account password, or
- a separate, local PIN containing 4 to 12 digits.

The PIN is scoped to GDM login and GNOME screen unlock. It does not replace
the password for `sudo`, terminal login, SSH, PolicyKit, disk encryption, or
GNOME Keyring.

## Compatibility

Tested on:

- Fedora Workstation 44
- GNOME 50
- GDM 50
- Linux-PAM 1.7

The setup checks its dependencies and verifies both the PIN and password
before keeping any authentication changes. Other releases may work, but
should be tested carefully.

Install the small set of required Fedora packages if they are not already
present:

```bash
sudo dnf install gcc gdbm mkpasswd pam policycoreutils-python-utils
```

## Install

```bash
git clone https://github.com/Abrenner-1/fedora-gdm-pin-login.git
cd fedora-gdm-pin-login
./setup.sh
```

The setup opens a PolicyKit authorization prompt, asks for the current Fedora
password, then asks for the new PIN. Credentials are read privately from the
terminal and are never written to the repository.

After setup, press **Super+L** and enter the PIN in the field still labeled
**Password**.

## Security model

Fedora and GNOME do not provide a native Windows Hello-style PIN. This setup
uses Fedora's maintained `pam_userdb` module with an explicit `crypt=crypt`
setting and a root-readable GDBM database containing only a yescrypt hash.
Five wrong PIN attempts disable PIN use for five minutes; the normal password
continues to work during that PIN lockout.

This is a convenience credential, not a TPM-backed credential. A short PIN
does not protect an unencrypted disk from someone with physical access. Use
full-disk encryption and a longer PIN when the threat model requires them.

The PIN hash is stored at `/etc/security/gdm-pin.gdbm`. Never copy that file
into this repository or any other public location.

PIN login cannot unlock GNOME Keyring because the keyring uses the account
password. Use the full password for the first manual login after boot if the
keyring needs to unlock automatically.

## Change or remove the PIN

Run `./setup.sh` again to replace the PIN.

Run `./uninstall.sh` to disable PIN login. The normal Fedora password remains
unchanged, and managed files are archived under `/var/lib/gdm-pin-login`
instead of being permanently deleted.

## Recovery

The installer backs up `gdm-password` and automatically restores it when live
authentication validation fails. If manual recovery is ever necessary, log in
with the normal password from a text console and restore the newest backup
from `/var/lib/gdm-pin-login/backups`.

## License

MIT
