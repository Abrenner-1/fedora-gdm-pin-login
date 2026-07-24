#!/usr/bin/env bash

set -Eeuo pipefail
umask 077

script_path="$(readlink -f "$0")"
gdm_pam_file="/etc/pam.d/gdm-password"
state_dir="/var/lib/gdm-pin-login"

say() {
    printf '%s\n' "$*"
}

die() {
    printf 'Removal stopped: %s\n' "$*" >&2
    exit 1
}

pause_before_close() {
    if [[ -t 0 ]]; then
        printf '\nPress Enter to close this window.'
        IFS= read -r _
    fi
}

if [[ ${EUID} -ne 0 ]]; then
    caller_uid="$(id -u)"
    say "This will disable the separate GNOME login PIN."
    if pkexec "$script_path" --root "$caller_uid"; then
        say
        say "PIN login was disabled. Your normal password is unchanged."
        pause_before_close
        exit 0
    fi

    status=$?
    say
    say "Removal did not complete (status $status)."
    pause_before_close
    exit "$status"
fi

[[ ${1:-} == "--root" ]] || die "start this script as your desktop user"
[[ ${2:-} =~ ^[0-9]+$ ]] || die "the desktop user ID was not provided"
[[ -f "$gdm_pam_file" ]] || die "GDM PAM configuration is missing"

timestamp="$(date -u +%Y%m%dT%H%M%SZ)"
install -d -o root -g root -m 0700 "$state_dir/backups" "$state_dir/disabled"
install -o root -g root -m 0600 \
    "$gdm_pam_file" "$state_dir/backups/gdm-password.before-removal.$timestamp"

line_count="$(
    grep -Ec \
        '^[[:space:]]*auth[[:space:]]+substack[[:space:]]+gdm-pin-auth([[:space:]]|$)' \
        "$gdm_pam_file" || true
)"
[[ "$line_count" -eq 1 ]] || die "the GDM PAM file has an unexpected layout"

temporary_file="$(mktemp /tmp/gdm-password.XXXXXX)"
trap 'rm -f -- "$temporary_file"' EXIT

awk '
    BEGIN { replaced = 0 }
    /^[[:space:]]*auth[[:space:]]+substack[[:space:]]+gdm-pin-auth([[:space:]]|$)/ && replaced == 0 {
        print "auth        substack      password-auth"
        replaced = 1
        next
    }
    { print }
    END {
        if (replaced != 1)
            exit 42
    }
' "$gdm_pam_file" > "$temporary_file"

install -o root -g root -m 0644 "$temporary_file" "$gdm_pam_file"

for managed_file in \
    /etc/pam.d/gdm-pin-auth \
    /etc/security/gdm-pin-faillock.conf \
    /etc/security/gdm-pin.gdbm
do
    if [[ -e "$managed_file" ]]; then
        safe_name="${managed_file#/}"
        safe_name="${safe_name//\//_}"
        mv -- "$managed_file" \
            "$state_dir/disabled/$safe_name.$timestamp"
    fi
done

authselect check >/dev/null
say "The GDM password stack was restored and PIN files were archived in:"
say "  $state_dir/disabled"
