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
UNIT=/etc/systemd/system/kiosk-dashboard.service
SUDOERS=/etc/sudoers.d/kiosk-reboot

# Le home est résolu, jamais deviné : le supposer à /home/<user> ferait
# fabriquer un répertoire vide qui n'est le home de personne, dans lequel
# l'autostart serait déposé sans jamais être lu.
id "$KIOSK_USER" >/dev/null 2>&1 || { echo "Utilisateur inconnu : $KIOSK_USER"; exit 1; }
HOME_DIR="$(getent passwd "$KIOSK_USER" | cut -d: -f6)"
[ -n "$HOME_DIR" ] && [ -d "$HOME_DIR" ] || {
    echo "Home introuvable pour $KIOSK_USER (résolu : '${HOME_DIR:-vide}')"; exit 1; }

AUTOSTART="$HOME_DIR/.config/autostart/kiosk-dashboard.desktop"

MODE=autostart
WITH_SUDOERS=0
trap 'rm -f "$SUDOERS.new" "$UNIT.tmp"' EXIT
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
    # Écriture atomique : une redirection directe vers $UNIT laisserait une
    # unité tronquée si sed échoue ou si la partition est pleine.
    [ -f "$UNIT" ] && cp -a "$UNIT" "$UNIT.bak-$(date +%F-%H%M%S)"
    sed -e "s|^User=.*|User=$KIOSK_USER|" \
        -e "s|^Environment=XAUTHORITY=.*|Environment=XAUTHORITY=$HOME_DIR/.Xauthority|" \
        "$SRC/systemd/kiosk-dashboard.service" > "$UNIT.tmp"
    chown root:root "$UNIT.tmp" && chmod 644 "$UNIT.tmp"
    mv -f "$UNIT.tmp" "$UNIT"   # rename() : l'unité n'est jamais tronquée
    rm -f "$AUTOSTART"
    systemctl daemon-reload
    systemctl enable kiosk-dashboard.service
    echo "         unité installée + autostart XFCE supprimé"
else
    # Groupe réel de l'utilisateur : supposer un groupe homonyme ferait échouer
    # l'installation à mi-parcours, scripts et conf déjà posés.
    KIOSK_GROUP="$(id -gn "$KIOSK_USER")"
    install -d -o "$KIOSK_USER" -g "$KIOSK_GROUP" "$(dirname "$AUTOSTART")"
    install -o "$KIOSK_USER" -g "$KIOSK_GROUP" -m 644 \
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
    # visudo vit dans /usr/sbin, pas toujours dans le PATH hérité.
    VISUDO="$(command -v visudo || echo /usr/sbin/visudo)"
    if "$VISUDO" -c -f "$SUDOERS.new" >/dev/null; then
        mv "$SUDOERS.new" "$SUDOERS"
        echo "         $SUDOERS installé pour $KIOSK_USER"
    else
        rm -f "$SUDOERS.new"
        echo "         ❌ syntaxe sudoers invalide — rien installé"
        exit 1
    fi
elif sudo -n -l -U "$KIOSK_USER" /sbin/reboot >/dev/null 2>&1; then
    # On teste le droit RÉEL de l'utilisateur cible. Un `sudo -u "$KIOSK_USER"`
    # exécuté depuis root réussit toujours et ne prouve rien.
    echo "         déjà autorisé pour $KIOSK_USER, rien à faire"
else
    echo "         ⚠  $KIOSK_USER ne peut pas redémarrer sans mot de passe."
    echo "            La reprise après perte réseau échouera. Relance avec"
    echo "            --sudoers pour poser la règle."
fi

echo
echo "[install] terminé. Pour appliquer sans rebooter, depuis la session de $KIOSK_USER :"
if [ "$MODE" = systemd ]; then
    echo "    pkill -f 'bin/kiosk-dashboard.sh'; pkill -f 'user-data-dir=/tmp/chromium-screen'; sudo systemctl restart kiosk-dashboard"
else
    echo "    pkill -f 'bin/kiosk-dashboard.sh'; pkill -f 'user-data-dir=/tmp/chromium-screen'; sleep 3; \\"
    echo "    DISPLAY=:0 setsid $BIN/kiosk-dashboard.sh >/dev/null 2>&1 &"
fi
