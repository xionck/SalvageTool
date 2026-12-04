# SalvageTool

Outil de suivi du recyclage dans **Guild Wars 2**. Il prend une photo de l'inventaire juste **avant** et juste **après** une session de recyclage, calcule ce qui a été obtenu et l'or dépensé, puis exporte un fichier texte qui sert à remplir le tableau de suivi (taux de drop par kit).

Deux méthodes :

- **Classique** : session mixte (exotiques et rares au Silver-Fed, verts au Runecrafter, bleus et blancs au Copper-Fed). Tous les objets recyclables sont comptés.
- **Un seul kit** : un kit (**Silver-Fed**, **Runecrafter**, **Copper-Fed**, **Lion noir**, **Outil élevé**) sur un seul type d'objets (**Exotique**, **Rare**, **Chef-d'œuvre**, **Raffiné**, **Élevé**). Seuls les objets de ce type sont comptés. La session est suivie sous le nom de sa méthode, par exemple « Exotique / Runecrafter ».

Fonctionne sous Windows avec PowerShell 5.1. Il n'y a rien à installer.

## Installation

1. Télécharge le zip de la dernière version dans la page **Releases** du dépôt.
2. Décompresse-le dans un dossier de ton choix, par exemple `Documents\SalvageTool`.
3. Lance **`SalvageTool.exe`**.

> Windows SmartScreen ou ton antivirus peuvent afficher un avertissement la première fois, parce que le programme n'est pas signé. Clique sur « Informations complémentaires » puis « Exécuter quand même ».

## Configuration (une seule fois)

1. Crée **ta propre** clé API sur <https://account.arena.net/applications>. Elle doit avoir les permissions suivantes :
   - `account`
   - `characters`
   - `inventories`
   - `wallet`
2. Dans l'onglet **Paramètres** de l'application, colle la clé puis clique sur **Enregistrer**.

Le personnage se choisit à chaque session, dans le champ **Perso** de l'onglet Recyclage : écris son nom ou choisis-le dans la liste. Un perso est ajouté à la liste dès qu'une photo AVANT est prise avec lui. La liste se gère aussi dans **Paramètres > Persos enregistrés** (ajout, retrait ; retirer un perso ne supprime pas ses sessions). Elle est enregistrée dans `Donnees\persos.json`.

> La clé est enregistrée en clair dans `Donnees\config.json`. **Ne partage jamais ce dossier.** Chaque joueur utilise sa propre clé.
>
> Tu viens d'une ancienne version ? Copie les nouveaux fichiers dans ton dossier actuel : l'ancien dossier `recyclage_donnees` est renommé automatiquement en `Donnees` au premier lancement.

## Utilisation

1. Choisis le perso et la méthode (Classique, ou Un seul kit avec son kit et son type d'objets), puis clique sur **Photo AVANT**. Le journal indique combien d'objets recyclables sont dans les sacs du perso, par rareté (ex. : 1 exotique, 4 rares, 9 chefs-d'œuvre...).
2. Recycle dans le jeu.
3. Clique sur **Photo APRES + bilan**. L'API de GW2 peut avoir jusqu'à 5 à 10 minutes de retard : l'outil attend que l'inventaire soit mis à jour.
4. Clique sur **Exporter**. Le fichier est créé dans `Exports\` et son contenu est copié dans le presse-papier.
5. Envoie ce fichier (ou colle son contenu) à la personne qui tient le tableau de suivi. Ses colonnes suivent celles du tableau : la partie SESSIONS se colle en colonne A de l'onglet **Sessions** et la partie DROPS en colonne A de l'onglet **Drops**, sur la première ligne vide.

Mauvaise méthode choisie ? Sélectionne la bonne méthode (ou le bon kit / type) et refais **Photo APRES + bilan** : tant qu'aucune session n'est enregistrée, la photo AVANT est conservée et c'est la méthode sélectionnée qui compte. En **Classique**, l'équipement non identifié et les débris recyclables (ferraille, lanières de cuir, ectoplasmes, etc. : les objets dont la description est « Objet recyclable ») sont comptés avec leur rareté. Les autres trophées ne sont jamais comptés.

Conseil : avant la photo AVANT, ne garde dans l'inventaire que ce qui va être recyclé, et ne bouge plus rien jusqu'à la photo APRES.

### Écoute en direct (addon DRF)

Pour ne plus attendre l'API, SalvageTool peut suivre chaque recyclage en temps réel grâce à l'addon **DRF** (<https://drf.rs>).

1. Installe l'addon DRF dans le jeu, connecte-toi sur drf.rs et copie **ton** jeton personnel.
2. Onglet **Paramètres** → **Écoute en direct (addon DRF)** : colle le jeton et clique sur **Enregistrer** (il est vérifié auprès de DRF).
3. Onglet **Recyclage** → **Écoute en direct**, puis recycle en jeu : chaque recyclage s'affiche dans le journal.
4. Clique sur **Terminer l'écoute** : les sessions sont enregistrées, puis s'exportent comme les autres.

- **Le kit est déduit du coût en cuivre** par objet : 3 pc = Copper-Fed, 30 pc = Runecrafter, 60 pc = Silver-Fed. Pour les kits sans coût (Lion noir, outil élevé), choisis « Un seul kit » et le bon kit : il reste modifiable pendant l'écoute.
- **Une session par perso, kit et rareté** est créée automatiquement : tu peux changer de kit et de rareté pendant la même écoute sans que rien ne se mélange.
- DRF regroupe parfois deux recyclages rapides dans un même message. Si ce message mélange plusieurs raretés, il va dans une session Classique ; s'il contient un objet non suivi (cachet, rune...), il est ignoré avec un avertissement.
- L'identification d'équipement non identifié et le loot ramassé sont ignorés. Évite quand même de ramasser du loot pendant l'écoute.

> Le jeton est enregistré en clair dans `Donnees\drf_token.txt`. Comme la clé API, il est personnel : **ne le partage jamais**.

## Mises à jour

Au lancement, SalvageTool regarde si une nouvelle version est publiée dans les **Releases** du dépôt. Si c'est le cas, il te demande si tu veux mettre à jour :

- **Oui** : la nouvelle version est téléchargée, vérifiée (empreinte SHA256), installée, puis l'outil redémarre. `Donnees\` et `Exports\` ne sont jamais touchés : tes sessions, ta clé et tes exports sont conservés.
- **Non** : rien ne change. Tu peux mettre à jour plus tard depuis l'onglet **Paramètres**.

Dans l'onglet **Paramètres**, tu peux aussi désactiver la recherche au lancement (case « Rechercher les mises à jour au lancement ») et lancer une recherche à la main. Ce choix est enregistré dans `Donnees\settings.json`.

> Les versions antérieures à la 1.1.0 n'ont pas cette fonction : installe la 1.1.0 à la main une dernière fois, les suivantes arriveront toutes seules.

## Langue / Language

L'outil existe en **français** et en **anglais**. Choisis la langue dans l'onglet **Paramètres** : elle s'applique tout de suite, et l'outil redémarre toujours dans la dernière langue utilisée (enregistrée dans `Donnees\langue.txt`). Au tout premier lancement, la langue de Windows est utilisée si elle est disponible, sinon l'anglais.

*The tool is available in **French** and **English**. Pick the language in the **Settings** tab; it always starts in the last language used. The same tab lets you turn the update check at startup on or off. In command line, every command also has an English name: `before`, `after`, `delete`, `help`, with `-Key`, `-Character`, `-Number`, `-All`, `-Language`.*

### Ajouter une langue

Tous les textes sont dans `lang\<code>.json`. Pour ajouter une langue (par exemple l'allemand) :

1. Copie `lang\en.json` en `lang\de.json`.
2. Traduis les valeurs (jamais les clés). Dans `_meta` : `name` (nom affiché dans la liste), `api_lang` (langue des noms d'objets renvoyés par l'API GW2 : `en`, `fr`, `de`, `es` ou `zh`), `decimal_separator`, `gold_unit`, `salvage_item_description` (description exacte des débris recyclables dans la langue `api_lang`, par exemple `Wiederverwertbarer Gegenstand` en allemand).
3. Dans `commands`, tu peux ajouter des noms de commandes dans la nouvelle langue (nom → commande interne).

Aucun code à modifier : la langue apparaît automatiquement dans la liste. Une clé manquante est affichée en anglais.

## Ligne de commande (optionnel)

Pour le développement, depuis une copie du dépôt : `SalvageTool.bat` n'est pas dans le zip des Releases. Avec le zip, remplace `.\SalvageTool.bat` par `powershell -ExecutionPolicy Bypass -File .\SalvageTool.ps1`.

```powershell
.\SalvageTool.bat config -Cle TA_CLE
.\SalvageTool.bat avant -Kit Classique -Perso "Nom du perso"   # -Perso : facultatif, dernier perso utilise sinon
.\SalvageTool.bat avant -Kit Runecrafter -Type Exotic          # kits : Silver-Fed, Runecrafter, Copper-Fed, Black-Lion, Ascended
                                                               # types : Exotic, Rare, Masterwork, Fine, Ascended (noms FR acceptes)
.\SalvageTool.bat apres                                        # -Kit / -Type : corrige la methode de la photo AVANT
.\SalvageTool.bat config -Drf TON_JETON_DRF                   # ecoute en direct (addon DRF)
.\SalvageTool.bat ecoute                                       # Entree pour terminer ; -Kit Black-Lion pour un kit sans cout
.\SalvageTool.bat sessions
.\SalvageTool.bat supprimer -Numero 3
.\SalvageTool.bat export          # ou: export -Tout
.\SalvageTool.bat aide -Langue en  # change la langue (gardée pour les prochains lancements)
```

## Contenu du dépôt

La colonne **Zip** indique les fichiers livrés dans la Release : seulement ce qu'il faut pour utiliser `SalvageTool.exe` (liste `$Contenu` de `release.ps1`).

| Fichier | Zip | Rôle |
|---|---|---|
| `SalvageTool.exe` | oui | Lanceur (compilé depuis `launcher/SalvageTool.cs`, pas versionné) |
| `SalvageTool.ps1` | oui | Script principal : appels à l'API, photos, bilans, exports |
| `SalvageTool_GUI.ps1` | oui | Interface graphique (WinForms) |
| `SalvageTool_Lang.ps1` | oui | Chargement des langues et de la dernière langue utilisée |
| `SalvageTool_Update.ps1` | oui | Paramètres et mise à jour depuis les Releases GitHub |
| `VERSION` | oui | Version installée (doit correspondre au tag de la Release) |
| `lang/*.json` | oui | Textes de chaque langue (`fr.json`, `en.json`, ...) |
| `SalvageTool.bat` | non | Raccourci pour la ligne de commande |
| `publier.bat` / `publier.ps1` | non | Sort une nouvelle version (incrément de `VERSION`, push de `release`) |
| `release.ps1` | non | Construit le zip et son empreinte (utilisé par GitHub Actions) |
| `.github/workflows/release.yml` | non | Publie la Release à chaque push sur `release` |
| `launcher/SalvageTool.cs` | non | Source du lanceur `SalvageTool.exe` |
| `README.md` | non | Cette documentation |

## Compiler le lanceur

`csc.exe` est fourni avec Windows (.NET Framework 4). Depuis le dossier du projet :

```powershell
& "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe" /nologo /target:winexe /out:SalvageTool.exe launcher\SalvageTool.cs
```

## Publier une nouvelle version

Le dépôt a deux branches :

- `master` : développement, les nouvelles fonctionnalités y sont commitées ;
- `release` : uniquement les versions publiées.

Pour sortir une version, depuis `master` (sans modification en attente) :

```powershell
.\publier.bat              # 1.1.0 -> 1.1.1 (correctif, par défaut)
.\publier.bat -Mineure     # 1.1.0 -> 1.2.0 (nouvelle fonctionnalité)
.\publier.bat -Majeure     # 1.1.0 -> 2.0.0
.\publier.bat -Simulation  # montre ce qui serait fait, sans rien modifier
```

Le script incrémente `VERSION`, le commite sur `master`, pousse `master`, fusionne `master` dans `release` et pousse `release`. GitHub Actions (`.github/workflows/release.yml`) prend alors le relais : il compile `SalvageTool.exe`, crée le zip et son empreinte SHA256 (`release.ps1`) et publie la Release `v<VERSION>`. Quelques minutes plus tard, les utilisateurs se voient proposer la mise à jour à leur prochain lancement. Le suivi se fait dans l'onglet **Actions** du dépôt.

Si le tag de la version existe déjà, l'action ne publie rien. La Release doit contenir le `.zip` **et** le `.sha256` : sans empreinte, la mise à jour intégrée refuse d'installer.

En cas de besoin, `.\release.ps1` construit le zip et l'empreinte en local dans `dist\`.

Les dossiers `Donnees\` et `Exports\` ne sont jamais versionnés : le `.gitignore` les exclut.
