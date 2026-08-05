#!/bin/bash
#
# network-watchdog.sh — redémarre la machine si le dashboard devient
# injoignable de façon durable.
# sMug (Jérôme Fafchamps)
#
# Ce watchdog est optionnel : kiosk-dashboard.sh fait déjà sa propre
# vérification réseau. Il n'est lancé par rien par défaut.

CONF=/etc/kiosk-dashboard.conf

DASHBOARD_HOST="dashboard.example.org"
CHECK_INTERVAL=60  # Vérifier toutes les 60 secondes
MAX_FAILS=3        # Redémarrer après 3 échecs consécutifs

[ -r "$CONF" ] && . "$CONF"

# La conf est éditée à la main : une valeur vide ou non numérique donnerait
# un `sleep` sans argument (boucle à 100 % de CPU) ou un seuil jamais atteint.
[[ "$CHECK_INTERVAL" =~ ^[0-9]+$ ]] || CHECK_INTERVAL=60
[[ "$MAX_FAILS"      =~ ^[0-9]+$ ]] || MAX_FAILS=3
[ -n "$DASHBOARD_HOST" ] || { echo "DASHBOARD_HOST vide, abandon"; exit 1; }

FAIL_COUNT=0

while true; do
    if ping -c 2 -W 5 "$DASHBOARD_HOST" > /dev/null 2>&1; then
        FAIL_COUNT=0
    else
        FAIL_COUNT=$((FAIL_COUNT + 1))
        echo "Échec de ping ($FAIL_COUNT/$MAX_FAILS)"

        if [ "$FAIL_COUNT" -ge "$MAX_FAILS" ]; then
            echo "Trop d'échecs, redémarrage du système..."
            # Exige la règle sudoers NOPASSWD (voir sudoers.d/kiosk-reboot).
            sudo -n /sbin/reboot || echo "ERREUR: reboot refusé (règle sudoers manquante ?)"
            # Remise à zéro : sans elle, un reboot refusé serait retenté à
            # chaque tour, indéfiniment.
            FAIL_COUNT=0
        fi
    fi

    sleep "$CHECK_INTERVAL"
done
