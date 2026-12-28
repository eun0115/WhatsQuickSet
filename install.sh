#!/usr/bin/env bash
# Standalone cross-distro zero-DKMS installer for Dell Inspiron 13z 5323's
# Three Dedicated Physical Buttons (100% Secure Boot compatible across all Linux distros).
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib-dell5323-installer.sh
source "$ROOT_DIR/scripts/lib-dell5323-installer.sh"

dell5323_require_root
dell5323_check_platform
dell5323_check_hardware
dell5323_check_deps "install,python3,udevadm,journalctl" "systemd-hwdb,gsettings,xfconf-query,wpctl,flock,notify-send,gdbus,zenity"
dell5323_manifest init

echo "=== 1. Installing udev hwdb keymap for Button 3 (atkbd 0x60 -> !KEY_PROG3 with force_release) ==="
dell5323_install_file "buttons" 0644 "$ROOT_DIR/configs/90-dell5323-buttons.hwdb" /etc/udev/hwdb.d/90-dell5323-buttons.hwdb
dell5323_update_hwdb

echo "=== 2. Installing scoped udev uaccess rule (Quickstart Button 1/2 + Dell WMI hotkeys) ==="
dell5323_install_file "buttons" 0644 "$ROOT_DIR/configs/99-dell5323-buttons-input.rules" /etc/udev/rules.d/99-dell5323-buttons-input.rules
udevadm control --reload-rules
udevadm trigger --subsystem-match=input --sysname-match="event*" || true
if [ -r /sys/devices/platform/i8042/serio0/force_release ]; then
    echo "[OK] atkbd force_release list: $(cat /sys/devices/platform/i8042/serio0/force_release)"
fi

echo "=== 3. Installing config, Button 1 GUI, Button 3 runner, Instant Launch OSD, daemon, and user units ==="
if [ ! -f /etc/dell5323-buttons.conf ]; then
    dell5323_install_file "buttons" 0644 "$ROOT_DIR/configs/dell5323-buttons.conf" /etc/dell5323-buttons.conf
else
    dell5323_manifest record-file "buttons" /etc/dell5323-buttons.conf 0
fi
dell5323_install_file "buttons" 0755 "$ROOT_DIR/src/dell5323-buttons-daemon.py" /usr/local/bin/dell5323-buttons-daemon
dell5323_install_file "buttons" 0755 "$ROOT_DIR/src/dell5323-button-config.py" /usr/local/bin/dell5323-button-config
dell5323_install_file "buttons" 0755 "$ROOT_DIR/src/dell5323-run-button3" /usr/local/bin/dell5323-run-button3
dell5323_install_file "buttons" 0755 "$ROOT_DIR/src/dell5323-osd.py" /usr/local/bin/dell5323-osd
dell5323_install_file "buttons" 0644 "$ROOT_DIR/configs/dell5323-buttons.service" /etc/systemd/user/dell5323-buttons.service
dell5323_install_file "buttons" 0644 "$ROOT_DIR/configs/dell5323-osd.service" /etc/systemd/user/dell5323-osd.service

TARGET_USER="$(dell5323_detect_target_user)"
BOUND_DE=0
if [ -n "$TARGET_USER" ]; then
    dell5323_add_user_group "buttons" "$TARGET_USER" "systemd-journal"

    if dell5323_user_bus_available "$TARGET_USER"; then
        echo "=== 4. Enabling systemd user daemons for $TARGET_USER ==="
        dell5323_enable_user_service "buttons" "$TARGET_USER" "dell5323-buttons.service"
        dell5323_enable_user_service "buttons" "$TARGET_USER" "dell5323-osd.service"

        echo "=== 5. Registering desktop shortcut for Button 3 (XF86Launch3 -> dell5323-run-button3) ==="
        if dell5323_register_desktop_keybinding \
            "buttons" \
            "$TARGET_USER" \
            "/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/dell5323-button3/" \
            "Dell 5323 Button 3 (Instant Launch)" \
            "/usr/local/bin/dell5323-run-button3" \
            "Launch3" \
            "org.gnome.settings-daemon.plugins.media-keys"; then
            echo "[OK] Registered GNOME shortcut: Launch3 -> /usr/local/bin/dell5323-run-button3"
            BOUND_DE=1
        fi
        if dell5323_register_desktop_keybinding \
            "buttons" \
            "$TARGET_USER" \
            "dell5323-button3" \
            "Dell 5323 Button 3 (Instant Launch)" \
            "/usr/local/bin/dell5323-run-button3" \
            "XF86Launch3" \
            "org.cinnamon.desktop.keybindings"; then
            echo "[OK] Registered Cinnamon shortcut: XF86Launch3 -> /usr/local/bin/dell5323-run-button3"
            BOUND_DE=1
        fi
        if dell5323_register_xfce_shortcut \
            "buttons" \
            "$TARGET_USER" \
            "/commands/custom/XF86Launch3" \
            "/usr/local/bin/dell5323-run-button3"; then
            echo "[OK] Registered XFCE shortcut: XF86Launch3 -> /usr/local/bin/dell5323-run-button3"
            BOUND_DE=1
        fi
        if [ "$BOUND_DE" -eq 0 ]; then
            echo "[INFO] Desktop environment not auto-bound (e.g. KDE Plasma / Sway / Hyprland / i3)."
            echo "       Bind key 'XF86Launch3' (Button 3) to '/usr/local/bin/dell5323-run-button3' in your DE/WM shortcuts."
        fi
    fi
fi

dell5323_manifest mark-component "buttons" "$(date -Is)"

echo ""
echo "Dell Inspiron 13z 5323 Dedicated Buttons installation complete (Secure Boot safe)!"
echo "  - First-time install        : log out and back in once so systemd-journal group membership applies."
echo "  - Button 1 (Settings)       : Opens Dell 5323 Instant Launch GUI (dell5323-button-config)"
echo "  - Button 2 (MaxxAudio)      : Cycles MaxxAudio 4 DSP mode (requires maxxaudio repo)"
echo "  - Button 3 (Instant Launch) : Toggles Mic Mute by default + floating icon OSD (remap via Button 1)"
echo "  - Rollback                  : sudo bash $ROOT_DIR/uninstall.sh"
