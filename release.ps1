# Prepare une Release GitHub de SalvageTool.
#   .\release.ps1            -> compile le lanceur, cree dist\SalvageTool.zip et dist\SalvageTool.zip.sha256
#   .\release.ps1 -Publier   -> idem, puis cree la Release v<VERSION> avec gh (GitHub CLI)
#
# Avant : mettre a jour le fichier VERSION (ex. 1.2.0), commit et push.
# La mise a jour integree a l'outil telecharge le .zip et refuse de l'installer sans le .sha256.
param([switch]$Publier)
$ErrorActionPreference = 'Stop'
$Racine = $PSScriptRoot
$Version = ([IO.File]::ReadAllText((Join-Path $Racine 'VERSION'))).Trim()
if ($Version -notmatch '^\d+\.\d+(\.\d+)?$') { throw "VERSION invalide : $Version" }

# Fichiers distribues : uniquement ce qu'il faut pour utiliser SalvageTool.exe.
# Tout le reste du depot (README, SalvageTool.bat, publier/release, launcher, workflow) n'est pas livre.
#   SalvageTool.exe         lanceur (demarre SalvageTool_GUI.ps1)
#   SalvageTool_GUI.ps1     interface ; lance SalvageTool.ps1, charge _Lang et _Update
#   SalvageTool.ps1         ecoute DRF, sessions, exports
#   SalvageTool_Lang.ps1    langues
#   SalvageTool_Update.ps1  reglages et mises a jour
#   VERSION                 version installee (comparee aux Releases)
#   lang                    textes de chaque langue
$Contenu = @('SalvageTool.exe', 'SalvageTool.ps1', 'SalvageTool_GUI.ps1', 'SalvageTool_Lang.ps1',
             'SalvageTool_Update.ps1', 'VERSION', 'lang')

# 1. Lanceur
$csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
& $csc /nologo /target:winexe /out:"$(Join-Path $Racine 'SalvageTool.exe')" (Join-Path $Racine 'launcher\SalvageTool.cs')
if ($LASTEXITCODE) { throw 'Echec de compilation du lanceur.' }

# 2. Zip (chemins avec '/' pour etre lisible partout)
$dist = Join-Path $Racine 'dist'
if (-not (Test-Path $dist)) { New-Item -ItemType Directory $dist | Out-Null }
$zip = Join-Path $dist 'SalvageTool.zip'
if (Test-Path $zip) { Remove-Item $zip }
Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
$archive = [IO.Compression.ZipFile]::Open($zip, 'Create')
try {
    foreach ($e in $Contenu) {
        $p = Join-Path $Racine $e
        if (-not (Test-Path $p)) { throw "Fichier manquant : $e" }
        $fichiers = if ((Get-Item $p).PSIsContainer) { Get-ChildItem $p -Recurse -File } else { Get-Item $p }
        foreach ($f in $fichiers) {
            $nom = $f.FullName.Substring($Racine.TrimEnd('\').Length + 1).Replace('\', '/')
            [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, $f.FullName, $nom)
        }
    }
} finally { $archive.Dispose() }

# 3. Empreinte
$hash = (Get-FileHash $zip -Algorithm SHA256).Hash.ToLower()
[IO.File]::WriteAllText("$zip.sha256", "$hash  SalvageTool.zip`n")
Write-Host "v$Version : $zip"
Write-Host "SHA256  : $hash"

# 4. Publication
if ($Publier) {
    gh release create "v$Version" $zip "$zip.sha256" --title "SalvageTool v$Version" --generate-notes
    if ($LASTEXITCODE) { throw 'Echec de gh release create.' }
} else {
    Write-Host "Pour publier : .\release.ps1 -Publier   (ou joins les 2 fichiers de dist\ a une Release v$Version)"
}
