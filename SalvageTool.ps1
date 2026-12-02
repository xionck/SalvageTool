<#
  SalvageTool - suivi de recyclage GW2 : photo de l'inventaire avant / apres une session de recyclage.
  Commandes :
    config   -Cle <cle API> -Perso "<nom du perso>"
    avant    -Kit Silver-Fed | Runecrafter | Copper-Fed | Classique
    apres
    sessions
    supprimer -Numero <n>
    export   [-Tout]
#>
param(
    [Parameter(Position = 0)][string]$Commande = 'aide',
    [string]$Cle,
    [string]$Perso,
    [string]$Kit,
    [int]$Numero,
    [switch]$Tout,
    [switch]$Oui,
    [int]$AttenteMax = 15
)

$ErrorActionPreference = 'Stop'
trap { Write-Host $_.Exception.Message -ForegroundColor Red; exit 1 }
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
$Raretes = [ordered]@{ Exotic = 'exotiques'; Rare = 'rares'; Masterwork = "chefs-d'oeuvre"; Fine = 'raffines'; Basic = 'simples' }
$CoutClassique = @{ Exotic = 60; Rare = 60; Masterwork = 30; Fine = 3; Basic = 3 }   # en pc, kit utilise pour chaque rarete
$Utf8 = New-Object System.Text.UTF8Encoding($false)

if (-not (Test-Path $Dossier)) { New-Item -ItemType Directory $Dossier | Out-Null }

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
    if (-not (Test-Path $FConfig)) { throw "Lance d'abord : config -Cle TA_CLE -Perso ""Nom du perso""" }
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
        foreach ($o in (Invoke-Gw2 "/v2/items?ids=$lot&lang=fr" $null)) { $infos[[string]$o.id] = $o }
    }
    $infos
}

function Get-Sessions {
    if (Test-Path $FSessions) { @(Read-Json $FSessions) } else { @() }
}

switch ($Commande.ToLower()) {

    'config' {
        if (-not $Cle -or -not $Perso) { throw 'Usage : config -Cle TA_CLE -Perso "Nom du perso"' }
        $info = Invoke-Gw2 '/v2/tokeninfo' $Cle
        $manque = @('account', 'characters', 'inventories', 'wallet') | Where-Object { $info.permissions -notcontains $_ }
        if ($manque) { throw "Il manque ces permissions a la cle : $($manque -join ', ')" }
        $persos = Invoke-Gw2 '/v2/characters' $Cle
        if ($persos -notcontains $Perso) { throw "Perso introuvable. Persos du compte : $($persos -join ', ')" }
        Write-Json $FConfig @{ cle = $Cle; perso = $Perso }
        Write-Host "Configuration enregistree (cle ""$($info.name)"", perso $Perso)." -ForegroundColor Green
    }

    'avant' {
        if ($KitsValides -notcontains $Kit) { throw "Indique le kit : -Kit $($KitsValides -join ' | ')" }
        $cfg = Get-Config
        $photo = Get-Photo $cfg
        $photo | Add-Member kit $Kit
        $photo | Add-Member joueur $cfg.perso
        Write-Json $FAvant $photo
        Write-Host "Photo AVANT prise ($Kit, $($photo.stock.Count) objets differents)." -ForegroundColor Green
        if ($Kit -eq 'Classique') { Write-Host "Recycle maintenant : exotiques et rares au Silver-Fed, verts au Runecrafter, bleus et blancs au Copper-Fed, puis lance : apres" }
        else { Write-Host "Recycle maintenant tes exotiques avec ce kit, puis lance : apres" }
        Write-Host "Rappel : l'API a jusqu'a ~5-10 min de retard. Si tu as bouge ton inventaire juste avant, attends et relance 'avant'."
    }

    'apres' {
        if (-not (Test-Path $FAvant)) { throw "Aucune photo AVANT. Lance d'abord : avant -Kit ..." }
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
            if (((Get-Date) - $debut).TotalMinutes -ge $AttenteMax) { throw "Aucun changement apres $AttenteMax min. L'API n'est pas encore a jour : relance 'apres' plus tard." }
            Write-Host "L'API n'a pas encore vu le recyclage, nouvel essai dans 60 s..."
            Start-Sleep -Seconds 60
        }
        # Si l'API est a mi-chemin, on attend une photo stable (2 photos identiques)
        Write-Host 'Changement detecte, verification que la photo est stable (60 s)...'
        Start-Sleep -Seconds 60
        $verif = Get-Photo $cfg
        $stable = $true
        foreach ($k in (@($apres.stock.Keys) + @($verif.stock.Keys) | Sort-Object -Unique)) { if ($apres.stock[$k] -ne $verif.stock[$k]) { $stable = $false } }
        if (-not $stable) {
            Write-Host "La photo bouge encore (API en cours de mise a jour ou inventaire modifie). Relance 'apres' dans quelques minutes." -ForegroundColor Yellow
            return
        }

        $infos = Get-Objets $diff.Keys
        $classique = $avant.kit -eq 'Classique'
        $exotiques = 0; $gains = @(); $autresPertes = @(); $parRarete = [ordered]@{}
        foreach ($k in $diff.Keys) {
            $o = $infos[$k]
            $nom = if ($o) { $o.name } else { "ID $k" }
            if ($diff[$k] -lt 0) {
                $estEquipement = $o -and $TypesEquipement -contains $o.type
                $compte = $estEquipement -and ($(if ($classique) { $Raretes.Contains([string]$o.rarity) } else { $o.rarity -eq 'Exotic' }))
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

        $detail = ($Raretes.Keys | Where-Object { $parRarete.Contains($_) } | ForEach-Object { "$($parRarete[$_]) $($Raretes[$_])" }) -join ', '
        $libelle = if ($classique) { "objets recycles ($detail)" } else { 'exotiques recycles' }

        Write-Host ''
        Write-Host "=== Bilan : $($avant.kit), $exotiques $libelle ===" -ForegroundColor Cyan
        $gains | Sort-Object quantite -Descending | ForEach-Object { Write-Host ("  +{0,-5} {1} (ID {2})" -f $_.quantite, $_.nom, $_.id) }
        Write-Host "  Or depense : $orDepense po"
        if ($classique) {
            $theorique = 0; foreach ($r in $parRarete.Keys) { $theorique += $parRarete[$r] * $CoutClassique[$r] }
            Write-Host "  Cout attendu des kits : $([Math]::Round($theorique / 10000, 4)) po (un ecart signale un mauvais kit ou un autre achat)"
        }
        if ($autresPertes) {
            Write-Host "ATTENTION, d'autres objets ont disparu (non comptes comme recycles) :" -ForegroundColor Yellow
            $autresPertes | ForEach-Object { Write-Host "  - $_" -ForegroundColor Yellow }
        }
        if ($exotiques -eq 0) { Write-Host 'Aucun objet recycle detecte : la session ne sera pas enregistree.' -ForegroundColor Yellow; return }

        $rep = if ($Oui) { 'o' } else { Read-Host 'Enregistrer cette session ? (o/n)' }
        if ($rep -notmatch '^[oOyY]') { Write-Host 'Session non enregistree. La photo AVANT est conservee.'; return }
        $sessions = @(Get-Sessions)
        $num = if ($sessions.Count) { ($sessions | Measure-Object numero -Maximum).Maximum + 1 } else { 1 }
        $sessions += [pscustomobject]@{
            numero = $num; date = $avant.date.Substring(0, 10); kit = $avant.kit; exotiques = $exotiques
            or_depense = $orDepense; drops = $gains; exportee = $false
            detail = $detail
            joueur = $(if ($avant.joueur) { $avant.joueur } else { $cfg.perso })
            notes = (@($(if ($classique) { "Classique : $detail" }), $(if ($autresPertes) { 'Autres pertes : ' + ($autresPertes -join '; ') })) | Where-Object { $_ }) -join ' | '
        }
        Write-Json $FSessions $sessions
        Remove-Item $FAvant
        Write-Host "Session n.$num enregistree. Lance 'export' pour preparer le fichier a me donner." -ForegroundColor Green
    }

    'sessions' {
        $s = @(Get-Sessions)
        if (-not $s.Count) { Write-Host 'Aucune session enregistree.'; return }
        $s | ForEach-Object { '{0,3}  {1}  {2,-12} {3,4} objets  {4} drops  {5,-10} {6}' -f $_.numero, $_.date, $_.kit, $_.exotiques, @($_.drops).Count, $(if ($_.exportee) { 'exportee' } else { 'a exporter' }), $_.joueur }
    }

    'supprimer' {
        $s = @(Get-Sessions)
        if (-not ($s | Where-Object numero -eq $Numero)) { throw "Session $Numero introuvable." }
        Write-Json $FSessions @($s | Where-Object numero -ne $Numero)
        Write-Host "Session $Numero supprimee."
    }

    'export' {
        $s = @(Get-Sessions)
        $aExporter = @($s | Where-Object { $Tout -or -not $_.exportee })
        if (-not $aExporter.Count) { Write-Host "Rien a exporter (utilise -Tout pour tout reexporter)."; return }
        $l = New-Object System.Collections.Generic.List[string]
        $l.Add('### SESSIONS (Num session | Date | Kit | Nb d''objets recycles | Or depense po | Notes | Joueur)')
        foreach ($x in $aExporter) { $l.Add(($x.numero, $x.date, $x.kit, $x.exotiques, ([string]$x.or_depense).Replace('.', ','), $x.notes, $x.joueur) -join "`t") }
        $l.Add('')
        $l.Add('### DROPS (Num session | ID GW2 | Objet | Quantite)')
        foreach ($x in $aExporter) { foreach ($d in $x.drops) { $l.Add(($x.numero, $d.id, $d.nom, $d.quantite) -join "`t") } }
        $dExports = Join-Path $Racine 'Exports'
        if (-not (Test-Path $dExports)) { New-Item -ItemType Directory $dExports | Out-Null }
        $fichier = Join-Path $dExports ("export_suivi_{0}.txt" -f (Get-Date -Format 'yyyy-MM-dd_HHmm'))
        [IO.File]::WriteAllLines($fichier, $l, $Utf8)
        foreach ($x in $s) { if ($aExporter.numero -contains $x.numero) { $x.exportee = $true } }
        Write-Json $FSessions $s
        Write-Host "Export ecrit : $fichier" -ForegroundColor Green
    }

    default {
        Get-Help $MyInvocation.MyCommand.Path
        Write-Host @'
Utilisation :
  recyclage config -Cle TA_CLE -Perso "Nom du perso"
  recyclage avant -Kit Silver-Fed        (ou Runecrafter, Copper-Fed)
  recyclage apres
  recyclage sessions
  recyclage supprimer -Numero 3
  recyclage export
'@
    }
}
