// NascimentoDev Hardware Monitor — coletor de dados (roda numa thread de fundo)
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Net;
using System.Net.NetworkInformation;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using Microsoft.Win32;

namespace ND
{
    public class Proc { public string Nome; public int Qtd; public double Cpu; public double Ram; }
    public class Disco { public string Letra, Nome; public double Tot, Livre; }
    public class Estatico { public string CpuNome = "", GpuNome = ""; public int Nucleos, Threads; public bool TemNv; }

    public class Dados
    {
        public double Cpu, Clock; public int NProc, NThr;
        public double RamTot, RamLivre, RamUso, RamPct, Cache, Commit, CommitLim; public TimeSpan Uptime;
        public double? Gpu; public int? GTemp; public string GFan = "", GClock = "", GPow = "", GDrv = ""; public double VUso, VTot;
        public double Disco, DRead, DWrite; public Disco[] Discos = new Disco[0];
        public bool WifiExiste, WifiUp, CaboUp; public string WifiVel = "", CaboVel = "", Uso = "", Ssid = "", Radio = "";
        public int? Sinal, Canal;
        public double Down, Up; public double[] HistD = new double[0], HistU = new double[0];
        public Proc[] Procs = new Proc[0];
        public string Warp; public string[] Dns = new string[0]; public Dictionary<string, string> Trace;
    }

    public static class Nativo
    {
        [DllImport("ntdll.dll")] public static extern int NtQuerySystemInformation(int c, IntPtr b, int l, out int r);
        [DllImport("psapi.dll")] public static extern bool EmptyWorkingSet(IntPtr h);
        [DllImport("kernel32.dll")] public static extern ulong GetTickCount64();
        [DllImport("kernel32.dll")] public static extern bool GlobalMemoryStatusEx(byte[] b);
        [DllImport("kernel32.dll")] public static extern bool GetLogicalProcessorInformation(IntPtr b, ref int len);
        [DllImport("iphlpapi.dll")] public static extern int GetBestInterface(uint dest, out uint idx);

        public static void Memoria(out double tot, out double livre)
        {
            var ms = new byte[64]; BitConverter.GetBytes(64u).CopyTo(ms, 0); GlobalMemoryStatusEx(ms);
            tot = BitConverter.ToUInt64(ms, 8); livre = BitConverter.ToUInt64(ms, 16);
        }

        public static string Rodar(string exe, string args, int ms)
        {
            try
            {
                var psi = new ProcessStartInfo(exe, args);
                psi.UseShellExecute = false; psi.CreateNoWindow = true;
                psi.RedirectStandardOutput = true; psi.RedirectStandardError = true;
                int cp = CultureInfo.CurrentCulture.TextInfo.OEMCodePage;
                psi.StandardOutputEncoding = Encoding.GetEncoding(cp); psi.StandardErrorEncoding = Encoding.GetEncoding(cp);
                using (var p = Process.Start(psi))
                {
                    var err = p.StandardError.ReadToEndAsync();
                    string o = p.StandardOutput.ReadToEnd();
                    p.WaitForExit(ms);
                    return o + err.Result;
                }
            }
            catch { return null; }
        }
    }

    public static class Coletor
    {
        public static volatile Dados Atual;
        public static volatile Estatico Est;
        public static volatile bool Parar;
        public const string WC = @"C:\Program Files\Cloudflare\Cloudflare WARP\warp-cli.exe";

        public static void Iniciar()
        {
            var t = new Thread(Laco); t.IsBackground = true; t.Priority = ThreadPriority.BelowNormal; t.Name = "coletor"; t.Start();
        }

        static PerformanceCounter Ctr(string c, string n, string i)
        {
            try { var x = new PerformanceCounter(c, n, i ?? "", true); x.NextValue(); return x; } catch { return null; }
        }
        static double V(PerformanceCounter x) { if (x == null) return 0; try { return x.NextValue(); } catch { return 0; } }

        static Regex rVirtual = new Regex("Virtual|VPN|Hyper-V|Loopback|TAP-|WAN Miniport|Bluetooth|Cloudflare|WARP|Pseudo|Teredo|isatap|VMware|VirtualBox|Npcap|Debug|Wintun|WireGuard", RegexOptions.IgnoreCase);
        static Regex rWifi = new Regex(@"Wireless|802\.11|Wi-?Fi", RegexOptions.IgnoreCase);

        public static bool Fisica(NetworkInterface ni)
        {
            if (rVirtual.IsMatch(ni.Description) || rVirtual.IsMatch(ni.Name)) return false;
            return ni.NetworkInterfaceType == NetworkInterfaceType.Ethernet || ni.NetworkInterfaceType == NetworkInterfaceType.Wireless80211 || ni.NetworkInterfaceType == NetworkInterfaceType.GigabitEthernet || ni.NetworkInterfaceType == NetworkInterfaceType.FastEthernetT;
        }
        public static bool EhWifi(NetworkInterface ni) { return ni.NetworkInterfaceType == NetworkInterfaceType.Wireless80211 || rWifi.IsMatch(ni.Description); }
        public static int Indice(NetworkInterface ni) { try { return ni.GetIPProperties().GetIPv4Properties().Index; } catch { return -1; } }
        static string Vel(long bps)
        {
            if (bps <= 0) return "";
            if (bps >= 1000000000) return (bps / 1e9).ToString("0.#", CultureInfo.InvariantCulture) + " Gbps";
            return (bps / 1e6).ToString("0.#", CultureInfo.InvariantCulture) + " Mbps";
        }

        static Estatico LerEstatico()
        {
            var e = new Estatico();
            try { using (var k = Registry.LocalMachine.OpenSubKey(@"HARDWARE\DESCRIPTION\System\CentralProcessor\0")) e.CpuNome = Regex.Replace(Convert.ToString(k.GetValue("ProcessorNameString")), @"\s+", " ").Trim(); } catch { }
            e.Threads = Environment.ProcessorCount; e.Nucleos = e.Threads;
            try
            {
                int len = 0; Nativo.GetLogicalProcessorInformation(IntPtr.Zero, ref len);
                IntPtr b = Marshal.AllocHGlobal(len);
                try
                {
                    if (Nativo.GetLogicalProcessorInformation(b, ref len))
                    {
                        int n = 0, tam = IntPtr.Size == 8 ? 32 : 24;
                        for (int o = 0; o + tam <= len; o += tam) if (Marshal.ReadInt32(b, o + IntPtr.Size) == 0) n++;
                        if (n > 0) e.Nucleos = n;
                    }
                }
                finally { Marshal.FreeHGlobal(b); }
            }
            catch { }
            string nv = Path.Combine(Environment.SystemDirectory, "nvidia-smi.exe");
            e.TemNv = File.Exists(nv);
            if (e.TemNv) { string o = Nativo.Rodar(nv, "--query-gpu=name --format=csv,noheader", 5000); if (!string.IsNullOrEmpty(o)) e.GpuNome = o.Trim().Split('\n')[0].Trim(); }
            if (e.GpuNome == "")
            {
                try
                {
                    using (var c = Registry.LocalMachine.OpenSubKey(@"SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}"))
                        foreach (var s in c.GetSubKeyNames())
                        {
                            if (!Regex.IsMatch(s, @"^\d{4}$")) continue;
                            try
                            {
                                using (var k = c.OpenSubKey(s))
                                {
                                    string d = Convert.ToString(k.GetValue("DriverDesc"));
                                    if (d != "" && !Regex.IsMatch(d, "Basic|Remote|Virtual|Meta")) { e.GpuNome = d; break; }
                                }
                            }
                            catch { }
                        }
                }
                catch { }
            }
            return e;
        }

        // ---------- processos: uma chamada só, igual ao Gerenciador de Tarefas ----------
        static Dictionary<long, long> antP = new Dictionary<long, long>(); static long tAntP = 0; static int tamP = 1 << 20;
        static Proc[] LerProcs(int nuc)
        {
            IntPtr b = IntPtr.Zero; int r;
            while (true)
            {
                b = Marshal.AllocHGlobal(tamP);
                int st = Nativo.NtQuerySystemInformation(5, b, tamP, out r);
                if (st == 0) break;
                Marshal.FreeHGlobal(b); b = IntPtr.Zero;
                if (st != unchecked((int)0xC0000004)) return new Proc[0];
                tamP = Math.Max(tamP * 2, r + 65536);
            }
            long agora = DateTime.UtcNow.Ticks; double dt = tAntP == 0 ? 0 : (agora - tAntP); tAntP = agora;
            var novo = new Dictionary<long, long>(); var ag = new Dictionary<string, Proc>(StringComparer.OrdinalIgnoreCase);
            try
            {
                int off = 0;
                while (true)
                {
                    IntPtr p = new IntPtr(b.ToInt64() + off);
                    int prox = Marshal.ReadInt32(p);
                    long pid = Marshal.ReadIntPtr(p, 80).ToInt64();
                    int len = Marshal.ReadInt16(p, 56) & 0xFFFF; IntPtr nb = Marshal.ReadIntPtr(p, 64);
                    string nome = (pid == 0 || nb == IntPtr.Zero) ? "" : Marshal.PtrToStringUni(nb, len / 2);
                    if (nome.EndsWith(".exe", StringComparison.OrdinalIgnoreCase)) nome = nome.Substring(0, nome.Length - 4);
                    long cpu = Marshal.ReadInt64(p, 40) + Marshal.ReadInt64(p, 48);
                    long ram = Marshal.ReadInt64(p, 8);
                    long chave = (pid << 20) ^ Marshal.ReadInt64(p, 32);
                    novo[chave] = cpu;
                    if (nome.Length > 0 && nome != "System" && nome != "Registry" && nome != "Memory Compression" && nome != "Idle")
                    {
                        double pct = 0; long a;
                        if (dt > 0 && antP.TryGetValue(chave, out a)) pct = Math.Max(0, 100.0 * (cpu - a) / dt / nuc);
                        Proc g; if (!ag.TryGetValue(nome, out g)) { g = new Proc(); g.Nome = nome; ag[nome] = g; }
                        g.Qtd++; g.Cpu += pct; g.Ram += ram;
                    }
                    if (prox == 0) break; off += prox;
                }
            }
            finally { Marshal.FreeHGlobal(b); }
            antP = novo; var res = new Proc[ag.Count]; ag.Values.CopyTo(res, 0); return res;
        }

        static Match M(string s, string re) { return Regex.Match(s ?? "", re, RegexOptions.Multiline); }

        static void Laco()
        {
            var st = LerEstatico(); Est = st;
            int nuc = Environment.ProcessorCount;
            var cCpu = Ctr("Processor", "% Processor Time", "_Total");
            var cPerf = Ctr("Processor Information", "% Processor Performance", "_Total");
            var cFreq = Ctr("Processor Information", "Processor Frequency", "_Total");
            var cNProc = Ctr("System", "Processes", null); var cNThr = Ctr("System", "Threads", null);
            var cCommit = Ctr("Memory", "Committed Bytes", null); var cCLim = Ctr("Memory", "Commit Limit", null);
            var cCN = Ctr("Memory", "Standby Cache Normal Priority Bytes", null); var cCR = Ctr("Memory", "Standby Cache Reserve Bytes", null);
            var cCC = Ctr("Memory", "Standby Cache Core Bytes", null); var cMod = Ctr("Memory", "Modified Page List Bytes", null);
            var cIdle = Ctr("PhysicalDisk", "% Idle Time", "_Total"); var cDR = Ctr("PhysicalDisk", "Disk Read Bytes/sec", "_Total"); var cDW = Ctr("PhysicalDisk", "Disk Write Bytes/sec", "_Total");
            var netC = new List<PerformanceCounter[]>(); var gpuC = new List<PerformanceCounter>();
            var histD = new List<double>(); var histU = new List<double>();
            string nvExe = Path.Combine(Environment.SystemDirectory, "nvidia-smi.exe");
            uint dest8 = BitConverter.ToUInt32(new byte[] { 8, 8, 8, 8 }, 0);

            Dados gAnt = null; Disco[] discos = new Disco[0]; Proc[] procs = null; string wl = "";
            NetworkInterface wifi = null, cabo = null; string uso = "SEM INTERNET";
            string vst = null, vstAnt = "?"; string[] dns = new string[0]; Dictionary<string, string> trace = null;
            int i = 0;
            while (!Parar)
            {
                var t0 = Stopwatch.StartNew();
                try
                {
                    i++; var d = new Dados();
                    // CPU
                    d.Cpu = Math.Min(100, V(cCpu));
                    double fq = V(cFreq); d.Clock = fq * V(cPerf) / 100;
                    d.NProc = (int)V(cNProc); d.NThr = (int)V(cNThr);
                    // RAM
                    double tot, livre; Nativo.Memoria(out tot, out livre);
                    d.RamTot = tot; d.RamLivre = livre; d.RamUso = tot - livre; d.RamPct = tot > 0 ? 100 * d.RamUso / tot : 0;
                    d.Uptime = TimeSpan.FromMilliseconds(Nativo.GetTickCount64());
                    d.Cache = V(cCN) + V(cCR) + V(cCC) + V(cMod);
                    d.Commit = V(cCommit); d.CommitLim = V(cCLim);
                    // GPU (a cada 2 s)
                    if (i % 2 == 0 && gAnt != null)
                    {
                        d.Gpu = gAnt.Gpu; d.GTemp = gAnt.GTemp; d.GFan = gAnt.GFan; d.VUso = gAnt.VUso; d.VTot = gAnt.VTot; d.GClock = gAnt.GClock; d.GPow = gAnt.GPow; d.GDrv = gAnt.GDrv;
                    }
                    else
                    {
                        if (st.TemNv)
                        {
                            string o = Nativo.Rodar(nvExe, "--query-gpu=utilization.gpu,temperature.gpu,fan.speed,memory.used,memory.total,clocks.gr,power.draw,driver_version --format=csv,noheader,nounits", 4000);
                            var nv = Regex.Split((o ?? "").Trim(), @",\s*");
                            double x; int y;
                            if (nv.Length >= 8 && double.TryParse(nv[0], NumberStyles.Float, CultureInfo.InvariantCulture, out x))
                            {
                                d.Gpu = x; if (int.TryParse(nv[1], out y)) d.GTemp = y; d.GFan = nv[2];
                                double.TryParse(nv[3], NumberStyles.Float, CultureInfo.InvariantCulture, out d.VUso);
                                double.TryParse(nv[4], NumberStyles.Float, CultureInfo.InvariantCulture, out d.VTot);
                                d.GClock = nv[5]; d.GPow = nv[6]; d.GDrv = nv[7];
                            }
                        }
                        else
                        {
                            if (i % 30 == 1)
                            {
                                gpuC.Clear();
                                try
                                {
                                    foreach (var n in new PerformanceCounterCategory("GPU Engine").GetInstanceNames())
                                        if (n.Contains("engtype_3D")) { var c = Ctr("GPU Engine", "Utilization Percentage", n); if (c != null) gpuC.Add(c); }
                                }
                                catch { }
                            }
                            if (gpuC.Count > 0) { double s = 0; foreach (var c in gpuC) s += V(c); d.Gpu = Math.Min(100, s); }
                        }
                        gAnt = d;
                    }
                    // Disco
                    d.Disco = Math.Max(0, Math.Min(100, 100 - V(cIdle))); d.DRead = V(cDR); d.DWrite = V(cDW);
                    if (i % 10 == 1)
                    {
                        var l = new List<Disco>();
                        foreach (var dr in DriveInfo.GetDrives())
                        {
                            try
                            {
                                if (dr.DriveType != DriveType.Fixed || !dr.IsReady) continue;
                                var k = new Disco(); k.Letra = dr.Name.TrimEnd('\\'); k.Nome = dr.VolumeLabel; k.Tot = dr.TotalSize; k.Livre = dr.TotalFreeSpace; l.Add(k);
                            }
                            catch { }
                        }
                        discos = l.ToArray();
                    }
                    d.Discos = discos;
                    // Rede: adaptadores e rota (a cada 5 s)
                    if (i % 5 == 1)
                    {
                        wifi = null; cabo = null;
                        NetworkInterface[] nis; try { nis = NetworkInterface.GetAllNetworkInterfaces(); } catch { nis = new NetworkInterface[0]; }
                        foreach (var ni in nis)
                        {
                            if (!Fisica(ni)) continue;
                            if (EhWifi(ni)) { if (wifi == null || (wifi.OperationalStatus != OperationalStatus.Up && ni.OperationalStatus == OperationalStatus.Up)) wifi = ni; }
                            else if (cabo == null || (cabo.OperationalStatus != OperationalStatus.Up && ni.OperationalStatus == OperationalStatus.Up)) cabo = ni;
                        }
                        uint idx;
                        if (Nativo.GetBestInterface(dest8, out idx) != 0) uso = "SEM INTERNET";
                        else if (wifi != null && wifi.OperationalStatus == OperationalStatus.Up && Indice(wifi) == idx) uso = "Wi-Fi";
                        else if (cabo != null && cabo.OperationalStatus == OperationalStatus.Up && Indice(cabo) == idx) uso = "Cabo";
                        else
                        {
                            uso = "SEM INTERNET";
                            foreach (var ni in nis) if (Indice(ni) == idx) { uso = ni.Name; break; }
                        }
                    }
                    d.WifiExiste = wifi != null; d.WifiUp = wifi != null && wifi.OperationalStatus == OperationalStatus.Up;
                    if (d.WifiUp) try { d.WifiVel = Vel(wifi.Speed); } catch { }
                    d.CaboUp = cabo != null && cabo.OperationalStatus == OperationalStatus.Up;
                    if (d.CaboUp) try { d.CaboVel = Vel(cabo.Speed); } catch { }
                    d.Uso = uso;
                    if (i % 3 == 1) wl = d.WifiExiste ? (Nativo.Rodar("netsh.exe", "wlan show interfaces", 4000) ?? "") : "";
                    Match m;
                    m = M(wl, @"^\s*SSID\s*:\s*(.+?)\s*$"); d.Ssid = m.Success ? m.Groups[1].Value : "";
                    m = M(wl, @"^\s*(Sinal|Signal)\s*:\s*(\d+)\s*%"); if (m.Success) d.Sinal = int.Parse(m.Groups[2].Value);
                    m = M(wl, @"^\s*(Canal|Channel)\s*:\s*(\d+)"); if (m.Success) d.Canal = int.Parse(m.Groups[2].Value);
                    m = M(wl, @"^\s*(Tipo de r.dio|Radio type)\s*:\s*(.+?)\s*$"); d.Radio = m.Success ? m.Groups[2].Value : "";
                    if (i % 30 == 1)
                    {
                        netC.Clear();
                        try
                        {
                            foreach (var n in new PerformanceCounterCategory("Network Interface").GetInstanceNames())
                                netC.Add(new[] { Ctr("Network Interface", "Bytes Received/sec", n), Ctr("Network Interface", "Bytes Sent/sec", n) });
                        }
                        catch { }
                    }
                    foreach (var nc in netC) { d.Down += V(nc[0]); d.Up += V(nc[1]); }
                    histD.Add(d.Down); histU.Add(d.Up);
                    while (histD.Count > 60) { histD.RemoveAt(0); histU.RemoveAt(0); }
                    d.HistD = histD.ToArray(); d.HistU = histU.ToArray();
                    // Processos (a cada 2 s)
                    if (i % 2 == 1 || procs == null) procs = LerProcs(nuc);
                    d.Procs = procs;
                    // VPN (WARP) e DNS (a cada 3 s)
                    if (i % 3 == 1)
                    {
                        if (File.Exists(WC))
                        {
                            string o = Nativo.Rodar(WC, "--accept-tos status", 5000);
                            m = M(o, @"Status update:\s*(\w+)"); vst = m.Success ? m.Groups[1].Value : "Desconhecido";
                        }
                        else vst = "NaoInstalado";
                        var ld = new List<string>();
                        try
                        {
                            foreach (var ni in NetworkInterface.GetAllNetworkInterfaces())
                            {
                                if (ni.OperationalStatus != OperationalStatus.Up || ni.NetworkInterfaceType == NetworkInterfaceType.Loopback) continue;
                                foreach (var a in ni.GetIPProperties().DnsAddresses)
                                    if (a.AddressFamily == System.Net.Sockets.AddressFamily.InterNetwork) { string s = a.ToString(); if (!ld.Contains(s)) ld.Add(s); }
                            }
                        }
                        catch { }
                        dns = ld.ToArray();
                    }
                    if (vst != vstAnt || i % 30 == 1)
                    {
                        vstAnt = vst;
                        try
                        {
                            var rq = (HttpWebRequest)WebRequest.Create("https://www.cloudflare.com/cdn-cgi/trace"); rq.Timeout = 8000;
                            string tr; using (var rp = rq.GetResponse()) using (var sr = new StreamReader(rp.GetResponseStream())) tr = sr.ReadToEnd();
                            var tt = new Dictionary<string, string>();
                            foreach (var ln in tr.Split('\n')) { var mm = Regex.Match(ln, @"^(\w+)=(.*)$"); if (mm.Success) tt[mm.Groups[1].Value] = mm.Groups[2].Value.Trim(); }
                            trace = tt;
                        }
                        catch { trace = null; }
                    }
                    d.Warp = vst; d.Dns = dns; d.Trace = trace;
                    Atual = d;
                }
                catch { }
                if (i % 30 == 0) try { Nativo.EmptyWorkingSet(new IntPtr(-1)); } catch { }
                int resto = 1000 - (int)t0.ElapsedMilliseconds;
                if (resto > 20) Thread.Sleep(resto);
            }
        }
    }
}
