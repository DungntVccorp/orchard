#!/bin/sh
# setup.sh: turn an installed minimal-linux (Alpine) on an iPhone 6 (n61) into a small always-on server.
# Run as root inside the installed system: the system has no sudo or doas and root is locked, so boot a
# RAM payload with a root shell, mount the disk and chroot into it (README.md, "Getting root").
#
#   sh setup.sh [--wifi] [--tz Area/City]
#
# The packages come from Alpine's mirror when there is a network, else from ./apks/*.apk next to this
# script (download them on another computer: doas wpa_supplicant iw htop and their dependencies).
# statusd must be built first (statusd/README) and copied to ./statusd-aarch64.
# Undo: apk del doas wpa_supplicant iw htop; rm the files under device/ from /; rc-update add orchard-buttons default
set -eu
here=$(cd "$(dirname "$0")" && pwd)
wifi= tz=
while [ $# -gt 0 ]; do
    case "$1" in
        --wifi) wifi=1 ;;
        --tz) tz=$2; shift ;;
        *) echo "usage: setup.sh [--wifi] [--tz Area/City]" >&2; exit 1 ;;
    esac
    shift
done

pkgs="doas wpa_supplicant iw htop"
if ls "$here"/apks/*.apk >/dev/null 2>&1; then
    apk add --no-network "$here"/apks/*.apk
else
    apk add $pkgs
fi

# doas for the one user, without a password: it only signs in with SSH keys. Remove the file to ask.
mkdir -p /etc/doas.d
echo 'permit nopass tablet as root' > /etc/doas.d/tablet.conf
chmod 600 /etc/doas.d/tablet.conf

# /dev/pts: without devfs in sysinit, SSH cannot open a terminal ("PTY allocation request failed").
rc-update add devfs sysinit

# The scripts and services, then the binaries on the default PATH of SSH commands.
cp -R "$here"/device/. /
chown -R root:root /usr/local/bin /usr/local/sbin /etc/init.d
ln -sf /usr/local/bin/wifi /usr/bin/wifi
ln -sf /usr/local/bin/display /usr/bin/display
if [ -f "$here/statusd-aarch64" ]; then
    install -m 755 "$here/statusd-aarch64" /usr/local/sbin/statusd
    rc-update add statusd default
else
    echo "setup: no statusd-aarch64 here, the status screen is left out" >&2
fi

rc-update add powerkey default
rc-update add chargectl default
rc-update del orchard-buttons default || true   # the demo button service; powerkey takes the Power key
if [ -n "$wifi" ]; then
    rc-update add wifi default                  # then: wifi SSID (asks for the password)
else
    rc-update add usbnet default                # network over USB through the host (host/)
fi

if [ -n "$tz" ]; then
    apk add tzdata && cp "/usr/share/zoneinfo/$tz" /etc/localtime && echo "$tz" > /etc/timezone && apk del tzdata
fi
echo "setup: done"
