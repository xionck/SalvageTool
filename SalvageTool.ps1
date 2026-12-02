<#
  SalvageTool - suivi de recyclage GW2 / GW2 salvage tracker.
  Photo de l'inventaire avant / apres une session de recyclage.
  Commandes (FR / EN) :
    config   -Cle <cle API> -Perso "<nom du perso>"      | config -Key <key> -Character "<name>"
    avant    -Kit Silver-Fed | Runecrafter | Copper-Fed | Classique   | before -Kit ...
    apres                                                 | after
    sessions                                              | sessions
    supprimer -Numero <n>                                 | delete -Number <n>
    export   [-Tout]                                      | export [-All]
  Option : -Langue <code> (enregistree comme derniere langue utilisee).
  Les textes sont dans lang\<code>.json (voir SalvageTool_Lang.ps1).
#>
param(
    [Parameter(Position = 0)][string]$Commande = 'aide',
    [Alias('Key')][string]$Cle,
    [Alias('Character')][string]$Perso,
    [string]$Kit,
    [Alias('Number')][int]$Numero,
    [Alias('All')][switch]$Tout,
    [Alias('Yes')][switch]$Oui,
    [Alias('MaxWait')][int]$AttenteMax = 15,
    [Alias('Language', 'Lang')][string]$Langue,
    [switch]$Gui   # sortie balisee [[niveau]]texte pour l'interface graphique
)

$ErrorActionPreference = 'Stop'

# Affichage : couleur en console, balise [[niveau]] pour l'interface (independant de la langue)
$Couleurs = @{ title = 'Cyan'; ok = 'Green'; warn = 'Yellow'; err = 'Red' }
function Out-Msg([string]$Texte, [string]$Niveau = '') {
    if ($Gui) { Write-Host "[[$Niveau]]$Texte"; return }
    if ($Niveau -eq 'export') { return }
    if ($Couleurs.ContainsKey($Niveau)) { Write-Host $Texte -ForegroundColor $Couleurs[$Niveau] } else { Write-Host $Texte }
}
trap { Out-Msg $_.Exception.Message 'err'; exit 1 }

$Racine   = Split-Path -Parent $MyInvocation.MyCommand.Path
$Dossier  = Join-Path $Racine 'Donnees'
# Migration : ancien nom du dossier de donnees
$Ancien   = Join-Path $Racine 'recyclage_donnees'
if ((Test-Path $Ancien) -and -not (Test-Path $Dossier)) { Rename-Item $Ancien 'Donnees' }
$FConfig  = Join-Path $Dossier 'config.json'
$FAvant   = Join-Path $Dossier 'photo_avant.json'
$FSessions = Join-Path $Dossier 'sessions.json'
$Api      = 'https://api.guildwars2.com'
$KitsValides = @('Silver-Fed', 'Runecrafter', 'Copper-Fed', 'Classique')
# Mode Classique : rares (et exotiques) au Silver-Fed, chefs-d'oeuvre au Runecrafter, raffines et simples au Copper-Fed
$TypesEquipement = @('Armor', 'Weapon', 'Trinket', 'Back')
$Raretes = @('Exotic', 'Rare', 'Masterwork', 'Fine', 'Basic')
$CoutClassique = @{ Exotic = 60; Rare = 60; Masterwork = 30; Fine = 3; Basic = 3 }   # en pc, kit utilise pour chaque rarete
$Utf8 = New-Object System.Text.UTF8Encoding($false)

if (-not (Test-Path $Dossier)) { New-Item -ItemType Directory $Dossier | Out-Null }

# ---------- Langue ----------
. (Join-Path $Racine 'SalvageTool_Lang.ps1')
$CodesLangues = @(Get-Langues | ForEach-Object { $_.code })
if ($Langue) {
    if ($CodesLangues -notcontains $Langue) {
        $Lang = Import-Langue (Get-LangueSauvee $Dossier)
        throw (T 'unknown_language' $Langue ($CodesLangues -join ', '))
    }
    Save-Langue $Dossier $Langue
} else {
    $Langue = Get-LangueSauvee $Dossier
}
$Lang = Import-Langue $Langue
$ApiLang = if ($Lang._meta.api_lang) { $Lang._meta.api_lang } else { 'en' }

function Format-Or($Valeur) { ([string]$Valeur).Replace('.', [string]$Lang._meta.decimal_separator) }
function Get-RareteNom([string]$R) { if ($Lang.rarities[$R]) { $Lang.rarities[$R] } else { $R } }

# Commande ou kit saisi dans n'importe quelle langue -> identifiant interne
function Resolve-Alias([string]$Valeur, [string]$Section, [string[]]$Internes) {
    foreach ($i in $Internes) { if ($i -eq $Valeur) { return $i } }
    foreach ($c in $CodesLangues) {
        $j = Read-LangFile $c
        if ($j -and $j.$Section) {
            foreach ($p in $j.$Section.PSObject.Properties) {
                if ($Section -eq 'commands' -and $p.Name -eq $Valeur) { return $p.Value }
                if ($Section -eq 'kits' -and $p.Value -eq $Valeur) { return $p.Name }
            }
        }
    }
    $null
}

# ---------- Outils ----------
function Write-Json($Chemin, $Objet) {
    [IO.File]::WriteAllText($Chemin, (ConvertTo-Json $Objet -Depth 10), $Utf8)
}
function Read-Json($Chemin) {
    # ForEach-Object deplie les tableaux JSON (sinon PowerShell 5.1 les garde emboites)
    ConvertFrom-Json ([IO.File]::ReadAllText($Chemin, $Utf8)) | ForEach-Object { $_ }
}

function Invoke-Gw2($Chemin, [string]$Token) {
    $sep = if ($Chemin.Contains('?')) { '&' } else { '?' }
    $url = "$Api$Chemin"
    if ($Token) { $url += "${sep}access_token=$Token" }
    if ($env:GW2_MOCK) {
        # Mode test : lit une reponse locale au lieu d'appeler l'API
        $nom = ($Chemin -replace '\?.*$', '' -replace '[^A-Za-z0-9]', '_') + '.json'
        return Read-Json (Join-Path $env:GW2_MOCK $nom)
    }
    $wc = New-Object System.Net.WebClient
    $wc.Encoding = [Text.Encoding]::UTF8
    $wc.Headers.Add('Cache-Control', 'no-cache')
    return ConvertFrom-Json ($wc.DownloadString($url))
}

function Get-Config {
    if (-not (Test-Path $FConfig)) { throw (T 'need_config') }
    Read-Json $FConfig
}

# Photo de tout ce qui compte : sacs du perso, emplacements partages, banque, materiaux, or
function Get-Photo($Cfg) {
    $stock = @{}
    $ajout = {
        param($slot)
        if ($null -ne $slot -and $slot.id) {
            $k = [string]$slot.id
            $n = if ($slot.count) { [int]$slot.count } else { 1 }
            if ($stock.ContainsKey($k)) { $stock[$k] += $n } else { $stock[$k] = $n }
        }
    }
    $perso = [Uri]::EscapeDataString($Cfg.perso)
    $inv = Invoke-Gw2 "/v2/characters/$perso/inventory" $Cfg.cle
    foreach ($sac in $inv.bags) { if ($sac) { foreach ($s in $sac.inventory) { & $ajout $s } } }
    foreach ($s in (Invoke-Gw2 '/v2/account/inventory' $Cfg.cle)) { & $ajout $s }
    foreach ($s in (Invoke-Gw2 '/v2/account/bank' $Cfg.cle)) { & $ajout $s }
    foreach ($s in (Invoke-Gw2 '/v2/account/materials' $Cfg.cle)) { if ($s.count -gt 0) { & $ajout $s } }
    $or = 0
    foreach ($w in (Invoke-Gw2 '/v2/account/wallet' $Cfg.cle)) { if ($w.id -eq 1) { $or = [long]$w.value } }
    [pscustomobject]@{ date = (Get-Date).ToString('yyyy-MM-dd HH:mm'); or = $or; stock = $stock }
}

function ConvertTo-Hash($o) {
    $h = @{}
    if ($o -is [hashtable]) { return $o }
    foreach ($p in $o.PSObject.Properties) { $h[$p.Name] = [int]$p.Value }
    $h
}

function Get-Objets($Ids) {
    $infos = @{}
    $liste = @($Ids)
    for ($i = 0; $i -lt $liste.Count; $i += 150) {
        $lot = $liste[$i..([Math]::Min($i + 149, $liste.Count - 1))] -join ','
        foreach ($o in (Invoke-Gw2 "/v2/items?ids=$lot&lang=$ApiLang" $null)) { $infos[[string]$o.id] = $o }
    }
    $infos
}

function Get-Sessions {
    if (Test-Path $FSessions) { @(Read-Json $FSessions) } else { @() }
}

$CommandesInternes = @('config', 'avant', 'apres', 'sessions', 'supprimer', 'export', 'aide')
$Cmd = Resolve-Alias $Commande.ToLower() 'commands' $CommandesInternes
if ($Kit) { $k = Resolve-Alias $Kit 'kits' $KitsValides; if ($k) { $Kit = $k } }

switch ($Cmd) {

    'config' {
        if (-not $Cle -or -not $Perso) { throw (T 'usage_config') }
        $info = Invoke-Gw2 '/v2/tokeninfo' $Cle
        $manque = @('account', 'characters', 'inventories', 'wallet') | Where-Object { $info.permissions -notcontains $_ }
        if ($manque) { throw (T 'missing_perms' ($manque -join ', ')) }
        $persos = Invoke-Gw2 '/v2/characters' $Cle
        if ($persos -notcontains $Perso) { throw (T 'char_not_found' ($persos -join ', ')) }
        Write-Json $FConfig @{ cle = $Cle; perso = $Perso }
        Out-Msg (T 'config_saved' $info.name $Perso) 'ok'
    }

    'avant' {
        if ($KitsValides -notcontains $Kit) { throw (T 'kit_required' (($KitsValides | ForEach-Object { Get-KitNom $_ }) -join ' | ')) }
        $cfg = Get-Config
        $photo = Get-Photo $cfg
        $photo | Add-Member kit $Kit
        $photo | Add-Member joueur $cfg.perso
        Write-Json $FAvant $photo
        Out-Msg (T 'before_taken' (Get-KitNom $Kit) $photo.stock.Count) 'ok'
        if ($Kit -eq 'Classique') { Out-Msg (T 'salvage_classic') } else { Out-Msg (T 'salvage_kit') }
        Out-Msg (T 'api_delay')
    }

    'apres' {
        if (-not (Test-Path $FAvant)) { throw (T 'no_before') }
        $cfg = Get-Config
        $avant = Read-Json $FAvant
        $sAvant = ConvertTo-Hash $avant.stock
        $debut = Get-Date
        while ($true) {
            $apres = Get-Photo $cfg
            $diff = @{}
            foreach ($k in (@($sAvant.Keys) + @($apres.stock.Keys) | Sort-Object -Unique)) {
                $d = [int]$apres.stock[$k] - [int]$sAvant[$k]
                if ($d -ne 0) { $diff[$k] = $d }
            }
            if ($diff.Count -gt 0) { break }
            if (((Get-Date) - $debut).TotalMinutes -ge $AttenteMax) { throw (T 'no_change' $AttenteMax) }
            Out-Msg (T 'retry') 'info'
            Start-Sleep -Seconds 60
        }
        # Si l'API est a mi-chemin, on attend une photo stable (2 photos identiques)
        Out-Msg (T 'checking_stable') 'info'
        Start-Sleep -Seconds 60
        $verif = Get-Photo $cfg
        $stable = $true
        foreach ($k in (@($apres.stock.Keys) + @($verif.stock.Keys) | Sort-Object -Unique)) { if ($apres.stock[$k] -ne $verif.stock[$k]) { $stable = $false } }
        if (-not $stable) { Out-Msg (T 'unstable') 'warn'; return }

        $infos = Get-Objets $diff.Keys
        $classique = $avant.kit -eq 'Classique'
        $exotiques = 0; $gains = @(); $autresPertes = @(); $parRarete = [ordered]@{}
        foreach ($k in $diff.Keys) {
            $o = $infos[$k]
            $nom = if ($o) { $o.name } else { "ID $k" }
            if ($diff[$k] -lt 0) {
                $estEquipement = $o -and $TypesEquipement -contains $o.type
                $compte = $estEquipement -and ($(if ($classique) { $Raretes -contains [string]$o.rarity } else { $o.rarity -eq 'Exotic' }))
                if ($compte) {
                    $exotiques += - $diff[$k]
                    $parRarete[[string]$o.rarity] = [int]$parRarete[[string]$o.rarity] - $diff[$k]
                }
                else { $autresPertes += "$(- $diff[$k]) x $nom" }
            } else {
                $gains += [pscustomobject]@{ id = [int]$k; nom = $nom; quantite = $diff[$k] }
            }
        }
        $orDepense = [Math]::Round(($avant.or - $apres.or) / 10000, 4)
        $unite = $Lang._meta.gold_unit

        $detail = ($Raretes | Where-Object { $parRarete.Contains($_) } | ForEach-Object { "$($parRarete[$_]) $(Get-RareteNom $_)" }) -join ', '
        $libelle = if ($classique) { T 'label_classic' $detail } else { T 'label_exotic' }

        Out-Msg ''
        Out-Msg (T 'summary' (Get-KitNom $avant.kit) $exotiques $libelle) 'title'
        $gains | Sort-Object quantite -Descending | ForEach-Object { Out-Msg ("  +{0,-5} {1} (ID {2})" -f $_.quantite, $_.nom, $_.id) }
        Out-Msg (T 'gold_spent' (Format-Or $orDepense) $unite)
        if ($classique) {
            $theorique = 0; foreach ($r in $parRarete.Keys) { $theorique += $parRarete[$r] * $CoutClassique[$r] }
            Out-Msg (T 'expected_cost' (Format-Or ([Math]::Round($theorique / 10000, 4))) $unite)
        }
        if ($autresPertes) {
            Out-Msg (T 'other_losses') 'warn'
            $autresPertes | ForEach-Object { Out-Msg "  - $_" 'warn' }
        }
        if ($exotiques -eq 0) { Out-Msg (T 'none_salvaged') 'warn'; return }

        $rep = if ($Oui) { 'y' } else { Read-Host (T 'confirm_save') }
        if (-not $Oui -and $rep -notmatch (T 'yes_pattern')) { Out-Msg (T 'not_saved'); return }
        $sessions = @(Get-Sessions)
        $num = if ($sessions.Count) { ($sessions | Measure-Object numero -Maximum).Maximum + 1 } else { 1 }
        $sessions += [pscustomobject]@{
            numero = $num; date = $avant.date.Substring(0, 10); kit = $avant.kit; exotiques = $exotiques
            or_depense = $orDepense; drops = $gains; exportee = $false
            detail = $detail
            joueur = $(if ($avant.joueur) { $avant.joueur } else { $cfg.perso })
            notes = (@($(if ($classique) { T 'notes_classic' (Get-KitNom 'Classique') $detail }), $(if ($autresPertes) { T 'notes_other' ($autresPertes -join '; ') })) | Where-Object { $_ }) -join ' | '
        }
        Write-Json $FSessions $sessions
        Remove-Item $FAvant
        Out-Msg (T 'session_saved' $num) 'ok'
    }

    'sessions' {
        $s = @(Get-Sessions)
        if (-not $s.Count) { Out-Msg (T 'no_sessions'); return }
        $s | ForEach-Object { T 'session_line' $_.numero $_.date (Get-KitNom $_.kit) $_.exotiques @($_.drops).Count $(if ($_.exportee) { T 'status_exported' } else { T 'status_to_export' }) $_.joueur }
    }

    'supprimer' {
        $s = @(Get-Sessions)
        if (-not ($s | Where-Object numero -eq $Numero)) { throw (T 'session_not_found' $Numero) }
        Write-Json $FSessions @($s | Where-Object numero -ne $Numero)
        Out-Msg (T 'session_deleted' $Numero) 'ok'
    }

    'export' {
        $s = @(Get-Sessions)
        $aExporter = @($s | Where-Object { $Tout -or -not $_.exportee })
        if (-not $aExporter.Count) { Out-Msg (T 'nothing_to_export'); return }
        $l = New-Object System.Collections.Generic.List[string]
        $l.Add((T 'export_header_sessions'))
        foreach ($x in $aExporter) { $l.Add(($x.numero, $x.date, (Get-KitNom $x.kit), $x.exotiques, (Format-Or $x.or_depense), $x.notes, $x.joueur) -join "`t") }
        $l.Add('')
        $l.Add((T 'export_header_drops'))
        foreach ($x in $aExporter) { foreach ($d in $x.drops) { $l.Add(($x.numero, $d.id, $d.nom, $d.quantite) -join "`t") } }
        $dExports = Join-Path $Racine 'Exports'
        if (-not (Test-Path $dExports)) { New-Item -ItemType Directory $dExports | Out-Null }
        # Nom fixe quelle que soit la langue : ST_Exports-jj-mm-aa-hhmm
        $fichier = Join-Path $dExports ('ST_Exports-{0}.txt' -f (Get-Date -Format 'dd-MM-yy-HHmm'))
        [IO.File]::WriteAllLines($fichier, $l, $Utf8)
        foreach ($x in $s) { if ($aExporter.numero -contains $x.numero) { $x.exportee = $true } }
        Write-Json $FSessions $s
        Out-Msg (T 'export_written' $fichier) 'ok'
        Out-Msg $fichier 'export'
    }

    default {
        foreach ($ligne in @($Lang.help)) { Write-Host ($ligne -f ($CodesLangues -join ', ')) }
    }
}
