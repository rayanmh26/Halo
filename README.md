<p align="center">
  <img src="screenshots/icon.png" width="160" alt="Icône de Halo">
</p>

<h1 align="center">Halo</h1>

<p align="center">
  Un lecteur Apple Music et Spotify sur l'écran de verrouillage du Mac, façon iPhone,<br>
  et une encoche (notch) utile : musique, Claude, téléchargements, minuteur, calendrier, AirDrop.
</p>

<p align="center">
  <a href="https://github.com/rayanmh26/Halo/releases/latest/download/Halo.dmg"><b>⬇︎ Télécharger Halo pour Mac</b></a>
  &nbsp;·&nbsp; macOS 26 ou plus récent · puces Apple et Intel
</p>

<p align="center">
  🌐 <a href="https://rayanmh26.github.io/Halo/">Site de Halo</a>
  &nbsp;·&nbsp; 💬 <a href="https://github.com/rayanmh26/Halo/issues/new/choose">Donner mon avis / signaler un bug</a>
</p>

<p align="center"><a href="#english">English below</a></p>

---

## Aperçu

| Écran verrouillé | Pochette en grand | Paroles |
|---|---|---|
| ![Carte sur l'écran verrouillé](screenshots/lock-card.png) | ![Pochette en grand](screenshots/lock-art.png) | ![Paroles synchronisées](screenshots/lock-lyrics.png) |

| Encoche ouverte | Réglages |
|---|---|
| ![Encoche](screenshots/notch.png) | ![Réglages](screenshots/settings.png) |

> Les captures sont des rendus de test avec un faux morceau. Sur un vrai Mac, les cartes sont en verre (Liquid Glass).

## Ce que fait Halo

### Écran verrouillé
- Une **carte en verre** sur ton fond d'écran, au-dessus de ta photo de profil : pochette, titre, barre de lecture que l'on peut déplacer, ☆ ⏮ ⏯ ⏭.
- **Clic sur la pochette** : elle grandit au centre, le fond prend les couleurs de la pochette et bouge doucement.
- **Pochettes animées** : si l'album en a une sur Apple Music, la pochette en grand s'anime (vidéo muette en boucle).
- **Apple Music ou Spotify** : Halo suit l'app qui joue. Avec Spotify, pas de bouton favori (Spotify ne le permet pas par AppleScript).
- **Bouton paroles** : la pochette passe à gauche, les **paroles synchronisées** défilent à droite (via [LRCLIB](https://lrclib.net)).
- Le Mac peut **se verrouiller tout seul** pendant la musique quand tu ne le touches plus, et garder l'écran allumé.
- Le mot de passe et Touch ID marchent normalement : la carte ne prend que les clics faits sur elle.

### Encoche
- **Musique** : pochette et égaliseur de part et d'autre de l'encoche ; au survol, commandes complètes.
- **Claude Code** : un astérisque orange quand Claude travaille, une coche quand il a fini (via les *hooks* de Claude Code, voir plus bas).
- **ChatGPT** *(expérimental)* : une étoile quand l'app ChatGPT répond, détectée grâce à l'accès Accessibilité.
- **Téléchargements** : progression des fichiers en cours (Safari, Chrome, Arc, Firefox).
- **Volume et silence** : quand tu changes le son, une bulle s'affiche un instant dans l'encoche, comme sur iPhone.
- **Mode Concentration** : « Ne pas déranger » (ou un autre mode) activé ou coupé s'affiche dans l'encoche (accès Accessibilité nécessaire).
- **Minuteur**, **calendrier** (prochains rendez-vous), **étagère** : glisse un fichier sur l'encoche pour le garder sous la main ou l'envoyer par **AirDrop**.

### Réglages
Un panneau en verre (barre des menus ou ⚙ dans l'encoche) pour tout activer ou désactiver et voir les autorisations.

## Installation

### Le plus simple

1. Télécharge **[Halo.dmg](https://github.com/rayanmh26/Halo/releases/latest/download/Halo.dmg)** (dernière version, page [Releases](https://github.com/rayanmh26/Halo/releases)).
2. Ouvre-le et glisse **Halo** sur le dossier **Applications**.
3. Lance Halo depuis Applications. macOS affiche *« Impossible de vérifier que Halo ne contient pas de logiciel malveillant »* : clique sur **Terminé**.
4. Va dans **Réglages Système › Confidentialité et sécurité**, descends jusqu'à *« Halo a été bloqué »* et clique sur **Ouvrir quand même**, puis confirme.

**Mises à jour** : Halo vérifie tout seul s'il existe une nouvelle version (au démarrage puis toutes les 6 heures). Si oui, le panneau de réglages affiche **Mettre à jour** : un clic, Halo se remplace et redémarre. Tu peux aussi cliquer sur **Rechercher** dans la section Général.

L'étape 4 n'est à faire qu'une fois. Elle vient de ce que Halo n'est pas validé par Apple (il faudrait un compte développeur payant) : le code source est entièrement visible ici, tu peux aussi le compiler toi-même.

### Compiler soi-même

Il faut macOS 26 ou plus récent et Xcode (pour le compilateur Swift).

```bash
git clone https://github.com/rayanmh26/Halo.git
cd Halo
./build.sh          # ./build.sh dmg crée aussi build/Halo.dmg
cp -R build/Halo.app /Applications/
open /Applications/Halo.app
```

Au premier lancement, macOS demande plusieurs autorisations :
- **Contrôler Musique** et/ou **Spotify** : indispensable pour lire le morceau en cours.
- **Calendrier** et **dossier Téléchargements** : pour ces fonctions de l'encoche.
- **Accessibilité** : seulement pour l'indicateur ChatGPT.

### Indicateur Claude Code (optionnel)
Halo écrit au premier lancement un petit script, `~/.halo/hook.sh`. Ajoute-le aux hooks de Claude Code dans `~/.claude/settings.json` :

```json
{
  "hooks": {
    "UserPromptSubmit": [{ "hooks": [{ "type": "command", "command": "\"$HOME/.halo/hook.sh\" working" }] }],
    "PreToolUse":       [{ "matcher": "*", "hooks": [{ "type": "command", "command": "\"$HOME/.halo/hook.sh\" working" }] }],
    "Notification":     [{ "hooks": [{ "type": "command", "command": "\"$HOME/.halo/hook.sh\" waiting" }] }],
    "Stop":             [{ "hooks": [{ "type": "command", "command": "\"$HOME/.halo/hook.sh\" done" }] }],
    "SessionEnd":       [{ "hooks": [{ "type": "command", "command": "\"$HOME/.halo/hook.sh\" end" }] }]
  }
}
```

Le script note seulement l'état de chaque session dans `~/.halo/claude/`. Rien n'est envoyé ailleurs.

## À savoir

- **API privées de macOS** : pour s'afficher au-dessus de l'écran de verrouillage, Halo utilise SkyLight (`SLSSpaceCreate`, niveau 400). Pour verrouiller le Mac, il utilise `SACLockScreenImmediate`. Une mise à jour de macOS peut les casser.
- **Signature** : l'app est signée localement (sans compte développeur Apple), avec une exigence basée sur son identifiant pour que macOS garde les autorisations entre deux compilations.
- **ChatGPT** : la détection cherche un bouton « Stop » / « Arrêter » dans la fenêtre de l'app. Elle peut ne pas marcher selon la version de ChatGPT.
- **Réseau** : Halo contacte uniquement LRCLIB (paroles), l'API de recherche iTunes (pochettes manquantes) et la page publique de l'album sur music.apple.com (pochettes animées), en envoyant le titre, l'artiste et l'album du morceau.
- Journal de diagnostic : `~/Library/Logs/Halo.log`.

## Comment Halo a été fait

Je vais être honnête : **Halo a été codé par une IA** (Claude), et ça ne me dérange pas de le dire.

Au départ, je voulais une app comme **Canopy** sur mon Mac, mais je n'avais pas l'argent pour l'acheter. Alors je me suis dit : pourquoi ne pas utiliser l'abonnement IA que j'ai déjà pour créer l'app moi-même, et la rendre **gratuite pour tout le monde** ?

Je ne suis pas développeur. Mon rôle a été celui d'un chef de projet : dire ce que je voulais, tester, montrer ce qui n'allait pas, demander des changements. Et j'apprends en même temps comment tout ça fonctionne.

Le but n'est pas de voler le travail de qui que ce soit. Halo est **inspiré** de Canopy et Boring Notch, mais tout a été écrit de zéro : aucun code n'a été copié. Si tu en as les moyens, soutiens aussi les développeurs de ces apps : ce sont eux qui ont eu l'idée en premier.

## Crédits

Inspiré par [Canopy](https://getcanopy.pro) et [Boring Notch](https://github.com/TheBoredTeam/boring.notch). Tout le code de Halo a été écrit de zéro ; il ne contient aucun code de ces projets. La technique d'affichage au-dessus de l'écran de verrouillage vient du projet open source [mininotch](https://github.com/andrefongkc-cyber/mininotch).

Licence : [MIT](LICENSE).

---

<a id="english"></a>

## English

**Halo** is a small macOS app that brings an iPhone-style Apple Music / Spotify player to the Mac **lock screen** (glass card, full-screen artwork with an animated background and Apple Music motion artwork, time-synced lyrics) and turns the **notch** into something useful: now playing, Claude Code activity, ChatGPT activity (experimental), downloads, a timer, upcoming calendar events and a file shelf with AirDrop.

**Install:** download [Halo.dmg](https://github.com/rayanmh26/Halo/releases/latest/download/Halo.dmg) (macOS 26+, Apple silicon and Intel), drag Halo to Applications. The app is not notarized: on first launch, go to System Settings › Privacy & Security and click **Open Anyway**.

**Build:** macOS 26+ and Xcode, then `./build.sh` (or `./build.sh dmg`) and copy `build/Halo.app` to `/Applications`.

**Notes:** it relies on private macOS APIs (SkyLight spaces at level 400 to draw above the lock screen, `SACLockScreenImmediate` to lock), which may break with future macOS updates. Lyrics come from LRCLIB; missing artwork from the iTunes Search API. The Claude Code indicator uses Claude Code hooks (see the JSON above). Inspired by Canopy and Boring Notch, written from scratch. MIT licensed.

### How Halo was made

To be upfront: **Halo was written by an AI** (Claude), and I'm happy to say so. I wanted an app like **Canopy** but couldn't afford it, so I used the AI subscription I already had to build my own, and made it **free for everyone**. I'm not a developer: I acted as the project manager (saying what I wanted, testing, asking for fixes) and I'm learning how it all works along the way. This isn't about taking anyone's work: Halo is *inspired by* Canopy and Boring Notch but written from scratch, with no copied code. If you can, support those developers too.
