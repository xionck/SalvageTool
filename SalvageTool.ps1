<#
  SalvageTool - suivi de recyclage GW2 / GW2 salvage tracker.
  Ecoute en direct du recyclage via l'addon DRF (drf.rs).
  Commandes (FR / EN) :
    config   -Drf <jeton DRF>                             | config -Drf <DRF token>
    ecoute   [-Kit <kit>]                                 | listen [-Kit <kit>]
             Entree pour terminer, ou fichier Donnees\ecoute.stop (interface).
             Kit deduit du cout en cuivre ; -Kit sert aux kits sans cout :
             Silver-Fed | Runecrafter | Copper-Fed | Black-Lion | Ascended | Classique
    sessions                                              | sessions
    supprimer -Numero <n>                                 | delete -Number <n>
    export   [-Tout]                                      | export [-All]
  Option : -Langue <code> (enregistree comme derniere langue utilisee).
  Les textes sont dans lang\<code>.json (voir SalvageTool_Lang.ps1).
#>
param(
    [Parameter(Position = 0)][string]$Commande = 'aide',
    [string]$Drf,   # jeton personnel DRF (drf.rs) pour l'ecoute en direct
    [string]$Kit,
    [Alias('Number')][int]$Numero,
    [Alias('All')][switch]$Tout,
    [Alias('Yes')][switch]$Oui,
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
$FSessions = Join-Path $Dossier 'sessions.json'
$FDrf    = Join-Path $Dossier 'drf_token.txt'
$FEcouteStop    = Join-Path $Dossier 'ecoute.stop'          # cree par l'interface pour terminer l'ecoute
$FEcouteMethode = Join-Path $Dossier 'ecoute_methode.json'  # kit declare, modifiable pendant l'ecoute
$Api      = 'https://api.guildwars2.com'
$DrfUrl   = 'wss://drf.rs/ws'
# Kit declare pour l'ecoute : Classique = automatique (cout en cuivre), sinon un kit
$KitsValides = @('Silver-Fed', 'Runecrafter', 'Copper-Fed', 'Black-Lion', 'Ascended', 'Classique')
$TypesEquipement = @('Armor', 'Weapon', 'Trinket', 'Back')
$Raretes = @('Ascended', 'Exotic', 'Rare', 'Masterwork', 'Fine', 'Basic')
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

# API publique (fiches d'objets) : aucune cle necessaire
function Invoke-Gw2($Chemin) {
    $url = "$Api$Chemin"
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
        foreach ($o in (Invoke-Gw2 "/v2/items?ids=$lot&lang=$ApiLang")) { $infos[[string]$o.id] = $o }
    }
    $infos
}

# Objet qu'un kit peut recycler : equipement, equipement non identifie, debris recyclables
# (metal, cuir, tissu...). Un debris est un trophee dont la description est "Salvage Item"
# dans la langue de l'API (_meta.salvage_item_description) : les autres trophees ne comptent pas.
$IdsNonIdentifie = @(85016, 84731, 83008)   # Piece of (Common / - / Rare) Unidentified Gear
$DescDebris = @('Salvage Item', [string]$Lang._meta.salvage_item_description) | Where-Object { $_ }
# Runes et cachets sont aussi suivis, dans leurs propres sessions (type "Rune:<rarete>" / "Sigil:<rarete>").
function Test-Recyclable($o) {
    if (-not $o -or $o.flags -contains 'NoSalvage' -or $Raretes -notcontains [string]$o.rarity) { return $false }
    ($TypesEquipement -contains $o.type) -or ($IdsNonIdentifie -contains [int]$o.id) -or
        ($o.type -eq 'Trophy' -and $DescDebris -contains ([string]$o.description).Trim()) -or
        ((Get-Categorie $o) -ne '')
}
# Categorie suivie : 'Rune', 'Sigil', ou '' pour l'equipement (et debris)
function Get-Categorie($o) {
    if ($o -and $o.type -eq 'UpgradeComponent' -and @('Rune', 'Sigil') -contains [string]$o.details.type) { return [string]$o.details.type }
    ''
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

$CommandesInternes = @('config', 'sessions', 'supprimer', 'export', 'aide', 'ecoute')
$Cmd = Resolve-Alias $Commande.ToLower() 'commands' $CommandesInternes
if ($Kit) { $k = Resolve-Alias $Kit 'kits' $KitsValides; if ($k) { $Kit = $k } }

function Assert-Methode {
    if ($KitsValides -notcontains $Kit) { throw (T 'kit_required' (($KitsValides | ForEach-Object { Get-KitNom $_ }) -join ' | ')) }
}
# Type d'objets d'une session : vide en Classique, exotiques par defaut (anciennes sessions)
function Get-TypeMethode([string]$K, [string]$T) {
    if ($K -eq 'Classique') { '' } elseif ($T) { $T } else { 'Exotic' }
}

switch ($Cmd) {

    'config' {
        # -Drf : jeton DRF, verifie puis enregistre (Donnees\drf_token.txt)
        if (-not $Drf) { throw (T 'usage_config') }
        $Drf = $Drf.Trim()
        Test-JetonDrf $Drf
        [IO.File]::WriteAllText($FDrf, $Drf, $Utf8)
        Out-Msg (T 'drf_saved') 'ok'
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
        Out-Msg (T 'listen_started' $(if ($Kit -eq 'Classique') { T 'gui_kit_auto' } else { Get-KitNom $Kit })) 'title'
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
                    # Cuivre depense : recyclage d'objets non suivis ; sinon consommable, achat...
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
                # Plusieurs raretes ou categories (equipement / runes / cachets) dans un meme message :
                # les drops ne peuvent pas etre attribues de facon fiable, le message est ignore
                $cats = @($recyc | ForEach-Object { Get-Categorie $Infos[$_] } | Sort-Object -Unique)
                $cat = $cats[0]
                if ($cats.Count -gt 1 -or $parR.Count -gt 1) {
                    Out-Msg (T 'listen_mixed_rarity' $nomsRecyc) 'warn'
                    $ignores++
                    continue
                }
                if ($cat) { $resume = "$nb x $(Get-TypeNom "${cat}:$(@($parR.Keys)[0])")" }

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

                # Session "<type> / <kit>" ; runes / cachets : type "<categorie>:<rarete>" (ex. "Sigil:Rare")
                $joueur = [string]$msg.payload.character
                $kitG = $kitMsg
                $typeG = if ($cat) { "${cat}:$(@($parR.Keys)[0])" } else { @($parR.Keys)[0] }
                $cleG = "$joueur|$kitG|$typeG"
                if (-not $Groupes.Contains($cleG)) {
                    $Groupes[$cleG] = @{ joueur = $joueur; kit = $kitG; type = $typeG; nb = 0; cuivre = 0; drops = @{}
                                         parR = [ordered]@{}; date = (Get-Date).ToString('yyyy-MM-dd') }
                }
                $g = $Groupes[$cleG]
                $g.nb += $nb
                $g.cuivre += - $cuivre
                foreach ($r in $parR.Keys) { $g.parR[$r] = [int]$g.parR[$r] + $parR[$r] }
                foreach ($k in $gagnes.Keys) { $g.drops[$k] = [int]$g.drops[$k] + $gagnes[$k] }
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
            $notes = @((T 'notes_listen'))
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
        $s | ForEach-Object { T 'session_line' (Get-SessionId $_) $_.date (Get-MethodeNom $_.kit $_.type) $_.exotiques @($_.drops).Count $(if ($_.exportee) { T 'status_exported' } else { T 'status_to_export' }) $_.joueur }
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
        # Colonnes dans l'ordre de l'onglet Sessions du fichier de suivi (A a G) : collage direct. Le perso est dans le numero (n-perso)
        foreach ($x in $aExporter) {
            $t = Get-TypeMethode $x.kit $x.type
            $typeNom = if ($t) { Get-TypeNom $t } else { T 'type_mixed' }
            $l.Add(((Get-SessionId $x), $x.date, (Get-KitNom $x.kit), $typeNom, $x.exotiques, (Format-Or $x.or_depense), $x.notes) -join "`t")
        }
        $l.Add('')
        $l.Add((T 'export_header_drops'))
        foreach ($x in $aExporter) { $id = Get-SessionId $x; foreach ($d in $x.drops) { $l.Add(($id, $d.id, $d.nom, $d.quantite) -join "`t") } }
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
