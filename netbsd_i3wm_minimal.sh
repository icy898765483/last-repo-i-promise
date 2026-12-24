#!/bin/sh

# Minimal i3wm setup for NetBSD (written for 11.x)
# Based on the original deployment script by Cameron Taylor
#
# - X and the GPU drivers are part of the base system
# - Packages come from pkgsrc binaries through pkgin
# - No display manager: log in on the console and run `startx`

KB_LAYOUT="us"
KB_VARIANT="colemak"

# --- CHECKS ---
die() { echo "Error: $*" >&2; exit 1; }
[ "$(uname -s)" = "NetBSD" ] || die "this script is for NetBSD."
[ "$(id -u)" -eq 0 ] || die "run this script as root."
PATH="$PATH:/usr/pkg/bin:/usr/pkg/sbin:/usr/X11R7/bin"
export PATH
# Install the X sets from the official mirror if they are missing
if [ ! -x /usr/X11R7/bin/Xorg ] || [ ! -x /usr/X11R7/bin/startx ] || [ ! -d /usr/X11R7/lib/X11/fonts/misc ]; then
    REL=$(uname -r)
    echo "$REL" | grep -Eq '^[0-9]+\.[0-9]+$' || \
        die "X sets are missing. Automatic install only works on releases."
    URL="https://cdn.NetBSD.org/pub/NetBSD/NetBSD-$REL/$(uname -m)/binary/sets"
    TMP=$(mktemp -d /var/tmp/xsets.XXXXXXXXXX) || die "cannot create a temporary directory."
    cd "$TMP" || die "cannot enter $TMP."
    ftp -o SHA512 "$URL/SHA512" || die "could not download the checksums."
    # amd64 uses .tar.xz, some other architectures use .tgz
    EXT=tar.xz
    grep -q "(xbase.tar.xz)" SHA512 || EXT=tgz
    for S in xbase xetc xfont xserver; do
        F="$S.$EXT"
        ftp -o "$F" "$URL/$F" || die "could not download $F."
        grep -qxF "$(cksum -a sha512 "$F")" SHA512 || die "checksum mismatch for $F."
    done
    for S in xbase xetc xfont xserver; do
        tar -C / -xzpf "$S.$EXT" || die "could not extract $S."
    done
    cd / && rm -rf "$TMP"
fi

TARGET_USER="${SUDO_USER:-${DOAS_USER:-$(logname 2>/dev/null)}}"
[ -n "$TARGET_USER" ] && [ "$TARGET_USER" != "root" ] || die "run this from your normal user account."
USER_HOME=$(getent passwd "$TARGET_USER" | cut -d: -f6)
[ -d "$USER_HOME" ] || die "no home directory for $TARGET_USER."
USER_GROUP=$(id -gn "$TARGET_USER")

backup() {
    [ -f "$1" ] && [ ! -f "$1.bak" ] && cp -p "$1" "$1.bak"
    return 0
}

# --- OPTIONS ---
echo "Install vim with Colemak movement keys (a r s t)? [y/N]"
read -r VIM_CHOICE
echo "Install git? (gcc, as and ld come with the base compiler set) [y/N]"
read -r DEV_CHOICE
echo "Install qutebrowser with Colemak movement keys (a r s t)? [y/N]"
read -r QUTE_CHOICE
echo "Install sound (pulseaudio + pavucontrol)? [y/N]"
read -r SOUND_CHOICE
echo "Set up doas so your user can run commands as root, without a password? [y/N]"
read -r ROOT_CHOICE

echo "Setting up i3 for $TARGET_USER..."

# 1. SOFTWARE
if ! command -v pkgin >/dev/null 2>&1; then
    PKG_PATH="https://cdn.NetBSD.org/pub/pkgsrc/packages/NetBSD/$(uname -p)/$(uname -r | cut -d_ -f1)/All"
    export PKG_PATH
    pkg_add pkgin || die "could not install pkgin."
    mkdir -p /usr/pkg/etc/pkgin
    echo "$PKG_PATH" > /usr/pkg/etc/pkgin/repositories.conf
fi
pkgin update || die "pkgin update failed."
pkgin -y install i3 i3status dmenu alacritty JetBrainsMono-ttf || die "package install failed."
case $VIM_CHOICE in [Yy]*) pkgin -y install vim ;; esac
case $DEV_CHOICE in
    [Yy]*)
        pkgin -y install git-base
        [ -x /usr/bin/gcc ] || echo "Warning: gcc is missing; add the comp set."
        ;;
esac
case $QUTE_CHOICE in
    [Yy]*)
        # The package name carries the Python version, e.g. py313-qutebrowser
        QUTE_PKG=$(pkgin avail | awk '{print $1}' | grep '^py[0-9]*-qutebrowser-' | tail -n 1)
        if [ -n "$QUTE_PKG" ]; then
            pkgin -y install "$QUTE_PKG"
        else
            echo "Warning: no qutebrowser binary package for this release/architecture."
        fi
        ;;
esac
case $SOUND_CHOICE in [Yy]*) pkgin -y install pulseaudio pavucontrol ;; esac

# 2. DOAS
case $ROOT_CHOICE in
    [Yy]*)
        pkgin -y install doas
        RULE="permit nopass $TARGET_USER as root"
        mkdir -p /usr/pkg/etc
        grep -qxF "$RULE" /usr/pkg/etc/doas.conf 2>/dev/null || printf '\n%s\n' "$RULE" >> /usr/pkg/etc/doas.conf
        ;;
esac

# 3. USER CONFIGURATION
mkdir -p "$USER_HOME/.config/i3"

backup "$USER_HOME/.xinitrc"
{
    echo '#!/bin/sh'
    echo 'PATH="$PATH:/usr/pkg/bin:/usr/X11R7/bin"; export PATH'
    echo 'export LANG=en_US.UTF-8'
    echo "setxkbmap -layout $KB_LAYOUT -variant $KB_VARIANT"
    case $SOUND_CHOICE in
        [Yy]*) echo 'pulseaudio --start' ;;
    esac
    echo 'exec i3'
} > "$USER_HOME/.xinitrc"
chmod +x "$USER_HOME/.xinitrc"

# --- FONTS (make sure fontconfig looks in pkgsrc's font directory) ---
mkdir -p "$USER_HOME/.config/fontconfig"
backup "$USER_HOME/.config/fontconfig/fonts.conf"
cat <<'EOF' > "$USER_HOME/.config/fontconfig/fonts.conf"
<?xml version="1.0"?>
<!DOCTYPE fontconfig SYSTEM "fonts.dtd">
<fontconfig>
  <dir>/usr/pkg/share/fonts</dir>
</fontconfig>
EOF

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
echo "REMINDER: setup is finished."
echo "1. Log out, then log in again on the console."
echo "2. Start i3:     startx"
echo "3. Back to tty:  Mod4+Shift+e (exits i3)"
echo "-------------------------------------------------------"
