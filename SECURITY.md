# Security policy

This project changes the GDM PAM authentication path. Treat every modification
to the PAM control flow, credential database, file permissions, and rollback
logic as security-sensitive.

## Reporting a vulnerability

Please use GitHub's private vulnerability reporting for this repository.
Do not open a public issue containing a working authentication bypass, a PIN
hash, a password, or any other credential material.

## Supported environment

The current release is tested on Fedora Workstation 44 with GNOME and GDM 50.
Security fixes target the current `main` branch.

## Credential handling

Never attach or commit:

- `/etc/security/gdm-pin.gdbm`
- files from `/var/lib/gdm-pin-login`
- PAM databases, password hashes, PIN hashes, or real credentials
