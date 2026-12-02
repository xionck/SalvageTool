# SalvageTool - reglages et mises a jour (charge par SalvageTool_GUI.ps1).
#
# Version installee : fichier VERSION (ex. 1.2.0), egal au tag de la Release GitHub (v1.2.0).
# Une Release doit contenir le zip de l'outil et son empreinte <zip>.sha256 (voir release.ps1).
# La mise a jour remplace les fichiers de l'outil mais ne touche jamais a Donnees\ ni a Exports\.
#
# Reglages : Donnees\settings.json (ex. { "check_updates": true }).

$MajRacine   = $PSScriptRoot
$MajDepot    = 'xionck/SalvageTool'
$MajProteges = @('Donnees', 'Exports', 'recyclage_donnees', '.git')
$MajUtf8     = New-Object System.Text.UTF8Encoding($false)

# ---------- Reglages ----------
$ReglagesDefaut = [ordered]@{ check_updates = $true }

function Get-Reglages([string]$DossierDonnees) {
    $r = [ordered]@{}
    foreach ($k in $ReglagesDefaut.Keys) { $r[$k] = $ReglagesDefaut[$k] }
    $f = Join-Path $DossierDonnees 'settings.json'
    if (Test-Path $f) {
        try {
            $j = ConvertFrom-Json ([IO.File]::ReadAllText($f, $MajUtf8))
            foreach ($p in $j.PSObject.Properties) { $r[$p.Name] = $p.Value }
        } catch {}
    }
    $r
}

function Save-Reglages([string]$DossierDonnees, $Reglages) {
    if (-not (Test-Path $DossierDonnees)) { New-Item -ItemType Directory $DossierDonnees | Out-Null }
    [IO.File]::WriteAllText((Join-Path $DossierDonnees 'settings.json'), ([pscustomobject]$Reglages | ConvertTo-Json), $MajUtf8)
}

# ---------- Versions ----------
function ConvertTo-Version([string]$Texte) {
    $t = ($Texte -replace '^[vV]', '').Trim()
    if ($t -notmatch '^\d+(\.\d+){0,3}$') { return $null }
    if ($t -notmatch '\.') { $t += '.0' }
    [version]$t
}

function Get-VersionLocale {
    $f = Join-Path $MajRacine 'VERSION'
    if (Test-Path $f) { ([IO.File]::ReadAllText($f, $MajUtf8)).Trim() } else { '0.0.0' }
}

function Initialize-Reseau {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
}

# Derniere Release publiee. Renvoie $null si aucune ; leve une exception si le reseau echoue.
function Get-DerniereRelease {
    Initialize-Reseau
    try {
        $r = Invoke-RestMethod "https://api.github.com/repos/$MajDepot/releases/latest" -UseBasicParsing -TimeoutSec 10 -Headers @{ 'User-Agent' = 'SalvageTool'; 'Accept' = 'application/vnd.github+json' }
    } catch {
        if ($_.Exception.Response -and [int]$_.Exception.Response.StatusCode -eq 404) { return $null }
        throw
    }
    $zip = @($r.assets | Where-Object { $_.name -like '*.zip' }) | Select-Object -First 1
    $sha = @($r.assets | Where-Object { $_.name -like '*.sha256' }) | Select-Object -First 1
    [pscustomobject]@{
        tag     = $r.tag_name
        version = ConvertTo-Version $r.tag_name
        page    = $r.html_url
        zip     = if ($zip) { $zip.browser_download_url } else { $null }
        sha_url = if ($sha) { $sha.browser_download_url } else { $null }
        digest  = if ($zip -and $zip.digest -match '^sha256:([0-9a-fA-F]{64})$') { $Matches[1] } else { $null }
    }
}

# Release plus recente que la version installee, sinon $null
function Find-MiseAJour {
    $rel = Get-DerniereRelease
    if (-not $rel -or -not $rel.version -or -not $rel.zip) { return $null }
    $loc = ConvertTo-Version (Get-VersionLocale)
    if ($loc -and $rel.version -le $loc) { return $null }
    $rel
}

# Telecharge, verifie et installe la Release. Les fichiers remplaces sont restaures en cas d'erreur.
function Install-MiseAJour($Release) {
    Initialize-Reseau
    $ProgressPreference = 'SilentlyContinue'
    $tmp = Join-Path ([IO.Path]::GetTempPath()) ('SalvageTool_maj_' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory $tmp | Out-Null
    $sauvegarde = Join-Path $tmp 'ancien'
    $copies = New-Object Collections.Generic.List[string]
    try {
        $hdr = @{ 'User-Agent' = 'SalvageTool' }
        $fZip = Join-Path $tmp 'release.zip'
        Invoke-WebRequest $Release.zip -OutFile $fZip -UseBasicParsing -TimeoutSec 60 -Headers $hdr

        # Empreinte obligatoire : fichier .sha256 de la Release, sinon celle fournie par GitHub
        $attendu = $null
        if ($Release.sha_url) {
            $txt = [Text.Encoding]::ASCII.GetString((Invoke-WebRequest $Release.sha_url -UseBasicParsing -TimeoutSec 30 -Headers $hdr).Content)
            if ($txt -match '([0-9a-fA-F]{64})') { $attendu = $Matches[1] }
        }
        if (-not $attendu) { $attendu = $Release.digest }
        if (-not $attendu) { throw 'no_hash' }
        if ((Get-FileHash $fZip -Algorithm SHA256).Hash -ne $attendu.ToUpper()) { throw 'bad_hash' }

        $fExt = Join-Path $tmp 'extrait'
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        [IO.Compression.ZipFile]::ExtractToDirectory($fZip, $fExt)
        # Le zip peut contenir les fichiers a la racine ou dans un seul sous-dossier
        $src = $fExt
        if (-not (Test-Path (Join-Path $src 'SalvageTool_GUI.ps1'))) {
            $sous = @(Get-ChildItem $fExt -Directory)
            if ($sous.Count -eq 1 -and (Test-Path (Join-Path $sous[0].FullName 'SalvageTool_GUI.ps1'))) { $src = $sous[0].FullName }
            else { throw 'bad_zip' }
        }
        Get-ChildItem $src -Recurse -File | Unblock-File

        $base = (Resolve-Path $src).Path.TrimEnd('\') + '\'
        foreach ($f in Get-ChildItem $src -Recurse -File) {
            $rel = $f.FullName.Substring($base.Length)
            if ($MajProteges -contains ($rel -split '\\')[0]) { continue }
            $dest = Join-Path $MajRacine $rel
            $dDir = Split-Path $dest -Parent
            if (-not (Test-Path $dDir)) { New-Item -ItemType Directory $dDir -Force | Out-Null }
            if (Test-Path $dest) {
                $bak = Join-Path $sauvegarde $rel
                New-Item -ItemType Directory (Split-Path $bak -Parent) -Force | Out-Null
                Copy-Item $dest $bak -Force
                # Un .exe en cours d'utilisation ne peut pas etre ecrase, mais peut etre renomme
                if ($f.Extension -eq '.exe') {
                    $old = "$dest.old"
                    if (Test-Path $old) { Remove-Item $old -Force -ErrorAction SilentlyContinue }
                    try { Copy-Item $f.FullName $dest -Force -ErrorAction Stop }
                    catch { Rename-Item $dest (Split-Path $old -Leaf) -Force; Copy-Item $f.FullName $dest -Force }
                    $copies.Add($rel); continue
                }
            }
            Copy-Item $f.FullName $dest -Force
            $copies.Add($rel)
        }
    } catch {
        # Restauration des fichiers deja remplaces
        foreach ($rel in $copies) {
            $bak = Join-Path $sauvegarde $rel
            $dest = Join-Path $MajRacine $rel
            if (Test-Path $bak) { Copy-Item $bak $dest -Force -ErrorAction SilentlyContinue }
            else { Remove-Item $dest -Force -ErrorAction SilentlyContinue }
        }
        throw
    } finally {
        Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# Restes d'une mise a jour precedente (ancien .exe renomme)
function Clear-ResteMiseAJour {
    Get-ChildItem $MajRacine -Filter '*.exe.old' -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
}
