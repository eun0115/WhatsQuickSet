# Dell Inspiron 13z 5323 — Three Dedicated Physical Buttons (Linux)

Standalone, zero-DKMS, Secure-Boot-safe cross-distro restoration for all three dedicated physical buttons on the **Dell Inspiron 13z 5323**:

| Button | Hardware Event | Native Linux Function |
| :--- | :--- | :--- |
| **Button 1 (Settings)** | `Quickstart Button 1` (`PNP0C32:00`, `KEY_UNKNOWN=240`) | Opens native GTK 3/4 Instant Launch mapper (`dell5323-button-config`) to configure Button 3 |
| **Button 2 (MaxxAudio)** | `dell_wmi` `0x0000 / 0xe02a` | Cycles MaxxAudio 4 DSP modes (`dell5323-audio-mode cycle`) |
| **Button 3 (Instant Launch)** | PS/2 `atkbd` scancode `0x60` (`!KEY_PROG3` with `force_release`) | Toggles Mic Mute by default (or any remapped action) + 1.5 s taskbar-free floating icon OSD (`dell5323-osd`) |

## Install & Rollback

```bash
sudo bash install.sh      # Install hwdb, scoped udev rule, daemon, remapper UI, OSD & DE shortcut
sudo bash uninstall.sh    # Exact manifest-driven rollback (reverts files, shortcuts & systemd-journal)
```

- **Auto-bound DEs:** GNOME, Cinnamon, XFCE.
- **KDE Plasma / Sway / Hyprland / i3:** Bind `XF86Launch3` to `/usr/local/bin/dell5323-run-button3`.
- **Upstream kernel patch included:** `patches/0001-platform-x86-dell-wmi-inspiron-5323-keys.patch` (adds native `0xe02a -> KEY_PROG2` to `dell-wmi-base.c`).
- **Physically validated:** Ubuntu 26.04.1 LTS (Kernel `7.0.0-56-generic`, Secure Boot enabled); engineered for Debian/Ubuntu/Mint, Fedora/RHEL (SELinux), Arch, and openSUSE.
