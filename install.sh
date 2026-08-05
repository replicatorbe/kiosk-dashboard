#!/bin/bash
#
# install.sh — déploie le kiosk sur la machine d'affichage.
# sMug (Jérôme Fafchamps)
#
#   sudo ./install.sh              # scripts + conf + autostart XFCE
#   sudo ./install.sh --systemd    # scripts + conf + unité systemd
#   sudo ./install.sh --sudoers    # ajoute la règle NOPASSWD reboot
#
# Les deux mécanismes de lancement sont mutuellement exclusifs : en installer
# un désactive l'autre, sinon deux instances du kiosk se disputent les écrans.

set -euo pipefail

SRC="$(cd "$(dirname "$0")" && pwd)"
BIN=/usr/local/bin
CONF=/etc/kiosk-dashboard.conf
KIOSK_USER="${SUDO_USER:-kiosk}"
AUTOSTART="/home/$KIOSK_USER/.config/autostart/kiosk-dashboard.desktop"
UNIT=/etc/systemd/system/kiosk-dashboard.service
SUDOERS=/etc/sudoers.d/kiosk-reboot

MODE=autostart
WITH_SUDOERS=0
for arg in "$@"; do
    case "$arg" in
        --systemd) MODE=systemd ;;
        --sudoers) WITH_SUDOERS=1 ;;
        *) echo "Option inconnue : $arg"; exit 2 ;;
    esac
done

[ "$(id -u)" -eq 0 ] || { echo "Lance en root :  sudo $0 $*"; exit 1; }

echo "[install] utilisateur cible : $KIOSK_USER — mode : $MODE"

echo "[install] 1/5 — vérification syntaxe des scripts…"
bash -n "$SRC/kiosk-dashboard.sh"
bash -n "$SRC/network-watchdog.sh"

echo "[install] 2/5 — installation des scripts dans $BIN…"
for s in kiosk-dashboard.sh network-watchdog.sh; do
    if [ -f "$BIN/$s" ] && ! cmp -s "$SRC/$s" "$BIN/$s"; then
        cp -a "$BIN/$s" "$BIN/$s.bak-$(date +%F-%H%M%S)"
        echo "         sauvegarde de l'ancien $s"
    fi
    install -o root -g root -m 755 "$SRC/$s" "$BIN/$s"
done

echo "[install] 3/5 — configuration ($CONF)…"
if [ -f "$CONF" ]; then
    echo "         déjà présent, conservé tel quel"
else
    install -o root -g root -m 644 "$SRC/kiosk.conf.example" "$CONF"
    echo "         ⚠  créé depuis l'exemple — ÉDITE-LE, il pointe vers example.org"
fi

echo "[install] 4/5 — mécanisme de lancement ($MODE)…"
if [ "$MODE" = systemd ]; then
    sed -e "s|^User=.*|User=$KIOSK_USER|" \
        -e "s|^Environment=XAUTHORITY=.*|Environment=XAUTHORITY=/home/$KIOSK_USER/.Xauthority|" \
        "$SRC/systemd/kiosk-dashboard.service" > "$UNIT"
    chmod 644 "$UNIT"
    rm -f "$AUTOSTART"
    systemctl daemon-reload
    systemctl enable kiosk-dashboard.service
    echo "         unité installée + autostart XFCE supprimé"
else
    install -d -o "$KIOSK_USER" -g "$KIOSK_USER" "$(dirname "$AUTOSTART")"
    install -o "$KIOSK_USER" -g "$KIOSK_USER" -m 755 \
        "$SRC/autostart/kiosk-dashboard.desktop" "$AUTOSTART"
    if systemctl is-enabled kiosk-dashboard.service >/dev/null 2>&1; then
        systemctl disable --now kiosk-dashboard.service
        echo "         unité systemd désactivée (l'autostart prend le relais)"
    fi
    echo "         autostart XFCE installé"
fi

echo "[install] 5/5 — règle sudoers reboot…"
if [ "$WITH_SUDOERS" = 1 ]; then
    sed "s|^KIOSK_USER|$KIOSK_USER|" "$SRC/sudoers.d/kiosk-reboot" > "$SUDOERS.new"
    chmod 440 "$SUDOERS.new"
    if visudo -c -f "$SUDOERS.new" >/dev/null; then
        mv "$SUDOERS.new" "$SUDOERS"
        echo "         $SUDOERS installé pour $KIOSK_USER"
    else
        rm -f "$SUDOERS.new"
        echo "         ❌ syntaxe sudoers invalide — rien installé"
        exit 1
    fi
elif sudo -n -u "$KIOSK_USER" true 2>/dev/null; then
    echo "         ignoré (--sudoers non demandé)"
else
    echo "         ignoré — sans --sudoers, la reprise après perte réseau"
    echo "         (sudo reboot) échouera silencieusement"
fi

echo
echo "[install] terminé. Pour appliquer sans rebooter, depuis la session de $KIOSK_USER :"
if [ "$MODE" = systemd ]; then
    echo "    pkill -f kiosk-dashboard.sh; pkill -f chromium; sudo systemctl restart kiosk-dashboard"
else
    echo "    pkill -f kiosk-dashboard.sh; pkill -f chromium; sleep 3; \\"
    echo "    DISPLAY=:0 setsid $BIN/kiosk-dashboard.sh >/dev/null 2>&1 &"
fi
