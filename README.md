# SalvageTool

Outil de suivi du recyclage dans **Guild Wars 2**. Il prend une photo de l'inventaire juste **avant** et juste **après** une session de recyclage, calcule ce qui a été obtenu et l'or dépensé, puis exporte un fichier texte qui sert à remplir le tableau de suivi (taux de drop par kit).

Kits gérés : **Silver-Fed**, **Runecrafter**, **Copper-Fed** et **Classique**. Classique est un mode mixte : exotiques et rares au Silver-Fed, verts au Runecrafter, bleus et blancs au Copper-Fed.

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
2. Dans l'application, colle la clé, indique le **nom exact du personnage** qui fait le recyclage, puis clique sur **Enregistrer**.

> La clé est enregistrée en clair dans `Donnees\config.json`. **Ne partage jamais ce dossier.** Chaque joueur utilise sa propre clé.
>
> Tu viens d'une ancienne version ? Copie les nouveaux fichiers dans ton dossier actuel : l'ancien dossier `recyclage_donnees` est renommé automatiquement en `Donnees` au premier lancement.

## Utilisation

1. Choisis le kit et clique sur **Photo AVANT**.
2. Recycle dans le jeu.
3. Clique sur **Photo APRES + bilan**. L'API de GW2 peut avoir jusqu'à 5 à 10 minutes de retard : l'outil attend que l'inventaire soit mis à jour.
4. Clique sur **Exporter**. Le fichier est créé dans `Exports\` et son contenu est copié dans le presse-papier.
5. Envoie ce fichier (ou colle son contenu) à la personne qui tient le tableau de suivi.

Conseil : avant la photo AVANT, ne garde dans l'inventaire que ce qui va être recyclé, et ne bouge plus rien jusqu'à la photo APRES.

## Langue / Language

L'outil existe en **français** et en **anglais**. Choisis la langue dans la liste **Langue** (en bas à droite, au-dessus du journal) : elle s'applique tout de suite, et l'outil redémarre toujours dans la dernière langue utilisée (enregistrée dans `Donnees\langue.txt`). Au tout premier lancement, la langue de Windows est utilisée si elle est disponible, sinon l'anglais.

*The tool is available in **French** and **English**. Pick the language in the **Language** list (bottom right, above the log); it always starts in the last language used. In command line, every command also has an English name: `before`, `after`, `delete`, `help`, with `-Key`, `-Character`, `-Number`, `-All`, `-Language`.*

### Ajouter une langue

Tous les textes sont dans `lang\<code>.json`. Pour ajouter une langue (par exemple l'allemand) :

1. Copie `lang\en.json` en `lang\de.json`.
2. Traduis les valeurs (jamais les clés). Dans `_meta` : `name` (nom affiché dans la liste), `api_lang` (langue des noms d'objets renvoyés par l'API GW2 : `en`, `fr`, `de`, `es` ou `zh`), `decimal_separator`, `gold_unit`.
3. Dans `commands`, tu peux ajouter des noms de commandes dans la nouvelle langue (nom → commande interne).

Aucun code à modifier : la langue apparaît automatiquement dans la liste. Une clé manquante est affichée en anglais.

## Ligne de commande (optionnel)

```powershell
.\SalvageTool.bat config -Cle TA_CLE -Perso "Nom du perso"
.\SalvageTool.bat avant -Kit Silver-Fed
.\SalvageTool.bat apres
.\SalvageTool.bat sessions
.\SalvageTool.bat supprimer -Numero 3
.\SalvageTool.bat export          # ou: export -Tout
.\SalvageTool.bat aide -Langue en  # change la langue (gardée pour les prochains lancements)
```

## Contenu du dépôt

| Fichier | Rôle |
|---|---|
| `SalvageTool.ps1` | Script principal : appels à l'API, photos, bilans, exports |
| `SalvageTool_GUI.ps1` | Interface graphique (WinForms) |
| `SalvageTool_Lang.ps1` | Chargement des langues et de la dernière langue utilisée |
| `lang/*.json` | Textes de chaque langue (`fr.json`, `en.json`, ...) |
| `SalvageTool.bat` | Raccourci pour la ligne de commande |
| `launcher/SalvageTool.cs` | Source du lanceur `SalvageTool.exe` |

## Compiler le lanceur

`csc.exe` est fourni avec Windows (.NET Framework 4). Depuis le dossier du projet :

```powershell
& "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe" /nologo /target:winexe /out:SalvageTool.exe launcher\SalvageTool.cs
```

## Publier une nouvelle version

1. Commit puis push des modifications.
2. Compile `SalvageTool.exe`.
3. Fais un zip qui contient `SalvageTool.exe`, `SalvageTool.ps1`, `SalvageTool_GUI.ps1`, `SalvageTool_Lang.ps1`, `SalvageTool.bat` et le dossier `lang`.
4. Sur GitHub, va dans **Releases**, crée une nouvelle release (par exemple `v1.1`) et joins-y le zip.

Les dossiers `Donnees\` et `Exports\` ne sont jamais versionnés : le `.gitignore` les exclut.
