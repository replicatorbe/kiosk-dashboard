#!/bin/bash
#
# kiosk-dashboard.sh — affichage permanent d'un dashboard sur deux écrans (ou un seul).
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

# Cible du test de connectivité, au démarrage et avant chaque relance.
# Par défaut un résolveur public : le kiosk attend une sortie Internet.
# Sur un réseau interne sans egress, pointer vers le dashboard lui-même,
# sinon la boucle d'attente initiale ne se termine jamais.
PING_TARGET="8.8.8.8"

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

# Rotation : deuxième paire de vues (par exemple un deuxième site) affichée en alternance avec la
# première. Vides : une seule paire, fonctionnement d'origine.
DASHBOARD_URL_LEFT_2=""
DASHBOARD_URL_RIGHT_2=""
ROTATE_SECONDS=60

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

# ─── Rotation de deux paires de tableaux (08/12/2026) ──────────────────────
#
# Chaque fenêtre garde ses deux tableaux chargés dans deux onglets (invisibles en --kiosk) ; toutes
# les ROTATE_SECONDS, les DEUX fenêtres passent ensemble à l'autre onglet : on voit toujours une
# paire complète (gauche « Maintenant », droite « Fil »), sans écran noir ni rechargement. Pilotage
# par l'interface locale de Chromium (/json/new, /json/activate), à l'écoute de 127.0.0.1 seulement.
# Un tableau caché ne sonne pas (wall.js, document.hidden).
# Mode un écran : RIGHT_OUTPUT vide. Seule la fenêtre de gauche est lancée, sur tout l'écran ;
# les variables *_RIGHT* sont ignorées.
SINGLE=0
[ -z "$RIGHT_OUTPUT" ] && SINGLE=1

ROTATE=0
if [ -n "$DASHBOARD_URL_LEFT_2" ] && { [ "$SINGLE" = 1 ] || [ -n "$DASHBOARD_URL_RIGHT_2" ]; }; then
    ROTATE=1
fi
CDP_LEFT=9222
CDP_RIGHT=9223

# cdp_first_page PORT → identifiant du premier onglet de la fenêtre (attente jusqu'à 30 s).
cdp_first_page() {
    local i id
    for i in $(seq 1 60); do
        id=$(curl -s --max-time 2 "http://127.0.0.1:$1/json/list" 2>/dev/null \
            | python3 -c 'import json,sys
try:
    p=[t["id"] for t in json.load(sys.stdin) if t.get("type")=="page"]
    print(p[0] if p else "")
except Exception:
    print("")' 2>/dev/null)
        [ -n "$id" ] && { echo "$id"; return 0; }
        sleep 0.5
    done
    return 1
}

# cdp_new_tab PORT URL → identifiant du nouvel onglet (URL encodée : le « # » du secret compris).
cdp_new_tab() {
    local enc
    enc=$(python3 -c 'import sys,urllib.parse; print(urllib.parse.quote(sys.argv[1], safe=""))' "$2")
    curl -s --max-time 5 -X PUT "http://127.0.0.1:$1/json/new?$enc" 2>/dev/null \
        | python3 -c 'import json,sys
try:
    print(json.load(sys.stdin).get("id",""))
except Exception:
    print("")' 2>/dev/null
}

cdp_activate() {
    curl -s --max-time 3 "http://127.0.0.1:$1/json/activate/$2" >/dev/null 2>&1
}

# Boucle de rotation (lancée en arrière-plan, arrêtée avec les Chromium).
rotate_loop() {
    local l1 l2 r1 r2 cur=1
    l1=$(cdp_first_page "$CDP_LEFT")  || { echo "$(date): WARN: rotation : onglet gauche introuvable" >> "$LOG"; return; }
    l2=$(cdp_new_tab "$CDP_LEFT"  "$DASHBOARD_URL_LEFT_2")
    if [ "$SINGLE" = 1 ]; then
        [ -n "$l2" ] || { echo "$(date): WARN: rotation : second onglet non ouvert, une seule vue" >> "$LOG"; return; }
        sleep 2
        cdp_activate "$CDP_LEFT" "$l1"
        echo "$(date): Rotation active (un écran) : 2 vues, ${ROTATE_SECONDS} s chacune" >> "$LOG"
        while true; do
            sleep "$ROTATE_SECONDS"
            if [ "$cur" = 1 ]; then cdp_activate "$CDP_LEFT" "$l2"; cur=2
            else cdp_activate "$CDP_LEFT" "$l1"; cur=1; fi
        done
    fi
    r1=$(cdp_first_page "$CDP_RIGHT") || { echo "$(date): WARN: rotation : onglet droit introuvable" >> "$LOG"; return; }
    r2=$(cdp_new_tab "$CDP_RIGHT" "$DASHBOARD_URL_RIGHT_2")
    if [ -z "$l2" ] || [ -z "$r2" ]; then
        echo "$(date): WARN: rotation : second onglet non ouvert (gauche='$l2' droite='$r2'), une seule paire" >> "$LOG"
        return
    fi
    sleep 2
    # Droite d'abord, gauche ensuite : la fenêtre de gauche garde le focus (le gestionnaire de
    # fenêtres ne garde une fenêtre plein écran au-dessus de la barre XFCE, placée sur l'écran de
    # gauche, que si elle a le focus).
    cdp_activate "$CDP_RIGHT" "$r1"; cdp_activate "$CDP_LEFT" "$l1"
    echo "$(date): Rotation active : 2 paires, ${ROTATE_SECONDS} s chacune" >> "$LOG"
    while true; do
        sleep "$ROTATE_SECONDS"
        if [ "$cur" = 1 ]; then
            cdp_activate "$CDP_RIGHT" "$r2"; cdp_activate "$CDP_LEFT" "$l2"; cur=2
        else
            cdp_activate "$CDP_RIGHT" "$r1"; cdp_activate "$CDP_LEFT" "$l1"; cur=1
        fi
    done
}

check_network() {
    ping -c 1 "$PING_TARGET" > /dev/null 2>&1
    return $?
}

echo "$(date): Vérification du réseau ($PING_TARGET)..." > "$LOG"
tries=0
while ! check_network; do
    # Journalisation espacée : une coupure longue ne doit pas remplir /tmp.
    [ $((tries % 12)) -eq 0 ] && echo "$(date): Pas de réseau, attente..." >> "$LOG"
    tries=$((tries+1))
    sleep 5
done

echo "$(date): Réseau OK, démarrage du kiosque..." >> "$LOG"

# Attendre que X soit prêt
sleep 5

# Mode un écran : si la sortie configurée n'est pas branchée (écran déplacé sur une autre prise,
# autre écran, adaptateur), on prend la première sortie branchée plutôt que de configurer une
# sortie vide. Aucune sortie branchée (écran éteint au démarrage) : on garde la configuration.
if [ "$SINGLE" = 1 ]; then
    CONNECTED=$(xrandr --query 2>/dev/null | awk '$2 == "connected" { print $1 }')
    if [ -n "$CONNECTED" ] && ! printf '%s\n' "$CONNECTED" | grep -qxF "$LEFT_OUTPUT"; then
        DETECTED=$(printf '%s\n' "$CONNECTED" | head -n 1)
        echo "$(date): WARN: sortie $LEFT_OUTPUT non branchée, $DETECTED utilisée (à corriger dans $CONF)" >> "$LOG"
        LEFT_OUTPUT="$DETECTED"
    fi
fi

# Configurer les écrans côte à côte (résolution native)
if [ "$SINGLE" = 1 ]; then
    echo "$(date): Configuration de l'écran ($LEFT_OUTPUT, mode un écran)" >> "$LOG"
else
    echo "$(date): Configuration des écrans ($LEFT_OUTPUT gauche, $RIGHT_OUTPUT droite)" >> "$LOG"
fi
# Cycle off/on pour forcer la sortie à se réveiller même si elle était en DPMS
xrandr --output "$LEFT_OUTPUT"  --off                                              >> "$LOG" 2>&1
[ "$SINGLE" = 1 ] || xrandr --output "$RIGHT_OUTPUT" --off                         >> "$LOG" 2>&1
sleep 1
if ! xrandr --output "$LEFT_OUTPUT"  --mode "$SCREEN_MODE" --pos "$LEFT_POS"  --primary >> "$LOG" 2>&1; then
    # Mode refusé (autre écran) : la sortie vient d'être éteinte, il faut la rallumer quoi qu'il
    # arrive. Mode préféré de l'écran.
    echo "$(date): WARN: mode $SCREEN_MODE refusé sur $LEFT_OUTPUT, mode préféré de l'écran utilisé" >> "$LOG"
    xrandr --output "$LEFT_OUTPUT" --auto --pos "$LEFT_POS" --primary >> "$LOG" 2>&1
fi
[ "$SINGLE" = 1 ] || xrandr --output "$RIGHT_OUTPUT" --mode "$SCREEN_MODE" --pos "$RIGHT_POS" >> "$LOG" 2>&1
sleep 1
# Mode un écran : géométrie réelle de la sortie (elle diffère de la conf si le mode préféré a été
# pris), pour que Chromium et place_windows() couvrent tout l'écran.
if [ "$SINGLE" = 1 ]; then
    GEOM=$(xrandr --query 2>/dev/null | awk -v o="$LEFT_OUTPUT" '$1 == o { for (i = 3; i <= NF; i++) if ($i ~ /^[0-9]+x[0-9]+\+/) { print $i; exit } }')
    if [[ "$GEOM" =~ ^([0-9]+)x([0-9]+)\+ ]]; then
        if [ "${BASH_REMATCH[1]}" != "$SCREEN_WIDTH" ] || [ "${BASH_REMATCH[2]}" != "$SCREEN_HEIGHT" ]; then
            echo "$(date): Géométrie réelle ${BASH_REMATCH[1]}x${BASH_REMATCH[2]} (conf ${SCREEN_WIDTH}x${SCREEN_HEIGHT})" >> "$LOG"
        fi
        SCREEN_WIDTH="${BASH_REMATCH[1]}"
        SCREEN_HEIGHT="${BASH_REMATCH[2]}"
    fi
fi
# Force réveil DPMS
xset dpms force on >> "$LOG" 2>&1

# Masquer le curseur après 1s d'inactivité.
#
# --fork est nécessaire : dans un script non interactif le job d'arrière-plan
# n'est pas chef de groupe, donc `setsid` seul se contente d'un setsid() sans
# forker et le processus RESTE un enfant du script (PPID inchangé, vérifié).
#
# Ce n'est de toute façon pas ce qui protège la boucle de surveillance : la
# vraie protection est que les `wait` plus bas nomment explicitement les PID
# des deux Chromium. unclutter ne se terminant jamais, un `wait` nu bloquerait
# indéfiniment — ne pas y revenir.
setsid --fork unclutter -idle 1 >/dev/null 2>&1 &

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

# Lignes de commande complètes des deux instances.
#
# Chromium est lancé directement depuis la boucle, et non via une fonction :
# `ma_fonction &` fait forker un sous-shell, et $! désignerait alors ce
# sous-shell et non Chromium. Le `kill` de la boucle tuerait l'intermédiaire
# en laissant le navigateur orphelin, accroché au verrou de son profil.
#
# Gauche : son actif, URL standard.
# Droite : muté pour éviter le doublon sonore, URL secondaire.
# Rotation : interface de pilotage locale, et onglet caché tenu à jour (pas de mise en veille
# des minuteries d'un onglet en arrière-plan).
ROTATE_FLAGS=()
if [ "$ROTATE" = 1 ]; then
    ROTATE_FLAGS=(
        --disable-background-timer-throttling
        --disable-renderer-backgrounding
        --disable-backgrounding-occluded-windows
    )
fi

ARGS_LEFT=(
    "${CHROMIUM_FLAGS[@]}"
    "${ROTATE_FLAGS[@]}"
    --window-position="0,0"
    --window-size="${SCREEN_WIDTH},${SCREEN_HEIGHT}"
    --user-data-dir="$PROFILE_LEFT"
    "$DASHBOARD_URL_LEFT"
)
[ "$ROTATE" = 1 ] && ARGS_LEFT=(--remote-debugging-port="$CDP_LEFT" "${ARGS_LEFT[@]}")
ARGS_RIGHT=(
    "${CHROMIUM_FLAGS[@]}"
    "${ROTATE_FLAGS[@]}"
    --window-position="${SCREEN_WIDTH},0"
    --window-size="${SCREEN_WIDTH},${SCREEN_HEIGHT}"
    --user-data-dir="$PROFILE_RIGHT"
    --mute-audio
    "$DASHBOARD_URL_RIGHT"
)
[ "$ROTATE" = 1 ] && ARGS_RIGHT=(--remote-debugging-port="$CDP_RIGHT" "${ARGS_RIGHT[@]}")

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
        [ -n "$wid_left" ] && { [ "$SINGLE" = 1 ] || [ -n "$wid_right" ]; } && break
        sleep 0.5
        tries=$((tries-1))
    done
    if [ "$SINGLE" = 1 ]; then
        if [ -z "$wid_left" ]; then
            echo "$(date): WARN: fenêtre kiosk introuvable" >> "$LOG"
            return
        fi
        wmctrl -i -r "$wid_left" -b remove,fullscreen,maximized_vert,maximized_horz 2>>"$LOG"
        sleep 0.3
        wmctrl -i -r "$wid_left" -e "0,0,0,${SCREEN_WIDTH},${SCREEN_HEIGHT}" 2>>"$LOG"
        sleep 0.3
        wmctrl -i -r "$wid_left" -b add,fullscreen 2>>"$LOG"
        wmctrl -i -a "$wid_left" 2>>"$LOG"
        echo "$(date): Fenêtre placée: $wid_left → 0,0" >> "$LOG"
        return
    fi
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
    # Focus à gauche (08/12/2026) : la barre XFCE est sur l'écran de gauche ; une fenêtre plein écran
    # sans focus passe dessous.
    wmctrl -i -a "$wid_left" 2>>"$LOG"
    echo "$(date): Fenêtres placées: $wid_left → 0,0  |  $wid_right → ${SCREEN_WIDTH},0" >> "$LOG"
}

# Boucle : si l'un des Chromium meurt, on tue l'autre et on relance les deux
while true; do
    PID_RIGHT=""
    if [ "$SINGLE" = 1 ]; then
        echo "$(date): Lancement de Chromium (un écran)" >> "$LOG"
        chromium "${ARGS_LEFT[@]}"  >> "$LOG" 2>&1 &
        PID_LEFT=$!
    else
        echo "$(date): Lancement de Chromium sur les 2 écrans" >> "$LOG"
        chromium "${ARGS_LEFT[@]}"  >> "$LOG" 2>&1 &
        PID_LEFT=$!
        sleep 3
        chromium "${ARGS_RIGHT[@]}" >> "$LOG" 2>&1 &
        PID_RIGHT=$!
    fi

    # Donner aux deux fenêtres le temps d'apparaître, puis forcer le placement
    sleep 4
    place_windows

    PID_ROT=""
    if [ "$ROTATE" = 1 ]; then
        rotate_loop &
        PID_ROT=$!
    fi

    # Attendre que l'un des deux se termine.
    # Les PID sont explicites : un `wait -n` nu se réveillerait sur n'importe
    # quel autre enfant du script, et un `wait` nu bloquerait indéfiniment sur
    # un enfant qui ne se termine jamais.
    # $PID_RIGHT sans guillemets : vide en mode un écran, il disparaît de la liste.
    wait -n "$PID_LEFT" $PID_RIGHT 2>/dev/null
    echo "$(date): Une instance Chromium s'est arrêtée, nettoyage..." >> "$LOG"

    kill "$PID_LEFT" $PID_RIGHT 2>/dev/null
    [ -n "$PID_ROT" ] && kill "$PID_ROT" 2>/dev/null
    wait "$PID_LEFT" $PID_RIGHT 2>/dev/null

    # Filet de sécurité : un Chromium survivant garderait le verrou de son
    # profil et empêcherait la nouvelle instance de démarrer.
    pkill -f "user-data-dir=$PROFILE_LEFT"  2>/dev/null
    pkill -f "user-data-dir=$PROFILE_RIGHT" 2>/dev/null

    sleep 5

    # Vérifier le réseau avant de relancer.
    # Le reboot exige une règle sudoers NOPASSWD (voir sudoers.d/kiosk-reboot) :
    # sans elle, sudo attend un mot de passe qui ne viendra jamais.
    if ! check_network; then
        echo "$(date): Perte de connexion réseau détectée, redémarrage du système..." >> "$LOG"
        # Chemin absolu : reboot n'est pas dans le PATH d'un utilisateur non
        # root, et il correspond littéralement à la règle sudoers.
        sudo -n /sbin/reboot >> "$LOG" 2>&1 \
            || echo "$(date): ERREUR: reboot refusé (règle sudoers manquante ?)" >> "$LOG"
    fi
done
