#!/usr/bin/env bash
# lib-dell5323-installer.sh
# Cross-distro preflight, hardware guard, SELinux-aware idempotent backup/manifest,
# multi-DE (GNOME/Cinnamon/MATE/XFCE/KDE/Wayland/X11) helpers, and exact rollback
# engine for all Dell Inspiron 13z 5323 Linux Driver installers & uninstallers.

DELL5323_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DELL5323_MANIFEST_HELPER="$DELL5323_LIB_DIR/manifest_helper.py"
export DELL5323_STATE_DIR="${DELL5323_STATE_DIR:-/var/lib/dell5323-drivers}"

dell5323_require_root() {
    if [ "$(id -u)" -ne 0 ]; then
        echo "ERROR: Please run as root (e.g. sudo bash $0  or  doas bash $0)" >&2
        exit 1
    fi
}

# Detect the non-root desktop user across sudo, doas, pkexec, or explicit DELL5323_USER
dell5323_detect_target_user() {
    if [ -n "${DELL5323_USER:-}" ] && id "$DELL5323_USER" >/dev/null 2>&1; then
        echo "$DELL5323_USER"
        return 0
    fi
    if [ -n "${SUDO_USER:-}" ] && [ "$SUDO_USER" != "root" ] && id "$SUDO_USER" >/dev/null 2>&1; then
        echo "$SUDO_USER"
        return 0
    fi
    if [ -n "${DOAS_USER:-}" ] && [ "$DOAS_USER" != "root" ] && id "$DOAS_USER" >/dev/null 2>&1; then
        echo "$DOAS_USER"
        return 0
    fi
    if [ -n "${PKEXEC_UID:-}" ] && [ "$PKEXEC_UID" != "0" ]; then
        local pk_user
        pk_user="$(id -nu "$PKEXEC_UID" 2>/dev/null || true)"
        if [ -n "$pk_user" ]; then
            echo "$pk_user"
            return 0
        fi
    fi
    echo ""
}

dell5323_detect_distro_family() {
    local id="" id_like=""
    if [ -r /etc/os-release ]; then
        id="$(awk -F= '$1=="ID" {gsub(/"/,"",$2); print tolower($2)}' /etc/os-release 2>/dev/null || true)"
        id_like="$(awk -F= '$1=="ID_LIKE" {gsub(/"/,"",$2); print tolower($2)}' /etc/os-release 2>/dev/null || true)"
    fi
    case " $id $id_like " in
        *" arch "*|*" manjaro "*|*" endeavouros "*|*" cachyos "*) echo "arch" ;;
        *" fedora "*|*" rhel "*|*" centos "*|*" rocky "*|*" alma "*) echo "fedora" ;;
        *" suse "*|*" opensuse "*) echo "suse" ;;
        *" debian "*|*" ubuntu "*|*" mint "*|*" pop "*) echo "debian" ;;
        *) echo "generic" ;;
    esac
}

dell5323_print_pkg_hint() {
    local fam
    fam="$(dell5323_detect_distro_family)"
    case "$fam" in
        debian)
            echo "  Debian/Ubuntu/Mint : sudo apt install python3 pipewire wireplumber libnotify-bin python3-gi gir1.2-gtk-3.0" >&2
            ;;
        fedora)
            echo "  Fedora/RHEL        : sudo dnf install python3 pipewire wireplumber libnotify python3-gobject gtk3" >&2
            ;;
        arch)
            echo "  Arch/Manjaro/EOS   : sudo pacman -S python pipewire wireplumber libnotify python-gobject gtk3" >&2
            ;;
        suse)
            echo "  openSUSE           : sudo zypper install python3 pipewire wireplumber libnotify-tools python3-gobject typelib-1_0-Gtk-3_0" >&2
            ;;
        *)
            echo "  Install equivalents of: python3, pipewire, wireplumber (wpctl), libnotify, pygobject + gtk3" >&2
            ;;
    esac
}

dell5323_detect_firmware_dir() {
    if [ -d /usr/lib/firmware ] && [ -w /usr/lib/firmware ]; then
        echo "/usr/lib/firmware"
    elif [ -d /lib/firmware ] && [ -w /lib/firmware ]; then
        echo "/lib/firmware"
    elif [ -d /usr/lib/firmware ]; then
        echo "/usr/lib/firmware"
    else
        echo "/lib/firmware"
    fi
}

dell5323_check_platform() {
    if [ ! -d /run/systemd/system ]; then
        echo "ERROR: systemd is required for user services and hwdb management (not detected at /run/systemd/system)." >&2
        echo "       Non-systemd init systems (OpenRC/runit/s6) require manual service supervision; aborting safely." >&2
        exit 1
    fi
    if ! command -v python3 >/dev/null 2>&1; then
        echo "ERROR: python3 is required for installation manifest and button tools." >&2
        dell5323_print_pkg_hint
        exit 1
    fi
    if [ -d /usr/local/bin ] && [ ! -w /usr/local/bin ]; then
        echo "ERROR: /usr/local/bin is not writable (immutable/atomic OS root detected)." >&2
        echo "       On immutable distros (e.g. Fedora Silverblue/Kinoite), unlock/overlay or install via distro packaging." >&2
        exit 1
    fi
}

dell5323_check_hardware() {
    local sys_vendor prod_name os_pretty
    sys_vendor="$(cat /sys/class/dmi/id/sys_vendor 2>/dev/null || echo unknown)"
    prod_name="$(cat /sys/class/dmi/id/product_name 2>/dev/null || echo unknown)"
    os_pretty="$(awk -F= '$1=="PRETTY_NAME" {gsub(/"/,"",$2); print $2}' /etc/os-release 2>/dev/null || uname -s)"
    echo "Detected hardware: ${sys_vendor} / ${prod_name}"
    echo "Detected Linux OS: ${os_pretty} ($(uname -r))"
    if [[ "$prod_name" != *"5323"* && "${FORCE_INSTALL:-0}" != "1" ]]; then
        echo "ERROR: Hardware guard triggered — this installer targets Dell Inspiron 13z 5323 only." >&2
        echo "       Set FORCE_INSTALL=1 only if intentionally testing on another machine." >&2
        exit 1
    fi
}

dell5323_check_deps() {
    local req_csv="$1"
    local opt_csv="${2:-}"
    local missing=()
    local cmd

    IFS=',' read -ra req_arr <<< "$req_csv"
    for cmd in "${req_arr[@]}"; do
        [ -z "$cmd" ] && continue
        if ! command -v "$cmd" >/dev/null 2>&1; then
            missing+=("$cmd")
        fi
    done
    if [ "${#missing[@]}" -gt 0 ]; then
        echo "ERROR: Missing required command(s): ${missing[*]}" >&2
        dell5323_print_pkg_hint
        exit 1
    fi

    if [ -n "$opt_csv" ]; then
        IFS=',' read -ra opt_arr <<< "$opt_csv"
        for cmd in "${opt_arr[@]}"; do
            [ -z "$cmd" ] && continue
            if ! command -v "$cmd" >/dev/null 2>&1; then
                echo "[INFO] Optional tool not found: $cmd (fallback will be used)"
            fi
        done
    fi
}

dell5323_update_hwdb() {
    if command -v systemd-hwdb >/dev/null 2>&1; then
        systemd-hwdb update
    elif command -v udevadm >/dev/null 2>&1; then
        udevadm hwdb --update
    fi
}

dell5323_selinux_relabel() {
    local target="$1"
    if command -v restorecon >/dev/null 2>&1; then
        restorecon -F "$target" >/dev/null 2>&1 || true
    fi
}

dell5323_manifest() {
    python3 "$DELL5323_MANIFEST_HELPER" "$@"
}

dell5323_install_file() {
    local comp="$1" mode="$2" src="$3" dst="$4"
    dell5323_manifest record-file "$comp" "$dst" 0
    install -D -m "$mode" "$src" "$dst"
    dell5323_selinux_relabel "$dst"
}

dell5323_install_managed_block() {
    local comp="$1" dst="$2" begin_marker="$3" end_marker="$4" src="$5"
    dell5323_manifest record-file "$comp" "$dst" 1
    mkdir -p "$(dirname "$dst")"
    if [ -f "$dst" ]; then
        awk -v b="$begin_marker" -v e="$end_marker" '
            $0 == b { skip=1; next }
            $0 == e { skip=0; next }
            !skip { print }
        ' "$dst" > "${dst}.dell5323.tmp"
        mv "${dst}.dell5323.tmp" "$dst"
    else
        : > "$dst"
    fi
    {
        printf '%s\n' "$begin_marker"
        cat "$src"
        printf '%s\n' "$end_marker"
    } >> "$dst"
    chmod 0644 "$dst"
    dell5323_selinux_relabel "$dst"
}

dell5323_user_bus_available() {
    local user="$1"
    [ -n "$user" ] || return 1
    local uid
    uid="$(id -u "$user" 2>/dev/null || true)"
    [ -n "$uid" ] && [ -S "/run/user/$uid/bus" ]
}

# Distro-agnostic user command execution: prefers util-linux `runuser`, falls back to `sudo` or `su`
dell5323_run_as_user() {
    local user="$1"
    shift
    local uid
    uid="$(id -u "$user")"
    if command -v runuser >/dev/null 2>&1; then
        runuser -u "$user" -- env \
            XDG_RUNTIME_DIR="/run/user/$uid" \
            DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$uid/bus" \
            "$@"
    elif command -v sudo >/dev/null 2>&1; then
        sudo -u "$user" \
            XDG_RUNTIME_DIR="/run/user/$uid" \
            DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$uid/bus" \
            "$@"
    else
        su -s /bin/sh "$user" -c 'export XDG_RUNTIME_DIR="$1" DBUS_SESSION_BUS_ADDRESS="$2"; shift 2; exec "$@"' \
            _ "/run/user/$uid" "unix:path=/run/user/$uid/bus" "$@"
    fi
}

dell5323_gsettings_has_schema() {
    local user="$1" schema="$2"
    command -v gsettings >/dev/null 2>&1 || return 1
    dell5323_user_bus_available "$user" || return 1
    dell5323_run_as_user "$user" gsettings list-schemas 2>/dev/null | grep -qx "$schema"
}

dell5323_set_gsetting() {
    local comp="$1" user="$2" schema="$3" key="$4" value="$5"
    if ! dell5323_gsettings_has_schema "$user" "$schema"; then
        return 0
    fi
    local orig
    orig="$(dell5323_run_as_user "$user" gsettings get "$schema" "$key" 2>/dev/null || true)"
    if [ -n "$orig" ]; then
        dell5323_manifest record-gsetting "$comp" "$user" "$schema" "$key" "$orig"
    fi
    dell5323_run_as_user "$user" gsettings set "$schema" "$key" "$value" || true
}

# Register custom keybinding on GNOME (org.gnome.settings-daemon.plugins.media-keys)
# or Cinnamon (org.cinnamon.desktop.keybindings) when their schema is installed.
dell5323_register_desktop_keybinding() {
    local comp="$1" user="$2" slot="$3" name="$4" cmd="$5" binding="$6"
    local base_schema="${7:-org.gnome.settings-daemon.plugins.media-keys}"
    if ! dell5323_gsettings_has_schema "$user" "$base_schema"; then
        return 1
    fi
    dell5323_manifest record-keybinding "$comp" "$user" "$slot" "$base_schema"
    dell5323_run_as_user "$user" python3 - "$base_schema" "$slot" "$name" "$cmd" "$binding" <<'PYEOF'
import ast, subprocess, sys
base, slot, name, cmd, binding = sys.argv[1:6]
is_cinnamon = base == "org.cinnamon.desktop.keybindings"
list_key = "custom-list" if is_cinnamon else "custom-keybindings"
schema = f"{base}.custom-keybinding:{slot}" if not is_cinnamon else f"{base}.custom-keybinding:/org/cinnamon/desktop/keybindings/custom-keybindings/{slot}/"

cur = subprocess.check_output(["gsettings", "get", base, list_key], text=True).strip()
if cur.startswith("@as "):
    cur = cur[4:].strip()
try:
    slots = list(ast.literal_eval(cur)) if cur else []
except Exception:
    slots = []

if slot not in slots:
    slots.append(slot)
    val = "[" + ", ".join(repr(s) for s in slots) + "]"
    subprocess.run(["gsettings", "set", base, list_key, val], check=False)

subprocess.run(["gsettings", "set", schema, "name", name], check=False)
subprocess.run(["gsettings", "set", schema, "command", cmd], check=False)
if is_cinnamon:
    subprocess.run(["gsettings", "set", schema, "binding", f"['{binding}']"], check=False)
else:
    subprocess.run(["gsettings", "set", schema, "binding", binding], check=False)
PYEOF
    return 0
}

# Register XFCE keyboard shortcut when xfconf-query is active
dell5323_register_xfce_shortcut() {
    local comp="$1" user="$2" prop="$3" cmd="$4"
    if ! command -v xfconf-query >/dev/null 2>&1 || ! dell5323_user_bus_available "$user"; then
        return 1
    fi
    if ! dell5323_run_as_user "$user" xfconf-query -c xfce4-keyboard-shortcuts -l >/dev/null 2>&1; then
        return 1
    fi
    local orig
    orig="$(dell5323_run_as_user "$user" xfconf-query -c xfce4-keyboard-shortcuts -p "$prop" 2>/dev/null || true)"
    dell5323_manifest record-xfce-shortcut "$comp" "$user" "$prop" "$orig"
    dell5323_run_as_user "$user" xfconf-query -c xfce4-keyboard-shortcuts -p "$prop" -n -t string -s "$cmd" 2>/dev/null || true
    return 0
}

dell5323_add_user_group() {
    local comp="$1" user="$2" group="$3"
    if [ -z "$user" ] || ! getent group "$group" >/dev/null 2>&1; then
        return 0
    fi
    local was_member=0
    if id -nG "$user" 2>/dev/null | tr ' ' '\n' | grep -qx "$group"; then
        was_member=1
    fi
    dell5323_manifest record-group "$comp" "$user" "$group" "$was_member"
    if [ "$was_member" -eq 0 ]; then
        usermod -aG "$group" "$user"
        echo "[OK] Added $user to group '$group' (recorded in manifest for exact rollback)"
    fi
}

dell5323_enable_user_service() {
    local comp="$1" user="$2" unit="$3"
    if ! dell5323_user_bus_available "$user"; then
        return 0
    fi
    dell5323_manifest record-service "$comp" "$user" "$unit"
    dell5323_run_as_user "$user" systemctl --user daemon-reload || true
    dell5323_run_as_user "$user" systemctl --user enable "$unit" || true
    dell5323_run_as_user "$user" systemctl --user restart "$unit" || true
}

dell5323_rollback_component() {
    local comp="$1"
    local plan_json
    plan_json="$(dell5323_manifest plan-rollback "$comp")"

    # 1. Disable & stop user services no longer needed by any remaining component
    python3 - "$plan_json" <<'PYEOF' | while IFS='|' read -r user unit; do
import json, sys
p = json.loads(sys.argv[1])
for s in p.get("services_to_disable", []):
    print(f"{s['user']}|{s['unit']}")
PYEOF
        [ -z "$user" ] && continue
        if dell5323_user_bus_available "$user"; then
            dell5323_run_as_user "$user" systemctl --user disable --now "$unit" 2>/dev/null || true
            echo "[OK] Disabled & stopped user service: $unit ($user)"
        fi
    done

    # 2. Remove GNOME / Cinnamon custom keybindings registered by this component
    python3 - "$plan_json" <<'PYEOF' | while IFS='|' read -r user base slot; do
import json, sys
p = json.loads(sys.argv[1])
for k in p.get("keybindings_to_remove", []):
    b = k.get("base_schema", "org.gnome.settings-daemon.plugins.media-keys")
    print(f"{k['user']}|{b}|{k['slot']}")
PYEOF
        [ -z "$user" ] && continue
        if dell5323_gsettings_has_schema "$user" "$base"; then
            dell5323_run_as_user "$user" python3 - "$base" "$slot" <<'PYINNER'
import ast, subprocess, sys
base, slot = sys.argv[1:3]
is_cinnamon = base == "org.cinnamon.desktop.keybindings"
list_key = "custom-list" if is_cinnamon else "custom-keybindings"
schema = f"{base}.custom-keybinding:{slot}" if not is_cinnamon else f"{base}.custom-keybinding:/org/cinnamon/desktop/keybindings/custom-keybindings/{slot}/"
cur = subprocess.check_output(["gsettings", "get", base, list_key], text=True).strip()
if cur.startswith("@as "):
    cur = cur[4:].strip()
try:
    slots = list(ast.literal_eval(cur)) if cur else []
except Exception:
    slots = []
new_slots = [s for s in slots if s != slot]
val = "@as []" if not new_slots else "[" + ", ".join(repr(s) for s in new_slots) + "]"
subprocess.run(["gsettings", "set", base, list_key, val], check=False)
subprocess.run(["gsettings", "reset-recursively", schema], check=False)
PYINNER
            echo "[OK] Removed desktop custom keybinding: $base ($slot)"
        fi
    done

    # 3. Restore or remove XFCE shortcuts registered by this component
    python3 - "$plan_json" <<'PYEOF' | while IFS='|' read -r user prop orig; do
import json, sys
p = json.loads(sys.argv[1])
for x in p.get("xfce_shortcuts_to_restore", []):
    print(f"{x['user']}|{x['property']}|{x.get('orig_value','')}")
PYEOF
        [ -z "$user" ] && continue
        if command -v xfconf-query >/dev/null 2>&1 && dell5323_user_bus_available "$user"; then
            if [ -n "$orig" ]; then
                dell5323_run_as_user "$user" xfconf-query -c xfce4-keyboard-shortcuts -p "$prop" -n -t string -s "$orig" 2>/dev/null || true
            else
                dell5323_run_as_user "$user" xfconf-query -c xfce4-keyboard-shortcuts -p "$prop" -r 2>/dev/null || true
            fi
            echo "[OK] Restored XFCE shortcut: $prop ($user)"
        fi
    done

    # 4. Restore original GNOME / Cinnamon / MATE gsettings values
    python3 - "$plan_json" <<'PYEOF' | while IFS='|' read -r user schema key orig; do
import json, sys
p = json.loads(sys.argv[1])
for g in p.get("gsettings_to_restore", []):
    print(f"{g['user']}|{g['schema']}|{g['key']}|{g['orig_value']}")
PYEOF
        [ -z "$user" ] && continue
        if dell5323_gsettings_has_schema "$user" "$schema"; then
            dell5323_run_as_user "$user" gsettings set "$schema" "$key" "$orig" 2>/dev/null || true
            echo "[OK] Restored gsetting $schema $key -> $orig ($user)"
        fi
    done

    # 5. Revert group memberships ONLY if user was NOT previously a member
    python3 - "$plan_json" <<'PYEOF' | while IFS='|' read -r user group; do
import json, sys
p = json.loads(sys.argv[1])
for g in p.get("groups_to_remove", []):
    print(f"{g['user']}|{g['group']}")
PYEOF
        [ -z "$user" ] && continue
        if command -v gpasswd >/dev/null 2>&1; then
            gpasswd -d "$user" "$group" >/dev/null 2>&1 || true
            echo "[OK] Removed $user from group '$group' (was added by installer)"
        fi
    done

    # 6. Restore original files or delete newly created files & update manifest
    dell5323_manifest restore-files "$comp"
}
