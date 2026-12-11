# kiosk-dashboard

Affichage permanent d'un tableau de bord sur deux écrans muraux — ou un seul —
sous Linux/X11. Une instance Chromium en mode kiosque par écran, avec relance
automatique en cas de plantage ou de coupure réseau.

Conçu pour un mur d'écrans de supervision qui doit tenir des mois sans
intervention : pas de veille, pas de curseur, pas de popup, pas de session à
rouvrir après une coupure de courant.

## Ce que ça fait

- Attend que le réseau réponde avant de démarrer.
- Configure les deux sorties vidéo côte à côte, avec un cycle off/on pour
  réveiller un écran resté en DPMS.
- Désactive économiseur d'écran, DPMS et curseur de souris.
- Force le son actif (démutage + volume 100 %) pour les alertes sonores.
- Lance deux Chromium `--kiosk`, **une URL par écran** — utile pour afficher
  deux vues d'un même dashboard.
- Replace les fenêtres sur les bons moniteurs : le gestionnaire de fenêtres
  ignore `--window-position` en mode kiosque.
- Surveille les deux instances : si l'une meurt, les deux sont relancées ;
  si le réseau est tombé, la machine redémarre.
- En option, fait **alterner deux paires de vues** (par exemple deux sites ou
  deux organisations) : chaque fenêtre garde ses deux vues chargées dans deux
  onglets, invisibles en mode kiosque, et les deux écrans basculent ensemble à
  intervalle fixe, sans écran noir ni rechargement.

## Configuration

Tout ce qui est propre à une installation vit dans `/etc/kiosk-dashboard.conf`,
hors du dépôt. Les scripts embarquent des défauts de démonstration pointant
vers `example.org`.

```bash
sudo cp kiosk.conf.example /etc/kiosk-dashboard.conf
sudo nano /etc/kiosk-dashboard.conf
```

| Variable | Rôle |
|---|---|
| `DASHBOARD_URL_LEFT` / `_RIGHT` | URL de chaque écran (identiques ou distinctes) |
| `DASHBOARD_HOST` | hôte pingé par le watchdog |
| `PING_TARGET` | cible du test de connectivité — `8.8.8.8` par défaut |
| `LEFT_OUTPUT` / `RIGHT_OUTPUT` | sorties vidéo, cf. `xrandr \| grep " connected"` — `RIGHT_OUTPUT` vide : un seul écran |
| `SCREEN_MODE`, `SCREEN_WIDTH`, `SCREEN_HEIGHT` | géométrie |
| `SCALE_FACTOR` | zoom Chromium — `3.0` rend lisible à 3-4 m sur du 27" |
| `DASHBOARD_URL_LEFT_2` / `_RIGHT_2` | deuxième paire de vues (rotation) — vides : une seule paire |
| `ROTATE_SECONDS` | durée d'affichage de chaque paire — `60` par défaut |

### Un seul écran

Laisser `RIGHT_OUTPUT` vide. Seule la fenêtre de gauche est lancée, sur tout
l'écran (`LEFT_OUTPUT`, `SCREEN_WIDTH` × `SCREEN_HEIGHT`) ; les variables
`*_RIGHT*` sont ignorées. La surveillance ne porte que sur cette instance. La
rotation reste possible : `DASHBOARD_URL_LEFT_2` suffit, l'écran alterne alors
entre deux vues.

Si `LEFT_OUTPUT` n'est pas branchée au démarrage (écran passé sur une autre
prise, autre écran, adaptateur), le script prend la première sortie branchée et
le signale dans le log. Si `SCREEN_MODE` est refusé par l'écran, il prend le
mode préféré de l'écran et adapte la taille de la fenêtre à la géométrie réelle.
Si aucun écran n'est détecté (écran éteint au démarrage), la configuration est
gardée telle quelle.

```bash
DASHBOARD_URL_LEFT="https://dashboard.example.org/?ecran=accueil"
LEFT_OUTPUT="HDMI-1"
RIGHT_OUTPUT=""
SCREEN_MODE="1920x1080"
SCREEN_WIDTH=1920
SCREEN_HEIGHT=1080
SCALE_FACTOR="1.0"
```

### Rotation de deux paires

Quand `DASHBOARD_URL_LEFT_2` et `DASHBOARD_URL_RIGHT_2` sont remplis, chaque
Chromium est lancé avec une interface de pilotage locale
(`--remote-debugging-port`, 9222 à gauche et 9223 à droite, à l'écoute de
`127.0.0.1` seulement). Le script ouvre la deuxième vue dans un onglet
(`PUT /json/new`), puis bascule les deux fenêtres ensemble
(`/json/activate`) toutes les `ROTATE_SECONDS`. Les onglets cachés ne sont
pas mis en veille (`--disable-background-timer-throttling`,
`--disable-renderer-backgrounding`) : chaque vue reste à jour.

La fenêtre de droite est basculée en premier et celle de gauche en dernier,
pour que la gauche garde le focus : le gestionnaire de fenêtres ne maintient
une fenêtre plein écran au-dessus du panneau XFCE (placé sur l'écran de
gauche) que si elle a le focus. Régler aussi les panneaux XFCE sur « toujours
masqué » évite qu'ils réapparaissent si le focus change.

Si le dashboard joue des alertes sonores, il doit lui-même se taire quand il
n'est pas visible (`document.hidden`), sans quoi l'onglet caché sonnerait aussi.

Le son n'est actif que sur l'écran de gauche : les deux pages émettant les
mêmes alertes sonores, la droite est lancée avec `--mute-audio` pour éviter
le doublon.

## Installation

```bash
sudo ./install.sh                      # scripts + conf + autostart XFCE
sudo ./install.sh --systemd            # scripts + conf + unité systemd
sudo ./install.sh --systemd --sudoers  # + règle NOPASSWD reboot
```

Autostart et systemd sont exclusifs — installer l'un désactive l'autre. Deux
instances simultanées se disputeraient le placement des fenêtres.

## Session graphique : X11 obligatoire

Le script pilote l'affichage avec `xrandr`, `xset` et `wmctrl` : il ne
fonctionne pas sous Wayland. Sur une Debian récente avec GNOME (Wayland par
défaut), passer GDM en Xorg et activer l'ouverture de session automatique dans
`/etc/gdm3/daemon.conf` :

```ini
[daemon]
WaylandEnable=false
AutomaticLoginEnable=true
AutomaticLogin=kiosk
```

L'autostart (`~/.config/autostart`) est lu aussi par GNOME. Sous GNOME, la vue
« Activités » s'ouvre au démarrage par-dessus le kiosque ; une petite extension
qui la désactive pendant le démarrage (`Main.sessionMode.hasOverview = false`
jusqu'à `startup-complete`) règle le problème.

## Deux pièges rencontrés en production

**Identification des fenêtres.** Les deux fenêtres portent le même titre — c'est
la même application — et l'ordre d'apparition dans `wmctrl -l` n'est pas
garanti. Tant que les deux écrans affichent la même URL, une inversion est
invisible ; dès qu'ils diffèrent, elle met la mauvaise vue de chaque côté.
`place_windows()` récupère donc le PID de chaque fenêtre via `wmctrl -lp`, puis
lit `/proc/<pid>/cmdline` pour retrouver son `--user-data-dir`. **Les profils
Chromium servent d'identifiants** : ils doivent rester distincts entre les
deux écrans.

**Le reboot de secours a besoin de sudoers.** La boucle de récupération appelle
`sudo reboot` quand le réseau est perdu. Sans règle `NOPASSWD`, sudo réclame un
mot de passe que personne ne saisira — la commande reste bloquée ou échoue, et
la reprise automatique ne fonctionne pas, silencieusement. Appartenir au groupe
`sudo` ne suffit pas : c'est l'absence de mot de passe qui compte, pas les
droits. `install.sh --sudoers` pose la règle, validée par `visudo -c` avant
installation, et les scripts utilisent `sudo -n` pour échouer immédiatement en
le signalant dans le log plutôt que d'attendre indéfiniment.

La règle est restreinte à `reboot` **sans aucun argument** (syntaxe `""` de
sudoers). Sans cette restriction, sudoers autorise la commande avec n'importe
quels arguments : `reboot` étant un lien vers `systemctl` sur Debian,
`sudo reboot --halt` éteindrait la machine sans la redémarrer — écran mural
mort jusqu'à une intervention physique.

## Limites de sécurité

`--kiosk` masque l'interface de Chromium ; **ce n'est pas un confinement**. Sur
un écran mural dont un port USB reste accessible, un clavier branché suffit à
ouvrir les DevTools (`F12`), donc à exécuter du JavaScript arbitraire dans
l'origine du dashboard, à naviguer vers `file://` et à lire des fichiers
locaux avec les droits de l'utilisateur du kiosk. `Ctrl+W` ferme la fenêtre.

Si le dashboard affiche des données sensibles, les drapeaux de ce dépôt ne
suffisent pas. Il faut une stratégie d'entreprise Chromium dans
`/etc/chromium/policies/managed/` — `DeveloperToolsAvailability: 2`,
`URLBlocklist: ["*"]` avec une `URLAllowlist` limitée au dashboard — et
condamner physiquement les ports USB accessibles au public.

La rotation ouvre une interface de pilotage de Chromium sur `127.0.0.1`
(ports 9222 et 9223) : elle n'est pas joignable depuis le réseau, mais tout
programme exécuté localement sous n'importe quel compte peut piloter les deux
navigateurs. Sur une machine partagée, ne pas activer la rotation.

## Contenu

| Fichier | Rôle |
|---|---|
| `kiosk-dashboard.sh` | script principal — écrans, Chromium, boucle de surveillance |
| `kiosk.conf.example` | modèle de `/etc/kiosk-dashboard.conf` |
| `network-watchdog.sh` | reboot après 3 échecs de ping consécutifs (optionnel) |
| `autostart/kiosk-dashboard.desktop` | lancement à l'ouverture de session XFCE |
| `systemd/kiosk-dashboard.service` | lancement par systemd (alternative) |
| `sudoers.d/kiosk-reboot` | règle NOPASSWD pour le reboot de secours |
| `install.sh` | déploiement, avec sauvegarde des versions précédentes |

`network-watchdog.sh` n'est lancé par rien par défaut : `kiosk-dashboard.sh`
fait déjà sa propre vérification réseau. Il est fourni pour les cas où l'on
veut surveiller la joignabilité du dashboard lui-même, et non juste la sortie
Internet.

## Dépendances

`chromium`, `xrandr`, `xset`, `wmctrl`, `unclutter`, `pactl` (PulseAudio ou PipeWire) ;
pour la rotation, `curl` et `python3`.

```bash
sudo apt install chromium x11-xserver-utils wmctrl unclutter pulseaudio-utils curl python3
```

## Exploitation

```bash
tail -f /tmp/kiosk.log                            # log runtime
# Arrêt complet. Le motif vise les profils du kiosk : un `pkill -f chromium`
# tuerait aussi les Chromium personnels de l'utilisateur.
pkill -f 'bin/kiosk-dashboard.sh'
pkill -f 'user-data-dir=/tmp/chromium-screen'
xrandr | grep " connected"                        # état des sorties vidéo
```

Les profils Chromium vivent dans `/tmp/chromium-screen-{left,right}`. Ils ne
sont pas effacés par les scripts : les sessions du dashboard survivent donc
d'un lancement à l'autre, jusqu'au nettoyage de `/tmp` au redémarrage. Les
vider à la main ne casse rien.

Sur une machine partagée, préférer un chemin non prévisible pour ces profils
comme pour `/tmp/kiosk.log` : un autre utilisateur local peut les pré-créer
avant le démarrage du kiosk — en mode permissif pour lire ensuite les cookies
de session du dashboard, ou en fichier non inscriptible pour faire échouer
toute la journalisation en silence.

## Licence

MIT — voir [LICENSE](LICENSE).
