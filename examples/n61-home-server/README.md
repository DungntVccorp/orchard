# n61-home-server

An iPhone 6 (n61, A8) with iOS removed, running Orchard's minimal Alpine from its own disk as a small
always-on server: it stays plugged into a Linux host by USB, takes its network from that host, keeps
its battery between 40% and 80%, shows a status page on its screen, and the host starts it again by
itself whenever the phone is put in DFU mode.

Unlike the other examples this is not a RAM payload for `orchard run`: it is a set of scripts and
OpenRC services added to an installed system (`orchard install minimal-linux`). Tried on one iPhone 6
(iPhone7,2) on 2026-12-04, with Orchard 0.3.16 and an Armbian aarch64 box as the host.

```text
setup.sh                     # run as root in the installed system: packages, doas, services
device/                      # copied to / on the iPhone
├── usr/local/bin/wifi        # wifi SSID: save a network (asks for its password); wifi: state
├── usr/local/bin/display     # display on|off|status|0-100: backlight, keeps the picture across off/on
├── usr/local/sbin/powerkey   # the Power key toggles the screen
├── usr/local/sbin/chargectl  # battery between 40% and 80% through the USB current request
└── etc/init.d/               # wifi, usbnet, powerkey, chargectl, statusd (OpenRC)
statusd/                     # Rust: the status page, Wi-Fi settings, a keyboard and Claude Code, drawn into /dev/fb0
host/                        # on the Linux computer the iPhone is plugged into
├── iphone-autoboot(.service) # orchard launch --ibss whenever the phone shows up in DFU mode
├── 50-iphone-usb             # NetworkManager hook: proxy ARP, routing, NAT for the phone
└── garp                      # gratuitous ARP, so the LAN finds the phone's address at the host
```

## Booting after iOS is removed: use the ibss route

After [removing iOS](../../docs/remove-ios.md), the default palera1n route stopped working on this
phone: checkm8 succeeds, then right after "Sending pongo image" the phone falls back to Recovery mode,
on every try and every USB port. The ibss route (gaster and Apple's patched iBSS and iBEC, then m1n1)
starts it in about 15 seconds and asks for no password:

```sh
orchard install minimal-linux --no-split --ssh --boot ibss
orchard launch --ibss            # every later start, from DFU mode
```

## Getting root

The installed minimal-linux has one user, `tablet`, no `sudo` or `doas`, and a locked root. To run
`setup.sh`, boot a RAM payload with a root shell over USB (`orchard run --boot ibss ...`), then:

```sh
modprobe asp
mount /dev/asp0n1p2 /mnt          # the installed root; check with blkid
mount -t proc proc /mnt/proc; mount -o bind /dev /mnt/dev
# copy this folder to /mnt/home/tablet/n61-home-server first (orchard push while the system runs)
chroot /mnt sh /home/tablet/n61-home-server/setup.sh --tz Asia/Ho_Chi_Minh
umount /mnt/dev /mnt/proc; umount /mnt
```

There is no network in the chroot, so put the packages in `apks/` beforehand (see `setup.sh`).
Busybox `install` takes one file at a time, which is why `setup.sh` uses `cp`.

## Network over USB, on the LAN

The phone's USB gadget is a CDC-NCM network card: the phone is `172.16.42.1` and hands
`172.16.42.2` to the host by DHCP. `usbnet` adds the phone's LAN address (`LANIP` in
`etc/init.d/usbnet`, 192.168.1.50 here) to `usb0` and routes everything through the host. On the
host, `50-iphone-usb` (set the same `LANIP`) routes that address to `usb0` and answers ARP for it on
`eth0`, so every computer on the LAN reaches the phone at its own address, without a bridge and
without touching the host's `eth0` setup. Wi-Fi is then off (`setup.sh` without `--wifi`), which
saves power; `setup.sh --wifi` and `wifi SSID` use Wi-Fi instead, with power save off.

Host side, as root:

```sh
install -m 755 host/50-iphone-usb /etc/NetworkManager/dispatcher.d/
install -m 755 host/garp /usr/local/sbin/
nmcli con modify "<the usb0 connection>" ipv4.never-default yes   # the phone is no default route
```

## Charging between 40% and 80%

The kernel offers no charge limit on the n61 (`Charging control: missing`). But the charger takes
at most what the USB host granted the gadget: with the gadget's `MaxPower` at 100 mA the input limit
drops to 100 mA, less than the phone uses, and the battery runs down by about 20 mA. `chargectl`
switches `MaxPower` between 100 (at 80%) and 500 (at 40%) by unbinding and rebinding the gadget;
the USB network drops for about a second at each switch and comes back by itself. The older way,
switching the host's USB port off, also cuts the network and the phone then draws about 90 mA anyway.

## The screen

This system has no text console on the n61 (`minimal-console`: "Unexpected display driver"), so
`statusd` draws the page itself with a built-in 5x7 font: time, uptime, link and addresses, CPU,
load, RAM, disk, charger temperature, battery level, temperature, voltage, current, health and the
current request. It redraws every 5 s while the backlight is on and turns the screen off 60 s after
it came on (`--off-after N`, 0 never); the Power key turns it on again. After boot the panel still
shows the boot splash, so the service blanks and unblanks `fb0` once at start. Build it on any
computer with the `aarch64-unknown-linux-musl` target:

```sh
cd statusd && cargo build --release
cp target/aarch64-unknown-linux-musl/release/statusd ../statusd-aarch64   # static, about 2.4 MB
mkdir -p ../statusd-data                                                  # the typing tables, 14 MB
cp ~/.cargo/git/checkouts/ngosen-*/644bd81/data/{diacritics.names,diacritics.timsen,english-common.txt,keep-words.txt} ../statusd-data/
```

The screen is touched too. The pages come from this program's port to the VNPT Lotus S3
(pmaports, `device/testing/lotuss3-statusd`) and are laid out for 720x1280; the 750x1334 panel shows
them in its middle.

- **The gear** opens the settings. *Wi-Fi* lists the networks around, joins one with the password
  typed on the screen keyboard, and goes back to the network before when the new one does not work.
  It talks to `wpa_supplicant`'s control socket, which the `wifi` service opens (`-C`). *Gõ thử tiếng
  Việt* is a page to try the keyboard: Telex, with word suggestions (`statusd --type` does the same
  with stdin).
- **Claude Code** at the bottom opens the installed `claude` on a terminal with that keyboard, behind
  a PIN that is asked again whenever the screen went off. statusd is root, but `claude` runs as the
  user who installed it: statusd starts `/opt/work/start_claude.command`, which changes to the owner
  of `/opt/work` and reads `CLAUDE_CODE_OAUTH_TOKEN` from `/opt/work/.env` (`STATUSD_CLAUDE` names
  another program). That script is `start_claude.command` here: install Claude Code as that user,
  then copy the script to `/opt/work`, owned by that user, with the token in `.env` (mode 600). That user has `doas` without a password, so the PIN is what protects the phone
  from whoever holds it.

- **The microphone key** on the Claude Code page turns Vietnamese speech into text in Claude's input,
  on the phone itself: `statusd/hear/` records with `arecord` and recognizes with
  [tinyasr](https://github.com/dkaraush/tinyasr) (Apache-2.0; `hear/get-tinyasr.sh` fetches its
  source and, with a directory, its model, 43 MB). Recognizing works on the n61: 12 s of speech
  from a file (`hear FILE`) took about 2 s. Recording does not yet: Linux has no sound card on this
  phone, so the key says "Máy này chưa có micro" until `/proc/asound/pcm` lists a capture device.
  Build it like statusd: `cd statusd/hear && sh get-tinyasr.sh ../../statusd-asr && cargo build --release`
  (the directory gets the model), then copy `target/aarch64-unknown-linux-musl/release/hear` to
  `../../hear-aarch64`.

The keyboard types Vietnamese with the core of [Ngó Sen](https://github.com/ngosen/ngosen)
(GPL-3.0-or-later), which makes statusd as a whole GPL-3.0-or-later. Its files: the fonts
`font-inter`, `font-jetbrains-mono` and `font-dejavu`, the tables in `/usr/local/share/statusd`,
and the PIN, zoom and learned words in `/var/lib/statusd`. `setup.sh` installs them.

## Starting again by itself

If the battery runs flat, the phone comes back in Recovery mode, and only DFU mode can start Linux;
DFU takes the buttons. With `host/iphone-autoboot` running on the host, putting the phone in DFU
mode is all it takes: the host sees it within seconds and runs `orchard launch --ibss`.

```sh
# on an aarch64 Linux host, as root: the orchard command, then the service
curl -fsSL https://raw.githubusercontent.com/OrchardLinux/tools/main/install.sh | ORCHARD_BIN=/usr/local/bin sh
orchard setup usb
install -m 755 host/iphone-autoboot /usr/local/sbin/
install -m 644 host/iphone-autoboot.service /etc/systemd/system/
systemctl daemon-reload && systemctl enable --now iphone-autoboot
```

The service sets `HOME`: without it orchard stops at once ("HOME is not set"). In the one run tried,
the launch log showed `DFU reset: failed to reset device (errno 22)` once, and the phone still
started about 40 s after it entered DFU mode.
