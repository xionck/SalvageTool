# Sort une nouvelle version de SalvageTool.
#
#   publier.bat               -> 1.1.0 devient 1.1.1 (correctif, par defaut)
#   publier.bat -Mineure      -> 1.1.0 devient 1.2.0 (nouvelle fonctionnalite)
#   publier.bat -Majeure      -> 1.1.0 devient 2.0.0
#   publier.bat -Version 1.4.2  -> version imposee
#   -Oui         : ne demande pas de confirmation
#   -Simulation  : affiche ce qui serait fait, sans rien modifier
#
# Etapes : VERSION mis a jour et commite sur master, push de master, fusion de master
# dans release, push de release. GitHub Actions (.github/workflows/release.yml)
# construit alors le zip et publie la Release v<VERSION>.
param(
    [string]$Version,
    [switch]$Mineure,
    [switch]$Majeure,
    [switch]$Oui,
    [switch]$Simulation
)
$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot

function Invoke-Git {
    # PowerShell 5.1 transforme la sortie d'erreur de git en erreur bloquante avec 'Stop'
    $ErrorActionPreference = 'Continue'
    $sortie = @(& git @args 2>&1 | ForEach-Object { "$_" })
    if ($LASTEXITCODE) { throw "git $($args -join ' ') : $($sortie -join ' ')" }
    $sortie
}
# Commande qui modifie le depot : affichee seulement en simulation
function Invoke-Etape([string]$Libelle, [scriptblock]$Action) {
    if ($Simulation) { Write-Host "  [simulation] $Libelle" -ForegroundColor DarkGray; return }
    Write-Host "  $Libelle" -ForegroundColor Gray
    & $Action
}

try {
    # 1. Verifications
    $branche = (Invoke-Git rev-parse --abbrev-ref HEAD) | Select-Object -First 1
    if ($branche -ne 'master') { throw "Lance la publication depuis la branche master (branche actuelle : $branche)." }
    if (Invoke-Git status --porcelain --untracked-files=no) { throw 'Il reste des modifications non commitees sur master : commite-les ou annule-les avant de publier.' }
    Invoke-Git fetch --quiet --tags origin | Out-Null
    if ([int](Invoke-Git rev-list --count 'master..origin/master' | Select-Object -First 1) -gt 0) { throw 'origin/master contient des commits absents en local : fais un git pull avant de publier.' }
    if ([int](Invoke-Git rev-list --count 'master..origin/release' | Select-Object -First 1) -gt 0) { throw 'origin/release contient des commits absents de master : fusionne d''abord release dans master.' }

    # 2. Nouvelle version
    $actuelle = ([IO.File]::ReadAllText((Join-Path $PSScriptRoot 'VERSION'))).Trim()
    if ($actuelle -notmatch '^(\d+)\.(\d+)\.(\d+)$') { throw "VERSION invalide : $actuelle (format attendu : 1.2.3)" }
    $ma = [int]$Matches[1]; $mi = [int]$Matches[2]; $co = [int]$Matches[3]
    if ($Version) {
        if ($Version -notmatch '^\d+\.\d+\.\d+$') { throw "Version invalide : $Version (format attendu : 1.2.3)" }
        if ([version]$Version -le [version]$actuelle) { throw "La version $Version doit etre superieure a $actuelle." }
        $nouvelle = $Version
    } elseif ($Majeure) { $nouvelle = "$($ma + 1).0.0" }
    elseif ($Mineure) { $nouvelle = "$ma.$($mi + 1).0" }
    else { $nouvelle = "$ma.$mi.$($co + 1)" }
    if (Invoke-Git tag -l "v$nouvelle") { throw "Le tag v$nouvelle existe deja." }

    $nbCommits = [int](Invoke-Git rev-list --count 'origin/release..master' | Select-Object -First 1)
    Write-Host ''
    Write-Host "Version actuelle : $actuelle"
    Write-Host "Nouvelle version : $nouvelle" -ForegroundColor Cyan
    Write-Host "Commits ajoutes depuis la derniere version : $nbCommits"
    if ($nbCommits -eq 0) { Write-Host 'Attention : aucun changement depuis la derniere version.' -ForegroundColor DarkYellow }
    if (-not $Oui -and -not $Simulation) {
        $r = Read-Host "Publier la version $nouvelle ? (o/n)"
        if ($r -notmatch '^[oOyY]') { Write-Host 'Annule.'; exit 1 }
    }

    # 3. Publication
    Write-Host ''
    Invoke-Etape "VERSION : $actuelle -> $nouvelle, commit sur master" {
        [IO.File]::WriteAllText((Join-Path $PSScriptRoot 'VERSION'), "$nouvelle`n")
        Invoke-Git add VERSION | Out-Null
        Invoke-Git commit -q -m "Version $nouvelle" | Out-Null
    }
    Invoke-Etape 'push de master' { Invoke-Git push -q origin master | Out-Null }
    Invoke-Etape 'fusion de master dans release + push de release' {
        try {
            Invoke-Git checkout -q release | Out-Null
            Invoke-Git merge -q --ff-only origin/release | Out-Null
            Invoke-Git merge -q --ff-only master | Out-Null
            Invoke-Git push -q origin release | Out-Null
        } finally {
            try { Invoke-Git checkout -q master | Out-Null } catch {}
        }
    }

    $url = ((Invoke-Git remote get-url origin) | Select-Object -First 1) -replace '\.git$', ''
    Write-Host ''
    if ($Simulation) { Write-Host 'Simulation terminee : rien n''a ete modifie.' -ForegroundColor Green }
    else {
        Write-Host "Version $nouvelle envoyee. GitHub publie la Release dans quelques minutes." -ForegroundColor Green
        Write-Host "  Suivi    : $url/actions"
        Write-Host "  Releases : $url/releases"
    }
} catch {
    Write-Host ''
    Write-Host "Erreur : $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
