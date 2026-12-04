# SalvageTool - gestion des langues (charge par SalvageTool.ps1 et SalvageTool_GUI.ps1).
#
# Chaque langue est un fichier lang\<code>.json (ex. lang\fr.json, lang\en.json).
# Pour ajouter une langue : copier lang\en.json en lang\<code>.json et traduire les valeurs.
# Aucun code a modifier : la langue apparait automatiquement dans le selecteur.
# Les cles absentes d'un fichier sont prises dans la langue de secours ($LangSecours).
#
# La derniere langue utilisee est enregistree dans Donnees\langue.txt.

$LangDossier = Join-Path $PSScriptRoot 'lang'
$LangSecours = 'en'
$LangUtf8    = New-Object System.Text.UTF8Encoding($false)

function Read-LangFile([string]$Code) {
    $f = Join-Path $LangDossier "$Code.json"
    if (-not $Code -or -not (Test-Path $f)) { return $null }
    ConvertFrom-Json ([IO.File]::ReadAllText($f, $LangUtf8))
}

# Langues disponibles : code (nom du fichier) + nom affiche (_meta.name)
function Get-Langues {
    if (-not (Test-Path $LangDossier)) { return @() }
    @(Get-ChildItem $LangDossier -Filter '*.json' | ForEach-Object {
        $j = Read-LangFile $_.BaseName
        if ($j) {
            $nom = if ($j._meta -and $j._meta.name) { $j._meta.name } else { $_.BaseName }
            [pscustomobject]@{ code = $_.BaseName; nom = $nom }
        }
    } | Sort-Object nom)
}

# Derniere langue utilisee, sinon langue du systeme, sinon langue de secours
function Get-LangueSauvee([string]$DossierDonnees) {
    $dispo = @(Get-Langues | ForEach-Object { $_.code })
    $f = Join-Path $DossierDonnees 'langue.txt'
    if (Test-Path $f) {
        $c = ([IO.File]::ReadAllText($f, $LangUtf8)).Trim()
        if ($dispo -contains $c) { return $c }
    }
    $c = [Globalization.CultureInfo]::CurrentUICulture.TwoLetterISOLanguageName
    if ($dispo -contains $c) { return $c }
    if ($dispo -contains $LangSecours) { return $LangSecours }
    $dispo | Select-Object -First 1
}

function Save-Langue([string]$DossierDonnees, [string]$Code) {
    if (-not (Test-Path $DossierDonnees)) { New-Item -ItemType Directory $DossierDonnees | Out-Null }
    [IO.File]::WriteAllText((Join-Path $DossierDonnees 'langue.txt'), $Code, $LangUtf8)
}

# Charge une langue fusionnee avec la langue de secours.
# Renvoie une table : sections (objets JSON) -> tables ordonnees, autres valeurs telles quelles.
function Import-Langue([string]$Code) {
    $res = @{}
    foreach ($c in (@($LangSecours, $Code) | Select-Object -Unique)) {
        $j = Read-LangFile $c
        if (-not $j) { continue }
        foreach ($sec in $j.PSObject.Properties) {
            if ($sec.Value -is [pscustomobject]) {
                if (-not $res.ContainsKey($sec.Name)) { $res[$sec.Name] = [ordered]@{} }
                foreach ($p in $sec.Value.PSObject.Properties) { $res[$sec.Name][$p.Name] = $p.Value }
            } else {
                $res[$sec.Name] = $sec.Value
            }
        }
    }
    foreach ($s in @('_meta', 'texts', 'kits', 'kit_desc', 'rarities', 'item_types', 'commands')) {
        if (-not $res.ContainsKey($s)) { $res[$s] = [ordered]@{} }
    }
    $res['_meta']['code'] = $Code
    $res
}

# Texte traduit : T 'cle' arg0 arg1 ...  (les {0}, {1}... sont remplaces). Utilise $Lang du script appelant.
function T([string]$Cle) {
    $m = $Lang.texts[$Cle]
    if ($null -eq $m) { $m = $Cle }
    if ($args.Count) { $m -f $args } else { $m }
}

# Nom affiche d'un kit (l'identifiant interne reste celui stocke dans les sessions)
function Get-KitNom([string]$Id) {
    $n = $Lang.kits[$Id]
    if ($n) { $n } else { $Id }
}

# Nom affiche d'un type d'objets (rarete), au singulier : "Exotique", "Raffine"...
function Get-TypeNom([string]$Id) {
    # Runes / cachets : "Sigil:Rare" -> "Cachet (Rare)"
    if ($Id -match '^(\w+):(\w+)$') { return (T 'upgrade_type' (Get-TypeNom $Matches[1]) (Get-TypeNom $Matches[2])) }
    $n = $Lang.item_types[$Id]
    if ($n) { $n } else { $Id }
}

# Identifiant d'une session : "<numero>-<personnage>" (ex. "12-Xion"), unique meme quand
# plusieurs joueurs collent leurs exports dans le meme fichier de suivi. Sans personnage : le numero seul.
function Get-SessionId($Session) {
    if ($Session.joueur) { "$($Session.numero)-$($Session.joueur)" } else { [string]$Session.numero }
}

# Methode d'une session : "Classique" ou "<type> / <kit>" (ex. "Exotique / Runecrafter").
# Sans type (anciennes sessions a un seul kit), le type est Exotique.
function Get-MethodeNom([string]$Kit, [string]$Type) {
    if ($Kit -eq 'Classique') { return (Get-KitNom $Kit) }
    if (-not $Type) { $Type = 'Exotic' }
    T 'method_label' (Get-TypeNom $Type) (Get-KitNom $Kit)
}
