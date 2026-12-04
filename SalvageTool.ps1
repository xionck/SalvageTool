<#
  SalvageTool - suivi de recyclage GW2 / GW2 salvage tracker.
  Photo de l'inventaire avant / apres une session de recyclage.
  Commandes (FR / EN) :
    config   -Cle <cle API> [-Perso "<nom du perso>"]    | config -Key <key> [-Character "<name>"]
    avant    -Kit Classique [-Perso "<nom>"]                         | before -Kit Classique [-Character ...]
    avant    -Kit <kit> -Type <type> [-Perso "<nom>"]                | before -Kit <kit> -Type <type> ...
             kits : Silver-Fed | Runecrafter | Copper-Fed | Black-Lion | Ascended
             types : Exotic | Rare | Masterwork | Fine | Ascended (Exotic par defaut)
    apres [-Kit ...] [-Type ...]                          | after [-Kit ...] [-Type ...]
    sessions                                              | sessions
    supprimer -Numero <n>                                 | delete -Number <n>
    export   [-Tout]                                      | export [-All]
    config   -Drf <jeton DRF>                             | config -Drf <DRF token>
    ecoute   [-Kit <kit>]                                 | listen [-Kit <kit>]
             recyclage en direct via l'addon DRF (drf.rs) : Entree pour terminer,
             ou fichier Donnees\ecoute.stop (interface). Kit deduit du cout en cuivre.
  Option : -Langue <code> (enregistree comme derniere langue utilisee).
  Les textes sont dans lang\<code>.json (voir SalvageTool_Lang.ps1).
#>
param(
    [Parameter(Position = 0)][string]$Commande = 'aide',
    [Alias('Key')][string]$Cle,
    [string]$Drf,   # jeton personnel DRF (drf.rs) pour l'ecoute en direct
    [Alias('Character')][string]$Perso,
    [string]$Kit,
    [string]$Type,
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
$FPersos  = Join-Path $Dossier 'persos.json'
$FDrf     = Join-Path $Dossier 'drf_token.txt'
$FEcouteStop    = Join-Path $Dossier 'ecoute.stop'          # cree par l'interface pour terminer l'ecoute
$FEcouteMethode = Join-Path $Dossier 'ecoute_methode.json'  # kit declare, modifiable pendant l'ecoute
$Api      = 'https://api.guildwars2.com'
$DrfUrl   = 'wss://drf.rs/ws'
# Methode : "Classique" (mixte) ou un seul kit sur un seul type d'objets (rarete)
$KitsValides = @('Silver-Fed', 'Runecrafter', 'Copper-Fed', 'Black-Lion', 'Ascended', 'Classique')
$TypesValides = @('Exotic', 'Rare', 'Masterwork', 'Fine', 'Ascended')
# Mode Classique : rares (et exotiques) au Silver-Fed, chefs-d'oeuvre au Runecrafter, raffines et simples au Copper-Fed
$TypesEquipement = @('Armor', 'Weapon', 'Trinket', 'Back')
$Raretes = @('Ascended', 'Exotic', 'Rare', 'Masterwork', 'Fine', 'Basic')
$CoutClassique = @{ Ascended = 0; Exotic = 60; Rare = 60; Masterwork = 30; Fine = 3; Basic = 3 }   # en pc, kit utilise pour chaque rarete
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
                if ($Section -ne 'commands' -and $p.Value -eq $Valeur) { return $p.Name }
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
    $sacs = $stock.Clone()   # sacs du perso seuls (rapport de la photo AVANT)
    foreach ($s in (Invoke-Gw2 '/v2/account/inventory' $Cfg.cle)) { & $ajout $s }
    foreach ($s in (Invoke-Gw2 '/v2/account/bank' $Cfg.cle)) { & $ajout $s }
    foreach ($s in (Invoke-Gw2 '/v2/account/materials' $Cfg.cle)) { if ($s.count -gt 0) { & $ajout $s } }
    $or = 0
    foreach ($w in (Invoke-Gw2 '/v2/account/wallet' $Cfg.cle)) { if ($w.id -eq 1) { $or = [long]$w.value } }
    [pscustomobject]@{ date = (Get-Date).ToString('yyyy-MM-dd HH:mm'); or = $or; stock = $stock; sacs = $sacs }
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

# Nom exact du perso sur le compte, sinon erreur avec la liste des persos du compte
function Resolve-Perso([string]$Nom, [string]$Token) {
    # ForEach-Object deplie le tableau JSON (PowerShell 5.1 le renvoie en un seul objet)
    $persos = @(Invoke-Gw2 '/v2/characters' $Token | ForEach-Object { $_ })
    $trouve = $persos | Where-Object { $_ -eq $Nom.Trim() } | Select-Object -First 1
    if (-not $trouve) { throw (T 'char_not_found' ($persos -join ', ')) }
    [string]$trouve
}

# Persos enregistres (Donnees\persos.json) : proposes dans la liste de l'interface
function Add-PersoConnu([string]$Nom) {
    $liste = @()
    if (Test-Path $FPersos) { $liste = @(Read-Json $FPersos | Where-Object { $_ }) }
    if ($liste -contains $Nom) { return }
    $liste = @(@($liste) + $Nom | Sort-Object)
    [IO.File]::WriteAllText($FPersos, (ConvertTo-Json -InputObject $liste), $Utf8)
}

# Objet qu'un kit peut recycler : equipement, equipement non identifie, debris recyclables
# (metal, cuir, tissu...). Un debris est un trophee dont la description est "Salvage Item"
# dans la langue de l'API (_meta.salvage_item_description) : les autres trophees ne comptent pas.
$IdsNonIdentifie = @(85016, 84731, 83008)   # Piece of (Common / - / Rare) Unidentified Gear
$DescDebris = @('Salvage Item', [string]$Lang._meta.salvage_item_description) | Where-Object { $_ }
function Test-Recyclable($o) {
    if (-not $o -or $o.flags -contains 'NoSalvage' -or $Raretes -notcontains [string]$o.rarity) { return $false }
    ($TypesEquipement -contains $o.type) -or ($IdsNonIdentifie -contains [int]$o.id) -or
        ($o.type -eq 'Trophy' -and $DescDebris -contains ([string]$o.description).Trim())
}
# "3 exotiques, 18 rares, ..." dans l'ordre des raretes
function Format-Raretes($ParRarete) {
    ($Raretes | Where-Object { $ParRarete.Contains($_) } | ForEach-Object { "$($ParRarete[$_]) $(Get-RareteNom $_)" }) -join ', '
}

function Get-Sessions {
    if (Test-Path $FSessions) { @(Read-Json $FSessions) } else { @() }
}

# ---------- Ecoute en direct (addon DRF, wss://drf.rs/ws) ----------
# Chaque message "data" donne les variations d'objets (items) et de monnaies (curr, 1 = cuivre).
# Un recyclage = objets recyclables detruits (-n) + materiaux obtenus (+n) + cout en cuivre.
# Le cout par objet donne le kit ; sans cout, c'est le kit declare (Lion noir, outil eleve).
$KitParCout = @{ 3 = 'Copper-Fed'; 30 = 'Runecrafter'; 60 = 'Silver-Fed' }
$KitsSansCout = @('Black-Lion', 'Ascended')

function Connect-Drf([string]$Jeton) {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $ws = New-Object System.Net.WebSockets.ClientWebSocket
    $ws.Options.KeepAliveInterval = [TimeSpan]::FromSeconds(30)
    $ws.ConnectAsync([Uri]$DrfUrl, [Threading.CancellationToken]::None).Wait()
    $b = [Text.Encoding]::UTF8.GetBytes('Bearer ' + $Jeton)
    $ws.SendAsync((New-Object ArraySegment[byte] -ArgumentList (, $b)), [Net.WebSockets.WebSocketMessageType]::Text, $true, [Threading.CancellationToken]::None).Wait()
    $ws
}

# Lecteur : connexion reelle, ou rejeu d'un journal en mode test (GW2_DRF_MOCK = fichier de messages)
function New-LecteurDrf([string]$Jeton) {
    if ($env:GW2_DRF_MOCK) {
        $q = New-Object System.Collections.Queue
        foreach ($l in [IO.File]::ReadAllLines($env:GW2_DRF_MOCK, $Utf8)) {
            $l = $l -replace '^\d\d:\d\d:\d\d ', ''
            if ($l.StartsWith('{')) { $q.Enqueue($l) }
        }
        return @{ mock = $q }
    }
    @{ ws = (Connect-Drf $Jeton); buf = (New-Object byte[] 65536); ms = (New-Object IO.MemoryStream); tache = $null }
}

# Message suivant, ou $null si rien n'arrive pendant $DelaiMs. Fermeture par DRF : exception "drf_closed|<raison>".
function Read-Drf($L, [int]$DelaiMs) {
    if ($L.ContainsKey('mock')) {
        if ($L.mock.Count) { return $L.mock.Dequeue() }
        Start-Sleep -Milliseconds $DelaiMs
        return $null
    }
    while ($true) {
        if (-not $L.tache) { $L.tache = $L.ws.ReceiveAsync((New-Object ArraySegment[byte] -ArgumentList (, $L.buf)), [Threading.CancellationToken]::None) }
        if (-not $L.tache.Wait($DelaiMs)) { return $null }
        $r = $L.tache.Result
        $L.tache = $null
        if ($r.MessageType -eq [Net.WebSockets.WebSocketMessageType]::Close) { throw ('drf_closed|' + $L.ws.CloseStatusDescription) }
        $L.ms.Write($L.buf, 0, $r.Count)
        if ($r.EndOfMessage) {
            $t = [Text.Encoding]::UTF8.GetString($L.ms.ToArray())
            $L.ms.SetLength(0)
            return $t
        }
    }
}

function Close-LecteurDrf($L) {
    if ($L -and $L.ws) { try { $L.ws.Abort(); $L.ws.Dispose() } catch { } }
}

# Message d'erreur lisible d'une exception (les taches .NET l'emballent dans AggregateException)
function Get-MessageErreur($Err) {
    $e = $Err.Exception
    while ($e.InnerException) { $e = $e.InnerException }
    $e.Message
}

# Jeton accepte si DRF ne ferme pas la connexion dans les 3 secondes
function Test-JetonDrf([string]$Jeton) {
    if ($env:GW2_DRF_MOCK) { return }
    $L = New-LecteurDrf $Jeton
    try {
        $fin = (Get-Date).AddSeconds(3)
        while ((Get-Date) -lt $fin) { [void](Read-Drf $L 500) }
    } catch {
        $m = Get-MessageErreur $_
        if ($m -like 'drf_closed|*') { throw (T 'drf_refused' $m.Substring(11)) }
        throw (T 'drf_connect_failed' $m)
    } finally { Close-LecteurDrf $L }
}

# Arret demande : fichier Donnees\ecoute.stop (interface) ou touche Entree / Q / Echap (console)
function Test-ArretEcoute {
    if (Test-Path $FEcouteStop) { return $true }
    if ($Gui) { return $false }
    try {
        while ([Console]::KeyAvailable) {
            $k = [Console]::ReadKey($true).Key
            if (@('Enter', 'Q', 'Escape') -contains [string]$k) { return $true }
        }
    } catch { }
    $false
}

# Kit declare : celui de l'interface (modifiable pendant l'ecoute), sinon -Kit
function Get-KitDeclare {
    if (Test-Path $FEcouteMethode) {
        try { $m = Read-Json $FEcouteMethode; if ($m.kit) { $script:KitDeclare = [string]$m.kit } } catch { }
    }
    $script:KitDeclare
}

# "+3 Boule d'ectoplasme, +1 Minerai de mithril"
function Format-Gains($Gains, $Infos) {
    ($Gains.Keys | Sort-Object { - $Gains[$_] } | ForEach-Object {
        $n = if ($Infos[$_]) { $Infos[$_].name } else { "ID $_" }
        "+$($Gains[$_]) $n"
    }) -join ', '
}

$CommandesInternes = @('config', 'avant', 'apres', 'sessions', 'supprimer', 'export', 'aide', 'ecoute')
$Cmd = Resolve-Alias $Commande.ToLower() 'commands' $CommandesInternes
if ($Kit) { $k = Resolve-Alias $Kit 'kits' $KitsValides; if ($k) { $Kit = $k } }
if ($Type) { $t = Resolve-Alias $Type 'item_types' $TypesValides; if ($t) { $Type = $t } }

function Assert-Methode {
    if ($KitsValides -notcontains $Kit) { throw (T 'kit_required' (($KitsValides | ForEach-Object { Get-KitNom $_ }) -join ' | ')) }
    if ($Type -and $TypesValides -notcontains $Type) { throw (T 'type_required' (($TypesValides | ForEach-Object { Get-TypeNom $_ }) -join ' | ')) }
}
# Type d'objets de la methode : vide en Classique, exotiques par defaut (anciennes sessions)
function Get-TypeMethode([string]$K, [string]$T) {
    if ($K -eq 'Classique') { '' } elseif ($T) { $T } else { 'Exotic' }
}

switch ($Cmd) {

    'config' {
        # -Drf : jeton DRF, verifie puis enregistre a part (Donnees\drf_token.txt)
        if ($Drf) {
            $Drf = $Drf.Trim()
            Test-JetonDrf $Drf
            [IO.File]::WriteAllText($FDrf, $Drf, $Utf8)
            Out-Msg (T 'drf_saved') 'ok'
            if (-not $Cle -and -not $Perso) { return }
        }
        # -Cle seule : change la cle et garde le perso ; -Perso seul : change le perso et garde la cle
        $ancien = if (Test-Path $FConfig) { Read-Json $FConfig } else { $null }
        if (-not $Cle -and $ancien) { $Cle = $ancien.cle }
        if (-not $Cle) { throw (T 'usage_config') }
        $info = Invoke-Gw2 '/v2/tokeninfo' $Cle
        $manque = @('account', 'characters', 'inventories', 'wallet') | Where-Object { $info.permissions -notcontains $_ }
        if ($manque) { throw (T 'missing_perms' ($manque -join ', ')) }
        if ($Perso) { $Perso = Resolve-Perso $Perso $Cle; Add-PersoConnu $Perso }
        elseif ($ancien) { $Perso = $ancien.perso }
        Write-Json $FConfig @{ cle = $Cle; perso = [string]$Perso }
        if ($Perso) { Out-Msg (T 'config_saved' $info.name $Perso) 'ok' } else { Out-Msg (T 'config_saved_key' $info.name) 'ok' }
    }

    'avant' {
        Assert-Methode
        $TypeSession = Get-TypeMethode $Kit $Type
        $cfg = Get-Config
        # Perso choisi pour cette session (sinon le dernier utilise), retenu pour la prochaine fois
        if ($Perso) {
            $cfg.perso = Resolve-Perso $Perso $cfg.cle
            Write-Json $FConfig @{ cle = $cfg.cle; perso = $cfg.perso }
        }
        if (-not $cfg.perso) { throw (T 'need_character') }
        Add-PersoConnu $cfg.perso
        $photo = Get-Photo $cfg
        $sacs = $photo.sacs
        $photo.PSObject.Properties.Remove('sacs')
        $photo | Add-Member kit $Kit
        $photo | Add-Member type $TypeSession
        $photo | Add-Member joueur $cfg.perso
        Write-Json $FAvant $photo
        Out-Msg (T 'before_taken' (Get-MethodeNom $Kit $TypeSession) $photo.stock.Count) 'ok'
        # Rapport : objets recyclables dans les sacs du perso, par rarete
        $parRarete = [ordered]@{}; $total = 0
        if ($sacs.Count) {
            $infos = Get-Objets $sacs.Keys
            foreach ($k in $sacs.Keys) {
                $o = $infos[$k]
                if (Test-Recyclable $o) { $parRarete[[string]$o.rarity] = [int]$parRarete[[string]$o.rarity] + $sacs[$k]; $total += $sacs[$k] }
            }
        }
        if ($total) { Out-Msg (T 'before_salvageable' $cfg.perso $total (Format-Raretes $parRarete)) 'info' }
        else { Out-Msg (T 'before_no_salvageable' $cfg.perso) 'warn' }
        if ($Kit -eq 'Classique') { Out-Msg (T 'salvage_classic') }
        else { Out-Msg (T 'salvage_kit' $Lang.rarities[$TypeSession] (Get-KitNom $Kit)) }
        Out-Msg (T 'api_delay')
    }

    'apres' {
        if (-not (Test-Path $FAvant)) { throw (T 'no_before') }
        $cfg = Get-Config
        $avant = Read-Json $FAvant
        # La photo APRES porte sur le perso de la photo AVANT
        if ($avant.joueur) { $cfg.perso = $avant.joueur }
        # -Kit / -Type : corrigent la methode choisie a la photo AVANT (gardee pour une nouvelle photo APRES)
        if (-not $avant.PSObject.Properties['type']) { $avant | Add-Member type '' }
        if ($Kit) {
            Assert-Methode
            $nouveauType = Get-TypeMethode $Kit $Type
            if ($Kit -ne $avant.kit -or $nouveauType -ne $avant.type) { $avant.kit = $Kit; $avant.type = $nouveauType; Write-Json $FAvant $avant }
        }
        $avant.type = Get-TypeMethode $avant.kit $avant.type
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
        $exotiques = 0; $gains = @(); $autresPertes = @(); $parRarete = [ordered]@{}; $recyclablesIgnores = 0
        foreach ($k in $diff.Keys) {
            $o = $infos[$k]
            $nom = if ($o) { $o.name } else { "ID $k" }
            if ($diff[$k] -lt 0) {
                $recyclable = Test-Recyclable $o
                # Classique : tout objet recyclable ; un seul kit : seulement le type (rarete) choisi
                $compte = $recyclable -and ($classique -or [string]$o.rarity -eq $avant.type)
                if ($compte) {
                    $exotiques += - $diff[$k]
                    $parRarete[[string]$o.rarity] = [int]$parRarete[[string]$o.rarity] - $diff[$k]
                }
                else {
                    $autresPertes += "$(- $diff[$k]) x $nom"
                    if ($recyclable) { $recyclablesIgnores += - $diff[$k] }
                }
            } else {
                $gains += [pscustomobject]@{ id = [int]$k; nom = $nom; quantite = $diff[$k] }
            }
        }
        $orDepense = [Math]::Round(($avant.or - $apres.or) / 10000, 4)
        $unite = $Lang._meta.gold_unit

        $detail = Format-Raretes $parRarete
        $libelle = if ($classique) { T 'label_classic' $detail } else { T 'label_single' $Lang.rarities[$avant.type] }

        Out-Msg ''
        Out-Msg (T 'summary' (Get-MethodeNom $avant.kit $avant.type) $exotiques $libelle) 'title'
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
        if ($exotiques -eq 0) {
            Out-Msg (T 'none_salvaged') 'warn'
            if (-not $classique -and $recyclablesIgnores) { Out-Msg (T 'hint_classic' $recyclablesIgnores (Get-KitNom 'Classique')) 'warn' }
            return
        }

        $rep = if ($Oui) { 'y' } else { Read-Host (T 'confirm_save') }
        if (-not $Oui -and $rep -notmatch (T 'yes_pattern')) { Out-Msg (T 'not_saved'); return }
        $sessions = @(Get-Sessions)
        $num = if ($sessions.Count) { ($sessions | Measure-Object numero -Maximum).Maximum + 1 } else { 1 }
        $sessions += [pscustomobject]@{
            numero = $num; date = $avant.date.Substring(0, 10); kit = $avant.kit; type = $avant.type; exotiques = $exotiques
            or_depense = $orDepense; drops = $gains; exportee = $false
            detail = $detail
            joueur = $(if ($avant.joueur) { $avant.joueur } else { $cfg.perso })
            notes = (@($(if ($classique) { T 'notes_classic' (Get-KitNom 'Classique') $detail }), $(if ($autresPertes) { T 'notes_other' ($autresPertes -join '; ') })) | Where-Object { $_ }) -join ' | '
        }
        Write-Json $FSessions $sessions
        Remove-Item $FAvant
        Out-Msg (T 'session_saved' $num) 'ok'
    }

    'ecoute' {
        if (-not (Test-Path $FDrf) -and -not $env:GW2_DRF_MOCK) { throw (T 'need_drf') }
        $jeton = if (Test-Path $FDrf) { ([IO.File]::ReadAllText($FDrf, $Utf8)).Trim() } else { '' }
        if (-not $Kit) { $Kit = 'Classique' }
        Assert-Methode
        $script:KitDeclare = $Kit
        if (Test-Path $FEcouteStop) { Remove-Item $FEcouteStop }
        # Attente interruptible : renvoie $true si l'arret est demande
        $attendre = { param($Sec) for ($i = 0; $i -lt $Sec * 2; $i++) { if (Test-ArretEcoute) { return $true }; Start-Sleep -Milliseconds 500 }; $false }

        $Infos = @{}                  # id -> objet de l'API (rarete, type, nom)
        $Groupes = [ordered]@{}       # "joueur|kit|type" -> totaux de la future session
        $ignores = 0
        $dernierEcart = ''
        $L = $null
        Out-Msg (T 'listen_started' (Get-KitNom $Kit)) 'title'
        if (-not $Gui) { Out-Msg (T 'listen_stop_key') }
        try {
            while ($true) {
                if (Test-ArretEcoute) { break }
                if (-not $L) {
                    try { $L = New-LecteurDrf $jeton; Out-Msg (T 'listen_connected') 'ok' }
                    catch {
                        $L = $null
                        Out-Msg (T 'listen_reconnect' (Get-MessageErreur $_)) 'warn'
                        if (& $attendre 10) { break }
                        continue
                    }
                }
                if ($L.ContainsKey('mock') -and $L.mock.Count -eq 0) { break }   # test : journal rejoue
                try { $texte = Read-Drf $L 500 }
                catch {
                    $m = Get-MessageErreur $_
                    Close-LecteurDrf $L
                    $L = $null
                    if ($m -like 'drf_closed|*valid session*') { throw (T 'drf_refused' $m.Substring(11)) }
                    Out-Msg (T 'listen_reconnect' $m) 'warn'
                    if (& $attendre 5) { break }
                    continue
                }
                if (-not $texte) { continue }

                try { $msg = ConvertFrom-Json $texte } catch { continue }
                if ($msg.kind -ne 'data' -or -not $msg.payload -or -not $msg.payload.drop) { continue }
                $d = $msg.payload.drop
                $items = ConvertTo-Hash $d.items
                $cuivre = 0
                if ($d.curr) { $cuivre = [int](ConvertTo-Hash $d.curr)['1'] }
                $detruits = @($items.Keys | Where-Object { $items[$_] -lt 0 })
                if (-not $detruits.Count) { continue }   # loot ramasse : rien de detruit

                $manquants = @($items.Keys | Where-Object { -not $Infos.ContainsKey($_) })
                if ($manquants.Count) {
                    try { $n = Get-Objets $manquants; foreach ($k in $n.Keys) { $Infos[$k] = $n[$k] } }
                    catch { Out-Msg (T 'listen_api_error' (Get-MessageErreur $_)) 'warn'; $ignores++; continue }
                }
                $gagnes = @{}
                foreach ($k in $items.Keys) { if ($items[$k] -gt 0) { $gagnes[$k] = $items[$k] } }
                $recyc = @($detruits | Where-Object { Test-Recyclable $Infos[$_] })
                $autres = @($detruits | Where-Object { -not (Test-Recyclable $Infos[$_]) })
                $nomsAutres = ($autres | ForEach-Object { if ($Infos[$_]) { $Infos[$_].name } else { "ID $_" } }) -join ', '
                if (-not $recyc.Count) {
                    # Cuivre depense : recyclage d'objets non suivis (cachets, runes...) ; sinon consommable, achat...
                    if ($cuivre -lt 0) { Out-Msg (T 'listen_not_tracked' $nomsAutres) 'warn'; $ignores++ }
                    continue
                }

                # Un recyclage donne toujours au moins un objet (materiaux, essences, cachets...) :
                # sans aucun objet obtenu, c'est une vente, une mise en vente au comptoir, une destruction...
                $queNonId = @($recyc | Where-Object { $IdsNonIdentifie -notcontains [int]$_ }).Count -eq 0
                $nomsRecyc = ($recyc | ForEach-Object { if ($Infos[$_]) { $Infos[$_].name } else { "ID $_" } }) -join ', '
                if (-not $gagnes.Count) {
                    if ($cuivre -gt 0) { continue }   # vente a un marchand : jamais un recyclage
                    Out-Msg (T 'listen_no_drop' $nomsRecyc) 'warn'
                    $ignores++
                    continue
                }
                # ... et jamais d'equipement : identification d'equipement non identifie (silencieuse),
                # changement d'equipement, Forge mystique...
                $queEquip = @($gagnes.Keys | Where-Object { $TypesEquipement -notcontains [string]$Infos[$_].type }).Count -eq 0
                if ($queEquip) {
                    if (-not ($queNonId -and -not $autres.Count)) {
                        Out-Msg (T 'listen_gear_only' $nomsRecyc) 'warn'
                        $ignores++
                    }
                    continue
                }

                $nb = 0
                $parR = [ordered]@{}
                foreach ($k in $recyc) {
                    $nb += - $items[$k]
                    $r = [string]$Infos[$k].rarity
                    $parR[$r] = [int]$parR[$r] - $items[$k]
                }
                $resume = Format-Raretes $parR
                # Autre objet detruit dans le meme message : drops impossibles a repartir
                if ($autres.Count) {
                    Out-Msg (T 'listen_mixed' $resume $nomsAutres) 'warn'
                    $ignores++
                    continue
                }

                # Kit : cout en cuivre par objet, sinon kit declare sans cout
                $declare = Get-KitDeclare
                $kitMsg = $null
                if ($cuivre -eq 0) { if ($KitsSansCout -contains $declare) { $kitMsg = $declare } }
                elseif ($cuivre -lt 0 -and ((- $cuivre) % $nb) -eq 0) { $kitMsg = $KitParCout[[int]((- $cuivre) / $nb)] }
                if (-not $kitMsg) {
                    $cout = if ($cuivre -lt 0) { [Math]::Round((- $cuivre) / $nb, 1) } else { 0 }
                    Out-Msg (T 'listen_unknown_kit' $resume $cout) 'warn'
                    $ignores++
                    continue
                }
                if ($declare -ne 'Classique' -and $declare -ne $kitMsg -and "$kitMsg|$declare" -ne $dernierEcart) {
                    Out-Msg (T 'listen_kit_mismatch' (Get-KitNom $kitMsg) (Get-KitNom $declare)) 'warn'
                    $dernierEcart = "$kitMsg|$declare"
                }

                # Une rarete : session "<type> / <kit>" ; plusieurs raretes melangees : session Classique
                $joueur = [string]$msg.payload.character
                if ($parR.Count -eq 1) { $kitG = $kitMsg; $typeG = @($parR.Keys)[0] } else { $kitG = 'Classique'; $typeG = '' }
                $cleG = "$joueur|$kitG|$typeG"
                if (-not $Groupes.Contains($cleG)) {
                    $Groupes[$cleG] = @{ joueur = $joueur; kit = $kitG; type = $typeG; nb = 0; cuivre = 0; drops = @{}
                                         parR = [ordered]@{}; kits = [ordered]@{}; date = (Get-Date).ToString('yyyy-MM-dd') }
                }
                $g = $Groupes[$cleG]
                $g.nb += $nb
                $g.cuivre += - $cuivre
                foreach ($r in $parR.Keys) { $g.parR[$r] = [int]$g.parR[$r] + $parR[$r] }
                foreach ($k in $gagnes.Keys) { $g.drops[$k] = [int]$g.drops[$k] + $gagnes[$k] }
                $g.kits[$kitMsg] = $true
                Out-Msg (T 'listen_salvage' (Get-KitNom $kitMsg) $resume (Format-Gains $gagnes $Infos))
            }
        } finally {
            Close-LecteurDrf $L
            if (Test-Path $FEcouteStop) { Remove-Item $FEcouteStop -ErrorAction SilentlyContinue }
        }

        Out-Msg ''
        if (-not $Groupes.Count) {
            Out-Msg (T 'listen_nothing') 'warn'
            if ($ignores) { Out-Msg (T 'listen_ignored' $ignores) 'warn' }
            return
        }
        $unite = $Lang._meta.gold_unit
        Out-Msg (T 'listen_summary' $Groupes.Count) 'title'
        foreach ($g in $Groupes.Values) {
            Out-Msg (T 'listen_group' (Get-MethodeNom $g.kit $g.type) $g.joueur (Format-Raretes $g.parR) (Format-Or ([Math]::Round($g.cuivre / 10000, 4))) $unite) 'title'
            $g.drops.Keys | Sort-Object { - $g.drops[$_] } | ForEach-Object {
                $n = if ($Infos[$_]) { $Infos[$_].name } else { "ID $_" }
                Out-Msg ("  +{0,-5} {1} (ID {2})" -f $g.drops[$_], $n, $_)
            }
        }
        if ($ignores) { Out-Msg (T 'listen_ignored' $ignores) 'warn' }

        $rep = if ($Oui) { 'y' } else { Read-Host (T 'listen_confirm' $Groupes.Count) }
        if (-not $Oui -and $rep -notmatch (T 'yes_pattern')) { Out-Msg (T 'listen_not_saved'); return }
        $sessions = @(Get-Sessions)
        $num = if ($sessions.Count) { ($sessions | Measure-Object numero -Maximum).Maximum + 1 } else { 1 }
        $premier = $num
        foreach ($g in $Groupes.Values) {
            $detail = Format-Raretes $g.parR
            $kitsUtilises = ($g.kits.Keys | ForEach-Object { Get-KitNom $_ }) -join ', '
            $notes = @((T 'notes_listen'))
            if ($g.kit -eq 'Classique') { $notes += T 'notes_classic' $kitsUtilises $detail }
            $drops = @($g.drops.Keys | ForEach-Object {
                $n = if ($Infos[$_]) { $Infos[$_].name } else { "ID $_" }
                [pscustomobject]@{ id = [int]$_; nom = $n; quantite = $g.drops[$_] }
            } | Sort-Object quantite -Descending)
            $sessions += [pscustomobject]@{
                numero = $num; date = $g.date; kit = $g.kit; type = $g.type; exotiques = $g.nb
                or_depense = [Math]::Round($g.cuivre / 10000, 4); drops = $drops; exportee = $false
                detail = $detail; joueur = $g.joueur; notes = ($notes -join ' | ')
            }
            $num++
        }
        Write-Json $FSessions $sessions
        if ($num - 1 -eq $premier) { Out-Msg (T 'session_saved' $premier) 'ok' }
        else { Out-Msg (T 'listen_saved' $premier ($num - 1)) 'ok' }
    }

    'sessions' {
        $s = @(Get-Sessions)
        if (-not $s.Count) { Out-Msg (T 'no_sessions'); return }
        $s | ForEach-Object { T 'session_line' $_.numero $_.date (Get-MethodeNom $_.kit $_.type) $_.exotiques @($_.drops).Count $(if ($_.exportee) { T 'status_exported' } else { T 'status_to_export' }) $_.joueur }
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
        # Colonnes dans l'ordre de l'onglet Sessions du fichier de suivi (A a H) : collage direct
        foreach ($x in $aExporter) {
            $t = Get-TypeMethode $x.kit $x.type
            $typeNom = if ($t) { Get-TypeNom $t } else { T 'type_mixed' }
            $l.Add(($x.numero, $x.date, (Get-KitNom $x.kit), $typeNom, $x.exotiques, (Format-Or $x.or_depense), $x.notes, $x.joueur) -join "`t")
        }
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
