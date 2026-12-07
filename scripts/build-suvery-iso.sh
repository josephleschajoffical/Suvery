#!/bin/bash
# SUVERY SECURITY OS - ISO builder (Arch Linux, kernel linux-hardened, archiso)
# Va eseguito come root dentro un container archlinux --privileged.
set -e
REPO="$(cd "$(dirname "$0")/.." && pwd)"
W=/var/tmp/suvery-build; P="$W/profile"; OUT="$W/out"
rm -rf "$W"; mkdir -p "$P" "$OUT"

echo ">>> [1/6] Strumenti..."
pacman -Syu --noconfirm --needed archiso imagemagick openssl grub mtools dosfstools
cp -r /usr/share/archiso/configs/releng/. "$P/"

echo ">>> [2/6] Pacchetti..."
sed -i 's/^linux$/linux-hardened/' "$P/packages.x86_64"
grep -qx linux-hardened "$P/packages.x86_64" || echo linux-hardened >> "$P/packages.x86_64"
sed -i '/^linux-headers$/d' "$P/packages.x86_64"
cat > "$W/extra.txt" <<'L'
xorg-server
xorg-xinit
xf86-input-libinput
mesa
xf86-video-vesa
xf86-video-fbdev
gnome
gdm
xterm
networkmanager
firefox
mpv
ttf-dejavu
noto-fonts
sudo
rsync
gptfdisk
dosfstools
grub
efibootmgr
nftables
apparmor
audit
openssh
nmap
wireshark-qt
tcpdump
aircrack-ng
hashcat
john
hydra
sqlmap
lynis
clamav
rkhunter
gnupg
keepassxc
vim
htop
git
curl
wget
L
: > "$W/missing.txt"
while read -r p; do
    if pacman -Si "$p" >/dev/null 2>&1 || pacman -Sg "$p" 2>/dev/null | grep -q .; then echo "$p" >> "$P/packages.x86_64"
    else echo "AVVISO: pacchetto non trovato: $p" >&2; echo "$p" >> "$W/missing.txt"; fi
done < "$W/extra.txt"
sort -u -o "$P/packages.x86_64" "$P/packages.x86_64"

echo ">>> [3/6] Marchio, kernel hardened, avvio..."
sed -i 's/^iso_name=.*/iso_name="suvery-security-os"/; s/^iso_label=.*/iso_label="SUVERY_OS"/; s/^iso_publisher=.*/iso_publisher="Suvery Security OS"/; s/^iso_application=.*/iso_application="Suvery Security OS"/' "$P/profiledef.sh"
# UEFI con GRUB (mostra sfondo con logo)
cp "$P/profiledef.sh" "$W/profiledef.systemd-boot.sh"
sed -i "s/'uefi\.systemd-boot'/'uefi.grub'/" "$P/profiledef.sh"
grep -n bootmodes -A8 "$P/profiledef.sh" | head -12
# preset del kernel hardened
if [ -f "$P/airootfs/etc/mkinitcpio.d/linux.preset" ]; then
    sed 's/vmlinuz-linux/vmlinuz-linux-hardened/g; s/initramfs-linux/initramfs-linux-hardened/g' \
        "$P/airootfs/etc/mkinitcpio.d/linux.preset" > "$P/airootfs/etc/mkinitcpio.d/linux-hardened.preset"
    rm -f "$P/airootfs/etc/mkinitcpio.d/linux.preset"
fi
SEC="lsm=landlock,lockdown,yama,integrity,apparmor,bpf slab_nomerge init_on_alloc=1 init_on_free=1 page_alloc.shuffle=1 randomize_kstack_offset=on vsyscall=none debugfs=off"
for f in $(grep -rIl -E "vmlinuz-linux|Arch Linux|archisobasedir" "$P/syslinux" "$P/grub" "$P/efiboot" 2>/dev/null); do
    sed -i "s#vmlinuz-linux#vmlinuz-linux-hardened#g; s#initramfs-linux\.img#initramfs-linux-hardened.img#g; s#Arch Linux#Suvery Security OS#g; s#archisobasedir=%INSTALL_DIR%#archisobasedir=%INSTALL_DIR% ${SEC}#g" "$f"
done
grep -rn "vmlinuz-linux-hardened" "$P/syslinux" "$P/grub" | head -3
grep -rq "vmlinuz-linux-hardened" "$P/syslinux" "$P/grub" || { echo "ERRORE: boot non adattato" >&2; exit 1; }
# immagini del menu di avvio
convert "$REPO/assets/suvery-wallpaper.png" -resize 800x600^ -gravity center -extent 800x600 "$P/syslinux/splash.png"
convert "$REPO/assets/suvery-wallpaper.png" -resize 1920x1080^ -gravity center -extent 1920x1080 \
    -strip -interlace none -define png:color-type=2 "$P/grub/suvery.png"
# GRUB ha bisogno di un font per la modalita' grafica: senza, lo sfondo non appare
for f in /usr/share/grub/unicode.pf2 /boot/grub/fonts/unicode.pf2; do
    [ -f "$f" ] && cp -f "$f" "$P/grub/unicode.pf2" && break
done
[ -f "$P/grub/unicode.pf2" ] || { echo "ERRORE: font GRUB non trovato" >&2; exit 1; }
cat > "$W/gbg.cfg" <<'G'
insmod all_video
insmod gfxterm
insmod png
insmod font
if loadfont ($root)/boot/grub/unicode.pf2; then
    set gfxmode=auto
    terminal_output gfxterm
    background_image -m stretch ($root)/boot/grub/suvery.png
    set color_normal=white/black
    set color_highlight=black/light-cyan
fi
G
for cfg in "$P/grub/"*.cfg; do
    if grep -q -- '--set=root' "$cfg"; then
        awk -v f="$W/gbg.cfg" '
            !ins && /--set=root/ { print; while ((getline l < f) > 0) print l; close(f); ins=1; next }
            { print }
        ' "$cfg" > "$cfg.new"
    else
        cat "$W/gbg.cfg" "$cfg" > "$cfg.new"
    fi
    mv "$cfg.new" "$cfg"
done
grep -l background_image "$P/grub/"*.cfg | head -3

echo ">>> [4/6] Sistema live (utente, desktop, servizi, sicurezza)..."
A="$P/airootfs"
cp -a "$REPO/overlay/." "$A/"
mkdir -p "$A/home/admin" "$A/etc/systemd/system/multi-user.target.wants" "$A/etc/systemd/system/graphical.target.wants"
cp -a "$REPO/overlay/etc/skel/." "$A/home/admin/"
[ -f "$A/etc/passwd" ] || echo 'root:x:0:0:root:/root:/usr/bin/bash' > "$A/etc/passwd"
[ -f "$A/etc/group" ] || echo 'root:x:0:root' > "$A/etc/group"
[ -f "$A/etc/shadow" ] || echo 'root::14871::::::' > "$A/etc/shadow"
[ -f "$A/etc/gshadow" ] || echo 'root:!*::root' > "$A/etc/gshadow"
echo 'admin:x:1000:1000:Suvery User:/home/admin:/bin/bash' >> "$A/etc/passwd"
echo "admin:$(openssl passwd -6 admin):14871:0:99999:7:::" >> "$A/etc/shadow"
echo 'admin:x:1000:' >> "$A/etc/group"; echo 'admin:!::' >> "$A/etc/gshadow"
if grep -q '^wheel:' "$A/etc/group"; then sed -i '/^wheel:/ s/$/,admin/; s/^\(wheel:[^:]*:[^:]*:\),/\1/' "$A/etc/group"; else echo 'wheel:x:998:admin' >> "$A/etc/group"; fi
grep -q '^autologin:' "$A/etc/group" || echo 'autologin:x:997:admin' >> "$A/etc/group"
sed -i '/^autologin:/ { /admin/! s/$/admin/ }' "$A/etc/group"
for g in wheel autologin; do grep -q "^$g:" "$A/etc/gshadow" || echo "$g:!::admin" >> "$A/etc/gshadow"; done
ln -sf /usr/lib/systemd/system/gdm.service "$A/etc/systemd/system/display-manager.service"
ln -sf /usr/lib/systemd/system/graphical.target "$A/etc/systemd/system/default.target"
for s in NetworkManager nftables apparmor auditd; do
    ln -sf "/usr/lib/systemd/system/$s.service" "$A/etc/systemd/system/multi-user.target.wants/$s.service"
done
# NetworkManager al posto di systemd-networkd/iwd del profilo base
rm -f "$A"/etc/systemd/system/multi-user.target.wants/{systemd-networkd,iwd}.service \
      "$A"/etc/systemd/system/sockets.target.wants/systemd-networkd.socket \
      "$A"/etc/systemd/system/network-online.target.wants/systemd-networkd-wait-online.service
# permessi
sed -i '/^file_permissions=(/a\  ["/usr/local/sbin/suvery-installer"]="0:0:755"\n  ["/etc/sudoers.d/g_wheel_live"]="0:0:440"\n  ["/home/admin"]="1000:1000:750"' "$P/profiledef.sh"


# --- Lingua italiana (sistema, console, tastiera, GNOME) ---
sed -i 's/^#it_IT.UTF-8 UTF-8/it_IT.UTF-8 UTF-8/; s/^#en_US.UTF-8 UTF-8/en_US.UTF-8 UTF-8/' /etc/locale.gen
locale-gen
mkdir -p "$A/usr/lib/locale" "$A/etc/X11/xorg.conf.d"
cp -f /usr/lib/locale/locale-archive "$A/usr/lib/locale/locale-archive"
printf 'it_IT.UTF-8 UTF-8\nen_US.UTF-8 UTF-8\n' > "$A/etc/locale.gen"
printf 'LANG=it_IT.UTF-8\n' > "$A/etc/locale.conf"
printf 'KEYMAP=it\nFONT=lat9w-16\n' > "$A/etc/vconsole.conf"
cat > "$A/etc/X11/xorg.conf.d/00-keyboard.conf" <<'K'
Section "InputClass"
    Identifier "tastiera"
    MatchIsKeyboard "on"
    Option "XkbLayout" "it"
EndSection
K
mkdir -p "$A/etc/skel/.config/autostart"
cat > "$A/etc/skel/.config/autostart/suvery-lingua.desktop" <<'G'
[Desktop Entry]
Type=Application
Name=Suvery lingua
Exec=sh -c "gsettings set org.gnome.desktop.input-sources sources \"[('xkb','it')]\""
X-GNOME-Autostart-enabled=true
G
cp -a "$REPO/overlay/etc/skel/." "$A/home/admin/" 2>/dev/null || true
cp -a "$A/etc/skel/.config/autostart/suvery-lingua.desktop" "$A/home/admin/.config/autostart/" 2>/dev/null || true

echo ">>> [5/6] Costruzione ISO (lunga)..."
if ! mkarchiso -v -w "$W/work" -o "$OUT" "$P" > "$W/mkarchiso.log" 2>&1; then
    echo "AVVISO: avvio UEFI con GRUB non riuscito, riprovo con systemd-boot" >&2
    tail -n 40 "$W/mkarchiso.log" >&2
    rm -rf "$W/work" "$OUT"/*; cp "$W/profiledef.systemd-boot.sh" "$P/profiledef.sh"
    sed -i '/^file_permissions=(/a\  ["/usr/local/sbin/suvery-installer"]="0:0:755"\n  ["/etc/sudoers.d/g_wheel_live"]="0:0:440"\n  ["/home/admin"]="1000:1000:750"' "$P/profiledef.sh"
    mkarchiso -v -w "$W/work" -o "$OUT" "$P" 2>&1 | tail -n 200
else
    tail -n 30 "$W/mkarchiso.log"
fi

echo ">>> [6/6] Risultato..."
ISO="$(ls "$OUT"/*.iso 2>/dev/null | head -1)"
[ -n "$ISO" ] || { echo "ERRORE: ISO non trovata." >&2; exit 1; }
F="$REPO/suvery-security-os-1.0-amd64.iso"
mv -f "$ISO" "$F"
[ -s "$W/missing.txt" ] && { echo "Pacchetti non installati:"; cat "$W/missing.txt"; }
ls -la "$F"
