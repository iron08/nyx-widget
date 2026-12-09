# Nyx — un petit compagnon en haut de ton écran

Nyx est une petite capsule façon *Dynamic Island* qui vit en haut de ton écran Windows. Elle a des yeux, des humeurs, affiche ta musique, gère tes minuteurs, rappels, notes et post-it, et peut même discuter avec toi, **sans rien envoyer sur Internet**.

- **Léger** : un seul script, rien à installer (PowerShell est déjà dans Windows)
- **Privé** : tout reste sur ton PC, aucune donnée envoyée nulle part
- **Gratuit et open source** (licence MIT)
- **Ne touche pas à ton PC** : il n'ouvre pas tes fichiers et ne contrôle pas tes applis

<p align="center">
  <img src="Img_readme/Nyx_grand.png" width="650" alt="Nyx ouvert avec la musique en cours">
</p>

---

## Ce qu'il sait faire


<p align="center">
  <img src="Img_readme/nyx_petit.png" width="520" alt="Nyx au repos"><br>
  <em>Au repos, il reste discret en haut de l'écran</em>
</p>

**Musique** : il affiche ce que tu écoutes (Spotify, YouTube, Deezer, Apple Music… tout ce qui passe par les contrôles multimédia de Windows), avec la pochette, le titre et les boutons ⏮ ⏯ ⏭. Une barre de progression suit la chanson, et Nyx **danse sur le vrai son**.

**Temps** : minuteurs, chrono, rappels datés, comptes à rebours (« J-11 ») et mode focus.

**Notes** : post-it rapides sous la capsule, et post-it à coller sur le bureau (déplaçables, 6 couleurs).

**Pratique** : calculs (« 15 % de 80 »), conversions (« 5 miles en km »), historique du presse-papiers, liste de courses qui se décoche chaque lundi.

**Jeux** : morpion (contre Nyx ou à 2), chifoumi, devine le nombre, test de réflexes, dés et pile ou face.

**Discussion** *(optionnel)* : avec [Ollama](https://ollama.com), Nyx peut répondre à tes questions, toujours 100 % en local. Il le lance tout seul quand tu lui parles et le referme après quelques minutes.

**Personnalité** : ses yeux suivent ta souris ; il s'ennuie, bâille, s'endort, change d'humeur chaque jour, porte un bonnet en hiver et des lunettes de soleil à midi… Avatar *yeux* ou *chat*.

**Look** : effet *Liquid Glass*, translucide ou opaque, capsule flottante (déplaçable d'un clic-glisser) ou collée en haut, et un menu **Personnaliser…** avec aperçu en direct et 6 styles prêts.

**Mode jeu** : quand un jeu est en plein écran, Nyx se fait discret tout seul.

---

## Installation

1. Clique sur **Code → Download ZIP** en haut de cette page, ou télécharge la dernière version dans **Releases**.
2. Fais un clic droit sur le ZIP, puis **Extraire tout…**
3. Double-clique sur **`Installer.cmd`**.

Nyx s'installe dans ton dossier utilisateur (pas besoin d'être administrateur), ajoute un raccourci dans le menu Démarrer et te propose de se lancer au démarrage de Windows.

> Windows peut afficher « Windows a protégé votre ordinateur », parce que le fichier vient d'Internet et n'est pas signé. Clique sur **Informations complémentaires → Exécuter quand même**. Tout le code est lisible dans `Nyx.ps1`.

**Configuration requise** : Windows 10 ou 11. C'est tout.

### Optionnel : la discussion avec Ollama

Dans PowerShell :

```powershell
irm https://ollama.com/install.ps1 | iex
```

Puis, dans une nouvelle fenêtre PowerShell :

```powershell
ollama pull llama3.2:3b
```

(environ 2 Go ; `llama3.2:1b` est plus léger pour les PC avec 8 Go de RAM).

### Désinstaller

Double-clique sur `Desinstaller.cmd` dans `%LOCALAPPDATA%\Nyx`.

---

## Comment lui parler

Clique sur Nyx, ou fais **Ctrl+Alt+N**, puis écris normalement. Quelques exemples :

| Tu écris | Nyx… |
|---|---|
| `minuteur 10 min pâtes` | lance un minuteur |
| `rappel demain 18h sport` | crée un rappel |
| `fais-moi penser à sortir les poubelles ce soir` | comprend aussi les phrases libres |
| `note : acheter du lait` | ajoute un post-it rapide |
| `post-it : appeler Léa` | colle un post-it sur le bureau |
| `événement vacances le 20/12` | affiche J-x dans la capsule |
| `15 % de 80` · `5 miles en km` | calcule ou convertit |
| `courses : lait, pain` | ajoute à la liste de courses |
| `morpion` · `chifoumi` · `lance un dé` | joue avec toi |
| `copies` | ouvre l'historique du presse-papiers |
| `focus 1h` | se fait discret |
| `aide` | ouvre **le livre des commandes** |

Nyx a sa propre **mini IA** (quelques Ko, instantanée) pour comprendre les phrases libres. Tu peux lui en apprendre de nouvelles : clic droit sur l'icône, puis **Lui apprendre des phrases**.

<p align="center">
  <img src="Img_readme/nyx_aide.png" width="600" alt="Le livre des commandes"><br>
  <em>Le livre des commandes, avec « aide »</em>
</p>

---

## Personnaliser

Clic droit sur l'icône de Nyx près de l'horloge, puis **Personnaliser…** : couleurs, matière, avatar, taille des yeux, déco de saison, raccourci clavier, cerveau… avec un aperçu en direct. Tout est enregistré dans `theme.txt`.

---

## Vie privée

- Aucune connexion à Internet. Seule exception : si tu installes Ollama, son téléchargement initial.
- Tes réglages, rappels, notes, courses et événements sont rangés dans `%APPDATA%\Nyx`, sur ton PC. Une mise à jour de Nyx ne les efface jamais.
- L'historique du presse-papiers reste **en mémoire seulement** : il n'est jamais enregistré, et les copies des gestionnaires de mots de passe sont ignorées.
- Pour la musique, Nyx lit uniquement le titre, l'artiste et la pochette via Windows.
- Le mode jeu vérifie seulement si la fenêtre active occupe tout l'écran, sans lire son nom ni son contenu.

---

## Problèmes ?

- Lance **`Nyx-debug.cmd`** pour voir les erreurs, et regarde le fichier **`nyx.log`** dans `%APPDATA%\Nyx`.
- Nyx a disparu de l'écran après l'avoir déplacé ? Clic droit sur son icône près de l'horloge, puis **Remettre Nyx en haut au centre**.
- Nyx ne s'affiche pas par-dessus un jeu ? Mets le jeu en mode **plein écran fenêtré** ou **sans bordure**.
- Ouvre une *issue* sur GitHub en joignant le contenu de `nyx.log`.

---

## Licence

MIT : libre d'utiliser, de modifier et de partager.
