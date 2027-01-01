// NascimentoDev Hardware Monitor — janela (WPF), em C#
using System;
using System.Collections.Generic;
using System.Collections.ObjectModel;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.NetworkInformation;
using System.Reflection;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Web.Script.Serialization;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Markup;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Shapes;
using System.Windows.Threading;
using Microsoft.Win32;
using Path = System.Windows.Shapes.Path;

[assembly: AssemblyTitle("NascimentoDev Hardware Monitor")]
[assembly: AssemblyProduct("NascimentoDev Hardware Monitor")]
[assembly: AssemblyCompany("NascimentoDev")]
[assembly: AssemblyDescription("NascimentoDev Hardware Monitor")]
[assembly: AssemblyCopyright("MIT · NascimentoDev")]
[assembly: AssemblyVersion("2.3.0.0")]
[assembly: AssemblyFileVersion("2.3.0.0")]

namespace ND
{
    public class Item { public string Chave { get; set; } public string Nome { get; set; } public string CpuTxt { get; set; } public string RamTxt { get; set; } }

    class Lista { public ListView LV; public ObservableCollection<Item> Coll; public string Col; public bool Desc = true; }
    class Gauge { public Border Bd; public Path Arc; public TextBlock Val, Lab; }
    class Fase { public volatile string Nome = ""; public volatile int Pct; public volatile string Mb = "", Erro = ""; }
    class Release { public string Tag, Body; public List<Dictionary<string, object>> Assets = new List<Dictionary<string, object>>(); }

    public class Programa
    {
        public const string VERSAO = "2.3";
        const string REPO = "adriannascimentodev/hardware-monitor";
        const string SITE = "https://adriannascimentodev.github.io/";
        const string PAG = "https://adriannascimentodev.github.io/hardware-monitor/";
        const string CIANO = "#38f5c8", AMAR = "#f5c038", VERM = "#ff5a4e", TEXTO = "#e9fff7", SUAVE = "#7fa89b";
        static readonly string[] TODOS = { "Rede", "RAM", "CPU", "GPU", "Disco", "Armazenamento" };
        static readonly string[] ADG = { "94.140.14.14", "94.140.15.15" };
        static readonly string[] ADG6 = { "2a10:50c0::ad1:ff", "2a10:50c0::ad2:ff" };
        static readonly string[] AVNOMES = { "Muito ruim", "Ruim", "Ok", "Bom", "Excelente" };
        static readonly Dictionary<string, string> CIDADES = new Dictionary<string, string> {
            {"GIG","Rio de Janeiro, Brasil"},{"GRU","São Paulo, Brasil"},{"FOR","Fortaleza, Brasil"},{"POA","Porto Alegre, Brasil"},{"CWB","Curitiba, Brasil"},
            {"BSB","Brasília, Brasil"},{"SSA","Salvador, Brasil"},{"REC","Recife, Brasil"},{"BEL","Belém, Brasil"},{"CNF","Belo Horizonte, Brasil"},
            {"FLN","Florianópolis, Brasil"},{"MAO","Manaus, Brasil"},{"GYN","Goiânia, Brasil"},{"VCP","Campinas, Brasil"},{"EZE","Buenos Aires, Argentina"},
            {"SCL","Santiago, Chile"},{"LIS","Lisboa, Portugal"},{"MIA","Miami, EUA"} };
        static readonly Dictionary<string, string> DICAS = new Dictionary<string, string> {
            {"RAM","Memória RAM: clique para ver detalhes e quem está usando mais"},{"CPU","Processador: clique para ver detalhes e quem está usando mais"},
            {"GPU","Placa de vídeo: uso, temperatura e ventoinha"},{"Disco","Disco: atividade agora, leitura e gravação"},
            {"Armazenamento","Armazenamento: espaço ocupado e livre de todos os HDs/SSDs"},{"Rede","Rede: Wi-Fi, cabo, por onde a internet sai e velocidade"} };
        static readonly Dictionary<string, string> PAINEIS = new Dictionary<string, string> {
            {"RAM","PRam"},{"CPU","PCpu"},{"GPU","PGpu"},{"Disco","PDisco"},{"Rede","PRede"},{"Armazenamento","PArmaz"} };
        static readonly CultureInfo INV = CultureInfo.InvariantCulture;

        Window win;
        Dictionary<string, Gauge> gauges = new Dictionary<string, Gauge>();
        Dictionary<string, Lista> listas = new Dictionary<string, Lista>();
        Dictionary<string, SolidColorBrush> brushes = new Dictionary<string, SolidColorBrush>();
        Dictionary<string, double[]> posModo = new Dictionary<string, double[]>();
        string sel = "Rede", modo = "full", modoAtual = null, aba = "Geral";
        DateTime msgAte = DateTime.Now, miniMsgAte = DateTime.MinValue, updChecado = DateTime.MinValue;
        double[] opacs = { 1.0, 0.88, 0.72 }; int iop = 0;
        bool limpando, ocupado, recemInst, cfgPronto, updAvisado, saindo;
        string vpnEstado; bool adsOn;
        Fase inst, updF; Release upd; string updTmp, updArq;
        Disco[] discosRef;

        // config
        string pasta, cfgArq, exe, atalho; System.Windows.Forms.NotifyIcon bandeja;
        List<string> cCirc = new List<string>(TODOS); string cModo = "full"; bool cTopo = true, cAutoUpd = true;
        List<Dictionary<string, object>> cDnsAnt = new List<Dictionary<string, object>>();

        [STAThread]
        public static void Main()
        {
            ServicePointManager.SecurityProtocol = SecurityProtocolType.Tls12;
            Coletor.Iniciar();
            var app = new Application(); app.ShutdownMode = ShutdownMode.OnMainWindowClose;
            app.DispatcherUnhandledException += (s, e) =>
            {
                try { File.AppendAllText(System.IO.Path.Combine(System.IO.Path.GetTempPath(), "NascimentoDev-monitor-erros.log"), DateTime.Now + " " + e.Exception + "\r\n\r\n"); } catch { }
                e.Handled = true;
            };
            new Programa().Rodar(app);
        }

        // ---------- utilidades ----------
        object E(string n) { return win.FindName(n); }
        TextBlock TB(string n) { return (TextBlock)E(n); }
        Button BT(string n) { return (Button)E(n); }
        FrameworkElement FE(string n) { return (FrameworkElement)E(n); }
        void Txt(string n, string s) { var t = TB(n); if (t.Text != s) t.Text = s; }
        void Vis(string n, bool v) { FE(n).Visibility = v ? Visibility.Visible : Visibility.Collapsed; }
        void Fill(string n, string hex) { ((Shape)E(n)).Fill = B(hex); }
        void Cor(string n, string hex) { TB(n).Foreground = B(hex); }
        SolidColorBrush B(string hex)
        {
            SolidColorBrush b;
            if (!brushes.TryGetValue(hex, out b)) { b = new SolidColorBrush((Color)ColorConverter.ConvertFromString(hex)); b.Freeze(); brushes[hex] = b; }
            return b;
        }
        static string CorUso(double p) { return p >= 85 ? VERM : p >= 60 ? AMAR : CIANO; }
        static string F(string f, params object[] a) { return string.Format(f, a); }
        const double KB = 1024, MB = 1024 * 1024, GB = 1024.0 * 1024 * 1024, TB_ = 1024.0 * 1024 * 1024 * 1024;
        static string FmtB(double b) { return b >= TB_ ? F("{0:N2} TB", b / TB_) : b >= GB ? F("{0:N1} GB", b / GB) : b >= MB ? F("{0:N0} MB", b / MB) : F("{0:N0} KB", b / KB); }
        static string FmtVel(double b) { return b >= MB ? F("{0:N1} MB/s", b / MB) : b >= KB ? F("{0:N0} KB/s", b / KB) : F("{0:N0} B/s", b); }
        void Msg(string t, string cor = CIANO) { TB("Status").Text = t; Cor("Status", cor); msgAte = DateTime.Now.AddSeconds(6); }
        static void Abrir(string alvo, string args = null)
        {
            try { if (args == null) Process.Start(alvo); else Process.Start(alvo, args); } catch { }
        }
        void Fundo(Func<object> f, Action<object> fim)
        {
            var disp = win.Dispatcher;
            ThreadPool.QueueUserWorkItem(delegate
            {
                object r = null; try { r = f(); } catch { }
                disp.BeginInvoke(new Action(delegate { try { fim(r); } catch { } }));
            });
        }

        static BitmapSource IconeLogo(int px)
        {
            var dv = new DrawingVisual(); var dc = dv.RenderOpen(); double s = px / 30.0;
            var fundo = new SolidColorBrush(Color.FromRgb(6, 21, 15)); var ciano = new SolidColorBrush(Color.FromRgb(56, 245, 200));
            dc.DrawRoundedRectangle(fundo, new Pen(ciano, 1.8 * s), new Rect(1 * s, 1 * s, 28 * s, 28 * s), 7 * s, 7 * s);
            var ft = new FormattedText("N", INV, FlowDirection.LeftToRight, new Typeface(new FontFamily("Georgia"), FontStyles.Normal, FontWeights.Bold, FontStretches.Normal), 19 * s, ciano);
            dc.DrawText(ft, new Point((px - ft.Width) / 2, (px - ft.Height) / 2 + 0.5 * s));
            dc.DrawEllipse(new SolidColorBrush(Color.FromRgb(224, 70, 27)), null, new Point(23 * s, 23 * s), 2.8 * s, 2.8 * s);
            dc.Close();
            var bmp = new RenderTargetBitmap(px, px, 96, 96, PixelFormats.Pbgra32); bmp.Render(dv); bmp.Freeze(); return bmp;
        }

        // ---------- montagem ----------
        void Rodar(Application app)
        {
            using (var s = Assembly.GetExecutingAssembly().GetManifestResourceStream("janela.xaml")) win = (Window)XamlReader.Load(s);
            win.Icon = IconeLogo(64);
            exe = Process.GetCurrentProcess().MainModule.FileName;
            pasta = System.IO.Path.GetDirectoryName(exe);
            cfgArq = System.IO.Path.Combine(pasta, "config.json");
            atalho = System.IO.Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Startup), "NDev Bar.lnk");
            try { var antigo = System.IO.Path.Combine(System.IO.Path.GetDirectoryName(atalho), "NascimentoDev Hardware Monitor.lnk"); if (File.Exists(antigo) && !File.Exists(atalho)) File.Move(antigo, atalho); } catch { }
            LerCfg();
            MontarGauges(); MontarListas(); MontarBotoes(); MontarConfig(); MontarAvaliacao();

            var timer = new DispatcherTimer(DispatcherPriority.Background); timer.Interval = TimeSpan.FromSeconds(1);
            timer.Tick += delegate { Tick(); };
            win.Loaded += delegate
            {
                var wa = SystemParameters.WorkArea;
                win.Left = wa.Right - win.ActualWidth - 16; win.Top = wa.Bottom - win.ActualHeight - 16;
                AplicarCfg(); timer.Start();
                if (modoAtual == null) modoAtual = modo;
                double[] sv; if (posModo.TryGetValue(modo, out sv)) Posicionar(sv);
                Render();
            };
            // ícone na bandeja (ícones ocultos): o programa não ocupa a barra de tarefas
            bandeja = new System.Windows.Forms.NotifyIcon();
            try { bandeja.Icon = System.Drawing.Icon.ExtractAssociatedIcon(exe); } catch { bandeja.Icon = System.Drawing.SystemIcons.Application; }
            bandeja.Text = "NDev Bar · NascimentoDev Hardware Monitor";
            Action alternar = () =>
            {
                if (win.IsVisible) win.Hide();
                else { win.Show(); win.Activate(); win.Topmost = false; win.Topmost = cTopo; }
            };
            var menu = new System.Windows.Forms.ContextMenuStrip();
            menu.Items.Add("Mostrar / esconder", null, delegate { alternar(); });
            menu.Items.Add("Fechar o monitor", null, delegate { win.Close(); });
            bandeja.ContextMenuStrip = menu;
            bandeja.MouseClick += (s, e) => { if (e.Button == System.Windows.Forms.MouseButtons.Left) alternar(); };
            bandeja.Visible = true;
            win.Closed += delegate { Coletor.Parar = true; timer.Stop(); bandeja.Visible = false; bandeja.Dispose(); };
            app.Run(win);
            Environment.Exit(0);
        }

        void Posicionar(double[] sv)
        {
            var wa = SystemParameters.WorkArea;
            win.Left = Math.Max(wa.Left, Math.Min(sv[0], wa.Right - win.ActualWidth));
            win.Top = Math.Max(wa.Top, Math.Min(sv[1], wa.Bottom - win.ActualHeight));
        }

        void MontarGauges()
        {
            var grade = (Panel)E("Gauges");
            foreach (var nome in TODOS)
            {
                var bd = new Border(); bd.CornerRadius = new CornerRadius(12, 12, 0, 0); bd.Padding = new Thickness(0, 10, 0, 8); bd.Cursor = Cursors.Hand;
                bd.Background = Brushes.Transparent; bd.Tag = nome; bd.ToolTip = DICAS[nome]; ToolTipService.SetInitialShowDelay(bd, 300);
                var sp = new StackPanel(); var g = new Grid(); g.Width = 62; g.Height = 62;
                var tr = new Ellipse(); tr.Stroke = B("#1b3d33"); tr.StrokeThickness = 5; tr.Margin = new Thickness(3);
                var arc = new Path(); arc.StrokeThickness = 5; arc.StrokeStartLineCap = PenLineCap.Round; arc.StrokeEndLineCap = PenLineCap.Round; arc.Stroke = B(CIANO);
                var val = new TextBlock(); val.Text = "--"; val.FontWeight = FontWeights.SemiBold; val.FontSize = 13; val.HorizontalAlignment = HorizontalAlignment.Center; val.VerticalAlignment = VerticalAlignment.Center;
                g.Children.Add(tr); g.Children.Add(arc); g.Children.Add(val);
                var lb = new TextBlock(); lb.Text = nome; lb.HorizontalAlignment = HorizontalAlignment.Center; lb.Margin = new Thickness(0, 5, 0, 0); lb.FontSize = 11; lb.Foreground = B(SUAVE);
                sp.Children.Add(g); sp.Children.Add(lb); bd.Child = sp;
                bd.MouseEnter += delegate { if ((string)bd.Tag != sel) bd.Background = B("#071a14"); };
                bd.MouseLeave += delegate { if ((string)bd.Tag != sel) bd.Background = Brushes.Transparent; };
                bd.MouseLeftButtonUp += delegate { Selecionar((string)bd.Tag); };
                grade.Children.Add(bd);
                var gg = new Gauge(); gg.Bd = bd; gg.Arc = arc; gg.Val = val; gg.Lab = lb; gauges[nome] = gg;
            }
        }

        void SetGauge(string nome, double? pct, string txt, string cor)
        {
            var gg = gauges[nome];
            if (pct == null) { gg.Arc.Data = null; gg.Val.Text = txt ?? "n/d"; return; }
            double p = Math.Max(0, Math.Min(99.99, pct.Value)), r = 28.5, c = 31;
            double a = p * 3.6 * Math.PI / 180;
            double ex = c + r * Math.Sin(a), ey = c - r * Math.Cos(a); int lg = p > 50 ? 1 : 0;
            if (p < 0.5) gg.Arc.Data = null;
            else gg.Arc.Data = Geometry.Parse(string.Format(INV, "M {0},{1} A {2},{2} 0 {3} 1 {4},{5}", c, c - r, r, lg, ex, ey));
            gg.Arc.Stroke = B(cor); string t = txt ?? F("{0:N0}%", pct.Value); if (gg.Val.Text != t) gg.Val.Text = t;
        }

        void Selecionar(string nome)
        {
            sel = nome;
            foreach (var kv in gauges)
            {
                bool on = kv.Key == nome;
                kv.Value.Bd.Background = on ? (Brush)B("#0b211a") : Brushes.Transparent;
                kv.Value.Lab.Foreground = B(on ? CIANO : SUAVE);
                kv.Value.Lab.FontWeight = on ? FontWeights.SemiBold : FontWeights.Normal;
                Vis(PAINEIS[kv.Key], on);
            }
            Vis("PConfig", nome == "Config"); Vis("PVpn", nome == "VPN"); Vis("PAds", nome == "Ads");
            Render();
        }

        // ---------- listas de processos ----------
        void MontarListas()
        {
            foreach (var par in new[] { new[] { "LRam", "Ram" }, new[] { "LCpu", "Cpu" } })
            {
                var L = new Lista(); L.LV = (ListView)E(par[0]); L.Coll = new ObservableCollection<Item>(); L.Col = par[1];
                L.LV.ItemsSource = L.Coll; listas[par[0]] = L;
                var LL = L;
                L.LV.AddHandler(GridViewColumnHeader.ClickEvent, new RoutedEventHandler(delegate(object s, RoutedEventArgs e)
                {
                    var h = e.OriginalSource as GridViewColumnHeader; if (h == null || h.Column == null) return;
                    var view = (GridView)LL.LV.View; int idx = view.Columns.IndexOf(h.Column);
                    string[] cols = { "Nome", "Cpu", "Ram" }; string[] nomes = { "Programa", "CPU", "RAM" };
                    string col = cols[idx];
                    if (LL.Col == col) LL.Desc = !LL.Desc; else { LL.Col = col; LL.Desc = col != "Nome"; }
                    for (int j = 0; j < 3; j++) view.Columns[j].Header = nomes[j] + (cols[j] == LL.Col ? (LL.Desc ? " ▼" : " ▲") : "");
                    Render();
                }));
            }
        }

        void RenderLista(Lista L, Proc[] procs)
        {
            IEnumerable<Proc> ord;
            if (L.Col == "Nome") ord = L.Desc ? procs.OrderByDescending(p => p.Nome, StringComparer.OrdinalIgnoreCase) : procs.OrderBy(p => p.Nome, StringComparer.OrdinalIgnoreCase);
            else if (L.Col == "Cpu") ord = L.Desc ? procs.OrderByDescending(p => p.Cpu) : procs.OrderBy(p => p.Cpu);
            else ord = L.Desc ? procs.OrderByDescending(p => p.Ram) : procs.OrderBy(p => p.Ram);
            var lst = ord.Take(60).ToList();
            var si = L.LV.SelectedItem as Item; string selK = si != null ? si.Chave : null;
            var c = L.Coll;
            while (c.Count > lst.Count) c.RemoveAt(c.Count - 1);
            int novoSel = -1;
            for (int i = 0; i < lst.Count; i++)
            {
                var p = lst[i];
                var it = new Item(); it.Chave = p.Nome; it.Nome = p.Qtd > 1 ? F("{0}  ({1})", p.Nome, p.Qtd) : p.Nome;
                it.CpuTxt = F("{0:N1}%", p.Cpu); it.RamTxt = FmtB(p.Ram);
                if (i < c.Count) { if (c[i].Chave != it.Chave || c[i].Nome != it.Nome || c[i].CpuTxt != it.CpuTxt || c[i].RamTxt != it.RamTxt) c[i] = it; }
                else c.Add(it);
                if (p.Nome == selK) novoSel = i;
            }
            if (novoSel >= 0 && L.LV.SelectedIndex != novoSel) L.LV.SelectedIndex = novoSel;
        }

        void Matar(string lvName)
        {
            var it = ((ListView)E(lvName)).SelectedItem as Item;
            if (it == null) { Msg("Clique em um programa da lista primeiro.", AMAR); return; }
            var r = MessageBox.Show(F("Finalizar '{0}'?\n\nTodas as janelas dele serão fechadas e o que não foi salvo será perdido.", it.Chave), "NascimentoDev Monitor", MessageBoxButton.YesNo, MessageBoxImage.Warning);
            if (r != MessageBoxResult.Yes) return;
            bool erro = false; int n = 0;
            foreach (var p in Process.GetProcessesByName(it.Chave)) { try { p.Kill(); n++; } catch { erro = true; } finally { p.Dispose(); } }
            if (erro && n == 0) Msg(F("Não deu para finalizar {0} (precisa de administrador).", it.Chave), VERM);
            else Msg("Finalizado: " + it.Chave);
        }

        void RenderDiscos(Disco[] discos)
        {
            if (ReferenceEquals(discos, discosRef)) return;
            discosRef = discos; var dl = (Panel)E("DLista"); dl.Children.Clear();
            foreach (var dk in discos)
            {
                if (dk.Tot <= 0) continue;
                double pct = 100 * (dk.Tot - dk.Livre) / dk.Tot;
                var card = new Border(); card.Background = B("#123128"); card.CornerRadius = new CornerRadius(10); card.Padding = new Thickness(12, 8, 12, 8); card.Margin = new Thickness(0, 0, 0, 8);
                card.ToolTip = F("Unidade {0}: {1} livres de {2}", dk.Letra, FmtB(dk.Livre), FmtB(dk.Tot));
                var sp = new StackPanel(); var gr = new Grid();
                var t1 = new TextBlock(); t1.Text = dk.Letra + "  " + dk.Nome; t1.FontWeight = FontWeights.SemiBold;
                var t2 = new TextBlock(); t2.Text = F("{0} livres de {1}", FmtB(dk.Livre), FmtB(dk.Tot)); t2.Foreground = B(SUAVE); t2.HorizontalAlignment = HorizontalAlignment.Right; t2.FontSize = 11;
                gr.Children.Add(t1); gr.Children.Add(t2);
                var tr = new Border(); tr.Background = B("#04110d"); tr.CornerRadius = new CornerRadius(3); tr.Height = 6; tr.Margin = new Thickness(0, 6, 0, 0);
                var bar = new Border(); bar.Background = B(CorUso(pct)); bar.CornerRadius = new CornerRadius(3); bar.HorizontalAlignment = HorizontalAlignment.Left; bar.Width = Math.Max(4, 410 * pct / 100);
                tr.Child = bar; sp.Children.Add(gr); sp.Children.Add(tr); card.Child = sp; dl.Children.Add(card);
            }
        }

        static PointCollection Pontos(double[] hist, double max, double w, double h)
        {
            var pc = new PointCollection(); int n = hist.Length;
            if (n < 2) { pc.Add(new Point(0, 0)); return pc; }
            for (int i = 0; i < n; i++) pc.Add(new Point(w * (i + (60 - n)) / 59, h - 2 - (h - 4) * Math.Min(1, hist[i] / max)));
            pc.Freeze(); return pc;
        }

        // ---------- desenho principal ----------
        void Render()
        {
            var d = Coletor.Atual; var st = Coletor.Est;
            if (d == null || st == null) return;
            if (DateTime.Now > msgAte && TB("Status").Text != "") TB("Status").Text = "";
            string redeTxt = null; double? redePct; string redeCor = CIANO;
            if (d.Uso == "SEM INTERNET") { redeTxt = "off"; redePct = 99.99; redeCor = VERM; }
            else if (d.WifiUp && d.Sinal != null) { redePct = d.Sinal; redeCor = d.Sinal >= 60 ? CIANO : d.Sinal >= 35 ? AMAR : VERM; }
            else { redeTxt = "cabo"; redePct = 99.99; }

            if (FE("Mini").Visibility == Visibility.Visible)
            {
                if (DateTime.Now < miniMsgAte) return;
                string g = d.Gpu != null ? F("{0:N0}%", d.Gpu.Value) : "n/d";
                Txt("MiniTxt", F("RAM {0:N0}%    CPU {1:N0}%    GPU {2}    ↓ {3}    {4}", d.RamPct, d.Cpu, g, FmtVel(d.Down), d.Uso));
                string c = CorUso(Math.Max(d.Cpu, d.RamPct));
                Cor("MiniTxt", d.Uso == "SEM INTERNET" ? VERM : c == CIANO ? TEXTO : c);
                return;
            }
            SetGauge("RAM", d.RamPct, null, CorUso(d.RamPct));
            SetGauge("CPU", d.Cpu, null, CorUso(d.Cpu));
            if (d.Gpu != null) SetGauge("GPU", d.Gpu, null, CorUso(d.Gpu.Value)); else SetGauge("GPU", null, null, null);
            SetGauge("Disco", d.Disco, null, CorUso(d.Disco));
            double aT = d.Discos.Sum(x => x.Tot), aL = d.Discos.Sum(x => x.Livre);
            if (aT > 0)
            {
                double aP = 100 * (aT - aL) / aT; SetGauge("Armazenamento", aP, null, CorUso(aP));
                gauges["Armazenamento"].Bd.ToolTip = DICAS["Armazenamento"] + F("\nOcupado: {0}   ·   Livre: {1}", FmtB(aT - aL), FmtB(aL));
            }
            SetGauge("Rede", redePct, redeTxt, redeCor);
            gauges["Rede"].Bd.ToolTip = DICAS["Rede"] + (d.WifiUp && d.Sinal != null ? F("\nO número é o sinal do Wi-Fi: {0}%", d.Sinal) : "");

            if (modo == "compact")
            {
                string r = "";
                switch (sel)
                {
                    case "Rede":
                        string x = d.Uso == "Wi-Fi" ? "Wi-Fi" + (d.Sinal != null ? F(" · sinal {0}%", d.Sinal) : "") : d.Uso;
                        r = F("{0}   ·   ↓ {1}   ↑ {2}", x, FmtVel(d.Down), FmtVel(d.Up)); break;
                    case "RAM": r = F("{0} de {1} em uso   ·   {2} livre", FmtB(d.RamUso), FmtB(d.RamTot), FmtB(d.RamLivre)); break;
                    case "CPU":
                        var top = d.Procs.OrderByDescending(p => p.Cpu).FirstOrDefault();
                        r = F("CPU {0:N0}%  ·  {1:N2} GHz   ·   mais pesado: {2}", d.Cpu, d.Clock / 1000, top != null ? top.Nome : ""); break;
                    case "GPU": r = d.GTemp != null ? F("GPU {0:N0}%  ·  {1} °C  ·  ventoinha {2}%  ·  VRAM {3:N1}/{4:N1} GB", d.Gpu, d.GTemp, d.GFan, d.VUso / 1024, d.VTot / 1024) : "GPU: sem sensores"; break;
                    case "Disco": r = F("Ativo {0:N0}%   ·   leitura {1}   ·   gravação {2}", d.Disco, FmtVel(d.DRead), FmtVel(d.DWrite)); break;
                    case "Armazenamento": r = aT > 0 ? F("{0} ocupados   ·   {1} livres de {2}", FmtB(aT - aL), FmtB(aL), FmtB(aT)) : ""; break;
                }
                Txt("Resumo", r);
                return;
            }
            switch (sel)
            {
                case "Rede":
                    if (d.WifiUp)
                    {
                        Fill("WDot", CIANO); Txt("WTit", "Wi-Fi conectado" + (d.Ssid != "" ? "  ·  " + d.Ssid : ""));
                        string banda = d.Canal != null ? (d.Canal > 14 ? F("5 GHz (canal {0})", d.Canal) : F("2,4 GHz (canal {0})", d.Canal)) : "";
                        var partes = new[] { d.Sinal != null ? F("Sinal {0}%", d.Sinal) : "", banda, d.WifiVel, d.Radio }.Where(s => !string.IsNullOrEmpty(s));
                        Txt("WDet", string.Join("   ·   ", partes));
                    }
                    else if (d.WifiExiste) { Fill("WDot", VERM); Txt("WTit", "Wi-Fi desconectado"); Txt("WDet", "O adaptador está no PC, mas sem rede conectada."); }
                    else { Fill("WDot", VERM); Txt("WTit", "Wi-Fi: adaptador USB sumiu!"); Txt("WDet", "O Windows não está vendo o adaptador. Confira o encaixe na USB."); }
                    if (d.CaboUp) { Fill("CDot", CIANO); Txt("CTit", "Cabo conectado"); Txt("CDet", "Velocidade do link: " + d.CaboVel + (d.CaboVel.StartsWith("10 M") ? "   ·   abaixo do normal (cabo/porta?)" : "")); }
                    else { Fill("CDot", VERM); Txt("CTit", "Cabo desconectado"); Txt("CDet", "Nenhum cabo de rede ativo."); }
                    Txt("NUso", "Internet saindo por:  " + d.Uso); Cor("NUso", d.Uso == "SEM INTERNET" ? VERM : AMAR);
                    Txt("NDown", FmtVel(d.Down)); Txt("NUp", FmtVel(d.Up));
                    double mx = 0; foreach (var v in d.HistD) mx = Math.Max(mx, v); foreach (var v in d.HistU) mx = Math.Max(mx, v);
                    double max = Math.Max(50 * KB, mx * 1.1);
                    var graf = FE("Graf"); double w = graf.ActualWidth, h = graf.ActualHeight;
                    if (w > 0) { ((Polyline)E("GDown")).Points = Pontos(d.HistD, max, w, h); ((Polyline)E("GUp")).Points = Pontos(d.HistU, max, w, h); }
                    break;
                case "RAM":
                    Txt("RUso", F("{0} de {1}", FmtB(d.RamUso), FmtB(d.RamTot))); Txt("RDisp", FmtB(d.RamLivre));
                    Txt("RCache", FmtB(d.Cache)); Txt("RComm", F("{0} / {1}", FmtB(d.Commit), FmtB(d.CommitLim)));
                    RenderLista(listas["LRam"], d.Procs); break;
                case "CPU":
                    Txt("CNome", st.CpuNome); Txt("CClock", F("{0:N2} GHz", d.Clock / 1000));
                    Txt("CNuc", F("{0} / {1}", st.Nucleos, st.Threads)); Txt("CProc", F("{0} · {1:N0} thr", d.NProc, d.NThr));
                    var u = d.Uptime; Txt("CUp", u.Days > 0 ? F("{0}d {1}h", u.Days, u.Hours) : F("{0}h {1:00}min", u.Hours, u.Minutes));
                    RenderLista(listas["LCpu"], d.Procs); break;
                case "GPU":
                    Txt("GNome", st.GpuNome);
                    if (d.GTemp != null)
                    {
                        Txt("GTemp", d.GTemp + " °C"); Cor("GTemp", d.GTemp >= 83 ? VERM : d.GTemp >= 70 ? AMAR : CIANO);
                        Txt("GFan", d.GFan + "%"); Txt("GClock", d.GClock + " MHz");
                        Txt("GVram", F("{0:N1} GB de {1:N1} GB", d.VUso / 1024, d.VTot / 1024));
                        FE("GVramBar").Width = Math.Max(4, 330 * d.VUso / Math.Max(1, d.VTot));
                        double pw; Txt("GPow", double.TryParse(d.GPow, NumberStyles.Float, INV, out pw) ? F("{0:N0} W", pw) : "n/d"); Txt("GDrv", d.GDrv);
                    }
                    else foreach (var k in new[] { "GTemp", "GFan", "GClock", "GVram", "GPow", "GDrv" }) Txt(k, "n/d");
                    break;
                case "Disco":
                    Txt("DRead", FmtVel(d.DRead)); Txt("DWrite", FmtVel(d.DWrite));
                    Txt("DAtivo", F("{0:N0}%", d.Disco)); Txt("DTot", FmtVel(d.DRead + d.DWrite)); break;
                case "Armazenamento":
                    if (aT > 0) { Txt("AUso", FmtB(aT - aL)); Txt("ALivre", FmtB(aL)); Txt("ATot", FmtB(aT)); }
                    RenderDiscos(d.Discos); break;
            }
        }

        // ---------- modos e posição ----------
        void GuardarPos()
        {
            if (modoAtual == null) modoAtual = modo;
            posModo[modoAtual] = new[] { Math.Round(win.Left), Math.Round(win.Top) };
            SalvarCfg();
        }

        void TrocarModo(string m)
        {
            modo = m; bool mini = m == "mini", comp = m == "compact";
            string velho = modoAtual;
            if (velho != null && win.IsLoaded) posModo[velho] = new[] { win.Left, win.Top };
            double dir = win.Left + win.ActualWidth, baixo = win.Top + win.ActualHeight;
            bool colaBaixo = (SystemParameters.WorkArea.Bottom - baixo) < 60;
            Vis("Full", !mini); Vis("Mini", mini);
            foreach (var k in new[] { "Det", "Acoes", "Status", "Rodape" }) Vis(k, !comp);
            Vis("ResBox", comp);
            FE("Gauges").Margin = new Thickness(12, 2, 12, 0);
            BT("BComp").Content = comp ? "\uE740" : "\uE73F";
            BT("BComp").ToolTip = comp ? "Abrir o painel completo" : "Modo compacto: mostrar só os círculos";
            Render(); win.UpdateLayout();
            var wa = SystemParameters.WorkArea;
            win.Left = Math.Max(wa.Left, Math.Min(dir - win.ActualWidth, wa.Right - win.ActualWidth));
            double novoTop = colaBaixo ? baixo - win.ActualHeight : win.Top;
            win.Top = Math.Max(wa.Top, Math.Min(novoTop, wa.Bottom - win.ActualHeight));
            double[] sv; if (posModo.TryGetValue(m, out sv)) Posicionar(sv);
            modoAtual = m;
        }

        static bool DentroDeBotao(object o)
        {
            var d = o as DependencyObject;
            while (d != null) { if (d is ButtonBase) return true; d = (d is Visual || d is System.Windows.Media.Media3D.Visual3D) ? VisualTreeHelper.GetParent(d) : LogicalTreeHelper.GetParent(d); }
            return false;
        }

        void MontarBotoes()
        {
            FE("Cab").MouseLeftButtonDown += (s, e) => { if (!DentroDeBotao(e.OriginalSource)) { try { win.DragMove(); GuardarPos(); } catch { } } };
            FE("Mini").MouseLeftButtonDown += (s, e) => { if (e.OriginalSource is TextBlock || e.OriginalSource is Border) { try { win.DragMove(); GuardarPos(); } catch { } } };
            BT("BFechar").Click += delegate { win.Close(); };
            BT("BPin").Click += delegate { win.Topmost = !win.Topmost; AtualizarPin(); };
            BT("BOpac").Click += delegate { iop = (iop + 1) % 3; win.Opacity = opacs[iop]; Msg(F("Transparência: {0:N0}%", (1 - opacs[iop]) * 100)); };
            BT("BTask").Click += delegate { Abrir("taskmgr.exe"); };
            BT("BPrint").Click += delegate { Abrir("ms-screenclip:"); };
            BT("BMin").Click += delegate { TrocarModo("mini"); };
            BT("BBand").Click += delegate { win.Hide(); };
            BT("BComp").Click += delegate { TrocarModo(modo == "compact" ? "full" : "compact"); };
            BT("BEstePc").Click += delegate { Abrir("explorer.exe", "shell:MyComputerFolder"); };
            BT("BBibli").Click += delegate { Abrir("explorer.exe", "shell:Libraries"); };
            BT("BExpandir").Click += delegate { TrocarModo("full"); };
            BT("BLimpar").Click += delegate { Limpar(); }; BT("BLimparMini").Click += delegate { Limpar(); };
            BT("BMatarRam").Click += delegate { Matar("LRam"); }; BT("BMatarCpu").Click += delegate { Matar("LCpu"); };
            BT("BIrVpn").Click += delegate { Selecionar("VPN"); }; BT("BIrAds").Click += delegate { Selecionar("Ads"); };
            BT("BCfgVpn").Click += delegate { Selecionar("VPN"); }; BT("BCfgAds").Click += delegate { Selecionar("Ads"); };
            BT("BVoltaVpn").Click += delegate { Selecionar("Rede"); }; BT("BVoltaAds").Click += delegate { Selecionar("Rede"); };
            BT("BVpn").Click += delegate { CliqueVpn(); };
            BT("BAds").Click += delegate { CliqueAds(); };
            BT("BAval").Click += delegate { MostrarAba("Aval"); };
            BT("BUpd").Click += delegate { MostrarAba("Atu"); };
            BT("BVerificar").Click += delegate { VerificarAtualizacao(true); };
            BT("BAtualizar").Click += delegate { BaixarAtualizacao(); };
            FE("Rodape").MouseLeftButtonUp += delegate { MostrarAba("Aval"); };
            foreach (var n in new[] { "LogoCab", "LogoMini" })
                FE(n).PreviewMouseLeftButtonDown += (s, e) => { e.Handled = true; Abrir(SITE); };
        }

        void AtualizarPin()
        {
            BT("BPin").Foreground = B(win.Topmost ? CIANO : SUAVE);
            BT("BPin").ToolTip = "Fixar sempre por cima das outras janelas " + (win.Topmost ? "(ligado)" : "(desligado)");
        }

        // ---------- limpar RAM (em segundo plano) ----------
        void Limpar()
        {
            if (limpando) return; limpando = true;
            Msg("🚀 Limpando a RAM...");
            Fundo(delegate
            {
                double t, antes, depois; Nativo.Memoria(out t, out antes); int n = 0;
                foreach (var p in Process.GetProcesses()) { try { if (Nativo.EmptyWorkingSet(p.Handle)) n++; } catch { } finally { p.Dispose(); } }
                Thread.Sleep(600); Nativo.Memoria(out t, out depois);
                return new[] { Math.Max(0, Math.Round((depois - antes) / MB)), n };
            }, delegate(object r)
            {
                limpando = false; var a = (double[])r;
                string m = F("🚀 Liberados ~{0} MB de RAM ({1} processos)", a[0], a[1]); Msg(m);
                if (FE("Mini").Visibility == Visibility.Visible) { Txt("MiniTxt", F("🚀 Liberados ~{0} MB!", a[0])); Cor("MiniTxt", CIANO); miniMsgAte = DateTime.Now.AddSeconds(3); }
            });
        }

        // ---------- relógio ----------
        void Tick()
        {
            try { RenderAtualizacao(); } catch { }
            if (cAutoUpd && (DateTime.Now - updChecado).TotalHours >= 6) VerificarAtualizacao(false);
            var d = Coletor.Atual;
            if (d != null) try { RenderFerramentas(d); } catch { }
            Render();
            if (d != null && bandeja != null) try
            {
                string dica = F("NDev Bar\nRAM {0:N0}% · CPU {1:N0}%", d.RamPct, d.Cpu) + (d.Gpu.HasValue ? F(" · GPU {0:N0}%", d.Gpu.Value) : "") + "\n↓ " + FmtVel(d.Down) + "  ↑ " + FmtVel(d.Up);
                bandeja.Text = dica.Length > 63 ? dica.Substring(0, 63) : dica;
            }
            catch { }
        }

        // ---------- VPN e bloqueador ----------
        void RenderFerramentas(Dados d)
        {
            string v = d.Warp; bool ads = d.Dns.Any(x => ADG.Contains(x));
            Txt("TVpnBtn", "VPN  ·  " + (v == "Connected" ? "ligada" : v == "NaoInstalado" ? "instalar" : v == null ? "..." : "desligada"));
            Txt("TAdsBtn", "Bloqueador  ·  " + (ads ? "ligado" : "desligado"));
            var bv = BT("BVpn");
            if (sel == "VPN")
            {
                if (v == "Connected") { Fill("VDot", CIANO); Txt("VTit", recemInst ? "Concluído! Sua VPN está ligada" : "VPN ligada"); Txt("VDet", "Sua conexão está protegida e seu IP real está escondido."); if (!ocupado) bv.Content = "Desligar VPN"; }
                else if (v == "NaoInstalado") { Fill("VDot", SUAVE); Txt("VTit", "Cloudflare WARP não está instalado"); Txt("VDet", "Clique abaixo para baixar e instalar (grátis, ~100 MB)."); if (!ocupado) bv.Content = "Baixar e instalar"; }
                else if (v == null) Txt("VTit", "Verificando...");
                else { Fill("VDot", AMAR); Txt("VTit", recemInst ? "Concluído! Agora você pode usar sua VPN" : "VPN desligada"); Txt("VDet", v == "Connecting" ? "Conectando..." : "Seu IP real está visível para os sites."); if (!ocupado) bv.Content = "Ligar VPN"; }
                var tr = d.Trace; string colo, loc, ip, warp;
                if (tr != null && tr.TryGetValue("colo", out colo))
                {
                    tr.TryGetValue("loc", out loc); tr.TryGetValue("ip", out ip); tr.TryGetValue("warp", out warp);
                    string cid; if (!CIDADES.TryGetValue(colo, out cid)) cid = F("código {0}, {1}", colo, loc);
                    Txt("VSrv", (v == "Connected" ? "Servidor: Cloudflare · " : "Servidor que será usado: Cloudflare · ") + F("{0} ({1})", cid, colo));
                    Txt("VIp", warp == "on" ? F("IP que os sites veem: {0} (da Cloudflare)", ip) : "Seu IP real: " + ip);
                }
                else { Txt("VSrv", v == "NaoInstalado" ? "" : "Servidor: descobrindo..."); Txt("VIp", ""); }
                var I = inst; var vb = (ProgressBar)E("VBar");
                if (I != null && I.Nome != "pronto")
                {
                    Vis("VProg", true);
                    switch (I.Nome)
                    {
                        case "baixando": vb.IsIndeterminate = false; vb.Value = I.Pct; Txt("VProgTxt", F("Baixando o WARP... {0}%  ({1})", I.Pct, I.Mb)); bv.Content = "Baixando..."; break;
                        case "instalando": vb.IsIndeterminate = true; Txt("VProgTxt", "Instalando... aceite o aviso do Windows se aparecer."); bv.Content = "Instalando..."; break;
                        case "configurando": vb.IsIndeterminate = true; Txt("VProgTxt", "Configurando a VPN..."); bv.Content = "Quase lá..."; break;
                        case "erro": vb.IsIndeterminate = false; vb.Value = 0; Txt("VProgTxt", "Não deu certo: " + I.Erro); bv.Content = "Tentar de novo"; break;
                    }
                }
                else Vis("VProg", false);
            }
            if (inst != null && inst.Nome == "pronto") { inst = null; ocupado = false; recemInst = true; Msg("Concluído! Agora você pode usar sua VPN."); }
            if (inst != null && inst.Nome == "erro") ocupado = false;
            if (sel == "Ads")
            {
                if (ads) { Fill("ADot", CIANO); Txt("ATit", "Bloqueador ligado"); Txt("ADet", "DNS atual: AdGuard (" + string.Join(", ", ADG) + ")"); BT("BAds").Content = "Desligar bloqueador"; }
                else { Fill("ADot", SUAVE); Txt("ATit", "Bloqueador desligado"); Txt("ADet", "DNS atual: " + (d.Dns.Length > 0 ? string.Join(", ", d.Dns.Distinct()) : "automático do roteador")); BT("BAds").Content = "Ligar bloqueador"; }
            }
            vpnEstado = v; adsOn = ads;
        }

        void CliqueVpn()
        {
            if (ocupado) return;
            if (vpnEstado == "NaoInstalado")
            {
                ocupado = true; var I = new Fase(); I.Nome = "baixando"; I.Mb = "..."; inst = I;
                var t = new Thread(delegate() { InstalarWarp(I); }); t.IsBackground = true; t.Start();
            }
            else if (vpnEstado == "Connected")
            {
                ocupado = true; BT("BVpn").Content = "Desligando...";
                Fundo(() => Nativo.Rodar(Coletor.WC, "--accept-tos disconnect", 20000), r => { ocupado = false; Msg("VPN desligada."); });
            }
            else
            {
                ocupado = true; BT("BVpn").Content = "Ligando...";
                Fundo(delegate
                {
                    string o = Nativo.Rodar(Coletor.WC, "--accept-tos registration show", 15000) ?? "";
                    if (o.IndexOf("rror", StringComparison.OrdinalIgnoreCase) >= 0 || o.Trim() == "") Nativo.Rodar(Coletor.WC, "--accept-tos registration new", 20000);
                    return Nativo.Rodar(Coletor.WC, "--accept-tos connect", 20000);
                }, r => { ocupado = false; Msg("VPN ligando... (leva alguns segundos)"); });
            }
        }

        static int RodarCod(string exe, string args)
        {
            var psi = new ProcessStartInfo(exe, args); psi.UseShellExecute = false; psi.CreateNoWindow = true;
            psi.RedirectStandardOutput = true; psi.RedirectStandardError = true;
            using (var p = Process.Start(psi)) { p.StandardError.ReadToEndAsync(); p.StandardOutput.ReadToEnd(); p.WaitForExit(20000); return p.HasExited ? p.ExitCode : -1; }
        }

        static void InstalarWarp(Fase I)
        {
            try
            {
                string msi = System.IO.Path.Combine(System.IO.Path.GetTempPath(), "NascimentoDev-CloudflareWARP.msi");
                var rq = (HttpWebRequest)WebRequest.Create("https://1111-releases.cloudflareclient.com/windows/Cloudflare_WARP_Release-x64.msi");
                using (var rp = rq.GetResponse())
                {
                    long tot = rp.ContentLength;
                    using (var inp = rp.GetResponseStream()) using (var o = File.Create(msi))
                    {
                        var buf = new byte[131072]; long lido = 0; int n;
                        while ((n = inp.Read(buf, 0, buf.Length)) > 0)
                        {
                            o.Write(buf, 0, n); lido += n;
                            if (tot > 0) { I.Pct = (int)(100 * lido / tot); I.Mb = F("{0:N0} de {1:N0} MB", lido / MB, tot / MB); }
                        }
                    }
                }
                // confere a assinatura digital oficial da Cloudflare
                string sig = Nativo.Rodar("powershell.exe", "-NoProfile -Command \"$s = Get-AuthenticodeSignature -LiteralPath '" + msi + "'; '' + $s.Status + '|' + $s.SignerCertificate.Subject\"", 60000) ?? "";
                if (!sig.Trim().StartsWith("Valid|") || sig.IndexOf("Cloudflare", StringComparison.OrdinalIgnoreCase) < 0) throw new Exception("o arquivo baixado não tem a assinatura oficial da Cloudflare");
                I.Nome = "instalando";
                Process p;
                try
                {
                    var psi = new ProcessStartInfo("msiexec.exe", "/i \"" + msi + "\" /qn /norestart"); psi.Verb = "runas"; psi.UseShellExecute = true;
                    p = Process.Start(psi);
                }
                catch { throw new Exception("a permissão de administrador foi negada"); }
                p.WaitForExit();
                if (p.ExitCode != 0 && p.ExitCode != 3010) throw new Exception("o instalador retornou o código " + p.ExitCode);
                I.Nome = "configurando";
                for (int k = 0; k < 30 && !File.Exists(Coletor.WC); k++) Thread.Sleep(2000);
                for (int k = 0; k < 15; k++)
                {
                    if (RodarCod(Coletor.WC, "--accept-tos registration show") == 0) break;
                    RodarCod(Coletor.WC, "--accept-tos registration new"); Thread.Sleep(2000);
                }
                try { File.Delete(msi); } catch { }
                I.Nome = "pronto";
            }
            catch (Exception ex) { I.Erro = ex.Message; I.Nome = "erro"; }
        }

        static string RegNs(string chave)
        {
            try { using (var k = Registry.LocalMachine.OpenSubKey(chave)) return k == null ? "" : Convert.ToString(k.GetValue("NameServer")); } catch { return ""; }
        }

        void CliqueAds()
        {
            if (ocupado) return;
            bool ligar = !adsOn; string cmd;
            if (ligar)
            {
                var ant = new List<Dictionary<string, object>>();
                foreach (var ni in NetworkInterface.GetAllNetworkInterfaces())
                {
                    if (!Coletor.Fisica(ni) || ni.OperationalStatus != OperationalStatus.Up) continue;
                    int idx = Coletor.Indice(ni); if (idx < 0) continue;
                    var s = new Dictionary<string, object>();
                    s["If"] = idx;
                    s["V4"] = RegNs(@"SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\" + ni.Id);
                    s["V6"] = RegNs(@"SYSTEM\CurrentControlSet\Services\Tcpip6\Parameters\Interfaces\" + ni.Id);
                    ant.Add(s);
                }
                if (!ant.Any(s => Regex.IsMatch(Convert.ToString(s["V4"]), @"94\.140\.1[45]"))) { cDnsAnt = ant; SalvarCfg(); }
                string lista = string.Join(",", ADG.Concat(ADG6));
                cmd = string.Join("; ", ant.Select(s => "Set-DnsClientServerAddress -InterfaceIndex " + s["If"] + " -ServerAddresses " + lista)) + "; ipconfig /flushdns";
            }
            else
            {
                var partes = new List<string>();
                foreach (var s in cDnsAnt)
                {
                    object o; string v4 = s.TryGetValue("V4", out o) ? Convert.ToString(o) : "", v6 = s.TryGetValue("V6", out o) ? Convert.ToString(o) : "";
                    var srv = Regex.Split(v4 + " " + v6, "[ ,]+").Where(x => x != "").ToArray();
                    partes.Add(srv.Length > 0 ? "Set-DnsClientServerAddress -InterfaceIndex " + s["If"] + " -ServerAddresses " + string.Join(",", srv)
                                              : "Set-DnsClientServerAddress -InterfaceIndex " + s["If"] + " -ResetServerAddresses");
                }
                if (partes.Count == 0) partes.Add("Get-NetAdapter -Physical | ForEach-Object { Set-DnsClientServerAddress -InterfaceIndex $_.ifIndex -ResetServerAddresses }");
                cmd = string.Join("; ", partes) + "; ipconfig /flushdns";
            }
            try
            {
                var psi = new ProcessStartInfo("powershell.exe", "-NoProfile -Command \"" + cmd.Replace("\"", "\\\"") + "\"");
                psi.Verb = "runas"; psi.UseShellExecute = true; psi.WindowStyle = ProcessWindowStyle.Hidden;
                var p = Process.Start(psi); ocupado = true;
                Fundo(() => { p.WaitForExit(60000); return null; }, r => { ocupado = false; });
                Msg(ligar ? "Bloqueador ligado! Reabra o navegador." : "Bloqueador desligado.");
            }
            catch { ocupado = false; Msg("Cancelado (precisa da permissão de administrador).", AMAR); }
        }

        // ---------- configurações (config.json) ----------
        void LerCfg()
        {
            try
            {
                if (!File.Exists(cfgArq)) return;
                var j = new JavaScriptSerializer().DeserializeObject(File.ReadAllText(cfgArq).TrimStart('\uFEFF')) as Dictionary<string, object>;
                if (j == null) return;
                object o;
                if (j.TryGetValue("Circulos", out o) && o is object[] && ((object[])o).Length > 0) cCirc = ((object[])o).Select(x => Convert.ToString(x)).ToList();
                if (j.TryGetValue("Modo", out o) && o is string) cModo = (string)o;
                if (j.TryGetValue("Topo", out o) && o is bool) cTopo = (bool)o;
                if (j.TryGetValue("AutoUpd", out o) && o is bool) cAutoUpd = (bool)o;
                if (j.TryGetValue("Pos", out o) && o is Dictionary<string, object>)
                    foreach (var kv in (Dictionary<string, object>)o)
                    {
                        var a = kv.Value as object[]; if (a != null && a.Length >= 2) posModo[kv.Key] = new[] { Convert.ToDouble(a[0], INV), Convert.ToDouble(a[1], INV) };
                    }
                if (j.TryGetValue("DnsAnt", out o))
                {
                    var arr = o as object[]; if (arr == null && o is Dictionary<string, object>) arr = new[] { o };
                    if (arr != null) cDnsAnt = arr.OfType<Dictionary<string, object>>().ToList();
                }
            }
            catch { }
        }

        void SalvarCfg()
        {
            try
            {
                var j = new Dictionary<string, object>();
                j["Circulos"] = cCirc; j["Modo"] = cModo; j["Topo"] = cTopo; j["AutoUpd"] = cAutoUpd;
                var pos = new Dictionary<string, object>(); foreach (var kv in posModo) pos[kv.Key] = new[] { (int)kv.Value[0], (int)kv.Value[1] };
                j["Pos"] = pos;
                if (cDnsAnt.Count > 0) j["DnsAnt"] = cDnsAnt;
                File.WriteAllText(cfgArq, new JavaScriptSerializer().Serialize(j), new UTF8Encoding(false));
            }
            catch { }
        }

        string PrimeiroVisivel() { return TODOS.First(k => cCirc.Contains(k) || k == TODOS.Last(x => cCirc.Contains(x))); }

        void AplicarCirculos()
        {
            var vis = TODOS.Where(k => cCirc.Contains(k)).ToList();
            foreach (var k in TODOS) gauges[k].Bd.Visibility = vis.Contains(k) ? Visibility.Visible : Visibility.Collapsed;
            ((UniformGrid)E("Gauges")).Columns = Math.Max(1, vis.Count);
            if (sel != "Config" && sel != "VPN" && sel != "Ads" && !vis.Contains(sel)) Selecionar(vis[0]);
        }

        void MontarConfig()
        {
            var cc = (Panel)E("CfgCirc");
            foreach (var k in TODOS)
            {
                var cb = new CheckBox(); cb.Content = k; cb.Tag = k; cb.Foreground = B(TEXTO); cb.Margin = new Thickness(0, 0, 14, 6);
                cb.IsChecked = cCirc.Contains(k); cb.ToolTip = "Mostrar o círculo " + k;
                var cbb = cb;
                cb.Click += delegate
                {
                    var marc = cc.Children.OfType<CheckBox>().Where(x => x.IsChecked == true).Select(x => (string)x.Tag).ToList();
                    if (marc.Count == 0) { cbb.IsChecked = true; Msg("Deixe pelo menos um círculo.", AMAR); return; }
                    cCirc = marc; SalvarCfg(); AplicarCirculos();
                };
                cc.Children.Add(cb);
            }
            foreach (var par in new[] { new[] { "RFull", "full" }, new[] { "RComp", "compact" }, new[] { "RMini", "mini" } })
            {
                var rb = (RadioButton)E(par[0]); rb.Tag = par[1];
                rb.Checked += delegate { if (cfgPronto) { cModo = (string)rb.Tag; SalvarCfg(); } };
            }
            var ct = (CheckBox)E("CTop");
            ct.Click += delegate { cTopo = ct.IsChecked == true; win.Topmost = cTopo; AtualizarPin(); SalvarCfg(); };
            var cbt = (CheckBox)E("CBoot");
            cbt.Click += delegate
            {
                if (cbt.IsChecked == true)
                {
                    try
                    {
                        var t = Type.GetTypeFromProgID("WScript.Shell"); object sh = Activator.CreateInstance(t);
                        object lk = t.InvokeMember("CreateShortcut", BindingFlags.InvokeMethod, null, sh, new object[] { atalho });
                        var lt = lk.GetType();
                        lt.InvokeMember("TargetPath", BindingFlags.SetProperty, null, lk, new object[] { exe });
                        lt.InvokeMember("WorkingDirectory", BindingFlags.SetProperty, null, lk, new object[] { pasta });
                        lt.InvokeMember("Save", BindingFlags.InvokeMethod, null, lk, null);
                        Msg("Vai abrir junto com o Windows.");
                    }
                    catch { cbt.IsChecked = false; Msg("Não deu para criar o atalho de inicialização.", AMAR); }
                }
                else { try { File.Delete(atalho); } catch { } Msg("Não abre mais com o Windows."); }
            };
            var cau = (CheckBox)E("CAutoUpd");
            cau.Click += delegate { cAutoUpd = cau.IsChecked == true; SalvarCfg(); };
            BT("BCfg").Click += delegate
            {
                if (modo == "compact") TrocarModo("full");
                if (sel == "Config") { AplicarCirculos(); Selecionar(TODOS.First(k => cCirc.Contains(k))); }
                else { Selecionar("Config"); MostrarAba("Geral"); }
            };
            foreach (var ab in new[] { "Geral", "Atu", "Aval", "Sobre" }) { var nome = ab; BT("Tab" + ab).Click += delegate { MostrarAba(nome); }; }
            ((Image)E("SobreLogo")).Source = IconeLogo(104);
            FE("SobreSite").MouseLeftButtonUp += delegate { Abrir(SITE); };
            BT("BSobrePag").Click += delegate { Abrir(PAG); };
            BT("BSobreGit").Click += delegate { Abrir("https://github.com/" + REPO); };
            Txt("SobreVer", "NascimentoDev Hardware Monitor (NDev Bar) · versão " + VERSAO);
        }

        void AplicarCfg()
        {
            foreach (var cb in ((Panel)E("CfgCirc")).Children.OfType<CheckBox>()) cb.IsChecked = cCirc.Contains((string)cb.Tag);
            ((RadioButton)E(cModo == "compact" ? "RComp" : cModo == "mini" ? "RMini" : "RFull")).IsChecked = true;
            ((CheckBox)E("CTop")).IsChecked = cTopo; win.Topmost = cTopo; AtualizarPin();
            ((CheckBox)E("CBoot")).IsChecked = File.Exists(atalho);
            ((CheckBox)E("CAutoUpd")).IsChecked = cAutoUpd; MostrarAba("Geral");
            if (!cAutoUpd) { Txt("UTit", "Aviso automático desligado"); Txt("UDet", "Clique em Verificar agora para procurar versão nova."); }
            cfgPronto = true;
            Selecionar(TODOS.First(k => cCirc.Contains(k))); AplicarCirculos();
            if (cModo != "full") TrocarModo(cModo);
        }

        void MostrarAba(string nome)
        {
            if (sel != "Config") { if (modo == "compact") TrocarModo("full"); Selecionar("Config"); }
            foreach (var ab in new[] { "Geral", "Atu", "Aval", "Sobre" })
            {
                bool on = ab == nome; Vis("Cfg" + ab, on);
                BT("Tab" + ab).Background = B(on ? "#1b3d33" : "#0b211a"); BT("Tab" + ab).Foreground = B(on ? CIANO : TEXTO);
            }
            aba = nome;
            if (nome == "Atu" && updChecado == DateTime.MinValue) VerificarAtualizacao(true);
        }

        // ---------- avaliação ----------
        int avNota = 0;
        void MontarAvaliacao()
        {
            var est = (Panel)E("AvEstrelas");
            var tpl = (ControlTemplate)XamlReader.Parse("<ControlTemplate xmlns=\"http://schemas.microsoft.com/winfx/2006/xaml/presentation\" TargetType=\"Button\"><ContentPresenter Margin=\"{TemplateBinding Padding}\"/></ControlTemplate>");
            for (int k = 1; k <= 5; k++)
            {
                var sb = new Button(); sb.Content = "\u2605"; sb.FontSize = 28; sb.Background = Brushes.Transparent; sb.BorderThickness = new Thickness(0);
                sb.Foreground = B("#2a4a40"); sb.Cursor = Cursors.Hand; sb.Padding = new Thickness(2, 0, 2, 0); sb.Tag = k; sb.Focusable = false; sb.Template = tpl;
                var sbb = sb;
                sb.Click += delegate
                {
                    avNota = (int)sbb.Tag; int i = 0;
                    foreach (Button e in est.Children) { i++; e.Foreground = B(i <= avNota ? "#f5c542" : "#2a4a40"); }
                    Txt("AvNota", F("{0} de 5 · {1}", avNota, AVNOMES[avNota - 1])); Cor("AvNota", SUAVE);
                };
                est.Children.Add(sb);
            }
            BT("AvEnviar").Click += delegate
            {
                if (avNota == 0) { Txt("AvNota", "Escolha de 1 a 5 estrelas antes de continuar"); Cor("AvNota", AMAR); return; }
                int n = avNota;
                string titulo = "Avaliação: " + new string('\u2605', n) + F(" ({0}/5)", n);
                string corpo = F("**Nota:** {0} de 5 ({1})\n\n**Avaliação:**\n{2}\n\n", n, AVNOMES[n - 1], ((TextBox)E("AvTexto")).Text.Trim());
                string nm = ((TextBox)E("AvNome")).Text.Trim(), ct = ((TextBox)E("AvContato")).Text.Trim();
                if (nm != "") corpo += "**Nome:** " + nm + "\n";
                if (ct != "") corpo += "**Contato:** " + ct + "\n";
                corpo += "\n_Enviado pelo programa, versão " + VERSAO + "._";
                Abrir("https://github.com/" + REPO + "/issues/new?labels=avalia%C3%A7%C3%A3o&title=" + Uri.EscapeDataString(titulo) + "&body=" + Uri.EscapeDataString(corpo));
                Msg("Abrindo o GitHub... é só clicar em \"Create\" para publicar. Obrigado!");
            };
        }

        // ---------- atualizações ----------
        static Version VersaoNum(string v)
        {
            try { var s = Regex.Replace(Regex.Replace(v ?? "", "^[vV]", ""), "[^0-9.].*$", ""); if (!s.Contains(".")) s += ".0"; return new Version(s); } catch { return new Version(0, 0); }
        }

        void VerificarAtualizacao(bool manual)
        {
            updChecado = DateTime.Now;
            if (manual) { Txt("UTit", "Verificando..."); Txt("UDet", ""); }
            Fundo(delegate
            {
                var rq = (HttpWebRequest)WebRequest.Create("https://api.github.com/repos/" + REPO + "/releases/latest");
                rq.UserAgent = "NascimentoDev-Hardware-Monitor"; rq.Timeout = 15000;
                string js; using (var rp = rq.GetResponse()) using (var sr = new StreamReader(rp.GetResponseStream(), Encoding.UTF8)) js = sr.ReadToEnd();
                var j = (Dictionary<string, object>)new JavaScriptSerializer().DeserializeObject(js);
                var rel = new Release(); object o;
                rel.Tag = j.TryGetValue("tag_name", out o) ? Convert.ToString(o) : null;
                rel.Body = j.TryGetValue("body", out o) ? Convert.ToString(o) : "";
                if (j.TryGetValue("assets", out o) && o is object[]) rel.Assets = ((object[])o).OfType<Dictionary<string, object>>().ToList();
                return rel;
            }, delegate(object r)
            {
                var rel = r as Release;
                if (rel == null || string.IsNullOrEmpty(rel.Tag)) { Txt("UTit", "Não deu para verificar agora"); Txt("UDet", "Sem internet ou o GitHub não respondeu. Tente de novo mais tarde."); return; }
                if (VersaoNum(rel.Tag) > VersaoNum(VERSAO))
                {
                    upd = rel; string tg = Regex.Replace(rel.Tag, "^v", "");
                    Txt("UTit", F("Versão {0} disponível!", tg)); Cor("UTit", AMAR);
                    Txt("UDet", F("Você está na versão {0}. A atualização leva poucos segundos e o programa reabre sozinho.", VERSAO));
                    Txt("UNotas", Regex.Replace(rel.Body.Replace("**", ""), "(?m)^- ", "• ").Trim()); Vis("UNotasBox", true);
                    BT("BAtualizar").IsEnabled = true; Vis("BUpd", true);
                    if (!updAvisado) { updAvisado = true; Msg(F("Versão nova disponível ({0}). Clique em Atualizar no topo.", rel.Tag), AMAR); }
                }
                else
                {
                    upd = null; Vis("BUpd", false); BT("BAtualizar").IsEnabled = false; Vis("UNotasBox", false);
                    Txt("UTit", "Você está na versão mais nova"); Cor("UTit", CIANO);
                    Txt("UDet", F("Versão {0} · verificado às {1}", VERSAO, DateTime.Now.ToString("HH:mm")));
                }
            });
        }

        void BaixarAtualizacao()
        {
            var rel = upd; if (rel == null) return;
            const string nomeArq = "NDevBar.exe";
            var asset = rel.Assets.FirstOrDefault(a => { object o; return a.TryGetValue("name", out o) && (Convert.ToString(o) == nomeArq || Convert.ToString(o) == "NascimentoDev-Hardware-Monitor.exe"); });
            if (asset == null) { Abrir(PAG); Msg("Abrindo a página para baixar a versão nova."); return; }
            BT("BAtualizar").IsEnabled = false; BT("BVerificar").IsEnabled = false; Vis("UProg", true);
            var U = new Fase(); U.Nome = "baixando"; updF = U;
            updTmp = System.IO.Path.Combine(System.IO.Path.GetTempPath(), "NascimentoDev-upd-" + Guid.NewGuid().ToString("N").Substring(0, 8));
            updArq = System.IO.Path.Combine(updTmp, nomeArq);
            string url = Convert.ToString(asset["browser_download_url"]); long tam = Convert.ToInt64(asset["size"]); string dest = updArq;
            var t = new Thread(delegate()
            {
                try
                {
                    Directory.CreateDirectory(System.IO.Path.GetDirectoryName(dest));
                    var rq = (HttpWebRequest)WebRequest.Create(url); rq.UserAgent = "NascimentoDev-Hardware-Monitor";
                    using (var rp = rq.GetResponse())
                    {
                        long tot = rp.ContentLength > 0 ? rp.ContentLength : tam;
                        using (var inp = rp.GetResponseStream()) using (var o = File.Create(dest))
                        {
                            var buf = new byte[65536]; long lido = 0; int n;
                            while ((n = inp.Read(buf, 0, buf.Length)) > 0) { o.Write(buf, 0, n); lido += n; if (tot > 0) U.Pct = (int)(100 * lido / tot); }
                        }
                    }
                    if (tam > 0 && new FileInfo(dest).Length != tam) throw new Exception("arquivo incompleto");
                    U.Nome = "pronto";
                }
                catch (Exception ex) { U.Erro = ex.Message; U.Nome = "erro"; }
            });
            t.IsBackground = true; t.Start();
        }

        void RenderAtualizacao()
        {
            var U = updF; if (U == null) return;
            switch (U.Nome)
            {
                case "baixando": ((ProgressBar)E("UBar")).Value = U.Pct; Txt("UProgTxt", F("Baixando a versão nova... {0}%", U.Pct)); break;
                case "erro":
                    updF = null; Vis("UProg", false); BT("BAtualizar").IsEnabled = true; BT("BVerificar").IsEnabled = true;
                    Txt("UDet", F("Não deu para baixar ({0}). Tente de novo ou baixe pela página do programa.", U.Erro)); Msg("Falha ao baixar a atualização.", AMAR); break;
                case "pronto":
                    updF = null; ((ProgressBar)E("UBar")).Value = 100; Txt("UProgTxt", "Instalando e reabrindo...");
                    AplicarAtualizacao(); break;
            }
        }

        void AplicarAtualizacao()
        {
            // um script pequeno espera este programa fechar, troca o .exe e abre de novo
            int meuPid = Process.GetCurrentProcess().Id;
            string passo = F("Copy-Item -LiteralPath '{0}' -Destination '{1}' -Force; Start-Process -FilePath '{1}'", updArq, exe);
            string sc = F("Wait-Process -Id {0} -Timeout 30 -ErrorAction SilentlyContinue; Start-Sleep -Milliseconds 500; try {{ {1} }} catch {{ Start-Process '{2}' }}; Start-Sleep 5; Remove-Item -LiteralPath '{3}' -Recurse -Force -ErrorAction SilentlyContinue", meuPid, passo, PAG, updTmp);
            string scArq = System.IO.Path.Combine(updTmp, "aplicar.ps1");
            File.WriteAllText(scArq, sc, new UTF8Encoding(true));
            var psi = new ProcessStartInfo("powershell.exe", "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File \"" + scArq + "\"");
            psi.UseShellExecute = false; psi.CreateNoWindow = true; Process.Start(psi);
            saindo = true; win.Close();
        }
    }
}
