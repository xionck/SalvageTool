// Lanceur de SalvageTool : demarre SalvageTool_GUI.ps1 sans fenetre de console.
// Compile avec : csc.exe /target:winexe /out:..\SalvageTool.exe SalvageTool.cs
using System;
using System.Diagnostics;
using System.IO;
using System.Windows.Forms;

static class SalvageTool {
    [STAThread]
    static void Main() {
        string dossier = AppDomain.CurrentDomain.BaseDirectory;
        string script = Path.Combine(dossier, "SalvageTool_GUI.ps1");
        if (!File.Exists(script)) {
            MessageBox.Show("Fichier introuvable : " + script + "\nGarde SalvageTool.exe dans le meme dossier que les scripts.", "SalvageTool");
            return;
        }
        ProcessStartInfo psi = new ProcessStartInfo("powershell.exe",
            "-NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File \"" + script + "\"");
        psi.UseShellExecute = false;
        psi.CreateNoWindow = true;
        psi.WorkingDirectory = dossier;
        Process.Start(psi);
    }
}
