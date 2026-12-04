# SalvageTool - interface graphique du suivi de recyclage GW2.
# Elle lance SalvageTool.ps1 (meme dossier) en arriere-plan et affiche sa sortie.
# Tous les textes viennent de lang\<code>.json (voir SalvageTool_Lang.ps1).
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
$FPersos   = Join-Path $Dossier 'persos.json'
$FDrf      = Join-Path $Dossier 'drf_token.txt'
$FEcouteStop    = Join-Path $Dossier 'ecoute.stop'
$FEcouteMethode = Join-Path $Dossier 'ecoute_methode.json'
$Utf8     = New-Object System.Text.UTF8Encoding($false)

. (Join-Path $Racine 'SalvageTool_Lang.ps1')
$Langues = @(Get-Langues)
$script:Langue = Get-LangueSauvee $Dossier
$script:Lang = Import-Langue $script:Langue

$FUpdate = Join-Path $Racine 'SalvageTool_Update.ps1'
. $FUpdate
$script:Reglages = Get-Reglages $Dossier
Clear-ResteMiseAJour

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
# Boite de message dont les boutons sont traduits (MessageBox suit la langue de Windows).
# $Boutons : 'OK' ou 'YesNo'. Renvoie 'OK', 'Yes', 'No' ou 'Cancel' (fermeture par la croix).
function Show-Msg([string]$Texte, [string]$Boutons = 'OK', [string]$Icone = 'None', [string]$Titre = 'SalvageTool') {
    $d = New-Object Windows.Forms.Form
    $d.Text = $Titre
    $d.Font = $police
    $d.FormBorderStyle = 'FixedDialog'
    $d.MinimizeBox = $d.MaximizeBox = $false
    $d.ShowInTaskbar = $false
    $d.StartPosition = if ($form.Visible) { 'CenterParent' } else { 'CenterScreen' }

    $x = 16
    $icones = @{ Question = [Drawing.SystemIcons]::Question; Warning = [Drawing.SystemIcons]::Warning
                 Error = [Drawing.SystemIcons]::Error; Information = [Drawing.SystemIcons]::Information }
    if ($icones.ContainsKey($Icone)) {
        $pic = New-Object Windows.Forms.PictureBox
        $pic.Location = New-Object Drawing.Point(16, 16)
        $pic.Size = New-Object Drawing.Size(32, 32)
        $pic.Image = $icones[$Icone].ToBitmap()
        $d.Controls.Add($pic)
        $x = 62
    }

    # Texte : largeur limitee, defilement si tres long (ex. liste des drops)
    $largeurMax = 480
    $lbl = New-Object Windows.Forms.Label
    $lbl.Font = $police
    $lbl.AutoSize = $true
    $lbl.MaximumSize = New-Object Drawing.Size($largeurMax, 0)
    $lbl.Text = $Texte
    $mesure = $lbl.GetPreferredSize((New-Object Drawing.Size($largeurMax, 0)))
    $panneau = New-Object Windows.Forms.Panel
    $panneau.Location = New-Object Drawing.Point($x, 20)
    $panneau.AutoScroll = $true
    $hauteur = [Math]::Min($mesure.Height + 2, 420)
    $largeur = [Math]::Max($mesure.Width + 2, 240)
    if ($mesure.Height + 2 -gt 420) { $largeur += [Windows.Forms.SystemInformation]::VerticalScrollBarWidth }
    $panneau.Size = New-Object Drawing.Size($largeur, $hauteur)
    $panneau.Controls.Add($lbl)
    $d.Controls.Add($panneau)

    # (affectations dans les branches : un "if" renvoyant le tableau l'aplatirait)
    if ($Boutons -eq 'YesNo') { $liste = @(@('Yes', 'gui_btn_yes'), @('No', 'gui_btn_no')) }
    else { $liste = @(, @('OK', 'gui_btn_ok')) }
    $wB = 100; $hB = 30; $ecart = 8
    $largeurTotale = [Math]::Max($x + $largeur + 16, 16 + $liste.Count * ($wB + $ecart) + 8)
    $yB = 20 + [Math]::Max($hauteur, 32) + 18
    $bx = $largeurTotale - 16 - $liste.Count * $wB - ($liste.Count - 1) * $ecart
    $btns = @()
    foreach ($b in $liste) {
        $btn = New-Object Windows.Forms.Button
        $btn.Text = T $b[1]
        $btn.Location = New-Object Drawing.Point($bx, $yB)
        $btn.Size = New-Object Drawing.Size($wB, $hB)
        $btn.DialogResult = [Windows.Forms.DialogResult]$b[0]
        $d.Controls.Add($btn)
        $btns += $btn
        $bx += $wB + $ecart
    }
    $d.AcceptButton = $btns[0]
    $d.CancelButton = $btns[-1]
    $d.ClientSize = New-Object Drawing.Size($largeurTotale, ($yB + $hB + 14))

    $r = if ($form.Visible) { $d.ShowDialog($form) } else { $d.ShowDialog() }
    $d.Dispose()
    $r.ToString()
}

# Identifiants internes (les noms affiches viennent de la langue).
# Methode : Classique (mixte) ou un seul kit sur un seul type d'objets.
$Kits = @('Silver-Fed', 'Runecrafter', 'Copper-Fed', 'Black-Lion', 'Ascended')
$Types = @('Exotic', 'Rare', 'Masterwork', 'Fine', 'Ascended')

# ---------- Fenetre ----------
$police = New-Object Drawing.Font('Segoe UI', 9.5)
$form = New-Object Windows.Forms.Form
$form.ClientSize = New-Object Drawing.Size(860, 845)
$form.StartPosition = 'CenterScreen'
$form.Font = $police
$form.FormBorderStyle = 'FixedSingle'
$form.MaximizeBox = $false

function New-Ctrl($Type, $X, $Y, $W, $H, $Parent) {
    $c = New-Object "Windows.Forms.$Type"
    $c.Location = New-Object Drawing.Point($X, $Y)
    $c.Size = New-Object Drawing.Size($W, $H)
    $Parent.Controls.Add($c)
    $c
}

# Controles dont le texte vient de la langue : controle -> cle
$Traduits = [ordered]@{}
function Add-Traduit($Ctrl, [string]$Cle) { $Traduits[$Ctrl] = $Cle; $Ctrl }

# --- Onglets ---
$tabs = New-Ctrl TabControl 6 6 848 625 $form
$pRecyclage = Add-Traduit (New-Object Windows.Forms.TabPage) 'gui_tab_salvage'
$pReglages  = Add-Traduit (New-Object Windows.Forms.TabPage) 'gui_tab_settings'
$tabs.TabPages.AddRange(@($pRecyclage, $pReglages))

# --- Session ---
$gSess = Add-Traduit (New-Ctrl GroupBox 2 4 834 200 $pRecyclage) 'gui_group_session'
$lPerso = Add-Traduit (New-Ctrl Label 14 30 72 22 $gSess) 'gui_character'
# Saisie libre ou choix parmi les persos enregistres
$cPerso = New-Ctrl ComboBox 88 27 212 24 $gSess
$cPerso.DropDownStyle = 'DropDown'
$cPerso.AutoCompleteMode = 'SuggestAppend'
$cPerso.AutoCompleteSource = 'ListItems'
$lMethodeTitre = Add-Traduit (New-Ctrl Label 318 30 80 22 $gSess) 'gui_method'
$cMethode = New-Ctrl ComboBox 400 27 200 24 $gSess
$cMethode.DropDownStyle = 'DropDownList'
$lKitTitre = Add-Traduit (New-Ctrl Label 14 61 72 22 $gSess) 'gui_kit'
$cKit = New-Ctrl ComboBox 88 58 212 24 $gSess
$cKit.DropDownStyle = 'DropDownList'
$lTypeTitre = Add-Traduit (New-Ctrl Label 318 61 80 22 $gSess) 'gui_type'
$cType = New-Ctrl ComboBox 400 58 200 24 $gSess
$cType.DropDownStyle = 'DropDownList'
$lKit = New-Ctrl Label 14 90 810 22 $gSess
$lKit.ForeColor = [Drawing.Color]::DarkSlateBlue
$bAvant = Add-Traduit (New-Ctrl Button 14 116 250 40 $gSess) 'gui_before'
$bApres = Add-Traduit (New-Ctrl Button 276 116 250 40 $gSess) 'gui_after'
$bStop  = Add-Traduit (New-Ctrl Button 538 116 140 40 $gSess) 'gui_stop'
# Ecoute en direct (DRF) : le meme bouton demarre et termine l'ecoute
$bEcoute = Add-Traduit (New-Ctrl Button 688 116 136 40 $gSess) 'gui_listen'
$bAvant.Font = $bApres.Font = New-Object Drawing.Font('Segoe UI', 10, [Drawing.FontStyle]::Bold)
$lEtat = New-Ctrl Label 14 164 810 30 $gSess

# --- Sessions ---
$gList = Add-Traduit (New-Ctrl GroupBox 2 210 834 368 $pRecyclage) 'gui_group_sessions'
$lv = New-Ctrl ListView 14 24 670 332 $gList
$lv.View = 'Details'; $lv.FullRowSelect = $true; $lv.GridLines = $true; $lv.MultiSelect = $false; $lv.HideSelection = $false
$Colonnes = @(@('gui_col_num', 36), @('gui_col_date', 82), @('gui_col_player', 80), @('gui_col_kit', 180), @('gui_col_items', 52), @('gui_col_gold', 75), @('gui_col_drops', 48), @('gui_col_export', 70), @('gui_col_notes', 40))
foreach ($col in $Colonnes) { [void]$lv.Columns.Add('', $col[1]) }
$bExport  = Add-Traduit (New-Ctrl Button 694 24 130 40 $gList) 'gui_export'
$cTout    = Add-Traduit (New-Ctrl CheckBox 696 68 130 22 $gList) 'gui_export_all'
$bSuppr   = Add-Traduit (New-Ctrl Button 694 100 130 32 $gList) 'gui_delete'
$bDetail  = Add-Traduit (New-Ctrl Button 694 138 130 32 $gList) 'gui_view_drops'
$bDossier = Add-Traduit (New-Ctrl Button 694 186 130 32 $gList) 'gui_open_folder'

# --- Parametres : cle API ---
$gConf = Add-Traduit (New-Ctrl GroupBox 2 4 834 88 $pReglages) 'gui_group_config'
Add-Traduit (New-Ctrl Label 14 30 90 22 $gConf) 'gui_api_key' | Out-Null
$tCle = New-Ctrl TextBox 106 27 440 24 $gConf
$tCle.UseSystemPasswordChar = $true
$bConf = Add-Traduit (New-Ctrl Button 558 25 130 28 $gConf) 'gui_save'
$lConf = New-Ctrl Label 14 60 810 22 $gConf

# --- Parametres : persos enregistres ---
$gPersos = Add-Traduit (New-Ctrl GroupBox 2 98 834 142 $pReglages) 'gui_group_characters'
$lbPersos = New-Ctrl ListBox 14 26 260 104 $gPersos
$lbPersos.IntegralHeight = $false
$tNouveau = New-Ctrl TextBox 288 26 250 24 $gPersos
$bAjout = Add-Traduit (New-Ctrl Button 550 24 130 28 $gPersos) 'gui_char_add'
$bRetirer = Add-Traduit (New-Ctrl Button 288 60 250 28 $gPersos) 'gui_char_remove'
$lPersosAide = Add-Traduit (New-Ctrl Label 288 96 536 36 $gPersos) 'gui_char_help'
$lPersosAide.ForeColor = [Drawing.Color]::Gray

# --- Parametres : langue ---
$gLangue = Add-Traduit (New-Ctrl GroupBox 2 246 834 62 $pReglages) 'gui_group_language'
Add-Traduit (New-Ctrl Label 14 29 120 22 $gLangue) 'gui_language' | Out-Null
$cLangue = New-Ctrl ComboBox 136 25 200 24 $gLangue
$cLangue.DropDownStyle = 'DropDownList'
foreach ($l in $Langues) { [void]$cLangue.Items.Add($l.nom) }

# --- Parametres : mises a jour ---
$gMaj = Add-Traduit (New-Ctrl GroupBox 2 314 834 168 $pReglages) 'gui_group_updates'
$lVersion = New-Ctrl Label 14 26 806 22 $gMaj
$cAutoMaj = Add-Traduit (New-Ctrl CheckBox 14 50 806 24 $gMaj) 'gui_check_on_start'
$bChercher = Add-Traduit (New-Ctrl Button 14 82 220 32 $gMaj) 'gui_check_now'
$bMaj = Add-Traduit (New-Ctrl Button 244 82 220 32 $gMaj) 'gui_update_now'
$lnkNotes = Add-Traduit (New-Ctrl LinkLabel 476 89 344 22 $gMaj) 'gui_release_notes'
$lMaj = New-Ctrl Label 14 122 806 38 $gMaj

# --- Parametres : jeton DRF (ecoute en direct) ---
$gDrf = Add-Traduit (New-Ctrl GroupBox 2 488 834 108 $pReglages) 'gui_group_drf'
Add-Traduit (New-Ctrl Label 14 30 90 22 $gDrf) 'gui_drf_token' | Out-Null
$tDrf = New-Ctrl TextBox 106 27 440 24 $gDrf
$tDrf.UseSystemPasswordChar = $true
$bDrf = Add-Traduit (New-Ctrl Button 558 25 130 28 $gDrf) 'gui_save'
$lDrf = New-Ctrl Label 14 58 810 22 $gDrf
$lDrfAide = Add-Traduit (New-Ctrl Label 14 80 810 22 $gDrf) 'gui_drf_help'
$lDrfAide.ForeColor = [Drawing.Color]::Gray

# --- Journal ---
Add-Traduit (New-Ctrl Label 12 635 200 20 $form) 'gui_log' | Out-Null
$log = New-Ctrl RichTextBox 12 657 836 176 $form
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
# Couleur selon le niveau envoye par SalvageTool.ps1 -Gui (independant de la langue)
$CouleursNiveau = @{
    title = [Drawing.Color]::DarkCyan; ok = [Drawing.Color]::Green; warn = [Drawing.Color]::DarkOrange
    info = [Drawing.Color]::Gray; err = [Drawing.Color]::Red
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
    $ecoute = $occupe -and $script:Commande -eq 'listen'
    $jetonDrf = Test-Path $FDrf

    if ($jetonDrf) {
        $lDrf.Text = T 'gui_drf_ok'
        $lDrf.ForeColor = [Drawing.Color]::Green
    } else {
        $lDrf.Text = T 'gui_drf_missing'
        $lDrf.ForeColor = [Drawing.Color]::DarkOrange
    }
    # Bouton d'ecoute : "Ecoute en direct" ou "Terminer l'ecoute"
    $Traduits[$bEcoute] = if ($ecoute) { 'gui_listen_stop' } else { 'gui_listen' }
    $bEcoute.Text = T $Traduits[$bEcoute]
    $bEcoute.Enabled = $ecoute -or ((-not $occupe) -and $jetonDrf)

    if ($cfg) {
        $lConf.Text = T 'gui_conf_ok'
        $lConf.ForeColor = [Drawing.Color]::Green
        if (-not $cPerso.Text -and $cfg.perso) { $cPerso.Text = $cfg.perso }
    } else {
        $lConf.Text = T 'gui_conf_missing'
        $lConf.ForeColor = [Drawing.Color]::DarkOrange
    }

    if ($ecoute) {
        $s = [int]((Get-Date) - $script:Debut).TotalSeconds
        $lEtat.Text = T 'gui_state_listening' ([int][Math]::Floor($s / 60)) ($s % 60)
        $lEtat.ForeColor = [Drawing.Color]::DarkBlue
    } elseif ($occupe) {
        $s = [int]((Get-Date) - $script:Debut).TotalSeconds
        $lEtat.Text = T 'gui_state_running' (T "gui_cmd_$($script:Commande)") ([int][Math]::Floor($s / 60)) ($s % 60)
        $lEtat.ForeColor = [Drawing.Color]::DarkBlue
    } elseif ($avant) {
        $lEtat.Text = T 'gui_state_before' $avant.date (Get-MethodeNom $avant.kit $avant.type)
        $lEtat.ForeColor = [Drawing.Color]::DarkGreen
    } elseif ($cfg) {
        $lEtat.Text = T 'gui_state_ready'
        $lEtat.ForeColor = [Drawing.Color]::Black
    } else {
        $lEtat.Text = T 'gui_state_noconfig'
        $lEtat.ForeColor = [Drawing.Color]::Gray
    }

    $bConf.Enabled = $bDrf.Enabled = -not $occupe
    $bAvant.Enabled = (-not $occupe) -and $cfg
    $bApres.Enabled = (-not $occupe) -and $avant
    $bStop.Enabled = $occupe
    $bExport.Enabled = $bSuppr.Enabled = -not $occupe
    $cPerso.Enabled = $cLangue.Enabled = -not $occupe
    # Pendant l'ecoute, le kit reste modifiable (kits sans cout en cuivre)
    $cMethode.Enabled = (-not $occupe) -or $ecoute
    $cKit.Enabled = $cType.Enabled = ((-not $occupe) -or $ecoute) -and $cMethode.SelectedIndex -eq 1
    $bMaj.Enabled = (-not $occupe) -and ($null -ne $script:MajDispo)
    $bChercher.Enabled = $null -eq $script:MajPs
}

# ---------- Mises a jour ----------
$script:MajDispo = $null    # Release plus recente trouvee
$script:MajPs = $null       # recherche en arriere-plan
$script:MajStatut = $null   # cle + couleur + arguments : retraduit quand la langue change

function Set-MajStatut([string]$Cle, $Couleur = [Drawing.Color]::Black) {
    $script:MajStatut = @{ cle = $Cle; couleur = $Couleur; args = @($args) }
    Update-MajUi
}

function Update-MajUi {
    $lVersion.Text = T 'gui_version_installed' (Get-VersionLocale)
    if ($script:MajStatut) {
        $a = $script:MajStatut.args
        $lMaj.Text = if ($a.Count) { T $script:MajStatut.cle @a } else { T $script:MajStatut.cle }
        $lMaj.ForeColor = $script:MajStatut.couleur
    } else { $lMaj.Text = '' }
    $lnkNotes.Visible = $null -ne $script:MajDispo
    $bMaj.Enabled = ($null -eq $script:Runner) -and ($null -ne $script:MajDispo)
    $bChercher.Enabled = $null -eq $script:MajPs
}

# Erreur de mise a jour -> @(cle de texte, argument)
function Get-MajErreur($Err) {
    $m = $Err.Exception.Message
    if ($Err.Exception.InnerException) { $m = $Err.Exception.InnerException.Message }
    if (@('no_hash', 'bad_hash', 'bad_zip') -contains $m) { @("gui_upd_err_$m", '') } else { @('gui_upd_err', $m) }
}

# Recherche sans bloquer la fenetre (le resultat est lu par $timerMaj)
function Start-RechercheMaj([bool]$AuLancement) {
    if ($script:MajPs) { return }
    $script:MajAuto = $AuLancement
    $ps = [powershell]::Create()
    [void]$ps.AddScript('param($f) . $f; Find-MiseAJour').AddArgument($FUpdate)
    $script:MajPs = $ps
    $script:MajAsync = $ps.BeginInvoke()
    Set-MajStatut 'gui_upd_checking' ([Drawing.Color]::Gray)
    $timerMaj.Start()
}

function Complete-RechercheMaj {
    $timerMaj.Stop()
    $ps = $script:MajPs
    $script:MajPs = $null
    try {
        $res = @($ps.EndInvoke($script:MajAsync))
        $script:MajDispo = if ($res.Count) { $res[0] } else { $null }
    } catch {
        $script:MajDispo = $null
        $m = if ($_.Exception.InnerException) { $_.Exception.InnerException.Message } else { $_.Exception.Message }
        Set-MajStatut 'gui_upd_check_failed' ([Drawing.Color]::DarkOrange) $m
        if (-not $script:MajAuto) { Add-Log (T 'gui_upd_check_failed' $m) ([Drawing.Color]::DarkOrange) }
        return
    } finally { $ps.Dispose() }

    if (-not $script:MajDispo) {
        Set-MajStatut 'gui_upd_uptodate' ([Drawing.Color]::Green)
        if (-not $script:MajAuto) { Add-Log (T 'gui_upd_uptodate') ([Drawing.Color]::Green) }
        return
    }
    $tag = $script:MajDispo.tag
    Set-MajStatut 'gui_upd_available' ([Drawing.Color]::DarkBlue) $tag (Get-VersionLocale)
    Add-Log (T 'gui_upd_available' $tag (Get-VersionLocale)) ([Drawing.Color]::DarkBlue) -Gras
    # L'utilisateur choisit : mettre a jour maintenant, ou plus tard depuis l'onglet Parametres
    if ((Show-Msg (T 'gui_upd_ask' $tag (Get-VersionLocale)) 'YesNo' 'Question' 'SalvageTool') -eq 'Yes') { Install-MajUi }
    else { Add-Log (T 'gui_upd_later') ([Drawing.Color]::Gray) }
}

function Install-MajUi {
    if (-not $script:MajDispo) { return }
    if ($script:Runner) { Show-Msg (T 'gui_upd_busy') | Out-Null; return }
    $form.Cursor = [Windows.Forms.Cursors]::WaitCursor
    Set-MajStatut 'gui_upd_installing' ([Drawing.Color]::DarkBlue) $script:MajDispo.tag
    Add-Log (T 'gui_upd_installing' $script:MajDispo.tag) ([Drawing.Color]::DarkBlue)
    [Windows.Forms.Application]::DoEvents()
    try {
        Install-MiseAJour $script:MajDispo
    } catch {
        $e = Get-MajErreur $_
        Set-MajStatut $e[0] ([Drawing.Color]::Red) $e[1]
        $msg = T $e[0] $e[1]
        Add-Log $msg ([Drawing.Color]::Red) -Gras
        Show-Msg $msg 'OK' 'Error' 'SalvageTool' | Out-Null
        return
    } finally { $form.Cursor = [Windows.Forms.Cursors]::Default }

    Show-Msg (T 'gui_upd_done' $script:MajDispo.tag) 'OK' 'Information' 'SalvageTool' | Out-Null
    # Relance de la nouvelle version
    $exe = Join-Path $Racine 'SalvageTool.exe'
    if (Test-Path $exe) { Start-Process $exe -WorkingDirectory $Racine }
    else { Start-Process powershell.exe -ArgumentList ('-NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + (Join-Path $Racine 'SalvageTool_GUI.ps1') + '"') -WorkingDirectory $Racine }
    $form.Close()
}

$timerMaj = New-Object Windows.Forms.Timer
$timerMaj.Interval = 250
$timerMaj.Add_Tick({ if ($script:MajPs -and $script:MajAsync.IsCompleted) { Complete-RechercheMaj } })

# ---------- Persos enregistres (Donnees\persos.json) ----------
function Get-Persos {
    if (Test-Path $FPersos) { return @(Read-JsonFile $FPersos | Where-Object { $_ } | ForEach-Object { [string]$_ }) }
    # Premiere fois : persos deja utilises (configuration et sessions)
    $l = @()
    $cfg = Read-JsonFile $FConfig
    if ($cfg -and $cfg.perso) { $l += [string]$cfg.perso }
    foreach ($s in @(Read-JsonFile $FSessions)) { if ($s -and $s.joueur) { $l += [string]$s.joueur } }
    $l = @($l | Sort-Object -Unique)
    if ($l.Count) { Save-Persos $l }
    $l
}
function Save-Persos($Liste) {
    if (-not (Test-Path $Dossier)) { New-Item -ItemType Directory $Dossier | Out-Null }
    [IO.File]::WriteAllText($FPersos, (ConvertTo-Json -InputObject @($Liste | Sort-Object -Unique)), $Utf8)
}
# Recharge la liste du champ Perso et celle de l'onglet Parametres
function Update-Persos {
    $persos = @(Get-Persos)
    $texte = $cPerso.Text
    $cPerso.BeginUpdate(); $cPerso.Items.Clear()
    foreach ($p in $persos) { [void]$cPerso.Items.Add($p) }
    $cPerso.EndUpdate(); $cPerso.Text = $texte
    $lbPersos.BeginUpdate(); $lbPersos.Items.Clear()
    foreach ($p in $persos) { [void]$lbPersos.Items.Add($p) }
    $lbPersos.EndUpdate()
    $bRetirer.Enabled = $lbPersos.Items.Count -gt 0
}

function Format-Or($Valeur) { ([string]$Valeur).Replace('.', [string]$script:Lang._meta.decimal_separator) + ' ' + $script:Lang._meta.gold_unit }

function Update-Sessions {
    $lv.BeginUpdate()
    $lv.Items.Clear()
    foreach ($s in @(Read-JsonFile $FSessions)) {
        if ($null -eq $s) { continue }
        $it = New-Object Windows.Forms.ListViewItem([string]$s.numero)
        $statut = if ($s.exportee) { T 'status_exported' } else { T 'status_to_export' }
        foreach ($v in @($s.date, $s.joueur, (Get-MethodeNom $s.kit $s.type), $s.exotiques, (Format-Or $s.or_depense), @($s.drops).Count, $statut, $s.notes)) {
            [void]$it.SubItems.Add([string]$v)
        }
        if (-not $s.exportee) { $it.ForeColor = [Drawing.Color]::DarkBlue }
        $it.Tag = $s
        [void]$lv.Items.Add($it)
    }
    $lv.EndUpdate()
}

# Remplit une liste deroulante en gardant l'element choisi
function Set-Liste($Combo, [string[]]$Libelles) {
    $sel = [Math]::Max(0, $Combo.SelectedIndex)
    $Combo.Items.Clear()
    foreach ($x in $Libelles) { [void]$Combo.Items.Add($x) }
    $Combo.SelectedIndex = $sel
}

# Methode choisie : kit interne ('Classique' en mode mixte) et type d'objets ('' en Classique)
function Get-MethodeChoisie {
    if ($cMethode.SelectedIndex -ne 1) { return @('Classique', '') }
    @($Kits[[Math]::Max(0, $cKit.SelectedIndex)], $Types[[Math]::Max(0, $cType.SelectedIndex)])
}
# Arguments -Kit / -Type pour SalvageTool.ps1
function Get-ArgsMethode {
    $m = Get-MethodeChoisie
    if ($m[0] -eq 'Classique') { return @('-Kit', 'Classique') }
    @('-Kit', (ConvertTo-PsLiteral $m[0]), '-Type', (ConvertTo-PsLiteral $m[1]))
}
# Description de la methode + kit / type actifs seulement pour un seul kit
function Update-Methode {
    $m = Get-MethodeChoisie
    if ($m[0] -eq 'Classique') { $lKit.Text = $script:Lang.kit_desc['Classique'] }
    else { $lKit.Text = $script:Lang.kit_desc['single'] -f $script:Lang.rarities[$m[1]], (Get-KitNom $m[0]) }
    $libre = ($null -eq $script:Runner) -or $script:Commande -eq 'listen'
    $cKit.Enabled = $cType.Enabled = $libre -and $cMethode.SelectedIndex -eq 1
}

# ---------- Ecoute en direct (DRF) ----------
# Kit declare, lu par le backend a chaque recyclage (utile pour les kits sans cout en cuivre)
function Save-MethodeEcoute {
    $m = Get-MethodeChoisie
    [IO.File]::WriteAllText($FEcouteMethode, (ConvertTo-Json @{ kit = $m[0]; type = $m[1] }), $Utf8)
}
function Start-Ecoute {
    if (-not (Test-Path $FDrf)) { Show-Msg (T 'gui_need_drf') | Out-Null; $tabs.SelectedIndex = 1; return }
    if (Test-Path $FEcouteStop) { Remove-Item $FEcouteStop }
    Save-MethodeEcoute
    Start-Commande 'listen' (@('ecoute') + (Get-ArgsMethode) + @('-Oui'))
}
# Arret propre : le backend voit le fichier, termine et enregistre les sessions
function Stop-Ecoute {
    if (-not (Test-Path $FEcouteStop)) {
        [IO.File]::WriteAllText($FEcouteStop, '', $Utf8)
        Add-Log (T 'gui_listen_stopping') ([Drawing.Color]::DarkOrange)
    }
}
# Selectionne une methode (photo AVANT en attente)
function Select-Methode([string]$Kit, [string]$Type) {
    if ($Kit -eq 'Classique') { $cMethode.SelectedIndex = 0; return }
    if ($Kits -notcontains $Kit) { return }
    $cMethode.SelectedIndex = 1
    $cKit.SelectedIndex = [array]::IndexOf($Kits, $Kit)
    if (-not $Type) { $Type = 'Exotic' }
    if ($Types -contains $Type) { $cType.SelectedIndex = [array]::IndexOf($Types, $Type) }
}

# Applique la langue courante a toute la fenetre
function Set-Textes {
    $form.Text = T 'gui_title'
    foreach ($c in $Traduits.Keys) { $c.Text = T $Traduits[$c] }
    for ($i = 0; $i -lt $Colonnes.Count; $i++) { $lv.Columns[$i].Text = T $Colonnes[$i][0] }
    Set-Liste $cMethode @((T 'gui_method_classic'), (T 'gui_method_single'))
    Set-Liste $cKit @($Kits | ForEach-Object { Get-KitNom $_ })
    Set-Liste $cType @($Types | ForEach-Object { Get-TypeNom $_ })
    Update-Methode
    Update-Etat
    Update-Sessions
    Update-MajUi
}

# ---------- Lancement du script ----------
function Start-Commande([string]$Id, [string[]]$Arguments) {
    if (-not (Test-Path $Script)) { Show-Msg (T 'gui_file_missing' $Script) | Out-Null; return }
    $Arguments += @('-Gui', '-Langue', (ConvertTo-PsLiteral $script:Langue))
    $cmd = '[Console]::OutputEncoding = [Text.Encoding]::UTF8; & ' + (ConvertTo-PsLiteral $Script) + ' ' + ($Arguments -join ' ') + '; exit $LASTEXITCODE'
    $script:Runner = New-Object Gw2Runner
    $script:Commande = $Id
    $script:Debut = Get-Date
    Add-Log ''
    Add-Log "--- $(T "gui_cmd_$Id") ($((Get-Date).ToString('HH:mm'))) ---" ([Drawing.Color]::Gray)
    $script:Runner.Start('-NoProfile -ExecutionPolicy Bypass -Command "' + $cmd + '"')
    Update-Etat
    $timer.Start()
}

function Complete-Commande {
    $code = $script:Runner.Proc.ExitCode
    $script:Runner = $null
    $timer.Stop()
    if ($code -ne 0) { Add-Log (T 'gui_failed' $code) ([Drawing.Color]::Red) -Gras }
    if ($script:Commande -eq 'export' -and $script:DernierExport -and (Test-Path $script:DernierExport)) {
        [Windows.Forms.Clipboard]::SetText([IO.File]::ReadAllText($script:DernierExport, $Utf8))
        Add-Log (T 'gui_clipboard') ([Drawing.Color]::Green) -Gras
    }
    if ($script:Commande -eq 'config' -and $code -eq 0) { $tCle.Text = '' }
    if ($script:Commande -eq 'drf' -and $code -eq 0) { $tDrf.Text = '' }
    if ($script:Commande -eq 'listen') {
        foreach ($f in @($FEcouteStop, $FEcouteMethode)) { if (Test-Path $f) { Remove-Item $f -ErrorAction SilentlyContinue } }
    }
    # Le backend corrige le nom du perso et l'ajoute aux persos enregistres
    if ($script:Commande -eq 'before' -and $code -eq 0) {
        $cfg = Read-JsonFile $FConfig
        if ($cfg -and $cfg.perso) { $cPerso.Text = $cfg.perso }
    }
    Update-Persos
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
        $niveau = ''
        if ($ligne -match '^\[\[(\w*)\]\](.*)$') { $niveau = $Matches[1]; $ligne = $Matches[2] }
        if ($niveau -eq 'export') { $script:DernierExport = $ligne.Trim(); continue }
        $couleur = if ($CouleursNiveau.ContainsKey($niveau)) { $CouleursNiveau[$niveau] } else { [Drawing.Color]::Black }
        if ($niveau -eq 'title') { Add-Log $ligne $couleur -Gras } else { Add-Log $ligne $couleur }
    }
    if ($fini) { Complete-Commande } else { Update-Etat }
})

# ---------- Actions ----------
foreach ($c in @($cMethode, $cKit, $cType)) { $c.Add_SelectedIndexChanged({
    Update-Methode
    # Changement de kit pendant l'ecoute : pris en compte des le prochain recyclage
    if ($script:Runner -and $script:Commande -eq 'listen') {
        Save-MethodeEcoute
        $m = Get-MethodeChoisie
        Add-Log (T 'gui_listen_kit' (Get-MethodeNom $m[0] $m[1])) ([Drawing.Color]::DarkBlue)
    }
}) }

$cLangue.Add_SelectedIndexChanged({
    $code = $Langues[$cLangue.SelectedIndex].code
    if ($code -eq $script:Langue) { return }
    $script:Langue = $code
    $script:Lang = Import-Langue $code
    Save-Langue $Dossier $code
    Set-Textes
})

$bConf.Add_Click({
    $cfg = Read-JsonFile $FConfig
    $cle = $tCle.Text.Trim()
    if (-not $cle -and $cfg) { $cle = $cfg.cle }
    if (-not $cle) { Show-Msg (T 'gui_fill_key') | Out-Null; return }
    Start-Commande 'config' @('config', '-Cle', (ConvertTo-PsLiteral $cle))
})

$bAvant.Add_Click({
    $perso = $cPerso.Text.Trim()
    if (-not $perso) { Show-Msg (T 'gui_fill_character') | Out-Null; [void]$cPerso.Focus(); return }
    if (Test-Path $FAvant) {
        if ((Show-Msg (T 'gui_replace_before') 'YesNo' 'Question') -ne 'Yes') { return }
    }
    Start-Commande 'before' (@('avant') + (Get-ArgsMethode) + @('-Perso', (ConvertTo-PsLiteral $perso)))
})

# Persos enregistres : ajout / suppression (les sessions ne sont pas touchees)
$ajouterPerso = {
    $nom = $tNouveau.Text.Trim()
    if (-not $nom) { return }
    $persos = @(Get-Persos)
    if (-not ($persos | Where-Object { $_ -eq $nom })) { Save-Persos (@($persos) + $nom) }
    $tNouveau.Text = ''
    Update-Persos
    $lbPersos.SelectedItem = $nom
}
$bAjout.Add_Click($ajouterPerso)
$tNouveau.Add_KeyDown({ param($s, $e) if ($e.KeyCode -eq 'Return') { $e.SuppressKeyPress = $true; & $ajouterPerso } })
$retirerPerso = {
    $nom = [string]$lbPersos.SelectedItem
    if (-not $nom) { Show-Msg (T 'gui_char_select') | Out-Null; return }
    Save-Persos @(Get-Persos | Where-Object { $_ -ne $nom })
    $i = $lbPersos.SelectedIndex
    Update-Persos
    if ($lbPersos.Items.Count) { $lbPersos.SelectedIndex = [Math]::Min($i, $lbPersos.Items.Count - 1) }
}
$bRetirer.Add_Click($retirerPerso)
$lbPersos.Add_KeyDown({ param($s, $e) if ($e.KeyCode -eq 'Delete') { & $retirerPerso } })

# Methode actuellement choisie : corrige une mauvaise methode choisie a la photo AVANT
$bApres.Add_Click({ Start-Commande 'after' (@('apres') + (Get-ArgsMethode) + @('-Oui')) })

$bStop.Add_Click({
    if (-not $script:Runner) { return }
    if ($script:Commande -eq 'listen') { Stop-Ecoute; return }
    $script:Runner.Arreter(); Add-Log (T 'gui_stopped') ([Drawing.Color]::DarkOrange)
})

$bEcoute.Add_Click({
    if ($script:Runner -and $script:Commande -eq 'listen') { Stop-Ecoute } elseif (-not $script:Runner) { Start-Ecoute }
})

$bDrf.Add_Click({
    $jeton = $tDrf.Text.Trim()
    if (-not $jeton) { Show-Msg (T 'gui_fill_drf') | Out-Null; return }
    Start-Commande 'drf' @('config', '-Drf', (ConvertTo-PsLiteral $jeton))
})

$bExport.Add_Click({
    $script:DernierExport = $null
    $a = @('export'); if ($cTout.Checked) { $a += '-Tout' }
    Start-Commande 'export' $a
})

$bSuppr.Add_Click({
    if ($lv.SelectedItems.Count -eq 0) { Show-Msg (T 'gui_select_session') | Out-Null; return }
    $n = $lv.SelectedItems[0].Tag.numero
    if ((Show-Msg (T 'gui_confirm_delete' $n) 'YesNo' 'Warning') -eq 'Yes') { Start-Commande 'delete' @('supprimer', '-Numero', [string][int]$n) }
})

$afficherDrops = {
    if ($lv.SelectedItems.Count -eq 0) { return }
    $s = $lv.SelectedItems[0].Tag
    $or = ([string]$s.or_depense).Replace('.', [string]$script:Lang._meta.decimal_separator)
    $t = (T 'gui_drops_header' $s.numero $s.date $s.joueur (Get-MethodeNom $s.kit $s.type) $s.exotiques $or $script:Lang._meta.gold_unit) + "`n"
    if ($s.notes) { $t += (T 'gui_drops_notes' $s.notes) + "`n" }
    $t += "`n"
    foreach ($d in (@($s.drops) | Sort-Object { [int]$_.quantite } -Descending)) { $t += "+$($d.quantite)  $($d.nom)`n" }
    Show-Msg $t 'OK' 'None' (T 'gui_drops_title' $s.numero) | Out-Null
}
$bDetail.Add_Click($afficherDrops)
$lv.Add_DoubleClick($afficherDrops)

$bDossier.Add_Click({ Start-Process explorer.exe $Racine })

$cAutoMaj.Checked = [bool]$script:Reglages.check_updates
$cAutoMaj.Add_CheckedChanged({
    $script:Reglages.check_updates = $cAutoMaj.Checked
    Save-Reglages $Dossier $script:Reglages
})
$bChercher.Add_Click({ Start-RechercheMaj $false })
$bMaj.Add_Click({
    if ((Show-Msg (T 'gui_upd_ask' $script:MajDispo.tag (Get-VersionLocale)) 'YesNo' 'Question' 'SalvageTool') -eq 'Yes') { Install-MajUi }
})
$lnkNotes.Add_LinkClicked({ if ($script:MajDispo) { Start-Process $script:MajDispo.page } })

$form.Add_FormClosing({
    param($s, $e)
    if ($script:Runner -and $script:Commande -eq 'listen') {
        # Ecoute : arret propre pour enregistrer les sessions avant de fermer
        if ((Show-Msg (T 'gui_close_listening') 'YesNo' 'Warning') -ne 'Yes') { $e.Cancel = $true; return }
        Stop-Ecoute
        $form.Cursor = [Windows.Forms.Cursors]::WaitCursor
        $fin = (Get-Date).AddSeconds(15)
        while (-not $script:Runner.Fini -and (Get-Date) -lt $fin) { Start-Sleep -Milliseconds 200 }
        $script:Runner.Arreter()
        foreach ($f in @($FEcouteStop, $FEcouteMethode)) { if (Test-Path $f) { Remove-Item $f -ErrorAction SilentlyContinue } }
    } elseif ($script:Runner) {
        if ((Show-Msg (T 'gui_close_running') 'YesNo' 'Warning') -ne 'Yes') { $e.Cancel = $true; return }
        $script:Runner.Arreter()
    }
})

# Demarrage dans la derniere langue utilisee
$i = 0; foreach ($l in $Langues) { if ($l.code -eq $script:Langue) { $cLangue.SelectedIndex = $i }; $i++ }
Update-Persos
Set-Textes
# Photo AVANT en attente : on reprend sa methode (la photo APRES envoie la methode selectionnee)
$enAttente = Read-JsonFile $FAvant
if ($enAttente) { Select-Methode ([string]$enAttente.kit) ([string]$enAttente.type) }
Add-Log (T 'gui_ready') ([Drawing.Color]::Gray)
# Recherche de mise a jour au lancement, si l'utilisateur ne l'a pas desactivee
if ($script:Reglages.check_updates) { $form.Add_Shown({ Start-RechercheMaj $true }) }
if ($env:GW2_GUI_TAB) { $tabs.SelectedIndex = [int]$env:GW2_GUI_TAB }
if ($env:GW2_GUI_TEST) { $form.Add_Shown({ $t = New-Object Windows.Forms.Timer; $t.Interval = [int]$env:GW2_GUI_TEST; $t.Add_Tick({
    if ($env:GW2_GUI_CAPTURE) { $b = New-Object Drawing.Bitmap($form.Width, $form.Height); $form.DrawToBitmap($b, (New-Object Drawing.Rectangle(0, 0, $form.Width, $form.Height))); $b.Save($env:GW2_GUI_CAPTURE) }
    $form.Close() }); $t.Start() }) }
[void]$form.ShowDialog()
