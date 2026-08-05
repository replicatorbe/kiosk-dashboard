#!/bin/bash
#
# kiosk-dashboard.sh — affichage permanent d'un dashboard sur deux écrans.
# sMug (Jérôme Fafchamps)
#
# Toute la configuration site-spécifique (URL, sorties vidéo, résolution) vit
# dans /etc/kiosk-dashboard.conf, hors du dépôt. Les valeurs ci-dessous ne sont
# que des défauts de démonstration. Voir kiosk.conf.example.

CONF=/etc/kiosk-dashboard.conf

# ─── Défauts (surchargés par $CONF) ────────────────────────────────────────

# URL du dashboard — une par écran.
DASHBOARD_URL_LEFT="https://dashboard.example.org"
DASHBOARD_URL_RIGHT="https://dashboard.example.org/?peek=1"

# Hôte à pinger par le watchdog réseau.
DASHBOARD_HOST="dashboard.example.org"

# Sorties vidéo et géométrie.
LEFT_OUTPUT="DP-1"
RIGHT_OUTPUT="DP-2"
SCREEN_MODE="2560x1440"
SCREEN_WIDTH=2560
SCREEN_HEIGHT=1440

# Facteur de zoom Chromium (visibilité à ~3-4 m sur 27", résolution native
# conservée pour la netteté).
SCALE_FACTOR="3.0"

LOG=/tmp/kiosk.log

# ─── Configuration locale ──────────────────────────────────────────────────

if [ -r "$CONF" ]; then
    . "$CONF"
else
    echo "$(date): WARN: $CONF absent, défauts de démonstration utilisés" >&2
fi

# ─── Valeurs dérivées (calculées après la conf, elles en dépendent) ────────

LEFT_POS="0x0"
RIGHT_POS="${SCREEN_WIDTH}x0"

# Profils Chromium. Ils servent aussi à identifier la fenêtre de chaque écran
# dans place_windows() : ils doivent rester distincts.
PROFILE_LEFT="/tmp/chromium-screen-left"
PROFILE_RIGHT="/tmp/chromium-screen-right"

check_network() {
    ping -c 1 8.8.8.8 > /dev/null 2>&1
    return $?
}

echo "$(date): Vérification du réseau..." > "$LOG"
while ! check_network; do
    echo "$(date): Pas de réseau, attente..." >> "$LOG"
    sleep 5
done

echo "$(date): Réseau OK, démarrage du kiosque..." >> "$LOG"

# Attendre que X soit prêt
sleep 5

# Configurer les 2 écrans côte à côte (résolution native)
echo "$(date): Configuration des écrans ($LEFT_OUTPUT gauche, $RIGHT_OUTPUT droite)" >> "$LOG"
# Cycle off/on pour forcer la sortie à se réveiller même si elle était en DPMS
xrandr --output "$LEFT_OUTPUT"  --off                                              >> "$LOG" 2>&1
xrandr --output "$RIGHT_OUTPUT" --off                                              >> "$LOG" 2>&1
sleep 1
xrandr --output "$LEFT_OUTPUT"  --mode "$SCREEN_MODE" --pos "$LEFT_POS"  --primary >> "$LOG" 2>&1
xrandr --output "$RIGHT_OUTPUT" --mode "$SCREEN_MODE" --pos "$RIGHT_POS"            >> "$LOG" 2>&1
sleep 1
# Force réveil DPMS
xset dpms force on >> "$LOG" 2>&1

# Masquer le curseur après 1s d'inactivité
unclutter -idle 1 &

# Désactiver économiseur d'écran et DPMS
xset s off
xset -dpms
xset s noblank

# Forcer le son actif (démutage + volume max) pour les alertes sonores
pactl set-sink-mute   @DEFAULT_SINK@ 0    >> "$LOG" 2>&1
pactl set-sink-volume @DEFAULT_SINK@ 100% >> "$LOG" 2>&1

CHROMIUM_FLAGS=(
    --kiosk
    --autoplay-policy=no-user-gesture-required
    --noerrdialogs
    --disable-infobars
    --no-first-run
    --no-default-browser-check
    --disable-default-apps
    --disable-translate
    --lang=fr-FR
    --accept-lang=fr-FR,fr
    --disable-session-crashed-bubble
    --disable-component-update
    --disable-pinch
    --hide-scrollbars
    --overscroll-history-navigation=0
    --password-store=basic
    --check-for-update-interval=31536000
    --disable-search-engine-choice-screen
    --disable-features=Translate,TranslateUI,InfiniteSessionRestore,InterestFeedContentSuggestions,MediaRouter,DialMediaRouteProvider,PrivacySandboxSettings4,AutofillEnableAccountWalletStorage
    --simulate-outdated-no-au='Tue, 31 Dec 2099 23:59:59 GMT'
    --force-device-scale-factor="$SCALE_FACTOR"
)

launch_kiosk() {
    local pos=$1
    local profile=$2
    local extra=$3   # flags supplémentaires optionnels (ex: --mute-audio)
    local url=$4
    # shellcheck disable=SC2086  # $extra doit subir le découpage en mots
    chromium "${CHROMIUM_FLAGS[@]}" \
        --window-position="$pos" \
        --window-size="${SCREEN_WIDTH},${SCREEN_HEIGHT}" \
        --user-data-dir="$profile" \
        $extra \
        "$url"
}

# Force le placement des 2 fenêtres kiosk sur les bons moniteurs
# (le WM ignore --window-position quand --kiosk est utilisé, on rectifie)
#
# Les deux fenêtres portent le même titre — c'est la même application — et
# l'ordre d'apparition n'est pas garanti. Chacune est donc identifiée par son
# --user-data-dir, relu dans /proc/<pid>/cmdline : les 2 écrans affichant des
# URL différentes, une inversion mettrait la mauvaise vue de chaque côté.
place_windows() {
    local tries=20
    local wid_left="" wid_right="" wid desk wpid cmd w
    while [ $tries -gt 0 ]; do
        wid_left=""; wid_right=""
        while read -r wid desk wpid _; do
            cmd=$(tr '\0' ' ' < "/proc/$wpid/cmdline" 2>/dev/null)
            case "$cmd" in
                *"$PROFILE_RIGHT"*) wid_right="$wid" ;;
                *"$PROFILE_LEFT"*)  wid_left="$wid"  ;;
            esac
        done < <(wmctrl -lp 2>/dev/null)
        [ -n "$wid_left" ] && [ -n "$wid_right" ] && break
        sleep 0.5
        tries=$((tries-1))
    done
    if [ -z "$wid_left" ] || [ -z "$wid_right" ]; then
        echo "$(date): WARN: fenêtres kiosk introuvables (gauche='$wid_left' droite='$wid_right')" >> "$LOG"
        return
    fi
    for w in "$wid_left" "$wid_right"; do
        wmctrl -i -r "$w" -b remove,fullscreen,maximized_vert,maximized_horz 2>>"$LOG"
    done
    sleep 0.3
    wmctrl -i -r "$wid_left"  -e "0,0,0,${SCREEN_WIDTH},${SCREEN_HEIGHT}"                2>>"$LOG"
    wmctrl -i -r "$wid_right" -e "0,${SCREEN_WIDTH},0,${SCREEN_WIDTH},${SCREEN_HEIGHT}"  2>>"$LOG"
    sleep 0.3
    for w in "$wid_left" "$wid_right"; do
        wmctrl -i -r "$w" -b add,fullscreen 2>>"$LOG"
    done
    echo "$(date): Fenêtres placées: $wid_left → 0,0  |  $wid_right → ${SCREEN_WIDTH},0" >> "$LOG"
}

# Boucle : si l'un des Chromium meurt, on tue l'autre et on relance les deux
while true; do
    echo "$(date): Lancement de Chromium sur les 2 écrans" >> "$LOG"

    # Gauche : son actif, URL standard.
    # Droite : muté (--mute-audio) pour éviter le doublon, URL peek.
    launch_kiosk "0,0"               "$PROFILE_LEFT"  ""             "$DASHBOARD_URL_LEFT"  >> "$LOG" 2>&1 &
    PID_LEFT=$!
    sleep 3
    launch_kiosk "${SCREEN_WIDTH},0" "$PROFILE_RIGHT" "--mute-audio" "$DASHBOARD_URL_RIGHT" >> "$LOG" 2>&1 &
    PID_RIGHT=$!

    # Donner aux deux fenêtres le temps d'apparaître, puis forcer le placement
    sleep 4
    place_windows

    # Attendre que l'un des deux se termine
    wait -n
    echo "$(date): Une instance Chromium s'est arrêtée, nettoyage..." >> "$LOG"

    kill "$PID_LEFT"  2>/dev/null
    kill "$PID_RIGHT" 2>/dev/null
    wait 2>/dev/null

    sleep 5

    # Vérifier le réseau avant de relancer.
    # Le reboot exige une règle sudoers NOPASSWD (voir sudoers.d/kiosk-reboot) :
    # sans elle, sudo attend un mot de passe qui ne viendra jamais.
    if ! check_network; then
        echo "$(date): Perte de connexion réseau détectée, redémarrage du système..." >> "$LOG"
        sudo -n reboot >> "$LOG" 2>&1 \
            || echo "$(date): ERREUR: reboot refusé (règle sudoers manquante ?)" >> "$LOG"
    fi
done
