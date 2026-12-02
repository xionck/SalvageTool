// Lanceur de SalvageTool : demarre SalvageTool_GUI.ps1 sans fenetre de console.
// Compile avec : csc.exe /target:winexe /out:..\SalvageTool.exe SalvageTool.cs
using System;
using System.Diagnostics;
using System.IO;
using System.Text;
using System.Text.RegularExpressions;
using System.Windows.Forms;

static class SalvageTool {
    // Message "launcher_missing" de la derniere langue utilisee (Donnees\langue.txt -> lang\<code>.json)
    static string Message(string dossier, string script) {
        string texte = null;
        try {
            string code = "en";
            string fLangue = Path.Combine(dossier, "Donnees", "langue.txt");
            if (File.Exists(fLangue)) code = File.ReadAllText(fLangue, Encoding.UTF8).Trim();
            foreach (string c in new string[] { code, "en" }) {
                string fJson = Path.Combine(dossier, "lang", c + ".json");
                if (!File.Exists(fJson)) continue;
                Match m = Regex.Match(File.ReadAllText(fJson, Encoding.UTF8), "\"launcher_missing\"\\s*:\\s*\"((?:[^\"\\\\]|\\\\.)*)\"");
                if (m.Success) { texte = Regex.Unescape(m.Groups[1].Value); break; }
            }
        } catch {}
        if (texte == null) texte = "File not found: {0}";
        return string.Format(texte, script);
    }

    [STAThread]
    static void Main() {
        string dossier = AppDomain.CurrentDomain.BaseDirectory;
        string script = Path.Combine(dossier, "SalvageTool_GUI.ps1");
        if (!File.Exists(script)) {
            MessageBox.Show(Message(dossier, script), "SalvageTool");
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
