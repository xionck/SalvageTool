# SalvageTool - interface graphique du suivi de recyclage GW2.
# Elle lance SalvageTool.ps1 (meme dossier) en arriere-plan et affiche sa sortie.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()

$Racine    = Split-Path -Parent $MyInvocation.MyCommand.Path
$Script    = Join-Path $Racine 'SalvageTool.ps1'
$Dossier   = Join-Path $Racine 'Donnees'
# Migration : ancien nom du dossier de donnees
$Ancien    = Join-Path $Racine 'recyclage_donnees'
if ((Test-Path $Ancien) -and -not (Test-Path $Dossier)) { Rename-Item $Ancien 'Donnees' }
$FConfig   = Join-Path $Dossier 'config.json'
$FAvant    = Join-Path $Dossier 'photo_avant.json'
$FSessions = Join-Path $Dossier 'sessions.json'
$Utf8      = New-Object System.Text.UTF8Encoding($false)

if (-not ('Gw2Runner' -as [type])) {
Add-Type -TypeDefinition @'
using System;
using System.Diagnostics;
using System.Text;
using System.Collections.Concurrent;
public class Gw2Runner {
    public ConcurrentQueue<string> Lignes = new ConcurrentQueue<string>();
    public Process Proc;
    public void Start(string args) {
        Proc = new Process();
        Proc.StartInfo = new ProcessStartInfo("powershell.exe", args);
        Proc.StartInfo.UseShellExecute = false;
        Proc.StartInfo.CreateNoWindow = true;
        Proc.StartInfo.RedirectStandardOutput = true;
        Proc.StartInfo.RedirectStandardError = true;
        Proc.StartInfo.RedirectStandardInput = true;
        Proc.StartInfo.StandardOutputEncoding = Encoding.UTF8;
        Proc.StartInfo.StandardErrorEncoding = Encoding.UTF8;
        Proc.OutputDataReceived += (s, e) => { if (e.Data != null) Lignes.Enqueue(e.Data); };
        Proc.ErrorDataReceived += (s, e) => { if (e.Data != null) Lignes.Enqueue(e.Data); };
        Proc.Start();
        Proc.StandardInput.Close();
        Proc.BeginOutputReadLine();
        Proc.BeginErrorReadLine();
    }
    public bool Fini { get {
        if (Proc == null) return true;
        if (!Proc.HasExited) return false;
        Proc.WaitForExit();
        return true;
    } }
    public void Arreter() { try { if (Proc != null && !Proc.HasExited) Proc.Kill(); } catch {} }
}
'@
}

function Read-JsonFile($Chemin) {
    if (-not (Test-Path $Chemin)) { return $null }
    ConvertFrom-Json ([IO.File]::ReadAllText($Chemin, $Utf8)) | ForEach-Object { $_ }
}
function ConvertTo-PsLiteral([string]$s) { "'" + ($s -replace "'", "''") + "'" }

$Kits = [ordered]@{
    'Silver-Fed'  = 'Recycle uniquement des EXOTIQUES avec le Silver-Fed.'
    'Runecrafter' = 'Recycle uniquement des EXOTIQUES avec le Runecrafter.'
    'Copper-Fed'  = 'Recycle uniquement des EXOTIQUES avec le Copper-Fed.'
    'Classique'   = 'Session normale : exotiques et rares au Silver-Fed, verts au Runecrafter, bleus et blancs au Copper-Fed.'
}

# ---------- Fenetre ----------
$police = New-Object Drawing.Font('Segoe UI', 9.5)
$form = New-Object Windows.Forms.Form
$form.Text = 'SalvageTool - Suivi de recyclage GW2'
$form.ClientSize = New-Object Drawing.Size(860, 720)
$form.StartPosition = 'CenterScreen'
$form.Font = $police
$form.FormBorderStyle = 'FixedSingle'
$form.MaximizeBox = $false

function New-Ctrl($Type, $X, $Y, $W, $H, $Texte, $Parent) {
    $c = New-Object "Windows.Forms.$Type"
    $c.Location = New-Object Drawing.Point($X, $Y)
    $c.Size = New-Object Drawing.Size($W, $H)
    if ($null -ne $Texte) { $c.Text = $Texte }
    $Parent.Controls.Add($c)
    $c
}

# --- Configuration ---
$gConf = New-Ctrl GroupBox 12 8 836 92 '1. Configuration (une seule fois)' $form
New-Ctrl Label 14 28 70 22 'Cle API :' $gConf | Out-Null
$tCle = New-Ctrl TextBox 86 25 330 24 '' $gConf
$tCle.UseSystemPasswordChar = $true
New-Ctrl Label 430 28 50 22 'Perso :' $gConf | Out-Null
$tPerso = New-Ctrl TextBox 482 25 200 24 '' $gConf
$bConf = New-Ctrl Button 694 23 130 28 'Enregistrer' $gConf
$lConf = New-Ctrl Label 14 60 810 22 '' $gConf

# --- Session ---
$gSess = New-Ctrl GroupBox 12 106 836 150 '2. Session de recyclage' $form
New-Ctrl Label 14 30 40 22 'Kit :' $gSess | Out-Null
$cKit = New-Ctrl ComboBox 56 27 160 24 $null $gSess
$cKit.DropDownStyle = 'DropDownList'
foreach ($k in $Kits.Keys) { [void]$cKit.Items.Add($k) }
$cKit.SelectedIndex = 0
$lKit = New-Ctrl Label 228 30 596 22 '' $gSess
$lKit.ForeColor = [Drawing.Color]::DarkSlateBlue
$bAvant = New-Ctrl Button 14 62 250 40 'Photo AVANT' $gSess
$bApres = New-Ctrl Button 276 62 250 40 'Photo APRES + bilan' $gSess
$bStop  = New-Ctrl Button 538 62 140 40 'Arreter' $gSess
$bAvant.Font = $bApres.Font = New-Object Drawing.Font('Segoe UI', 10, [Drawing.FontStyle]::Bold)
$lEtat = New-Ctrl Label 14 112 810 30 '' $gSess

# --- Sessions ---
$gList = New-Ctrl GroupBox 12 262 836 230 '3. Sessions enregistrees' $form
$lv = New-Ctrl ListView 14 24 670 194 $null $gList
$lv.View = 'Details'; $lv.FullRowSelect = $true; $lv.GridLines = $true; $lv.MultiSelect = $false; $lv.HideSelection = $false
foreach ($col in @(@('N.', 36), @('Date', 82), @('Joueur', 95), @('Kit', 90), @('Objets', 52), @('Or depense', 80), @('Drops', 48), @('Export', 75), @('Notes', 105))) {
    [void]$lv.Columns.Add($col[0], $col[1])
}
$bExport = New-Ctrl Button 694 24 130 40 'Exporter' $gList
$cTout   = New-Ctrl CheckBox 696 68 130 22 'Tout reexporter' $gList
$bSuppr  = New-Ctrl Button 694 100 130 32 'Supprimer' $gList
$bDetail = New-Ctrl Button 694 138 130 32 'Voir les drops' $gList
$bDossier = New-Ctrl Button 694 186 130 32 'Ouvrir le dossier' $gList

# --- Journal ---
New-Ctrl Label 12 498 200 20 'Journal' $form | Out-Null
$log = New-Ctrl RichTextBox 12 518 836 190 $null $form
$log.ReadOnly = $true
$log.Font = New-Object Drawing.Font('Consolas', 9.5)
$log.BackColor = [Drawing.Color]::FromArgb(250, 250, 250)

function Add-Log([string]$Texte, $Couleur = [Drawing.Color]::Black, [switch]$Gras) {
    $log.SelectionStart = $log.TextLength
    $log.SelectionLength = 0
    $log.SelectionColor = $Couleur
    $log.SelectionFont = if ($Gras) { New-Object Drawing.Font('Consolas', 9.5, [Drawing.FontStyle]::Bold) } else { $log.Font }
    $log.AppendText($Texte + "`r`n")
    $log.ScrollToCaret()
}
function Get-LogColor([string]$l) {
    if ($l -match '^===') { return [Drawing.Color]::DarkCyan }
    if ($l -match '^ATTENTION|^  - |bouge encore|Aucun objet recycle') { return [Drawing.Color]::DarkOrange }
    if ($l -match 'enregistree|prise \(|Export ecrit|supprimee') { return [Drawing.Color]::Green }
    if ($l -match 'nouvel essai|verification') { return [Drawing.Color]::Gray }
    return [Drawing.Color]::Black
}

# ---------- Etat ----------
$script:Runner = $null
$script:Commande = ''
$script:Debut = $null
$script:DernierExport = $null

function Update-Etat {
    $cfg = Read-JsonFile $FConfig
    $avant = Read-JsonFile $FAvant
    $occupe = $null -ne $script:Runner

    if ($cfg) {
        $lConf.Text = "Configure pour le perso $($cfg.perso). Laisse la cle vide pour garder celle deja enregistree."
        $lConf.ForeColor = [Drawing.Color]::Green
        if (-not $tPerso.Text) { $tPerso.Text = $cfg.perso }
    } else {
        $lConf.Text = 'Colle ta cle API (permissions account, characters, inventories, wallet) et le nom exact du perso.'
        $lConf.ForeColor = [Drawing.Color]::DarkOrange
    }

    if ($occupe) {
        $s = [int]((Get-Date) - $script:Debut).TotalSeconds
        $lEtat.Text = "En cours : $($script:Commande) ({0}:{1:00}). L'API peut mettre 5 a 10 min a voir le recyclage, laisse tourner." -f [int][Math]::Floor($s / 60), ($s % 60)
        $lEtat.ForeColor = [Drawing.Color]::DarkBlue
    } elseif ($avant) {
        $lEtat.Text = "Photo AVANT prise le $($avant.date) (kit $($avant.kit)). Recycle en jeu, puis clique sur Photo APRES."
        $lEtat.ForeColor = [Drawing.Color]::DarkGreen
    } elseif ($cfg) {
        $lEtat.Text = 'Choisis le kit, clique sur Photo AVANT, puis recycle en jeu.'
        $lEtat.ForeColor = [Drawing.Color]::Black
    } else {
        $lEtat.Text = "Termine d'abord la configuration."
        $lEtat.ForeColor = [Drawing.Color]::Gray
    }

    $bConf.Enabled = -not $occupe
    $bAvant.Enabled = (-not $occupe) -and $cfg
    $bApres.Enabled = (-not $occupe) -and $avant
    $bStop.Enabled = $occupe
    $bExport.Enabled = $bSuppr.Enabled = -not $occupe
    $cKit.Enabled = -not $occupe
}

function Update-Sessions {
    $lv.BeginUpdate()
    $lv.Items.Clear()
    foreach ($s in @(Read-JsonFile $FSessions)) {
        if ($null -eq $s) { continue }
        $it = New-Object Windows.Forms.ListViewItem([string]$s.numero)
        $or = ([string]$s.or_depense).Replace('.', ',') + ' po'
        foreach ($v in @($s.date, $s.joueur, $s.kit, $s.exotiques, $or, @($s.drops).Count, $(if ($s.exportee) { 'exportee' } else { 'a exporter' }), $s.notes)) {
            [void]$it.SubItems.Add([string]$v)
        }
        if (-not $s.exportee) { $it.ForeColor = [Drawing.Color]::DarkBlue }
        $it.Tag = $s
        [void]$lv.Items.Add($it)
    }
    $lv.EndUpdate()
}

# ---------- Lancement du script ----------
function Start-Commande([string]$Libelle, [string[]]$Arguments) {
    if (-not (Test-Path $Script)) { [Windows.Forms.MessageBox]::Show("Fichier introuvable : $Script", 'GW2') | Out-Null; return }
    $cmd = '[Console]::OutputEncoding = [Text.Encoding]::UTF8; & ' + (ConvertTo-PsLiteral $Script) + ' ' + ($Arguments -join ' ') + '; exit $LASTEXITCODE'
    $script:Runner = New-Object Gw2Runner
    $script:Commande = $Libelle
    $script:Debut = Get-Date
    Add-Log ''
    Add-Log "--- $Libelle ($((Get-Date).ToString('HH:mm'))) ---" ([Drawing.Color]::Gray)
    $script:Runner.Start('-NoProfile -ExecutionPolicy Bypass -Command "' + $cmd + '"')
    Update-Etat
    $timer.Start()
}

function Complete-Commande {
    $code = $script:Runner.Proc.ExitCode
    $script:Runner = $null
    $timer.Stop()
    if ($code -ne 0) { Add-Log "Echec (code $code)." ([Drawing.Color]::Red) -Gras }
    if ($script:Commande -eq 'Export' -and $script:DernierExport -and (Test-Path $script:DernierExport)) {
        [Windows.Forms.Clipboard]::SetText([IO.File]::ReadAllText($script:DernierExport, $Utf8))
        Add-Log "Le contenu de l'export est copie dans le presse-papier." ([Drawing.Color]::Green) -Gras
    }
    if ($script:Commande -eq 'Configuration' -and $code -eq 0) { $tCle.Text = '' }
    Update-Etat
    Update-Sessions
}

$timer = New-Object Windows.Forms.Timer
$timer.Interval = 300
$timer.Add_Tick({
    if ($null -eq $script:Runner) { $timer.Stop(); return }
    $fini = $script:Runner.Fini
    $ligne = $null
    while ($script:Runner.Lignes.TryDequeue([ref]$ligne)) {
        $ligne = $ligne.TrimStart([char]0xFEFF)
        if ($ligne -match '^Export ecrit : (.+)$') { $script:DernierExport = $Matches[1].Trim() }
        if ($ligne -match '^=== Bilan') { Add-Log $ligne (Get-LogColor $ligne) -Gras } else { Add-Log $ligne (Get-LogColor $ligne) }
    }
    if ($fini) { Complete-Commande } else { Update-Etat }
})

# ---------- Actions ----------
$cKit.Add_SelectedIndexChanged({ $lKit.Text = $Kits[[string]$cKit.SelectedItem] })

$bConf.Add_Click({
    $cfg = Read-JsonFile $FConfig
    $cle = $tCle.Text.Trim()
    if (-not $cle -and $cfg) { $cle = $cfg.cle }
    $perso = $tPerso.Text.Trim()
    if (-not $cle -or -not $perso) { [Windows.Forms.MessageBox]::Show('Renseigne la cle API et le nom du perso.', 'GW2') | Out-Null; return }
    Start-Commande 'Configuration' @('config', '-Cle', (ConvertTo-PsLiteral $cle), '-Perso', (ConvertTo-PsLiteral $perso))
})

$bAvant.Add_Click({
    if (Test-Path $FAvant) {
        $r = [Windows.Forms.MessageBox]::Show("Une photo AVANT existe deja. La remplacer ?`n(Si tu as deja recycle, clique plutot sur Photo APRES.)", 'GW2', 'YesNo', 'Question')
        if ($r -ne 'Yes') { return }
    }
    Start-Commande 'Photo AVANT' @('avant', '-Kit', (ConvertTo-PsLiteral ([string]$cKit.SelectedItem)))
})

$bApres.Add_Click({ Start-Commande 'Photo APRES' @('apres', '-Oui') })

$bStop.Add_Click({
    if ($script:Runner) { $script:Runner.Arreter(); Add-Log 'Arrete. La photo AVANT est conservee, tu peux relancer Photo APRES plus tard.' ([Drawing.Color]::DarkOrange) }
})

$bExport.Add_Click({
    $script:DernierExport = $null
    $a = @('export'); if ($cTout.Checked) { $a += '-Tout' }
    Start-Commande 'Export' $a
})

$bSuppr.Add_Click({
    if ($lv.SelectedItems.Count -eq 0) { [Windows.Forms.MessageBox]::Show('Selectionne une session dans la liste.', 'GW2') | Out-Null; return }
    $n = $lv.SelectedItems[0].Tag.numero
    $r = [Windows.Forms.MessageBox]::Show("Supprimer la session $n ? C'est definitif.", 'GW2', 'YesNo', 'Warning')
    if ($r -eq 'Yes') { Start-Commande 'Suppression' @('supprimer', '-Numero', [string][int]$n) }
})

$afficherDrops = {
    if ($lv.SelectedItems.Count -eq 0) { return }
    $s = $lv.SelectedItems[0].Tag
    $t = "Session $($s.numero) - $($s.date) - $($s.joueur) - $($s.kit) - $($s.exotiques) objets - $($s.or_depense) po`n"
    if ($s.notes) { $t += "Notes : $($s.notes)`n" }
    $t += "`n"
    foreach ($d in (@($s.drops) | Sort-Object { [int]$_.quantite } -Descending)) { $t += "+$($d.quantite)  $($d.nom)`n" }
    [Windows.Forms.MessageBox]::Show($t, "Drops de la session $($s.numero)") | Out-Null
}
$bDetail.Add_Click($afficherDrops)
$lv.Add_DoubleClick($afficherDrops)

$bDossier.Add_Click({ Start-Process explorer.exe $Racine })

$form.Add_FormClosing({
    param($s, $e)
    if ($script:Runner) {
        $r = [Windows.Forms.MessageBox]::Show('Une operation est en cours. Fermer quand meme ? (la photo AVANT est conservee)', 'GW2', 'YesNo', 'Warning')
        if ($r -ne 'Yes') { $e.Cancel = $true; return }
        $script:Runner.Arreter()
    }
})

$lKit.Text = $Kits[[string]$cKit.SelectedItem]
Update-Etat
Update-Sessions
Add-Log 'Pret. Etapes : Photo AVANT -> recycle en jeu -> Photo APRES -> Exporter.' ([Drawing.Color]::Gray)
if ($env:GW2_GUI_TEST) { $form.Add_Shown({ $t = New-Object Windows.Forms.Timer; $t.Interval = [int]$env:GW2_GUI_TEST; $t.Add_Tick({
    if ($env:GW2_GUI_CAPTURE) { $b = New-Object Drawing.Bitmap($form.Width, $form.Height); $form.DrawToBitmap($b, (New-Object Drawing.Rectangle(0, 0, $form.Width, $form.Height))); $b.Save($env:GW2_GUI_CAPTURE) }
    $form.Close() }); $t.Start() }) }
[void]$form.ShowDialog()
