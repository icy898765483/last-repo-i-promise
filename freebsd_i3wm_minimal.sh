#!/bin/sh

# Minimal i3wm setup for FreeBSD
# Based on the original deployment script by Cameron Taylor
#
# - Installs only what is needed to run i3 (plus a terminal, launcher and font)
# - JetBrains Mono as the UI / terminal / launcher font
# - Alacritty as the terminal
# - Colemak keyboard layout
# - Optional: vim, git/gcc/binutils, qutebrowser (vim and qutebrowser get Colemak movement keys),
#   sound (pulseaudio + pavucontrol, started from ~/.xinitrc), mdo (passwordless root)
# - No display manager: boot to the tty, log in, run `startx`

KB_LAYOUT="us"            # X keyboard layout (e.g. us, gb, de)
KB_VARIANT="colemak"      # layout variant (colemak)

# --- CHECKS ---
if [ "$(id -u)" -ne 0 ]; then
    echo "Error: This script must be run as root (use sudo or doas)."
    exit 1
fi

TARGET_USER="${SUDO_USER:-${DOAS_USER:-$(logname 2>/dev/null)}}"
if [ -z "$TARGET_USER" ] || [ "$TARGET_USER" = "root" ]; then
    echo "Error: run this via sudo/doas from your normal user account."
    exit 1
fi

USER_HOME=$(getent passwd "$TARGET_USER" | cut -d: -f6)
USER_GROUP=$(id -gn "$TARGET_USER")

# Append a module to kld_list only if it is not already there
add_kld() {
    sysrc -n kld_list 2>/dev/null | grep -qw "$1" || sysrc kld_list+="$1"
}

# Keep a one-time backup of a config file we are about to overwrite
backup() {
    [ -f "$1" ] && [ ! -f "$1.bak" ] && cp -p "$1" "$1.bak"
    return 0
}

# --- GPU SELECTION ---
echo "-------------------------------------------------------"
echo "Select your Graphics Hardware:"
echo "1) Intel"
echo "2) AMD"
echo "3) Nvidia (Official Binary Driver)"
echo "4) VirtualBox (Guest Additions)"
echo "-------------------------------------------------------"
read -r GPU_CHOICE

# --- VIM (OPTIONAL) ---
echo "-------------------------------------------------------"
echo "Install vim with Colemak movement keys (a r s t)? [y/N]"
echo "-------------------------------------------------------"
read -r VIM_CHOICE

# --- DEV TOOLS (OPTIONAL) ---
echo "-------------------------------------------------------"
echo "Install git, gcc and binutils (GNU as + ld)? [y/N]"
echo "-------------------------------------------------------"
read -r DEV_CHOICE

# --- QUTEBROWSER (OPTIONAL) ---
echo "-------------------------------------------------------"
echo "Install qutebrowser with Colemak movement keys (a r s t)? [y/N]"
echo "-------------------------------------------------------"
read -r QUTE_CHOICE

# --- SOUND (OPTIONAL) ---
echo "-------------------------------------------------------"
echo "Install sound (pulseaudio + pavucontrol)? [y/N]"
echo "-------------------------------------------------------"
read -r SOUND_CHOICE
case $SOUND_CHOICE in
    [Yy]*)
        echo "-------------------------------------------------------"
        echo "Select your audio driver (find yours with:"
        echo "  pciconf -lv | grep -i audio)"
        echo "1) snd_hda    - Intel/AMD HD Audio, incl. HDMI/DP audio (default)"
        echo "2) snd_ich    - older Intel AC97 (VirtualBox default)"
        echo "3) snd_uaudio - USB audio"
        echo "-------------------------------------------------------"
        read -r SND_DRIVER_CHOICE
        case $SND_DRIVER_CHOICE in
            2) SND_MOD="snd_ich" ;;
            3) SND_MOD="snd_uaudio" ;;
            *) SND_MOD="snd_hda" ;;
        esac
        ;;
esac

# --- MDO (OPTIONAL) ---
echo "-------------------------------------------------------"
echo "Set up mdo so $TARGET_USER can run commands as root? [y/N]"
echo "(FreeBSD 15+. This is passwordless: no password is asked.)"
echo "-------------------------------------------------------"
read -r MDO_CHOICE

echo "Setting up i3 for $TARGET_USER..."

# 1. INSTALL SOFTWARE
pkg update
pkg install -y xorg-minimal i3 i3status dmenu alacritty jetbrains-mono
case $VIM_CHOICE in
    [Yy]*) pkg install -y vim ;;
esac
case $DEV_CHOICE in
    [Yy]*) pkg install -y git gcc binutils ;;
esac
case $QUTE_CHOICE in
    [Yy]*) pkg install -y qutebrowser ;;
esac

# 2. GPU DRIVER
case $GPU_CHOICE in
    2)
        pkg install -y drm-kmod
        add_kld amdgpu
        ;;
    3)
        pkg install -y nvidia-driver nvidia-xconfig
        add_kld nvidia-modeset
        nvidia-xconfig
        ;;
    4)
        pkg install -y virtualbox-ose-additions
        sysrc vboxguest_enable="YES"
        sysrc vboxservice_enable="YES"
        ;;
    1)
        pkg install -y drm-kmod
        add_kld i915kms
        ;;
    *)
        echo "Invalid choice, defaulting to Intel."
        pkg install -y drm-kmod
        add_kld i915kms
        ;;
esac

# 2b. SOUND
case $SOUND_CHOICE in
    [Yy]*)
        pkg install -y pulseaudio pavucontrol
        # Load the driver at boot (loader.conf, not rc.conf) and right now
        grep -q "^${SND_MOD}_load=" /boot/loader.conf 2>/dev/null || \
            echo "${SND_MOD}_load=\"YES\"" >> /boot/loader.conf
        kldload "$SND_MOD" 2>/dev/null || true
        sleep 2

        # Choose the default output. FreeBSD defaults to the first device, which
        # is often the wrong one (e.g. HDMI audio from the GPU).
        echo "-------------------------------------------------------"
        echo "Detected audio devices:"
        cat /dev/sndstat
        echo
        echo "Enter the number N of the pcmN device to use as your default"
        echo "output, or press Enter to keep the current default."
        echo "(Test one first with: head -c 100000 /dev/urandom > /dev/dspN"
        echo " from another terminal - turn your volume down, it plays static.)"
        echo "-------------------------------------------------------"
        read -r SND_UNIT
        case $SND_UNIT in
            ''|*[!0-9]*) ;;
            *)
                sysctl hw.snd.default_unit="$SND_UNIT" >/dev/null 2>&1 || true
                if grep -q "^hw.snd.default_unit=" /etc/sysctl.conf 2>/dev/null; then
                    sed -i.bak "s/^hw.snd.default_unit=.*/hw.snd.default_unit=$SND_UNIT/" /etc/sysctl.conf
                    rm -f /etc/sysctl.conf.bak
                else
                    echo "hw.snd.default_unit=$SND_UNIT" >> /etc/sysctl.conf
                fi
                ;;
        esac

        mkdir -p "$USER_HOME/.config/pulse"
        echo "autospawn = yes" > "$USER_HOME/.config/pulse/client.conf"
        ;;
esac

# 2c. MOUSE (moused is needed for the mouse to work in X on this setup)
sysrc moused_enable="YES"

# 2d. MDO (mac_do): lets this user run commands as any user, including root
case $MDO_CHOICE in
    [Yy]*)
        MDO_RULE="uid=$(id -u "$TARGET_USER")>any"
        grep -q "^mac_do_load=" /boot/loader.conf 2>/dev/null || \
            echo 'mac_do_load="YES"' >> /boot/loader.conf
        kldload -n mac_do 2>/dev/null || true
        grep -q "^security.mac.do.rules=" /etc/sysctl.conf 2>/dev/null || \
            echo "security.mac.do.rules=$MDO_RULE" >> /etc/sysctl.conf
        sysctl security.mac.do.rules="$MDO_RULE" >/dev/null 2>&1 || true
        ;;
esac

# 3. USER PERMISSIONS (GPU access)
pw groupmod video -m "$TARGET_USER"

# 4. KEYBOARD LAYOUT (system-wide for X, no extra packages needed)
mkdir -p /usr/local/etc/X11/xorg.conf.d
cat <<EOF > /usr/local/etc/X11/xorg.conf.d/00-keyboard.conf
Section "InputClass"
    Identifier "Keyboard layout"
    MatchIsKeyboard "on"
    Option "XkbLayout" "$KB_LAYOUT"
    Option "XkbVariant" "$KB_VARIANT"
EndSection
EOF

# 5. USER CONFIGURATION
mkdir -p "$USER_HOME/.config/i3"

# --- .xinitrc (started by `startx` from the tty) ---
backup "$USER_HOME/.xinitrc"
{
    echo '#!/bin/sh'
    case $SOUND_CHOICE in
        [Yy]*) echo 'pulseaudio --start' ;;
    esac
    echo 'exec i3'
} > "$USER_HOME/.xinitrc"
chmod +x "$USER_HOME/.xinitrc"

# --- ALACRITTY CONFIG ---
mkdir -p "$USER_HOME/.config/alacritty"
backup "$USER_HOME/.config/alacritty/alacritty.toml"
cat <<'EOF' > "$USER_HOME/.config/alacritty/alacritty.toml"
[font]
size = 11.0

[font.normal]
family = "JetBrains Mono"
EOF

# --- i3 CONFIG ---
backup "$USER_HOME/.config/i3/config"
cat <<'EOF' > "$USER_HOME/.config/i3/config"
set $mod Mod4
font pango:JetBrains Mono 10
floating_modifier $mod

# Terminal, launcher, close window
bindsym $mod+Return exec alacritty
bindsym $mod+d exec dmenu_run -fn 'JetBrains Mono:size=11'
bindsym $mod+Shift+q kill

# Focus (vim keys + arrows)
bindsym $mod+h focus left
bindsym $mod+j focus down
bindsym $mod+k focus up
bindsym $mod+l focus right
bindsym $mod+Left focus left
bindsym $mod+Down focus down
bindsym $mod+Up focus up
bindsym $mod+Right focus right

# Move window (vim keys + arrows)
bindsym $mod+Shift+h move left
bindsym $mod+Shift+j move down
bindsym $mod+Shift+k move up
bindsym $mod+Shift+l move right
bindsym $mod+Shift+Left move left
bindsym $mod+Shift+Down move down
bindsym $mod+Shift+Up move up
bindsym $mod+Shift+Right move right

# Layout
bindsym $mod+i split h
bindsym $mod+v split v
bindsym $mod+f fullscreen toggle
bindsym $mod+s layout stacking
bindsym $mod+w layout tabbed
bindsym $mod+e layout toggle split
bindsym $mod+Shift+space floating toggle
bindsym $mod+space focus mode_toggle

# Resize mode
mode "resize" {
    bindsym h resize shrink width 10 px or 10 ppt
    bindsym j resize grow height 10 px or 10 ppt
    bindsym k resize shrink height 10 px or 10 ppt
    bindsym l resize grow width 10 px or 10 ppt
    bindsym Left resize shrink width 10 px or 10 ppt
    bindsym Down resize grow height 10 px or 10 ppt
    bindsym Up resize shrink height 10 px or 10 ppt
    bindsym Right resize grow width 10 px or 10 ppt
    bindsym Return mode "default"
    bindsym Escape mode "default"
}
bindsym $mod+r mode "resize"

# Workspaces
bindsym $mod+1 workspace 1
bindsym $mod+2 workspace 2
bindsym $mod+3 workspace 3
bindsym $mod+4 workspace 4
bindsym $mod+5 workspace 5
bindsym $mod+6 workspace 6
bindsym $mod+7 workspace 7
bindsym $mod+8 workspace 8
bindsym $mod+9 workspace 9
bindsym $mod+0 workspace 10
bindsym $mod+Shift+1 move container to workspace 1
bindsym $mod+Shift+2 move container to workspace 2
bindsym $mod+Shift+3 move container to workspace 3
bindsym $mod+Shift+4 move container to workspace 4
bindsym $mod+Shift+5 move container to workspace 5
bindsym $mod+Shift+6 move container to workspace 6
bindsym $mod+Shift+7 move container to workspace 7
bindsym $mod+Shift+8 move container to workspace 8
bindsym $mod+Shift+9 move container to workspace 9
bindsym $mod+Shift+0 move container to workspace 10

# Reload / restart / exit (exit drops you back to the tty)
bindsym $mod+Shift+c reload
bindsym $mod+Shift+r restart
bindsym $mod+Shift+e exec "i3-nagbar -t warning -m 'Exit i3?' -b 'Yes' 'i3-msg exit'"

bar {
    status_command i3status
    position bottom
    font pango:JetBrains Mono 10
}
EOF

# --- VIM CONFIG (Colemak movement: a=left r=down s=up t=right) ---
# The displaced commands are swapped onto h/j/k/l so nothing is lost:
#   a (append) -> h, r (replace) -> j, s (substitute) -> k, t (till) -> l
case $VIM_CHOICE in
    [Yy]*)
        if ! grep -q "colemak movement: a r s t" "$USER_HOME/.vimrc" 2>/dev/null; then
            cat <<'EOF' >> "$USER_HOME/.vimrc"
" colemak movement: a r s t = left down up right
noremap a h
noremap r j
noremap s k
noremap t l
noremap h a
noremap j r
noremap k s
noremap l t
EOF
        fi
        chown "$TARGET_USER:$USER_GROUP" "$USER_HOME/.vimrc"
        ;;
esac

# --- QUTEBROWSER CONFIG (Colemak movement: a=left r=down s=up t=right) ---
# The first letter of every default key is swapped (a<->h, r<->j, s<->k, t<->l),
# so scrolling lands on a/r/s/t and each displaced default (reload, tab-close,
# the settings prefix, ...) moves onto the matching h/j/k/l key.
case $QUTE_CHOICE in
    [Yy]*)
        QUTE_DIR="$USER_HOME/.config/qutebrowser"
        QUTE_CONF="$QUTE_DIR/config.py"
        mkdir -p "$QUTE_DIR"
        if ! grep -q "colemak movement: a r s t" "$QUTE_CONF" 2>/dev/null; then
            [ -f "$QUTE_CONF" ] && mv "$QUTE_CONF" "$QUTE_CONF.bak"
            cat <<'EOF' > "$QUTE_CONF"
config.load_autoconfig()

c.fonts.default_family = 'JetBrains Mono'
c.fonts.default_size = '10pt'

# Qwant as search engine and homepage
c.url.searchengines = {'DEFAULT': 'https://www.qwant.com/?q={}'}
c.url.start_pages = ['https://www.qwant.com']
c.url.default_page = 'https://www.qwant.com'

# colemak movement: a r s t = left down up right
swap = {'a': 'h', 'h': 'a', 'r': 'j', 'j': 'r',
        's': 'k', 'k': 's', 't': 'l', 'l': 't'}
moves = [(key, cmd) for key, cmd in c.bindings.default['normal'].items()
         if key[0] in swap]
for key, cmd in moves:
    config.unbind(key)
for key, cmd in moves:
    config.bind(swap[key[0]] + key[1:], cmd)
EOF
        fi
        ;;
esac

# Ownership
chown -R "$TARGET_USER:$USER_GROUP" "$USER_HOME/.config" "$USER_HOME/.xinitrc"

echo "-------------------------------------------------------"
echo "Setup complete. Reboot, log in on the tty, then run: startx"
echo "-------------------------------------------------------"
