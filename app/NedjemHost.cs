using System;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Net;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading.Tasks;
using System.Windows.Forms;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.WinForms;

namespace NedjemHost
{
    public class MainForm : Form
    {
        [DllImport("dwmapi.dll")]
        private static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int attrValue, int attrSize);

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern bool SetDllDirectory(string lpPathName);

        [DllImport("user32.dll")]
        private static extern bool SetProcessDPIAware();

        private readonly string _rootDir;
        private readonly string _appDir;
        private readonly string _tmpDir;
        private readonly WebView2 _webView;
        private readonly Timer _pollTimer;
        private bool _navigated = false;
        private bool _pollBusy = false;
        private string _lastStatusKey = "";

        public MainForm()
        {
            _rootDir = AppDomain.CurrentDomain.BaseDirectory.TrimEnd('\\');
            _appDir = Path.Combine(_rootDir, "app");
            _tmpDir = Path.Combine(_rootDir, "tmp");
            Directory.CreateDirectory(_tmpDir);

            this.Text = "Nedjem";
            this.BackColor = Color.FromArgb(20, 20, 19);
            this.Width = 1240;
            this.Height = 800;
            this.MinimumSize = new Size(760, 520);
            this.StartPosition = FormStartPosition.CenterScreen;
            try
            {
                this.Icon = Icon.ExtractAssociatedIcon(Application.ExecutablePath);
            }
            catch { }

            int useDark = 1;
            try
            {
                DwmSetWindowAttribute(this.Handle, 20, ref useDark, 4);
            }
            catch { }

            _webView = new WebView2();
            _webView.Dock = DockStyle.Fill;
            _webView.DefaultBackgroundColor = Color.FromArgb(20, 20, 19);
            this.Controls.Add(_webView);

            _pollTimer = new Timer();
            _pollTimer.Interval = 500;
            _pollTimer.Tick += OnPollTick;

            this.Load += OnFormLoad;
            this.FormClosing += OnFormClosing;
        }

        private async void OnFormLoad(object sender, EventArgs e)
        {
            StartBackgroundEngine();
            try
            {
                string wvData = Path.Combine(_tmpDir, "webview2-data");
                Directory.CreateDirectory(wvData);
                CoreWebView2Environment env = await CoreWebView2Environment.CreateAsync(null, wvData);
                await _webView.EnsureCoreWebView2Async(env);

                _webView.CoreWebView2.Settings.IsStatusBarEnabled = false;
                _webView.CoreWebView2.Settings.AreDefaultContextMenusEnabled = true;
                _webView.CoreWebView2.Settings.AreBrowserAcceleratorKeysEnabled = true;
                _webView.CoreWebView2.Settings.IsZoomControlEnabled = true;
                _webView.CoreWebView2.Settings.AreDevToolsEnabled = true;

                _webView.NavigateToString(BuildSplashHtml());
                _pollTimer.Start();
            }
            catch (Exception ex)
            {
                MessageBox.Show(
                    "Unable to initialize Nedjem WebView2 runtime.\n\n" + ex.Message,
                    "Nedjem",
                    MessageBoxButtons.OK,
                    MessageBoxIcon.Error
                );
                this.Close();
            }
        }

        private void StartBackgroundEngine()
        {
            string silentPs1 = Path.Combine(_appDir, "Start_Nedjem_Silent.ps1");
            if (!File.Exists(silentPs1)) return;

            ProcessStartInfo psi = new ProcessStartInfo();
            psi.FileName = "powershell.exe";
            psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File \"" + silentPs1 + "\" -Headless -AutoInstall";
            psi.WorkingDirectory = _rootDir;
            psi.UseShellExecute = false;
            psi.CreateNoWindow = true;
            psi.WindowStyle = ProcessWindowStyle.Hidden;
            try
            {
                Process.Start(psi);
            }
            catch { }
        }

        private async void OnPollTick(object sender, EventArgs e)
        {
            if (_navigated || _pollBusy) return;
            _pollBusy = true;
            try
            {
                await UpdateSplashFromStatusAsync();
                bool ready = await Task.Run(() => IsBackendReady());
                if (ready && !_navigated && _webView.CoreWebView2 != null)
                {
                    _navigated = true;
                    _pollTimer.Stop();
                    _webView.CoreWebView2.Navigate("http://127.0.0.1:5050/");
                }
            }
            catch { }
            finally
            {
                _pollBusy = false;
            }
        }

        private async Task UpdateSplashFromStatusAsync()
        {
            if (_webView.CoreWebView2 == null) return;
            string statusFile = Path.Combine(_tmpDir, "setup_status.json");
            if (!File.Exists(statusFile)) return;
            try
            {
                string json = File.ReadAllText(statusFile, Encoding.UTF8);
                if (json == _lastStatusKey) return;
                _lastStatusKey = json;

                string stage = ExtractJsonString(json, "stage");
                string detail = ExtractJsonString(json, "detail");
                int pct = ExtractJsonInt(json, "percent", 12);
                if (pct < 2) pct = 2;
                if (pct > 100) pct = 100;

                string js = "window.__setProgress && window.__setProgress(" + pct + ", " +
                    JsString(stage) + ", " + JsString(detail) + ");";
                await _webView.CoreWebView2.ExecuteScriptAsync(js);
            }
            catch { }
        }

        private static string ExtractJsonString(string json, string key)
        {
            Match m = Regex.Match(json, "\"" + Regex.Escape(key) + "\"\\s*:\\s*\"((?:\\\\.|[^\"\\\\])*)\"");
            if (!m.Success) return "";
            return m.Groups[1].Value.Replace("\\\"", "\"").Replace("\\\\", "\\");
        }

        private static int ExtractJsonInt(string json, string key, int fallback)
        {
            Match m = Regex.Match(json, "\"" + Regex.Escape(key) + "\"\\s*:\\s*(\\d+)");
            if (!m.Success) return fallback;
            int val;
            return int.TryParse(m.Groups[1].Value, out val) ? val : fallback;
        }

        private static string JsString(string s)
        {
            if (s == null) return "\"\"";
            return "\"" + s.Replace("\\", "\\\\").Replace("\"", "\\\"").Replace("\r", "").Replace("\n", " ") + "\"";
        }

        private static bool IsBackendReady()
        {
            try
            {
                HttpWebRequest req = (HttpWebRequest)WebRequest.Create("http://127.0.0.1:5050/api/health");
                req.Method = "GET";
                req.Proxy = null;
                req.Timeout = 1500;
                req.ReadWriteTimeout = 1500;
                using (HttpWebResponse resp = (HttpWebResponse)req.GetResponse())
                {
                    if (resp.StatusCode != HttpStatusCode.OK) return false;
                    using (StreamReader sr = new StreamReader(resp.GetResponseStream(), Encoding.UTF8))
                    {
                        string body = sr.ReadToEnd();
                        return Regex.IsMatch(body, "\"ok\"\\s*:\\s*true") &&
                               Regex.IsMatch(body, "\"koboldUp\"\\s*:\\s*true");
                    }
                }
            }
            catch
            {
                return false;
            }
        }

        private void OnFormClosing(object sender, FormClosingEventArgs e)
        {
            _pollTimer.Stop();
            string stopBat = Path.Combine(_appDir, "Stop_Nedjem.bat");
            if (File.Exists(stopBat))
            {
                try
                {
                    ProcessStartInfo psi = new ProcessStartInfo();
                    psi.FileName = "cmd.exe";
                    psi.Arguments = "/c \"" + stopBat + "\"";
                    psi.WorkingDirectory = _rootDir;
                    psi.UseShellExecute = false;
                    psi.CreateNoWindow = true;
                    psi.WindowStyle = ProcessWindowStyle.Hidden;
                    Process.Start(psi);
                }
                catch { }
            }
        }

        private static string BuildSplashHtml()
        {
            return "<!DOCTYPE html><html><head><meta charset='utf-8'>" +
                "<style>" +
                "*{box-sizing:border-box;margin:0;padding:0;}" +
                "body{background:#141413;color:#f2efe9;font-family:'Segoe UI',system-ui,sans-serif;height:100vh;display:flex;align-items:center;justify-content:center;}" +
                ".box{width:420px;max-width:90vw;text-align:center;}" +
                "h1{font-size:28px;font-weight:700;letter-spacing:-0.01em;margin-bottom:8px;}" +
                ".stage{color:#a6a29a;font-size:14px;margin-bottom:18px;min-height:20px;}" +
                ".track{width:100%;height:6px;background:#23221f;border-radius:999px;overflow:hidden;margin-bottom:10px;}" +
                ".fill{width:12%;height:100%;background:#d97757;border-radius:999px;transition:width 220ms ease-out;}" +
                ".detail{color:#a6a29a;font-size:12.5px;min-height:18px;}" +
                "</style></head><body>" +
                "<div class='box'>" +
                "<h1>Nedjem</h1>" +
                "<div class='stage' id='stage'>Starting offline engine and MCP servers...</div>" +
                "<div class='track'><div class='fill' id='fill'></div></div>" +
                "<div class='detail' id='detail'>Preparing local workspace on drive D:\\</div>" +
                "</div>" +
                "<script>" +
                "window.__setProgress=function(p,s,d){" +
                "document.getElementById('fill').style.width=p+'%';" +
                "if(s)document.getElementById('stage').textContent=s;" +
                "if(d!==undefined&&d!==null)document.getElementById('detail').textContent=d;" +
                "};" +
                "</script></body></html>";
        }

        [STAThread]
        public static void Main()
        {
            SetProcessDPIAware();
            string baseDir = AppDomain.CurrentDomain.BaseDirectory.TrimEnd('\\');
            string appDir = Path.Combine(baseDir, "app");
            if (Directory.Exists(appDir)) SetDllDirectory(appDir);

            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            Application.Run(new MainForm());
        }
    }
}
