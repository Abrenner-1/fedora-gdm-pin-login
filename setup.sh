#!/usr/bin/env bash

set -Eeuo pipefail
umask 077

script_path="$(readlink -f "$0")"
source_dir="$(dirname "$script_path")"

state_dir="/var/lib/gdm-pin-login"
backup_dir="$state_dir/backups"
faillock_dir="$state_dir/faillock"
gdm_pam_file="/etc/pam.d/gdm-password"
pin_pam_file="/etc/pam.d/gdm-pin-auth"
pin_db_file="/etc/security/gdm-pin.gdbm"
faillock_config="/etc/security/gdm-pin-faillock.conf"
success_marker="/tmp/gdm-pin-login-setup-success"

say() {
    printf '%s\n' "$*"
}

die() {
    printf 'Setup stopped: %s\n' "$*" >&2
    if [[ ${system_changed:-0} -eq 1 ]] &&
        declare -F rollback >/dev/null 2>&1
    then
        rollback 1
    fi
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
    rm -f -- "$success_marker"
    say "Fedora PIN login setup"
    say
    say "You will first authorize this system change, then privately enter:"
    say "  1. your current Fedora password (to verify the fallback), and"
    say "  2. a new PIN containing 4 to 12 digits."
    say

    if pkexec "$script_path" --root "$caller_uid"; then
        say
        say "PIN login was configured successfully."
        say "Lock the screen with Super+L, then enter the PIN in the Password field."
        pause_before_close
        exit 0
    fi

    status=$?
    say
    say "No changes were kept. Setup exited with status $status."
    pause_before_close
    exit "$status"
fi

[[ ${1:-} == "--root" ]] || die "this script must be started as your desktop user"
[[ ${2:-} =~ ^[0-9]+$ ]] || die "the desktop user ID was not provided"

target_uid="$2"
target_record="$(getent passwd "$target_uid")"
[[ -n "$target_record" ]] || die "no local account has user ID $target_uid"
IFS=: read -r target_user _ record_uid target_gid _ <<< "$target_record"
[[ "$record_uid" == "$target_uid" ]] ||
    die "the local account record is inconsistent"
[[ "$target_uid" -ge 1000 ]] || die "refusing to configure a system account"

for required_command in \
    authselect awk faillock gcc gdbmtool getent grep install mkpasswd mktemp readlink
do
    command -v "$required_command" >/dev/null 2>&1 ||
        die "required command is missing: $required_command"
done

[[ -r /etc/os-release ]] || die "cannot identify the operating system"
. /etc/os-release
[[ ${ID:-} == "fedora" ]] || die "this setup is intended for Fedora"
[[ -f "$gdm_pam_file" ]] || die "GDM is not installed"
[[ -f /usr/lib64/security/pam_userdb.so ]] ||
    die "Fedora's pam_userdb module is missing"
[[ -f /lib64/libpam.so.0 ]] || die "Fedora's PAM library is missing"

temporary_dir="$(mktemp -d /tmp/gdm-pin-login.XXXXXX)"
pam_backup=""
pin_pam_backup=""
pin_db_backup=""
faillock_config_backup=""
had_pin_pam=0
had_pin_db=0
had_faillock_config=0
system_changed=0

cleanup() {
    unset current_password pin_first pin_second pin_hash
    if [[ "$temporary_dir" == /tmp/gdm-pin-login.* &&
          -d "$temporary_dir" ]]; then
        rm -rf -- "$temporary_dir"
    fi
}

rollback() {
    local exit_status="${1:-$?}"
    trap - ERR
    trap - INT TERM HUP
    set +e

    if [[ "$system_changed" -eq 1 ]]; then
        printf '\nValidation failed; restoring the previous login configuration.\n' >&2
        if [[ -n "$pam_backup" && -f "$pam_backup" ]]; then
            install -o root -g root -m 0644 "$pam_backup" "$gdm_pam_file"
        fi
        if [[ "$had_pin_pam" -eq 1 &&
              -n "$pin_pam_backup" &&
              -f "$pin_pam_backup" ]]; then
            install -o root -g root -m 0644 "$pin_pam_backup" "$pin_pam_file"
        else
            rm -f -- "$pin_pam_file"
        fi
        if [[ "$had_pin_db" -eq 1 &&
              -n "$pin_db_backup" &&
              -f "$pin_db_backup" ]]; then
            install -o root -g root -m 0600 \
                "$pin_db_backup" "$pin_db_file"
        else
            rm -f -- "$pin_db_file"
        fi
        if [[ "$had_faillock_config" -eq 1 &&
              -n "$faillock_config_backup" &&
              -f "$faillock_config_backup" ]]; then
            install -o root -g root -m 0600 \
                "$faillock_config_backup" "$faillock_config"
        else
            rm -f -- "$faillock_config"
        fi
    fi

    system_changed=0
    cleanup
    trap - EXIT
    exit "$exit_status"
}

trap cleanup EXIT
trap 'rollback $?' ERR
trap 'rollback 130' INT
trap 'rollback 143' TERM
trap 'rollback 129' HUP

gcc -O2 -Wall -Wextra \
    "$source_dir/pam-auth-harness.c" \
    /lib64/libpam.so.0 \
    -o "$temporary_dir/pam-auth-harness"

say
say "Verifying the password fallback before making any changes."
for attempt in 1 2 3; do
    printf 'Current Fedora password for %s: ' "$target_user"
    IFS= read -r -s current_password </dev/tty
    printf '\n'

    if printf '%s\n' "$current_password" |
        "$temporary_dir/pam-auth-harness" gdm-password "$target_user"
    then
        break
    fi

    unset current_password
    if [[ "$attempt" -eq 3 ]]; then
        die "the current password could not be verified; nothing was changed"
    fi
    say "That password did not verify. Please try again."
done

while true; do
    say
    say "Choose a unique PIN with 4 to 12 digits."
    printf 'New PIN: '
    IFS= read -r -s pin_first </dev/tty
    printf '\n'
    printf 'Confirm PIN: '
    IFS= read -r -s pin_second </dev/tty
    printf '\n'

    if [[ ! "$pin_first" =~ ^[0-9]{4,12}$ ]]; then
        say "The PIN must contain 4 to 12 digits."
    elif [[ "$pin_first" != "$pin_second" ]]; then
        say "The two PIN entries did not match."
    elif [[ "$pin_first" =~ ^(0000|1111|1234|4321|0123|9876|00000000|11111111|12345678|87654321|01234567|98765432)$ ]]; then
        say "That PIN is too easy to guess. Please choose another."
    else
        break
    fi

    unset pin_first pin_second
done

pin_hash="$(printf '%s\n' "$pin_first" |
    mkpasswd --method=yescrypt --stdin)"
[[ "$pin_hash" == '$y$'* ]] || die "could not create a yescrypt PIN hash"

install -d -o root -g root -m 0700 "$state_dir" "$backup_dir"
install -d -o root -g root -m 0755 "$faillock_dir"

timestamp="$(date -u +%Y%m%dT%H%M%S.%NZ)"
pam_backup="$backup_dir/gdm-password.$timestamp"
install -o root -g root -m 0600 "$gdm_pam_file" "$pam_backup"

if [[ ! -f "$state_dir/original-gdm-password" ]]; then
    install -o root -g root -m 0600 \
        "$gdm_pam_file" "$state_dir/original-gdm-password"
fi

if [[ -f "$pin_pam_file" ]]; then
    had_pin_pam=1
    pin_pam_backup="$backup_dir/gdm-pin-auth.$timestamp"
        install -o root -g root -m 0600 "$pin_pam_file" "$pin_pam_backup"
fi

if [[ -f "$pin_db_file" ]]; then
    had_pin_db=1
    pin_db_backup="$backup_dir/gdm-pin.gdbm.$timestamp"
    install -o root -g root -m 0600 "$pin_db_file" "$pin_db_backup"
fi

if [[ -f "$faillock_config" ]]; then
    had_faillock_config=1
    faillock_config_backup="$backup_dir/gdm-pin-faillock.conf.$timestamp"
    install -o root -g root -m 0600 \
        "$faillock_config" "$faillock_config_backup"
fi

system_changed=1

install -o root -g root -m 0644 \
    "$source_dir/gdm-pin-auth" "$pin_pam_file"
install -o root -g root -m 0600 \
    "$source_dir/gdm-pin-faillock.conf" "$faillock_config"

if grep -Eq \
    '^[[:space:]]*auth[[:space:]]+substack[[:space:]]+gdm-pin-auth([[:space:]]|$)' \
    "$gdm_pam_file"
then
    :
else
    original_line_count="$(
        grep -Ec \
            '^[[:space:]]*auth[[:space:]]+substack[[:space:]]+password-auth([[:space:]]|$)' \
            "$gdm_pam_file" || true
    )"
    [[ "$original_line_count" -eq 1 ]] ||
        die "the GDM PAM file has an unexpected layout"

    awk '
        BEGIN { replaced = 0 }
        /^[[:space:]]*auth[[:space:]]+substack[[:space:]]+password-auth([[:space:]]|$)/ && replaced == 0 {
            print "auth        substack      gdm-pin-auth"
            replaced = 1
            next
        }
        { print }
        END {
            if (replaced != 1)
                exit 42
        }
    ' "$gdm_pam_file" > "$temporary_dir/gdm-password"

    install -o root -g root -m 0644 \
        "$temporary_dir/gdm-password" "$gdm_pam_file"
fi

gdbmtool -N -n -q "$temporary_dir/gdm-pin.gdbm" \
    store "$target_user" "$pin_hash"
install -o root -g root -m 0600 \
    "$temporary_dir/gdm-pin.gdbm" "$pin_db_file"

if command -v semanage >/dev/null 2>&1 &&
    command -v restorecon >/dev/null 2>&1
then
    faillock_context='/var/lib/gdm-pin-login/faillock(/.*)?'
    semanage fcontext -a -t faillog_t "$faillock_context" 2>/dev/null ||
        semanage fcontext -m -t faillog_t "$faillock_context"
    restorecon -RF "$faillock_dir" "$pin_pam_file" \
        "$pin_db_file" "$faillock_config"
fi

authselect check >/dev/null

faillock --dir "$faillock_dir" --user "$target_user" --reset

probe_token="This-token-must-never-authenticate-8f031eb8"
if printf '%s\n' "$probe_token" |
    "$temporary_dir/pam-auth-harness" gdm-password "$target_user"
then
    die "the login stack unexpectedly accepted an invalid credential"
fi

if ! printf '%s\n' "$pin_first" |
    "$temporary_dir/pam-auth-harness" gdm-password "$target_user"
then
    die "the new PIN did not pass GDM authentication"
fi

if ! printf '%s\n' "$current_password" |
    "$temporary_dir/pam-auth-harness" gdm-password "$target_user"
then
    die "the normal Fedora password fallback did not pass GDM authentication"
fi

unset current_password pin_first pin_second pin_hash probe_token

install -o "$target_uid" -g "$target_gid" -m 0600 \
    /dev/null "$success_marker"
system_changed=0

say
say "Validation passed:"
say "  - an invalid credential was rejected"
say "  - the new PIN was accepted"
say "  - the normal Fedora password was accepted"
say
say "The PIN is limited to GDM login and GNOME screen unlock."
say "Your password remains unchanged for sudo, terminals, and recovery."
