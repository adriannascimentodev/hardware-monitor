# NascimentoDev Monitor — gratuito
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
Add-Type @"
using System; using System.Runtime.InteropServices;
public static class Mem { [DllImport("psapi.dll")] public static extern bool EmptyWorkingSet(IntPtr h); }
"@

# =====================================================================
#  COLETOR (roda em segundo plano, nunca trava a janela)
# =====================================================================
$sync = [hashtable]::Synchronized(@{ Parar = $false; Data = $null; Static = $null })
$coletor = {
    param($sync)
    $ErrorActionPreference = 'SilentlyContinue'
    $nuc = [Environment]::ProcessorCount
    $cpuI = Get-CimInstance Win32_Processor | Select-Object -First 1
    $vid  = Get-CimInstance Win32_VideoController | Where-Object { $_.Name -notmatch 'Basic|Remote|Virtual|Meta' } | Select-Object -First 1
    $temNv = [bool](Get-Command nvidia-smi -ErrorAction SilentlyContinue)
    $sync.Static = @{ CpuNome = ($cpuI.Name -replace '\s+', ' ').Trim(); Nucleos = $cpuI.NumberOfCores
                      Threads = $cpuI.NumberOfLogicalProcessors; GpuNome = $vid.Name; TemNv = $temNv }
    $cpuAnt = @{}; $tAnt = Get-Date; $i = 0; $wl = ''; $discos = @()
    $histD = New-Object System.Collections.ArrayList; $histU = New-Object System.Collections.ArrayList
    function Ctr($c, $n, $i = '') { try { $x = New-Object Diagnostics.PerformanceCounter($c, $n, $i, $true); [void]$x.NextValue(); $x } catch { $null } }
    function Val($x) { if ($x) { try { [double]$x.NextValue() } catch { $null } } else { $null } }
    $pc = @{ Cpu = Ctr 'Processor' '% Processor Time' '_Total'; Perf = Ctr 'Processor Information' '% Processor Performance' '_Total'
             Freq = Ctr 'Processor Information' 'Processor Frequency' '_Total'; NProc = Ctr 'System' 'Processes'; NThr = Ctr 'System' 'Threads'
             Commit = Ctr 'Memory' 'Committed Bytes'; CLim = Ctr 'Memory' 'Commit Limit'; CN = Ctr 'Memory' 'Standby Cache Normal Priority Bytes'
             CR = Ctr 'Memory' 'Standby Cache Reserve Bytes'; CC = Ctr 'Memory' 'Standby Cache Core Bytes'; Mod = Ctr 'Memory' 'Modified Page List Bytes'
             Idle = Ctr 'PhysicalDisk' '% Idle Time' '_Total'; DR = Ctr 'PhysicalDisk' 'Disk Read Bytes/sec' '_Total'; DW = Ctr 'PhysicalDisk' 'Disk Write Bytes/sec' '_Total' }
    $netC = @(); $ramTot = [double](Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory; $boot = (Get-CimInstance Win32_OperatingSystem).LastBootUpTime
    try { Add-Type -TypeDefinition @"
using System; using System.Collections.Generic; using System.Runtime.InteropServices;
namespace ND {
public class Proc { public string Nome { get; set; } public int Qtd { get; set; } public double Cpu { get; set; } public double Ram { get; set; } }
public static class Procs {
    [DllImport("ntdll.dll")] static extern int NtQuerySystemInformation(int c, IntPtr b, int l, out int r);
    static Dictionary<long, long> ant = new Dictionary<long, long>(); static long tAnt = 0; static int tam = 1 << 20;
    // Uma chamada só traz nome, tempo de CPU e memória de todos os processos (mesmo método do Gerenciador de Tarefas)
    public static Proc[] Ler(int nuc) {
        IntPtr b = IntPtr.Zero; int r;
        while (true) { b = Marshal.AllocHGlobal(tam); int st = NtQuerySystemInformation(5, b, tam, out r); if (st == 0) break; Marshal.FreeHGlobal(b); b = IntPtr.Zero; if (st != unchecked((int)0xC0000004)) return new Proc[0]; tam = Math.Max(tam * 2, r + 65536); }
        long agora = DateTime.UtcNow.Ticks; double dt = tAnt == 0 ? 0 : (agora - tAnt); tAnt = agora;
        var novo = new Dictionary<long, long>(); var ag = new Dictionary<string, Proc>(StringComparer.OrdinalIgnoreCase);
        try {
            int off = 0;
            while (true) {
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
                if (nome.Length > 0 && nome != "System" && nome != "Registry" && nome != "Memory Compression" && nome != "Idle") {
                    double pct = 0; long a; if (dt > 0 && ant.TryGetValue(chave, out a)) pct = Math.Max(0, 100.0 * (cpu - a) / dt / nuc);
                    Proc g; if (!ag.TryGetValue(nome, out g)) { g = new Proc { Nome = nome }; ag[nome] = g; }
                    g.Qtd++; g.Cpu += pct; g.Ram += ram;
                }
                if (prox == 0) break; off += prox;
            }
        } finally { Marshal.FreeHGlobal(b); }
        ant = novo; var res = new Proc[ag.Count]; ag.Values.CopyTo(res, 0); return res;
    }
}}
"@ } catch {}
    Add-Type -Namespace ND -Name K -MemberDefinition '[DllImport("kernel32.dll")] public static extern bool GlobalMemoryStatusEx(byte[] b); [DllImport("psapi.dll")] public static extern bool EmptyWorkingSet(IntPtr h);'
    while (-not $sync.Parar) {
        try {
            $i++; $d = @{}
            # CPU
            $d.Cpu = [math]::Min(100, (Val $pc.Cpu))
            $fq = Val $pc.Freq; $d.Clock = if ($fq) { $fq * (Val $pc.Perf) / 100 } else { $cpuI.CurrentClockSpeed }
            $d.NProc = [int](Val $pc.NProc); $d.NThr = [int](Val $pc.NThr)
            # RAM
            $ms = New-Object byte[] 64; [BitConverter]::GetBytes([uint32]64).CopyTo($ms, 0); [void][ND.K]::GlobalMemoryStatusEx($ms)
            $d.RamTot = [double][BitConverter]::ToUInt64($ms, 8); $d.RamLivre = [double][BitConverter]::ToUInt64($ms, 16)
            $d.RamUso = $d.RamTot - $d.RamLivre; $d.RamPct = 100 * $d.RamUso / $d.RamTot
            $d.Uptime = (Get-Date) - $boot
            $d.Cache = (Val $pc.CN) + (Val $pc.CR) + (Val $pc.CC) + (Val $pc.Mod)
            $d.Commit = Val $pc.Commit; $d.CommitLim = Val $pc.CLim
            # GPU
            if ($i % 2 -eq 0 -and $gAnt) { foreach ($k in $gAnt.Keys) { $d[$k] = $gAnt[$k] } } elseif ($temNv) {
                $nv = (& nvidia-smi --query-gpu=utilization.gpu,temperature.gpu,fan.speed,memory.used,memory.total,clocks.gr,power.draw,driver_version --format=csv,noheader,nounits) -split ',\s*'
                if ($nv.Count -ge 8) {
                    $d.Gpu = [double]$nv[0]; $d.GTemp = [int]$nv[1]; $d.GFan = $nv[2]; $d.VUso = [double]$nv[3]; $d.VTot = [double]$nv[4]
                    $d.GClock = $nv[5]; $d.GPow = $nv[6]; $d.GDrv = $nv[7]
                }
            } else {
                $sum = (Get-CimInstance Win32_PerfFormattedData_GPUPerformanceCounters_GPUEngine | Where-Object { $_.Name -match 'engtype_3D' } | Measure-Object UtilizationPercentage -Sum).Sum
                if ($null -ne $sum) { $d.Gpu = [math]::Min(100, $sum) }
            }
            if ($i % 2 -eq 1) { $gAnt = @{}; foreach ($k in 'Gpu','GTemp','GFan','VUso','VTot','GClock','GPow','GDrv') { if ($d.ContainsKey($k)) { $gAnt[$k] = $d[$k] } } }
            # Disco
            $d.Disco = [math]::Max(0, [math]::Min(100, 100 - (Val $pc.Idle))); $d.DRead = Val $pc.DR; $d.DWrite = Val $pc.DW
            if ($i % 10 -eq 1) {
                $discos = @(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' | ForEach-Object {
                    @{ Letra = $_.DeviceID; Nome = $_.VolumeName; Tot = [double]$_.Size; Livre = [double]$_.FreeSpace } })
            }
            $d.Discos = $discos
            # Rede
            if ($i % 5 -eq 1) { $ads = Get-NetAdapter -Physical
            $wifi = $ads | Where-Object { $_.NdisPhysicalMedium -eq 9 -or $_.InterfaceDescription -match 'Wireless|802\.11|Wi-?Fi' } | Select-Object -First 1
            $cabo = $ads | Where-Object { $_.NdisPhysicalMedium -eq 14 -and $_.InterfaceDescription -notmatch 'Wireless|802\.11' } | Select-Object -First 1
            $rota = Get-NetRoute -DestinationPrefix '0.0.0.0/0' | ForEach-Object {
                $ip = Get-NetIPInterface -InterfaceIndex $_.ifIndex -AddressFamily IPv4
                if ($ip -and $ip.ConnectionState -eq 'Connected') { [pscustomobject]@{ Idx = $_.ifIndex; Custo = $_.RouteMetric + $ip.InterfaceMetric } }
            } | Sort-Object Custo | Select-Object -First 1 }
            $d.WifiExiste = [bool]$wifi; $d.WifiUp = ($wifi -and $wifi.Status -eq 'Up'); $d.WifiVel = "$($wifi.LinkSpeed)"
            $d.CaboUp = ($cabo -and $cabo.Status -eq 'Up'); $d.CaboVel = "$($cabo.LinkSpeed)"
            $d.Uso = if (-not $rota) { 'SEM INTERNET' } elseif ($wifi -and $rota.Idx -eq $wifi.ifIndex) { 'Wi-Fi' } elseif ($cabo -and $rota.Idx -eq $cabo.ifIndex) { 'Cabo' } else { "$((Get-NetAdapter -InterfaceIndex $rota.Idx).Name)" }
            if ($i % 3 -eq 1) { $wl = netsh wlan show interfaces | Out-String }
            $d.Ssid = if ($wl -match '(?m)^\s*SSID\s*:\s*(.+?)\s*$') { $Matches[1] } else { '' }
            $d.Sinal = if ($wl -match '(?m)^\s*(Sinal|Signal)\s*:\s*(\d+)\s*%') { [int]$Matches[2] } else { $null }
            $d.Canal = if ($wl -match '(?m)^\s*(Canal|Channel)\s*:\s*(\d+)') { [int]$Matches[2] } else { $null }
            $d.Radio = if ($wl -match '(?m)^\s*(Tipo de r.dio|Radio type)\s*:\s*(.+?)\s*$') { $Matches[2] } else { '' }
            if ($i % 30 -eq 1) { $netC = @(foreach ($n in (New-Object Diagnostics.PerformanceCounterCategory('Network Interface')).GetInstanceNames()) { @((Ctr 'Network Interface' 'Bytes Received/sec' $n), (Ctr 'Network Interface' 'Bytes Sent/sec' $n)) }) }
            $d.Down = 0.0; $d.Up = 0.0; foreach ($nc in $netC) { $d.Down += [double](Val $nc[0]); $d.Up += [double](Val $nc[1]) }
            [void]$histD.Add($d.Down); [void]$histU.Add($d.Up)
            while ($histD.Count -gt 60) { $histD.RemoveAt(0); $histU.RemoveAt(0) }
            $d.HistD = @($histD); $d.HistU = @($histU)
            # Processos
            if ($i % 2 -eq 1 -or -not $procsAnt) { if (([System.Management.Automation.PSTypeName]'ND.Procs').Type -and [IntPtr]::Size -eq 8) { $procsAnt = [ND.Procs]::Ler($nuc) } else {
                $agora = Get-Date; $dt = [math]::Max(0.2, ($agora - $tAnt).TotalSeconds); $novo = @{}; $ag = @{}
                foreach ($p in [Diagnostics.Process]::GetProcesses()) {
                    $nm = $p.ProcessName
                    if ($nm -eq 'Idle' -or $nm -eq 'System' -or $nm -eq 'Memory Compression' -or $nm -eq 'Registry') { $p.Dispose(); continue }
                    $pct = 0.0; try { $tt = $p.TotalProcessorTime.TotalSeconds; $novo[$p.Id] = $tt; if ($cpuAnt.ContainsKey($p.Id)) { $pct = 100 * ($tt - $cpuAnt[$p.Id]) / $dt / $nuc } } catch {}
                    $g = $ag[$nm]; if (-not $g) { $g = [double[]](0, 0, 0); $ag[$nm] = $g }
                    $g[0]++; $g[1] += $pct; $g[2] += $p.WorkingSet64; $p.Dispose()
                }
                $cpuAnt = $novo; $tAnt = $agora
                $procsAnt = @(foreach ($k in $ag.Keys) { $g = $ag[$k]; [pscustomobject]@{ Nome = $k; Qtd = [int]$g[0]; Cpu = [math]::Max(0, $g[1]); Ram = $g[2] } })
            } }
            $d.Procs = $procsAnt
            # VPN (WARP) e DNS do bloqueador
            if ($i % 3 -eq 1) {
                $wc = "$env:ProgramFiles\Cloudflare\Cloudflare WARP\warp-cli.exe"
                if (Test-Path $wc) { $o = (& $wc --accept-tos status 2>&1 | Out-String); $vst = if ($o -match 'Status update:\s*(\w+)') { $Matches[1] } else { 'Desconhecido' } } else { $vst = 'NaoInstalado' }
                $dns = @(Get-DnsClientServerAddress -AddressFamily IPv4 | Where-Object { $_.ServerAddresses } | ForEach-Object { $_.ServerAddresses })
            }
            if ($vst -ne $vstAnt -or $i % 30 -eq 1) { $vstAnt = $vst; try { $tr = (New-Object Net.WebClient).DownloadString('https://www.cloudflare.com/cdn-cgi/trace'); $trace = @{}; foreach ($l in $tr -split "`n") { if ($l -match '^(\w+)=(.*)$') { $trace[$Matches[1]] = $Matches[2].Trim() } } } catch { $trace = $null } }
            $d.Warp = $vst; $d.Dns = $dns; $d.Trace = $trace
            $sync.Data = $d
        } catch { $sync.Erro = "$_" }
        if ($i % 30 -eq 0) { try { [void][ND.K]::EmptyWorkingSet([IntPtr](-1)) } catch {} }
        Start-Sleep -Milliseconds 1000
    }
}
$rs = [runspacefactory]::CreateRunspace(); $rs.Open()
$psCol = [powershell]::Create(); $psCol.Runspace = $rs
[void]$psCol.AddScript($coletor).AddArgument($sync); [void]$psCol.BeginInvoke()

# =====================================================================
#  INTERFACE
# =====================================================================
[xml]$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="NascimentoDev Hardware Monitor" WindowStyle="None" AllowsTransparency="True" Background="Transparent"
        ResizeMode="NoResize" SizeToContent="WidthAndHeight" Topmost="True" ShowInTaskbar="True"
        FontFamily="Segoe UI" FontSize="12" Foreground="#e9fff7" UseLayoutRounding="True"
        TextOptions.TextFormattingMode="Display">
  <Window.Resources>
    <Style TargetType="ToolTip">
      <Setter Property="Background" Value="#123128"/><Setter Property="Foreground" Value="#e9fff7"/>
      <Setter Property="BorderBrush" Value="#38f5c8"/><Setter Property="Padding" Value="8,5"/><Setter Property="FontSize" Value="11.5"/>
    </Style>
    <Style x:Key="Btn" TargetType="Button">
      <Setter Property="Foreground" Value="#e9fff7"/><Setter Property="Background" Value="#0b211a"/>
      <Setter Property="Cursor" Value="Hand"/><Setter Property="FontSize" Value="13"/><Setter Property="Focusable" Value="False"/>
      <Setter Property="ToolTipService.InitialShowDelay" Value="250"/>
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="Button">
          <Border x:Name="b" Background="{TemplateBinding Background}" CornerRadius="9">
            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="#1b3d33"/></Trigger>
            <Trigger Property="IsPressed" Value="True"><Setter TargetName="b" Property="Opacity" Value="0.6"/></Trigger><Trigger Property="IsEnabled" Value="False"><Setter TargetName="b" Property="Opacity" Value="0.4"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="BtnPri" TargetType="Button" BasedOn="{StaticResource Btn}">
      <Setter Property="Background" Value="#38f5c8"/><Setter Property="Foreground" Value="#04110d"/><Setter Property="FontWeight" Value="Bold"/>
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="Button">
          <Border x:Name="b" Background="{TemplateBinding Background}" CornerRadius="9">
            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="#7dffe0"/></Trigger>
            <Trigger Property="IsPressed" Value="True"><Setter TargetName="b" Property="Opacity" Value="0.7"/></Trigger><Trigger Property="IsEnabled" Value="False"><Setter TargetName="b" Property="Opacity" Value="0.3"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Campo" TargetType="TextBox"><Setter Property="Background" Value="#0b211a"/><Setter Property="Foreground" Value="#e9fff7"/><Setter Property="BorderBrush" Value="#24584a"/><Setter Property="Padding" Value="6,4"/><Setter Property="CaretBrush" Value="#38f5c8"/><Setter Property="FontSize" Value="12"/></Style>
    <Style x:Key="Rot" TargetType="TextBlock"><Setter Property="Foreground" Value="#7fa89b"/><Setter Property="FontSize" Value="11"/></Style>
    <Style x:Key="Val" TargetType="TextBlock"><Setter Property="FontWeight" Value="SemiBold"/><Setter Property="FontSize" Value="13"/><Setter Property="Margin" Value="0,1,0,8"/></Style>
    <Style x:Key="Big" TargetType="TextBlock"><Setter Property="FontWeight" Value="SemiBold"/><Setter Property="FontSize" Value="22"/><Setter Property="HorizontalAlignment" Value="Center"/></Style>
    <Style x:Key="Card" TargetType="Border"><Setter Property="Background" Value="#123128"/><Setter Property="CornerRadius" Value="10"/><Setter Property="Padding" Value="12,8"/><Setter Property="Margin" Value="0,0,0,8"/></Style>
    <Style TargetType="GridViewColumnHeader">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="ToolTip" Value="Clique para ordenar (clique de novo para inverter)"/>
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="GridViewColumnHeader">
          <Border x:Name="b" Background="Transparent" Padding="6,4" BorderBrush="#1b3d33" BorderThickness="0,0,0,1">
            <TextBlock Text="{TemplateBinding Content}" Foreground="#7fa89b" FontWeight="SemiBold" FontSize="11"/></Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="#123128"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ListViewItem">
      <Setter Property="Foreground" Value="#e9fff7"/>
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="ListViewItem">
          <Border x:Name="b" Background="Transparent" CornerRadius="6" Padding="0,3">
            <GridViewRowPresenter/></Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="#123128"/></Trigger>
            <Trigger Property="IsSelected" Value="True"><Setter TargetName="b" Property="Background" Value="#1b3d33"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ListView">
      <Setter Property="Background" Value="Transparent"/><Setter Property="BorderThickness" Value="0"/>
      <Setter Property="ScrollViewer.HorizontalScrollBarVisibility" Value="Disabled"/>
    </Style>
  </Window.Resources>

  <Grid>
    <!-- ================= PAINEL COMPLETO ================= -->
    <Border x:Name="Full" Width="500" Background="#04110d" CornerRadius="18" BorderBrush="#1b3d33" BorderThickness="1">
      <Grid>
        <Grid.RowDefinitions>
          <RowDefinition Height="56"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/>
          <RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>

        <Grid x:Name="Cab" Background="Transparent" ToolTip="Arraste para mover">
          <StackPanel Orientation="Horizontal" Margin="16,0,0,0" VerticalAlignment="Center">
            <Grid x:Name="LogoCab" Width="30" Height="30" Cursor="Hand" Background="Transparent" ToolTip="Conheça a NascimentoDev (abre o site)">
              <Border BorderBrush="#38f5c8" BorderThickness="1.6" CornerRadius="7"/>
              <TextBlock Text="N" FontFamily="Georgia" FontWeight="Bold" FontSize="17" Foreground="#38f5c8" HorizontalAlignment="Center" VerticalAlignment="Center" Margin="0,1,0,0"/>
              <Ellipse Width="5" Height="5" Fill="#e0461b" HorizontalAlignment="Right" VerticalAlignment="Bottom" Margin="0,0,4,4"/>
            </Grid>
            <StackPanel Margin="10,0,0,0" VerticalAlignment="Center">
              <TextBlock FontSize="15" FontWeight="Bold"><Run Text="Nascimento"/><Run Text="Dev" Foreground="#38f5c8"/></TextBlock>
              <TextBlock Text="// hardware monitor" FontFamily="Consolas" FontSize="10" Foreground="#38f5c8" Margin="1,-1,0,0"/>
            </StackPanel>
          </StackPanel>
          <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,0,12,0" VerticalAlignment="Center">
            <Button x:Name="BUpd" Style="{StaticResource Btn}" Background="#3a2a08" Visibility="Collapsed" Height="28" Width="92" Margin="2,0" Padding="8,0" FontSize="11.5" Foreground="#f5c038" ToolTip="Tem versão nova! Clique para ver."><TextBlock><Run Text="&#xE896;" FontFamily="Segoe MDL2 Assets"/><Run Text=" Atualizar"/></TextBlock></Button>
            <Button x:Name="BAval" Style="{StaticResource Btn}" Background="Transparent" Width="32" Height="28" Margin="2,0" Content="&#xE734;" FontFamily="Segoe MDL2 Assets" FontSize="12" Foreground="#f5c542" ToolTip="Avaliar o programa (estrelas e comentário)"/>
            <Button x:Name="BPin" Style="{StaticResource Btn}" Background="Transparent" Width="32" Height="28" Margin="2,0" Content="&#xE718;" FontFamily="Segoe MDL2 Assets" FontSize="12" Foreground="#38f5c8" ToolTip="Fixar sempre por cima das outras janelas (ligado)"/>
            <Button x:Name="BCfg" Style="{StaticResource Btn}" Background="Transparent" Width="32" Height="28" Margin="2,0" Content="&#xE713;" FontFamily="Segoe MDL2 Assets" FontSize="12" ToolTip="Configurações"/>
            <Button x:Name="BComp" Style="{StaticResource Btn}" Background="Transparent" Width="32" Height="28" Margin="2,0" Content="&#xE73F;" FontFamily="Segoe MDL2 Assets" FontSize="12" ToolTip="Modo compacto: mostrar só os círculos (clique de novo para abrir tudo)"/>
            <Button x:Name="BMin" Style="{StaticResource Btn}" Background="Transparent" Width="32" Height="28" Margin="2,0" Content="&#xE921;" FontFamily="Segoe MDL2 Assets" FontSize="12" ToolTip="Virar barra mínima"/>
            <Button x:Name="BFechar" Style="{StaticResource Btn}" Background="Transparent" Width="32" Height="28" Margin="2,0" Content="&#xE8BB;" FontFamily="Segoe MDL2 Assets" FontSize="12" ToolTip="Fechar o monitor"/>
          </StackPanel>
        </Grid>

        <UniformGrid x:Name="Gauges" Grid.Row="1" Columns="6" Margin="12,2,12,0"/>

        <Border x:Name="ResBox" Grid.Row="2" Visibility="Collapsed" Background="#0b211a" CornerRadius="10" Margin="12,0,12,12" Padding="12,8" ToolTip="Resumo do círculo selecionado (clique em outro círculo para trocar)">
          <TextBlock x:Name="Resumo" FontWeight="SemiBold" FontSize="12.5" HorizontalAlignment="Center" TextTrimming="CharacterEllipsis"/>
        </Border>
        <Border x:Name="Det" Grid.Row="2" Height="372" Background="#0b211a" CornerRadius="12" Margin="12,0,12,0" Padding="14,12">
          <Grid>
            <!-- REDE -->
            <StackPanel x:Name="PRede">
              <Border Style="{StaticResource Card}" ToolTip="Adaptador Wi-Fi (USB)">
                <Grid><Grid.ColumnDefinitions><ColumnDefinition Width="18"/><ColumnDefinition/></Grid.ColumnDefinitions>
                  <Ellipse x:Name="WDot" Width="10" Height="10" VerticalAlignment="Top" Margin="0,4,0,0"/>
                  <StackPanel Grid.Column="1"><TextBlock x:Name="WTit" FontWeight="SemiBold" FontSize="13"/><TextBlock x:Name="WDet" Style="{StaticResource Rot}" Margin="0,2,0,0"/></StackPanel>
                </Grid>
              </Border>
              <Border Style="{StaticResource Card}" ToolTip="Placa de rede com cabo">
                <Grid><Grid.ColumnDefinitions><ColumnDefinition Width="18"/><ColumnDefinition/></Grid.ColumnDefinitions>
                  <Ellipse x:Name="CDot" Width="10" Height="10" VerticalAlignment="Top" Margin="0,4,0,0"/>
                  <StackPanel Grid.Column="1"><TextBlock x:Name="CTit" FontWeight="SemiBold" FontSize="13"/><TextBlock x:Name="CDet" Style="{StaticResource Rot}" Margin="0,2,0,0"/></StackPanel>
                </Grid>
              </Border>
              <TextBlock x:Name="NUso" FontWeight="Bold" FontSize="13" Foreground="#f5c038" Margin="2,0,0,8" ToolTip="O Windows usa a conexão de menor métrica. Se ela cair, passa para a outra."/>
              <Grid Margin="0,0,0,6"><Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition/></Grid.ColumnDefinitions>
                <StackPanel ToolTip="Velocidade de download agora"><TextBlock x:Name="NDown" Style="{StaticResource Big}" Foreground="#38f5c8"/><TextBlock Text="↓ download" Style="{StaticResource Rot}" HorizontalAlignment="Center"/></StackPanel>
                <StackPanel Grid.Column="1" ToolTip="Velocidade de upload agora"><TextBlock x:Name="NUp" Style="{StaticResource Big}"/><TextBlock Text="↑ upload" Style="{StaticResource Rot}" HorizontalAlignment="Center"/></StackPanel>
              </Grid>
              <Border Background="#04110d" CornerRadius="8" Height="52" ToolTip="Tráfego dos últimos 60 segundos (ciano = download, cinza = upload)">
                <Canvas x:Name="Graf" ClipToBounds="True" Margin="6,4">
                  <Polyline x:Name="GUp" Stroke="#7fa89b" StrokeThickness="1"/>
                  <Polyline x:Name="GDown" Stroke="#38f5c8" StrokeThickness="1.6"/>
                </Canvas>
              </Border>
              <UniformGrid Columns="2" Margin="0,8,0,0">
                <Button x:Name="BIrVpn" Style="{StaticResource Btn}" Background="#123128" Height="34" Margin="0,0,4,0" FontSize="12" FontWeight="SemiBold" ToolTip="VPN grátis (Cloudflare WARP): instalar, ligar e desligar">
                  <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE72E;" FontFamily="Segoe MDL2 Assets" Foreground="#38f5c8" VerticalAlignment="Center" Margin="0,0,8,0"/><TextBlock x:Name="TVpnBtn" Text="VPN"/></StackPanel></Button>
                <Button x:Name="BIrAds" Style="{StaticResource Btn}" Background="#123128" Height="34" Margin="4,0,0,0" FontSize="12" FontWeight="SemiBold" ToolTip="Bloqueador de anúncios para o PC inteiro (AdGuard DNS)">
                  <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE8F8;" FontFamily="Segoe MDL2 Assets" Foreground="#38f5c8" VerticalAlignment="Center" Margin="0,0,8,0"/><TextBlock x:Name="TAdsBtn" Text="Bloqueador"/></StackPanel></Button>
              </UniformGrid>
            </StackPanel>

            <!-- VPN -->
            <ScrollViewer x:Name="PVpn" Visibility="Collapsed" VerticalScrollBarVisibility="Auto">
            <StackPanel>
              <Button x:Name="BVoltaVpn" Style="{StaticResource Btn}" Background="Transparent" HorizontalAlignment="Left" Padding="0" Height="24" FontSize="11.5" Foreground="#7fa89b" Content="‹  voltar para Rede" ToolTip="Voltar para a tela de Rede"/>
              <TextBlock Text="VPN grátis" FontWeight="Bold" FontSize="16" Margin="0,4,0,2"/>
              <TextBlock Style="{StaticResource Rot}" TextWrapping="Wrap" Text="Esconde seu IP real e criptografa tudo o que você acessa (ótimo em Wi-Fi público)."/>
              <Border Style="{StaticResource Card}" Margin="0,10,0,8">
                <Grid><Grid.ColumnDefinitions><ColumnDefinition Width="18"/><ColumnDefinition/></Grid.ColumnDefinitions>
                  <Ellipse x:Name="VDot" Width="10" Height="10" VerticalAlignment="Top" Margin="0,4,0,0" Fill="#7fa89b"/>
                  <StackPanel Grid.Column="1"><TextBlock x:Name="VTit" FontWeight="SemiBold" FontSize="13" Text="Verificando..."/><TextBlock x:Name="VDet" Style="{StaticResource Rot}" TextWrapping="Wrap" Margin="0,2,0,0"/>
                    <TextBlock x:Name="VSrv" TextWrapping="Wrap" Margin="0,6,0,0" FontSize="12"/><TextBlock x:Name="VIp" Style="{StaticResource Rot}" TextWrapping="Wrap" Margin="0,2,0,0"/></StackPanel>
                </Grid>
              </Border>
              <StackPanel x:Name="VProg" Visibility="Collapsed" Margin="0,0,0,8">
                <ProgressBar x:Name="VBar" Height="10" Minimum="0" Maximum="100" Foreground="#38f5c8" Background="#04110d" BorderThickness="0"/>
                <TextBlock x:Name="VProgTxt" Style="{StaticResource Rot}" Margin="0,4,0,0"/>
              </StackPanel>
              <Button x:Name="BVpn" Style="{StaticResource BtnPri}" Height="40" FontSize="14" Content="..."/>
              <TextBlock Text="Como usar" FontWeight="SemiBold" FontSize="12.5" Margin="0,12,0,4"/>
              <TextBlock Style="{StaticResource Rot}" TextWrapping="Wrap" Text="1. Clique em Ligar VPN e espere a bolinha ficar ciano (uns 5 segundos)."/>
              <TextBlock Style="{StaticResource Rot}" TextWrapping="Wrap" Text="2. Pronto: navegador, apps e jogos passam pelo servidor da Cloudflare. Os sites veem o IP dele, não o seu."/>
              <TextBlock Style="{StaticResource Rot}" TextWrapping="Wrap" Text="3. Para voltar ao normal, clique em Desligar VPN."/>
              <TextBlock Style="{StaticResource Rot}" TextWrapping="Wrap" Margin="0,6,0,0" Text="O servidor é escolhido sozinho: o da Cloudflare mais perto de você. A versão grátis não deixa escolher outro país."/>
              <TextBlock Style="{StaticResource Rot}" TextWrapping="Wrap" Margin="0,8,0,0" FontSize="10.5" Text="Usa a rede gratuita Cloudflare WARP; o NascimentoDev só instala e controla. Cloudflare e WARP são marcas da Cloudflare, Inc. Este programa não é afiliado à Cloudflare."/>
            </StackPanel>
            </ScrollViewer>
            <!-- BLOQUEADOR -->
            <ScrollViewer x:Name="PAds" Visibility="Collapsed" VerticalScrollBarVisibility="Auto"><StackPanel>
              <Button x:Name="BVoltaAds" Style="{StaticResource Btn}" Background="Transparent" HorizontalAlignment="Left" Padding="0" Height="24" FontSize="11.5" Foreground="#7fa89b" Content="‹  voltar para Rede" ToolTip="Voltar para a tela de Rede"/>
              <TextBlock Text="Bloqueador de anúncios" FontWeight="Bold" FontSize="16" Margin="0,6,0,2"/>
              <TextBlock Style="{StaticResource Rot}" TextWrapping="Wrap" Text="Bloqueia anúncios e rastreadores no PC inteiro (navegadores, apps e jogos) trocando o DNS para o AdGuard DNS, gratuito. Não instala nada."/>
              <Border Style="{StaticResource Card}" Margin="0,12,0,10">
                <Grid><Grid.ColumnDefinitions><ColumnDefinition Width="18"/><ColumnDefinition/></Grid.ColumnDefinitions>
                  <Ellipse x:Name="ADot" Width="10" Height="10" VerticalAlignment="Top" Margin="0,4,0,0" Fill="#7fa89b"/>
                  <StackPanel Grid.Column="1"><TextBlock x:Name="ATit" FontWeight="SemiBold" FontSize="13" Text="Verificando..."/><TextBlock x:Name="ADet" Style="{StaticResource Rot}" TextWrapping="Wrap" Margin="0,2,0,0"/></StackPanel>
                </Grid>
              </Border>
              <Button x:Name="BAds" Style="{StaticResource BtnPri}" Height="40" FontSize="14" Content="..."/>
              <TextBlock Style="{StaticResource Rot}" TextWrapping="Wrap" Margin="0,10,0,0" FontSize="10.5" Text="Ligar e desligar pede permissão de administrador. Anúncios do YouTube não são bloqueados por DNS. Com a VPN ligada, ela usa o DNS dela. Ao desligar, volta o DNS que você usava antes."/>
            </StackPanel></ScrollViewer>

            <!-- RAM -->
            <Grid x:Name="PRam" Visibility="Collapsed">
              <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
              <UniformGrid Columns="4">
                <StackPanel ToolTip="Memória ocupada pelos programas agora"><TextBlock Text="Em uso" Style="{StaticResource Rot}"/><TextBlock x:Name="RUso" Style="{StaticResource Val}"/></StackPanel>
                <StackPanel ToolTip="Memória livre para novos programas"><TextBlock Text="Livre" Style="{StaticResource Rot}"/><TextBlock x:Name="RDisp" Style="{StaticResource Val}"/></StackPanel>
                <StackPanel ToolTip="Arquivos guardados na memória para abrir mais rápido (o Windows libera sozinho quando precisa)"><TextBlock Text="Em cache" Style="{StaticResource Rot}"/><TextBlock x:Name="RCache" Style="{StaticResource Val}"/></StackPanel>
                <StackPanel ToolTip="Memória prometida aos programas (RAM + arquivo de paginação)"><TextBlock Text="Comprometida" Style="{StaticResource Rot}"/><TextBlock x:Name="RComm" Style="{StaticResource Val}"/></StackPanel>
              </UniformGrid>
              <ListView x:Name="LRam" Grid.Row="1">
                <ListView.View><GridView>
                  <GridViewColumn Header="Programa" Width="190" DisplayMemberBinding="{Binding Nome}"/>
                  <GridViewColumn Header="CPU" Width="62" DisplayMemberBinding="{Binding CpuTxt}"/>
                  <GridViewColumn Header="RAM ▼" Width="80" DisplayMemberBinding="{Binding RamTxt}"/>
                </GridView></ListView.View>
              </ListView>
              <Button x:Name="BMatarRam" Grid.Row="2" Style="{StaticResource Btn}" Background="#123128" Foreground="#ff5a4e" Height="32" Margin="0,8,0,0" Content="Finalizar programa selecionado" FontSize="12" FontWeight="SemiBold" ToolTip="Fecha à força o programa marcado na lista (todas as janelas dele)"/>
            </Grid>

            <!-- CPU -->
            <Grid x:Name="PCpu" Visibility="Collapsed">
              <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
              <TextBlock x:Name="CNome" FontWeight="SemiBold" FontSize="12.5" Margin="0,0,0,6" TextTrimming="CharacterEllipsis"/>
              <UniformGrid Grid.Row="1" Columns="4">
                <StackPanel ToolTip="Velocidade atual do processador"><TextBlock Text="Velocidade" Style="{StaticResource Rot}"/><TextBlock x:Name="CClock" Style="{StaticResource Val}"/></StackPanel>
                <StackPanel ToolTip="Núcleos físicos / núcleos lógicos (threads)"><TextBlock Text="Núcleos" Style="{StaticResource Rot}"/><TextBlock x:Name="CNuc" Style="{StaticResource Val}"/></StackPanel>
                <StackPanel ToolTip="Programas e processos rodando agora"><TextBlock Text="Processos" Style="{StaticResource Rot}"/><TextBlock x:Name="CProc" Style="{StaticResource Val}"/></StackPanel>
                <StackPanel ToolTip="Tempo desde que o PC foi ligado"><TextBlock Text="Ligado há" Style="{StaticResource Rot}"/><TextBlock x:Name="CUp" Style="{StaticResource Val}"/></StackPanel>
              </UniformGrid>
              <ListView x:Name="LCpu" Grid.Row="2">
                <ListView.View><GridView>
                  <GridViewColumn Header="Programa" Width="190" DisplayMemberBinding="{Binding Nome}"/>
                  <GridViewColumn Header="CPU ▼" Width="62" DisplayMemberBinding="{Binding CpuTxt}"/>
                  <GridViewColumn Header="RAM" Width="80" DisplayMemberBinding="{Binding RamTxt}"/>
                </GridView></ListView.View>
              </ListView>
              <Button x:Name="BMatarCpu" Grid.Row="3" Style="{StaticResource Btn}" Background="#123128" Foreground="#ff5a4e" Height="32" Margin="0,8,0,0" Content="Finalizar programa selecionado" FontSize="12" FontWeight="SemiBold" ToolTip="Fecha à força o programa marcado na lista (todas as janelas dele)"/>
            </Grid>

            <!-- GPU -->
            <StackPanel x:Name="PGpu" Visibility="Collapsed">
              <TextBlock x:Name="GNome" FontWeight="SemiBold" FontSize="13" Margin="0,0,0,10"/>
              <UniformGrid Columns="3" Margin="0,0,0,10">
                <StackPanel ToolTip="Temperatura da placa de vídeo (acima de 83 °C é quente)"><TextBlock x:Name="GTemp" Style="{StaticResource Big}"/><TextBlock Text="temperatura" Style="{StaticResource Rot}" HorizontalAlignment="Center"/></StackPanel>
                <StackPanel ToolTip="Velocidade da ventoinha da placa (0% = parada, normal em uso leve)"><TextBlock x:Name="GFan" Style="{StaticResource Big}"/><TextBlock Text="ventoinha" Style="{StaticResource Rot}" HorizontalAlignment="Center"/></StackPanel>
                <StackPanel ToolTip="Velocidade do processador gráfico"><TextBlock x:Name="GClock" Style="{StaticResource Big}"/><TextBlock Text="clock" Style="{StaticResource Rot}" HorizontalAlignment="Center"/></StackPanel>
              </UniformGrid>
              <Border Style="{StaticResource Card}" ToolTip="Memória própria da placa de vídeo">
                <StackPanel><TextBlock Text="Memória de vídeo" Style="{StaticResource Rot}"/><TextBlock x:Name="GVram" Style="{StaticResource Val}" Margin="0,1,0,4"/>
                  <Border Background="#04110d" CornerRadius="3" Height="6"><Border x:Name="GVramBar" Background="#38f5c8" CornerRadius="3" HorizontalAlignment="Left" Width="0"/></Border></StackPanel>
              </Border>
              <UniformGrid Columns="2">
                <StackPanel ToolTip="Energia que a placa está puxando agora"><TextBlock Text="Consumo" Style="{StaticResource Rot}"/><TextBlock x:Name="GPow" Style="{StaticResource Val}"/></StackPanel>
                <StackPanel ToolTip="Versão do driver de vídeo instalado"><TextBlock Text="Driver" Style="{StaticResource Rot}"/><TextBlock x:Name="GDrv" Style="{StaticResource Val}"/></StackPanel>
              </UniformGrid>
            </StackPanel>

            <!-- DISCO -->
            <StackPanel x:Name="PDisco" Visibility="Collapsed">
              <Grid Margin="0,0,0,12"><Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition/></Grid.ColumnDefinitions>
                <StackPanel ToolTip="Dados sendo lidos dos discos agora"><TextBlock x:Name="DRead" Style="{StaticResource Big}" Foreground="#38f5c8"/><TextBlock Text="leitura" Style="{StaticResource Rot}" HorizontalAlignment="Center"/></StackPanel>
                <StackPanel Grid.Column="1" ToolTip="Dados sendo gravados nos discos agora"><TextBlock x:Name="DWrite" Style="{StaticResource Big}"/><TextBlock Text="gravação" Style="{StaticResource Rot}" HorizontalAlignment="Center"/></StackPanel>
              </Grid>
              <UniformGrid Columns="2">
                <StackPanel ToolTip="Quanto tempo os discos passaram trabalhando (100% = disco no limite, o PC fica lento)"><TextBlock Text="Tempo ativo" Style="{StaticResource Rot}"/><TextBlock x:Name="DAtivo" Style="{StaticResource Val}"/></StackPanel>
                <StackPanel ToolTip="Leitura + gravação somadas"><TextBlock Text="Total transferido" Style="{StaticResource Rot}"/><TextBlock x:Name="DTot" Style="{StaticResource Val}"/></StackPanel>
              </UniformGrid>
              <TextBlock Style="{StaticResource Rot}" TextWrapping="Wrap" Margin="0,8,0,0" Text="Espaço ocupado e livre de cada HD/SSD fica no círculo Armazenamento."/>
            </StackPanel>

            <!-- CONFIGURACOES -->
            <Grid x:Name="PConfig" Visibility="Collapsed">
              <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition/></Grid.RowDefinitions>
              <DockPanel Margin="0,0,0,10">
                <TextBlock Text="Configurações" FontWeight="Bold" FontSize="14" VerticalAlignment="Center" Margin="0,0,10,0"/>
                <UniformGrid x:Name="Abas" Columns="4">
                  <Button x:Name="TabGeral" Style="{StaticResource Btn}" Height="28" Margin="2,0" FontSize="11.5" Content="Geral" Tag="Geral"/>
                  <Button x:Name="TabAtu" Style="{StaticResource Btn}" Height="28" Margin="2,0" FontSize="11.5" Content="Atualizações" Tag="Atu"/>
                  <Button x:Name="TabAval" Style="{StaticResource Btn}" Height="28" Margin="2,0" FontSize="11.5" Content="Avaliar ★" Tag="Aval"/>
                  <Button x:Name="TabSobre" Style="{StaticResource Btn}" Height="28" Margin="2,0" FontSize="11.5" Content="Sobre" Tag="Sobre"/>
                </UniformGrid>
              </DockPanel>

              <ScrollViewer x:Name="CfgGeral" Grid.Row="1" VerticalScrollBarVisibility="Auto">
                <StackPanel>
                <TextBlock Text="Círculos que aparecem no topo" Style="{StaticResource Rot}" Margin="0,0,0,4"/>
                <WrapPanel x:Name="CfgCirc" Margin="0,0,0,10"/>
                <TextBlock Text="Ao abrir o programa" Style="{StaticResource Rot}" Margin="0,0,0,4"/>
                <StackPanel Orientation="Horizontal" Margin="0,0,0,10">
                  <RadioButton x:Name="RFull" GroupName="m" Content="Painel completo" Foreground="#e9fff7" Margin="0,0,14,0" ToolTip="Abre com todos os detalhes"/>
                  <RadioButton x:Name="RComp" GroupName="m" Content="Compacto" Foreground="#e9fff7" Margin="0,0,14,0" ToolTip="Abre só com os círculos e o resumo"/>
                  <RadioButton x:Name="RMini" GroupName="m" Content="Barra mínima" Foreground="#e9fff7" ToolTip="Abre como a barrinha"/>
                </StackPanel>
                <CheckBox x:Name="CTop" Content="Ficar sempre por cima das outras janelas" Foreground="#e9fff7" Margin="0,0,0,6"/>
                <TextBlock Text="Ferramentas de rede" Style="{StaticResource Rot}" Margin="0,4,0,4"/>
                <UniformGrid Columns="2" Margin="0,0,0,10">
                  <Button x:Name="BCfgVpn" Style="{StaticResource Btn}" Background="#123128" Height="32" Margin="0,0,4,0" FontSize="12" Content="VPN grátis" ToolTip="Abrir a página da VPN"/>
                  <Button x:Name="BCfgAds" Style="{StaticResource Btn}" Background="#123128" Height="32" Margin="4,0,0,0" FontSize="12" Content="Bloqueador de anúncios" ToolTip="Abrir a página do bloqueador"/>
                </UniformGrid>
                <CheckBox x:Name="CBoot" Content="Abrir junto com o Windows" Foreground="#e9fff7" Margin="0,0,0,6" ToolTip="Cria um atalho na pasta Inicializar do seu usuário"/>
                <TextBlock Style="{StaticResource Rot}" TextWrapping="Wrap" Margin="0,8,0,0" Text="As mudanças são salvas na hora. Clique em um círculo para voltar."/>
                </StackPanel>
              </ScrollViewer>

              <ScrollViewer x:Name="CfgAtu" Grid.Row="1" Visibility="Collapsed" VerticalScrollBarVisibility="Auto">
                <StackPanel>
                  <Border Style="{StaticResource Card}">
                    <StackPanel>
                      <TextBlock x:Name="UTit" FontWeight="Bold" FontSize="14" Text="Verificando atualizações..."/>
                      <TextBlock x:Name="UDet" Style="{StaticResource Rot}" TextWrapping="Wrap" Margin="0,4,0,0"/>
                    </StackPanel>
                  </Border>
                  <Border x:Name="UNotasBox" Style="{StaticResource Card}" Visibility="Collapsed">
                    <StackPanel>
                      <TextBlock Text="O que há de novo" Style="{StaticResource Rot}"/>
                      <TextBlock x:Name="UNotas" TextWrapping="Wrap" FontSize="12" Margin="0,4,0,0"/>
                    </StackPanel>
                  </Border>
                  <StackPanel x:Name="UProg" Visibility="Collapsed" Margin="0,0,0,8">
                    <ProgressBar x:Name="UBar" Height="8" Minimum="0" Maximum="100" Foreground="#38f5c8" Background="#123128" BorderThickness="0"/>
                    <TextBlock x:Name="UProgTxt" Style="{StaticResource Rot}" Margin="0,4,0,0"/>
                  </StackPanel>
                  <UniformGrid Columns="2" Margin="0,0,0,10">
                    <Button x:Name="BAtualizar" Style="{StaticResource BtnPri}" Height="34" Margin="0,0,4,0" FontSize="12.5" Content="Atualizar agora" IsEnabled="False" ToolTip="Baixa a versão nova do GitHub oficial do projeto e reabre o programa"/>
                    <Button x:Name="BVerificar" Style="{StaticResource Btn}" Background="#123128" Height="34" Margin="4,0,0,0" FontSize="12.5" Content="Verificar agora"/>
                  </UniformGrid>
                  <CheckBox x:Name="CAutoUpd" Content="Avisar quando tiver versão nova" Foreground="#e9fff7" Margin="0,0,0,8" ToolTip="Consulta o GitHub ao abrir e a cada 6 horas. Não envia nenhum dado seu."/>
                  <TextBlock Style="{StaticResource Rot}" TextWrapping="Wrap" Text="A verificação só consulta a página pública de versões do projeto no GitHub. Nenhuma informação sua é enviada."/>
                </StackPanel>
              </ScrollViewer>

              <ScrollViewer x:Name="CfgAval" Grid.Row="1" Visibility="Collapsed" VerticalScrollBarVisibility="Auto">
                <StackPanel>
                  <TextBlock Text="O que você achou do programa?" FontWeight="Bold" FontSize="14"/>
                  <StackPanel x:Name="AvEstrelas" Orientation="Horizontal" Margin="0,4,0,0"/>
                  <TextBlock x:Name="AvNota" Style="{StaticResource Rot}" Text="Clique nas estrelas para dar sua nota" Margin="0,0,0,8"/>
                  <TextBlock Text="Sua avaliação" Style="{StaticResource Rot}"/>
                  <TextBox x:Name="AvTexto" Style="{StaticResource Campo}" Height="60" TextWrapping="Wrap" AcceptsReturn="True" VerticalScrollBarVisibility="Auto" Margin="0,3,0,8"/>
                  <UniformGrid Columns="2">
                    <StackPanel Margin="0,0,4,0"><TextBlock Text="Nome (opcional)" Style="{StaticResource Rot}"/><TextBox x:Name="AvNome" Style="{StaticResource Campo}" Margin="0,3,0,8"/></StackPanel>
                    <StackPanel Margin="4,0,0,0"><TextBlock Text="E-mail ou telefone (opcional)" Style="{StaticResource Rot}"/><TextBox x:Name="AvContato" Style="{StaticResource Campo}" Margin="0,3,0,8"/></StackPanel>
                  </UniformGrid>
                  <TextBlock TextWrapping="Wrap" FontSize="10.5" Foreground="#f5c038" Margin="0,0,0,8" Text="A avaliação fica pública no GitHub, inclusive o nome e o contato que você escrever. Para enviar é preciso estar logado no GitHub (conta grátis)."/>
                  <Button x:Name="AvEnviar" Style="{StaticResource BtnPri}" Height="34" FontSize="12.5" Content="Continuar no GitHub ↗"/>
                </StackPanel>
              </ScrollViewer>

              <ScrollViewer x:Name="CfgSobre" Grid.Row="1" Visibility="Collapsed" VerticalScrollBarVisibility="Auto">
                <StackPanel>
                  <Border x:Name="SobreSite" Style="{StaticResource Card}" Cursor="Hand" Padding="14,12" ToolTip="Abrir o site da NascimentoDev">
                    <DockPanel>
                      <Image x:Name="SobreLogo" Width="52" Height="52" Margin="0,0,14,0"/>
                      <StackPanel VerticalAlignment="Center">
                        <TextBlock FontSize="18" FontWeight="Bold"><Run Text="Nascimento"/><Run Text="Dev" Foreground="#38f5c8"/></TextBlock>
                        <TextBlock Style="{StaticResource Rot}" TextWrapping="Wrap" Text="Sites e programas feitos sob medida. Conheça nosso trabalho ↗"/>
                      </StackPanel>
                    </DockPanel>
                  </Border>
                  <UniformGrid Columns="2" Margin="0,0,0,8">
                    <Button x:Name="BSobrePag" Style="{StaticResource Btn}" Background="#123128" Height="34" Margin="0,0,4,0" FontSize="12" Content="Página do programa ↗"/>
                    <Button x:Name="BSobreGit" Style="{StaticResource Btn}" Background="#123128" Height="34" Margin="4,0,0,0" FontSize="12" Content="Código no GitHub ↗"/>
                  </UniformGrid>
                  <TextBlock x:Name="SobreVer" Style="{StaticResource Rot}" TextWrapping="Wrap"/>
                  <TextBlock Style="{StaticResource Rot}" TextWrapping="Wrap" Margin="0,6,0,0" Text="Grátis e de código aberto (licença MIT). Cloudflare, WARP e AdGuard são marcas de seus donos; este programa não é afiliado a eles."/>
                </StackPanel>
              </ScrollViewer>
            </Grid>

<!-- ARMAZENAMENTO -->
            <Grid x:Name="PArmaz" Visibility="Collapsed">
              <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
              <UniformGrid Columns="3" Margin="0,0,0,8">
                <StackPanel ToolTip="Soma do espaço ocupado em todos os discos"><TextBlock Text="Ocupado" Style="{StaticResource Rot}"/><TextBlock x:Name="AUso" Style="{StaticResource Val}"/></StackPanel>
                <StackPanel ToolTip="Soma do espaço livre em todos os discos"><TextBlock Text="Livre" Style="{StaticResource Rot}"/><TextBlock x:Name="ALivre" Style="{StaticResource Val}" Foreground="#38f5c8"/></StackPanel>
                <StackPanel ToolTip="Capacidade total somada"><TextBlock Text="Total" Style="{StaticResource Rot}"/><TextBlock x:Name="ATot" Style="{StaticResource Val}"/></StackPanel>
              </UniformGrid>
              <ScrollViewer Grid.Row="1" VerticalScrollBarVisibility="Auto"><StackPanel x:Name="DLista"/></ScrollViewer>
              <UniformGrid Grid.Row="2" Columns="2" Margin="0,8,0,0">
                <Button x:Name="BEstePc" Style="{StaticResource Btn}" Background="#123128" Height="32" Margin="0,0,4,0" Content="💻  Este Computador" FontSize="12" ToolTip="Abrir o Explorador de Arquivos em Este Computador (seus discos)"/>
                <Button x:Name="BBibli" Style="{StaticResource Btn}" Background="#123128" Height="32" Margin="4,0,0,0" Content="📁  Bibliotecas" FontSize="12" ToolTip="Abrir as Bibliotecas do Windows (Documentos, Imagens, Músicas, Vídeos)"/>
              </UniformGrid>
            </Grid>
          </Grid>
        </Border>

        <Grid x:Name="Acoes" Grid.Row="3" Margin="12,10,12,0">
          <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
          <Button x:Name="BLimpar" Style="{StaticResource BtnPri}" Height="40" Content="🚀  Limpar RAM" FontSize="14" ToolTip="Libera a memória que os programas ocupam sem estar usando"/>
          <StackPanel Grid.Column="1" Orientation="Horizontal" Margin="8,0,0,0">
            <Button x:Name="BTask" Style="{StaticResource Btn}" Width="44" Height="40" Margin="0,0,6,0" Content="📊" ToolTip="Abrir o Gerenciador de Tarefas do Windows"/>
            <Button x:Name="BPrint" Style="{StaticResource Btn}" Width="44" Height="40" Margin="0,0,6,0" Content="✂" ToolTip="Tirar print de uma parte da tela"/>
            <Button x:Name="BOpac" Style="{StaticResource Btn}" Width="44" Height="40" Content="◐" ToolTip="Mudar a transparência do monitor"/>
          </StackPanel>
        </Grid>
        <TextBlock x:Name="Status" Grid.Row="4" Style="{StaticResource Rot}" HorizontalAlignment="Center" Margin="0,8,0,0" Height="16"/>
        <TextBlock x:Name="Rodape" Grid.Row="5" FontFamily="Consolas" FontSize="10" Foreground="#4f7a6d" HorizontalAlignment="Center" Margin="0,4,0,10"
                   Text="grátis · código aberto · feito por NascimentoDev  ·  avaliar ★" Cursor="Hand" ToolTip="Avaliar o programa com estrelas e comentário"/>
      </Grid>
    </Border>

    <!-- ================= BARRA COMPACTA ================= -->
    <Border x:Name="Mini" Visibility="Collapsed" Background="#0b211a" CornerRadius="19" BorderBrush="#1b3d33" BorderThickness="1" Height="38" Padding="4,0">
      <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
        <Button x:Name="BLimparMini" Style="{StaticResource Btn}" Background="Transparent" Width="30" Height="28" Content="🚀" Foreground="#38f5c8" ToolTip="Limpar RAM"/>
        <Grid x:Name="LogoMini" Width="20" Height="20" Margin="4,0,8,0" Cursor="Hand" Background="Transparent" ToolTip="Conheça a NascimentoDev (abre o site)">
          <Border BorderBrush="#38f5c8" BorderThickness="1.3" CornerRadius="5"/>
          <TextBlock Text="N" FontFamily="Georgia" FontWeight="Bold" FontSize="11" Foreground="#38f5c8" HorizontalAlignment="Center" VerticalAlignment="Center"/>
        </Grid>
        <TextBlock x:Name="MiniTxt" VerticalAlignment="Center" FontWeight="SemiBold" FontSize="12.5" Background="Transparent" ToolTip="Arraste para mover"/>
        <Button x:Name="BExpandir" Style="{StaticResource BtnPri}" Width="30" Height="28" Margin="10,0,0,0" Content="➜" ToolTip="Abrir o painel completo"/>
      </StackPanel>
    </Border>
  </Grid>
</Window>
'@
$win = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
function Novo-IconeLogo([int]$px = 64) {
    $dv = New-Object Windows.Media.DrawingVisual; $dc = $dv.RenderOpen(); $s = $px / 30.0
    $fundo = New-Object Windows.Media.SolidColorBrush ([Windows.Media.Color]::FromRgb(6,21,15))
    $ciano = New-Object Windows.Media.SolidColorBrush ([Windows.Media.Color]::FromRgb(56,245,200))
    $dc.DrawRoundedRectangle($fundo, [Windows.Media.Pen]::new($ciano, 1.8*$s), [Windows.Rect]::new(1*$s, 1*$s, 28*$s, 28*$s), 7*$s, 7*$s)
    $ft = New-Object Windows.Media.FormattedText('N', [Globalization.CultureInfo]::InvariantCulture, 'LeftToRight', (New-Object Windows.Media.Typeface((New-Object Windows.Media.FontFamily 'Georgia'), 'Normal', 'Bold', 'Normal')), (19*$s), $ciano)
    $dc.DrawText($ft, [Windows.Point]::new(($px - $ft.Width)/2, ($px - $ft.Height)/2 + 0.5*$s))
    $dc.DrawEllipse((New-Object Windows.Media.SolidColorBrush ([Windows.Media.Color]::FromRgb(224,70,27))), $null, [Windows.Point]::new(23*$s, 23*$s), 2.8*$s, 2.8*$s)
    $dc.Close()
    $bmp = New-Object Windows.Media.Imaging.RenderTargetBitmap($px, $px, 96, 96, 'Pbgra32'); $bmp.Render($dv); $bmp.Freeze(); $bmp
}
$ICONE = Novo-IconeLogo 64
$win.Icon = $ICONE
$VERSAO = '1.5'
$ui = @{}
$xaml.SelectNodes('//*[@*[local-name()="Name"]]') | ForEach-Object { $n = $_.GetAttribute('Name', 'http://schemas.microsoft.com/winfx/2006/xaml'); if ($n) { $ui[$n] = $win.FindName($n) } }

# ---------- utilidades ----------
$inv = [Globalization.CultureInfo]::InvariantCulture
$brushes = @{}
function B($hex) { if (-not $brushes[$hex]) { $b = New-Object Windows.Media.SolidColorBrush ([Windows.Media.ColorConverter]::ConvertFromString($hex)); $b.Freeze(); $brushes[$hex] = $b }; $brushes[$hex] }
$CIANO = '#38f5c8'; $AMAR = '#f5c038'; $VERM = '#ff5a4e'; $TEXTO = '#e9fff7'; $SUAVE = '#7fa89b'
function Cor-Uso($p) { if ($p -ge 85) { $VERM } elseif ($p -ge 60) { $AMAR } else { $CIANO } }
function Fmt-B($b) { if ($b -ge 1TB) { '{0:N2} TB' -f ($b/1TB) } elseif ($b -ge 1GB) { '{0:N1} GB' -f ($b/1GB) } elseif ($b -ge 1MB) { '{0:N0} MB' -f ($b/1MB) } else { '{0:N0} KB' -f ($b/1KB) } }
function Fmt-Vel($b) { if ($b -ge 1MB) { '{0:N1} MB/s' -f ($b/1MB) } elseif ($b -ge 1KB) { '{0:N0} KB/s' -f ($b/1KB) } else { '{0:N0} B/s' -f $b } }
$script:msgAte = Get-Date
function Msg($txt, $cor = $CIANO) { $ui.Status.Text = $txt; $ui.Status.Foreground = (B $cor); $script:msgAte = (Get-Date).AddSeconds(6) }

# ---------- círculos (abas) ----------
$gauges = @{}; $script:sel = 'Rede'
$dicas = @{ RAM = 'Memória RAM: clique para ver detalhes e quem está usando mais'
            CPU = 'Processador: clique para ver detalhes e quem está usando mais'
            GPU = 'Placa de vídeo: uso, temperatura e ventoinha'
            Disco = 'Disco: atividade agora, leitura e gravação'
            Armazenamento = 'Armazenamento: espaço ocupado e livre de todos os HDs/SSDs'
            Rede = 'Rede: Wi-Fi, cabo, por onde a internet sai e velocidade' }
foreach ($nome in 'Rede','RAM','CPU','GPU','Disco','Armazenamento') {
    $bd = New-Object Windows.Controls.Border
    $bd.CornerRadius = New-Object Windows.CornerRadius(12,12,0,0); $bd.Padding = '0,10,0,8'; $bd.Cursor = 'Hand'
    $bd.Background = [Windows.Media.Brushes]::Transparent; $bd.Tag = $nome; $bd.ToolTip = $dicas[$nome]
    [Windows.Controls.ToolTipService]::SetInitialShowDelay($bd, 300)
    $sp = New-Object Windows.Controls.StackPanel
    $g = New-Object Windows.Controls.Grid; $g.Width = 62; $g.Height = 62
    $tr = New-Object Windows.Shapes.Ellipse; $tr.Stroke = (B '#1b3d33'); $tr.StrokeThickness = 5; $tr.Margin = '3'
    $arc = New-Object Windows.Shapes.Path; $arc.StrokeThickness = 5; $arc.StrokeStartLineCap = 'Round'; $arc.StrokeEndLineCap = 'Round'; $arc.Stroke = (B $CIANO)
    $val = New-Object Windows.Controls.TextBlock; $val.Text = '--'; $val.FontWeight = 'SemiBold'; $val.FontSize = 13
    $val.HorizontalAlignment = 'Center'; $val.VerticalAlignment = 'Center'
    [void]$g.Children.Add($tr); [void]$g.Children.Add($arc); [void]$g.Children.Add($val)
    $lb = New-Object Windows.Controls.TextBlock; $lb.Text = $nome; $lb.HorizontalAlignment = 'Center'; $lb.Margin = '0,5,0,0'; $lb.FontSize = 11; $lb.Foreground = (B $SUAVE)
    [void]$sp.Children.Add($g); [void]$sp.Children.Add($lb); $bd.Child = $sp
    $bd.Add_MouseEnter({ param($s,$e) if ($s.Tag -ne $script:sel) { $s.Background = (B '#071a14') } })
    $bd.Add_MouseLeave({ param($s,$e) if ($s.Tag -ne $script:sel) { $s.Background = [Windows.Media.Brushes]::Transparent } })
    $bd.Add_MouseLeftButtonUp({ param($s,$e) Selecionar $s.Tag })
    [void]$ui.Gauges.Children.Add($bd)
    $gauges[$nome] = @{ Border = $bd; Arc = $arc; Val = $val; Lab = $lb }
}
function Set-Gauge($nome, $pct, $txt, $cor) {
    $gg = $gauges[$nome]
    if ($null -eq $pct) { $gg.Arc.Data = $null; $gg.Val.Text = $(if ($txt) { $txt } else { 'n/d' }); return }
    $p = [math]::Max(0, [math]::Min(99.99, $pct)); $r = 28.5; $c = 31
    $a = $p * 3.6 * [math]::PI / 180
    $ex = $c + $r * [math]::Sin($a); $ey = $c - $r * [math]::Cos($a); $lg = if ($p -gt 50) { 1 } else { 0 }
    if ($p -lt 0.5) { $gg.Arc.Data = $null }
    else { $gg.Arc.Data = [Windows.Media.Geometry]::Parse([string]::Format($inv, 'M {0},{1} A {2},{2} 0 {3} 1 {4},{5}', $c, ($c - $r), $r, $lg, $ex, $ey)) }
    $gg.Arc.Stroke = (B $cor); $gg.Val.Text = $(if ($txt) { $txt } else { '{0:N0}%' -f $pct })
}
$paineis = @{ RAM = 'PRam'; CPU = 'PCpu'; GPU = 'PGpu'; Disco = 'PDisco'; Rede = 'PRede'; Armazenamento = 'PArmaz' }
function Selecionar($nome) {
    $script:sel = $nome
    foreach ($k in $gauges.Keys) {
        $on = ($k -eq $nome)
        $gauges[$k].Border.Background = $(if ($on) { B '#0b211a' } else { [Windows.Media.Brushes]::Transparent })
        $gauges[$k].Lab.Foreground = $(if ($on) { B $CIANO } else { B $SUAVE })
        $gauges[$k].Lab.FontWeight = $(if ($on) { 'SemiBold' } else { 'Normal' })
        $ui[$paineis[$k]].Visibility = $(if ($on) { 'Visible' } else { 'Collapsed' })
    }
    foreach ($pg in @(@('Config','PConfig'), @('VPN','PVpn'), @('Ads','PAds'))) { $ui[$pg[1]].Visibility = $(if ($nome -eq $pg[0]) { 'Visible' } else { 'Collapsed' }) }
    Render
}

# ---------- listas de processos com ordenação ----------
$listas = @{}
foreach ($nl in @(@{ N = 'LRam'; Col = 'Ram' }, @{ N = 'LCpu'; Col = 'Cpu' })) {
    $lv = $ui[$nl.N]; $coll = New-Object 'System.Collections.ObjectModel.ObservableCollection[object]'
    $lv.ItemsSource = $coll
    $listas[$nl.N] = @{ LV = $lv; Coll = $coll; Col = $nl.Col; Desc = $true }
    $lv.AddHandler([Windows.Controls.GridViewColumnHeader]::ClickEvent, [Windows.RoutedEventHandler]{
        param($s, $e)
        $h = $e.OriginalSource; if (-not $h.Column) { return }
        $L = $listas[$s.Name]; $idx = $s.View.Columns.IndexOf($h.Column); $col = @('Nome','Cpu','Ram')[$idx]
        if ($L.Col -eq $col) { $L.Desc = -not $L.Desc } else { $L.Col = $col; $L.Desc = ($col -ne 'Nome') }
        $nomes = @('Programa','CPU','RAM')
        for ($j = 0; $j -lt 3; $j++) { $s.View.Columns[$j].Header = $nomes[$j] + $(if (@('Nome','Cpu','Ram')[$j] -eq $L.Col) { if ($L.Desc) { ' ▼' } else { ' ▲' } } else { '' }) }
        Render
    })
}
function Render-Lista($L, $procs) {
    $ord = if ($L.Col -eq 'Nome') { $procs | Sort-Object Nome -Descending:$L.Desc } else { $procs | Sort-Object $L.Col -Descending:$L.Desc }
    $ord = @($ord | Select-Object -First 60)
    $selK = if ($L.LV.SelectedItem) { $L.LV.SelectedItem.Chave } else { $null }
    $c = $L.Coll
    while ($c.Count -gt $ord.Count) { $c.RemoveAt($c.Count - 1) }
    $novoSel = -1
    for ($i = 0; $i -lt $ord.Count; $i++) {
        $p = $ord[$i]
        $it = [pscustomobject]@{ Chave = $p.Nome; Nome = $(if ($p.Qtd -gt 1) { "$($p.Nome)  ($($p.Qtd))" } else { $p.Nome })
                                CpuTxt = ('{0:N1}%' -f $p.Cpu); RamTxt = (Fmt-B $p.Ram) }
        if ($i -lt $c.Count) { if ($c[$i].Chave -ne $it.Chave -or $c[$i].CpuTxt -ne $it.CpuTxt -or $c[$i].RamTxt -ne $it.RamTxt) { $c[$i] = $it } } else { $c.Add($it) }
        if ($p.Nome -eq $selK) { $novoSel = $i }
    }
    if ($novoSel -ge 0 -and $L.LV.SelectedIndex -ne $novoSel) { $L.LV.SelectedIndex = $novoSel }
}
function Matar($lvName) {
    $it = $ui[$lvName].SelectedItem
    if (-not $it) { Msg 'Clique em um programa da lista primeiro.' $AMAR; return }
    $r = [Windows.MessageBox]::Show("Finalizar '$($it.Chave)'?`n`nTodas as janelas dele serão fechadas e o que não foi salvo será perdido.", 'NascimentoDev Monitor', 'YesNo', 'Warning')
    if ($r -eq 'Yes') {
        try { Stop-Process -Name $it.Chave -Force -ErrorAction Stop; Msg "Finalizado: $($it.Chave)" }
        catch { Msg "Não deu para finalizar $($it.Chave) (precisa de administrador)." $VERM }
    }
}
$ui.BMatarRam.Add_Click({ Matar 'LRam' }); $ui.BMatarCpu.Add_Click({ Matar 'LCpu' })

# ---------- discos ----------
$script:discosRef = $null
function Render-Discos($discos) {
    if ([object]::ReferenceEquals($discos, $script:discosRef)) { return }
    $script:discosRef = $discos; $ui.DLista.Children.Clear()
    foreach ($dk in $discos) {
        if (-not $dk.Tot) { continue }
        $pct = 100 * ($dk.Tot - $dk.Livre) / $dk.Tot
        $card = New-Object Windows.Controls.Border; $card.Background = (B '#123128'); $card.CornerRadius = 10; $card.Padding = '12,8'; $card.Margin = '0,0,0,8'
        $card.ToolTip = "Unidade $($dk.Letra): $(Fmt-B $dk.Livre) livres de $(Fmt-B $dk.Tot)"
        $sp = New-Object Windows.Controls.StackPanel
        $gr = New-Object Windows.Controls.Grid
        $t1 = New-Object Windows.Controls.TextBlock; $t1.Text = "$($dk.Letra)  $($dk.Nome)"; $t1.FontWeight = 'SemiBold'
        $t2 = New-Object Windows.Controls.TextBlock; $t2.Text = "$(Fmt-B $dk.Livre) livres de $(Fmt-B $dk.Tot)"; $t2.Foreground = (B $SUAVE); $t2.HorizontalAlignment = 'Right'; $t2.FontSize = 11
        [void]$gr.Children.Add($t1); [void]$gr.Children.Add($t2)
        $tr = New-Object Windows.Controls.Border; $tr.Background = (B '#04110d'); $tr.CornerRadius = 3; $tr.Height = 6; $tr.Margin = '0,6,0,0'
        $bar = New-Object Windows.Controls.Border; $bar.Background = (B (Cor-Uso $pct)); $bar.CornerRadius = 3; $bar.HorizontalAlignment = 'Left'; $bar.Width = [math]::Max(4, 410 * $pct / 100)
        $tr.Child = $bar
        [void]$sp.Children.Add($gr); [void]$sp.Children.Add($tr); $card.Child = $sp
        [void]$ui.DLista.Children.Add($card)
    }
}

# ---------- gráfico de rede ----------
function Pontos($hist, $max, $w, $h) {
    $n = $hist.Count; if ($n -lt 2) { return '0,0' }
    $sb = New-Object Text.StringBuilder
    for ($i = 0; $i -lt $n; $i++) {
        $x = $w * ($i + (60 - $n)) / 59; $y = $h - 2 - ($h - 4) * [math]::Min(1, $hist[$i] / $max)
        [void]$sb.Append([string]::Format($inv, '{0:F1},{1:F1} ', $x, $y))
    }
    $sb.ToString().Trim()
}
# ---------- desenho principal ----------
function Render {
    $d = $sync.Data; $st = $sync.Static
    if (-not $d -or -not $st) { return }
    if ((Get-Date) -gt $script:msgAte) { $ui.Status.Text = '' }
    $redeTxt = $null; $redePct = $null; $redeCor = $CIANO
    if ($d.Uso -eq 'SEM INTERNET') { $redeTxt = 'off'; $redePct = 99.99; $redeCor = $VERM }
    elseif ($d.WifiUp -and $null -ne $d.Sinal) { $redePct = $d.Sinal; $redeCor = $(if ($d.Sinal -ge 60) { $CIANO } elseif ($d.Sinal -ge 35) { $AMAR } else { $VERM }) }
    else { $redeTxt = 'cabo'; $redePct = 99.99 }

    if ($ui.Mini.Visibility -eq 'Visible') {
        $g = if ($null -ne $d.Gpu) { '{0:N0}%' -f $d.Gpu } else { 'n/d' }
        $ui.MiniTxt.Text = 'RAM {0:N0}%    CPU {1:N0}%    GPU {2}    ↓ {3}    {4}' -f $d.RamPct, $d.Cpu, $g, (Fmt-Vel $d.Down), $d.Uso
        $c = Cor-Uso ([math]::Max($d.Cpu, $d.RamPct))
        $ui.MiniTxt.Foreground = B $(if ($d.Uso -eq 'SEM INTERNET') { $VERM } elseif ($c -eq $CIANO) { $TEXTO } else { $c })
        return
    }
    Set-Gauge 'RAM' $d.RamPct $null (Cor-Uso $d.RamPct)
    Set-Gauge 'CPU' $d.Cpu $null (Cor-Uso $d.Cpu)
    if ($null -ne $d.Gpu) { Set-Gauge 'GPU' $d.Gpu $null (Cor-Uso $d.Gpu) } else { Set-Gauge 'GPU' $null }
    Set-Gauge 'Disco' $d.Disco $null (Cor-Uso $d.Disco)
    $aT = ($d.Discos | ForEach-Object { $_.Tot } | Measure-Object -Sum).Sum; $aL = ($d.Discos | ForEach-Object { $_.Livre } | Measure-Object -Sum).Sum
    if ($aT) { $aP = 100 * ($aT - $aL) / $aT; Set-Gauge 'Armazenamento' $aP $null (Cor-Uso $aP)
        $gauges['Armazenamento'].Border.ToolTip = $dicas['Armazenamento'] + "`nOcupado: $(Fmt-B ($aT - $aL))   ·   Livre: $(Fmt-B $aL)" }
    Set-Gauge 'Rede' $redePct $redeTxt $redeCor
    $gauges['Rede'].Border.ToolTip = $dicas['Rede'] + $(if ($d.WifiUp -and $null -ne $d.Sinal) { "`nO número é o sinal do Wi-Fi: $($d.Sinal)%" } else { '' })

    if ($script:modo -eq 'compact') {
        $ui.Resumo.Text = switch ($script:sel) {
            'Rede'  { $x = if ($d.Uso -eq 'Wi-Fi') { 'Wi-Fi' + $(if ($null -ne $d.Sinal) { " · sinal $($d.Sinal)%" }) } else { $d.Uso }; "$x   ·   ↓ $(Fmt-Vel $d.Down)   ↑ $(Fmt-Vel $d.Up)" }
            'RAM'   { '{0} de {1} em uso   ·   {2} livre' -f (Fmt-B $d.RamUso), (Fmt-B $d.RamTot), (Fmt-B $d.RamLivre) }
            'CPU'   { $top = $d.Procs | Sort-Object Cpu -Descending | Select-Object -First 1; 'CPU {0:N0}%  ·  {1:N2} GHz   ·   mais pesado: {2}' -f $d.Cpu, ($d.Clock / 1000), $top.Nome }
            'GPU'   { if ($null -ne $d.GTemp) { 'GPU {0:N0}%  ·  {1} °C  ·  ventoinha {2}%  ·  VRAM {3:N1}/{4:N1} GB' -f $d.Gpu, $d.GTemp, $d.GFan, ($d.VUso/1024), ($d.VTot/1024) } else { 'GPU: sem sensores' } }
            'Disco' { 'Ativo {0:N0}%   ·   leitura {1}   ·   gravação {2}' -f $d.Disco, (Fmt-Vel $d.DRead), (Fmt-Vel $d.DWrite) }
            'Armazenamento' { if ($aT) { '{0} ocupados   ·   {1} livres de {2}' -f (Fmt-B ($aT - $aL)), (Fmt-B $aL), (Fmt-B $aT) } else { '' } }
        }
        return
    }
    switch ($script:sel) {
        'Rede' {
            if ($d.WifiUp) {
                $ui.WDot.Fill = B $CIANO; $ui.WTit.Text = 'Wi-Fi conectado' + $(if ($d.Ssid) { "  ·  $($d.Ssid)" } else { '' })
                $banda = if ($d.Canal) { if ($d.Canal -gt 14) { "5 GHz (canal $($d.Canal))" } else { "2,4 GHz (canal $($d.Canal))" } } else { '' }
                $ui.WDet.Text = (@($(if ($null -ne $d.Sinal) { "Sinal $($d.Sinal)%" }), $banda, $d.WifiVel, $d.Radio) | Where-Object { $_ }) -join '   ·   '
            } elseif ($d.WifiExiste) { $ui.WDot.Fill = B $VERM; $ui.WTit.Text = 'Wi-Fi desconectado'; $ui.WDet.Text = 'O adaptador está no PC, mas sem rede conectada.' }
            else { $ui.WDot.Fill = B $VERM; $ui.WTit.Text = 'Wi-Fi: adaptador USB sumiu!'; $ui.WDet.Text = 'O Windows não está vendo o adaptador. Confira o encaixe na USB.' }
            if ($d.CaboUp) { $ui.CDot.Fill = B $CIANO; $ui.CTit.Text = 'Cabo conectado'; $ui.CDet.Text = "Velocidade do link: $($d.CaboVel)" + $(if ($d.CaboVel -match '^10 M') { '   ·   abaixo do normal (cabo/porta?)' } else { '' }) }
            else { $ui.CDot.Fill = B $VERM; $ui.CTit.Text = 'Cabo desconectado'; $ui.CDet.Text = 'Nenhum cabo de rede ativo.' }
            $ui.NUso.Text = "Internet saindo por:  $($d.Uso)"; $ui.NUso.Foreground = B $(if ($d.Uso -eq 'SEM INTERNET') { $VERM } else { $AMAR })
            $ui.NDown.Text = Fmt-Vel $d.Down; $ui.NUp.Text = Fmt-Vel $d.Up
            $max = [math]::Max(50KB, (($d.HistD + $d.HistU) | Measure-Object -Maximum).Maximum * 1.1)
            $w = $ui.Graf.ActualWidth; $h = $ui.Graf.ActualHeight
            if ($w -gt 0) { $ui.GDown.Points = [Windows.Media.PointCollection]::Parse((Pontos $d.HistD $max $w $h)); $ui.GUp.Points = [Windows.Media.PointCollection]::Parse((Pontos $d.HistU $max $w $h)) }
        }
        'RAM' {
            $ui.RUso.Text = '{0} de {1}' -f (Fmt-B $d.RamUso), (Fmt-B $d.RamTot); $ui.RDisp.Text = Fmt-B $d.RamLivre
            $ui.RCache.Text = Fmt-B $d.Cache; $ui.RComm.Text = '{0} / {1}' -f (Fmt-B $d.Commit), (Fmt-B $d.CommitLim)
            Render-Lista $listas['LRam'] $d.Procs
        }
        'CPU' {
            $ui.CNome.Text = $st.CpuNome; $ui.CClock.Text = '{0:N2} GHz' -f ($d.Clock / 1000)
            $ui.CNuc.Text = "$($st.Nucleos) / $($st.Threads)"; $ui.CProc.Text = '{0} · {1:N0} thr' -f $d.NProc, $d.NThr
            $u = $d.Uptime; $ui.CUp.Text = $(if ($u.Days) { '{0}d {1}h' -f $u.Days, $u.Hours } else { '{0}h {1:00}min' -f $u.Hours, $u.Minutes })
            Render-Lista $listas['LCpu'] $d.Procs
        }
        'GPU' {
            $ui.GNome.Text = $st.GpuNome
            if ($null -ne $d.GTemp) {
                $ui.GTemp.Text = "$($d.GTemp) °C"; $ui.GTemp.Foreground = B $(if ($d.GTemp -ge 83) { $VERM } elseif ($d.GTemp -ge 70) { $AMAR } else { $CIANO })
                $ui.GFan.Text = "$($d.GFan)%"; $ui.GClock.Text = "$($d.GClock) MHz"
                $ui.GVram.Text = '{0:N1} GB de {1:N1} GB' -f ($d.VUso / 1024), ($d.VTot / 1024)
                $ui.GVramBar.Width = [math]::Max(4, 330 * $d.VUso / [math]::Max(1, $d.VTot))
                $ui.GPow.Text = $(if ($d.GPow -match '^[\d.]+$') { '{0:N0} W' -f [double]::Parse($d.GPow, $inv) } else { 'n/d' }); $ui.GDrv.Text = $d.GDrv
            } else { foreach ($k in 'GTemp','GFan','GClock','GVram','GPow','GDrv') { $ui[$k].Text = 'n/d' } }
        }
        'Disco' {
            $ui.DRead.Text = Fmt-Vel $d.DRead; $ui.DWrite.Text = Fmt-Vel $d.DWrite
            $ui.DAtivo.Text = '{0:N0}%' -f $d.Disco; $ui.DTot.Text = Fmt-Vel ($d.DRead + $d.DWrite)
        }
        'Armazenamento' {
            if ($aT) { $ui.AUso.Text = Fmt-B ($aT - $aL); $ui.ALivre.Text = Fmt-B $aL; $ui.ATot.Text = Fmt-B $aT }
            Render-Discos $d.Discos
        }
    }
}

# ---------- botões e janela ----------
$ui.Cab.Add_MouseLeftButtonDown({ if ($_.OriginalSource -isnot [Windows.Controls.Button]) { $win.DragMove(); Guardar-Pos } })
$ui.Mini.Add_MouseLeftButtonDown({ if ($_.OriginalSource -is [Windows.Controls.TextBlock] -or $_.OriginalSource -is [Windows.Controls.Border]) { try { $win.DragMove(); Guardar-Pos } catch {} } })
$ui.BFechar.Add_Click({ $win.Close() })
$ui.BPin.Add_Click({
    $win.Topmost = -not $win.Topmost
    $ui.BPin.Foreground = B $(if ($win.Topmost) { $CIANO } else { $SUAVE })
    $ui.BPin.ToolTip = 'Fixar sempre por cima das outras janelas ' + $(if ($win.Topmost) { '(ligado)' } else { '(desligado)' })
})
$script:opacs = @(1.0, 0.88, 0.72); $script:iop = 0
$ui.BOpac.Add_Click({ $script:iop = ($script:iop + 1) % 3; $win.Opacity = $script:opacs[$script:iop]; Msg ('Transparência: {0:N0}%' -f ((1 - $script:opacs[$script:iop]) * 100)) })
$ui.BTask.Add_Click({ Start-Process taskmgr.exe })
$ui.BPrint.Add_Click({ Start-Process 'ms-screenclip:' })
$script:modo = 'full'
$script:posModo = @{}; $script:modoAtual = $null
function Guardar-Pos {
    if (-not $script:modoAtual) { $script:modoAtual = $script:modo }
    $script:posModo[$script:modoAtual] = @([int]$win.Left, [int]$win.Top)
    $cfg.Pos = @{}; foreach ($k in $script:posModo.Keys) { $cfg.Pos[$k] = $script:posModo[$k] }; Salvar-Cfg
}
function Trocar-Modo($modo) {
    if ($modo -is [bool]) { $modo = $(if ($modo) { 'mini' } else { 'full' }) }
    $script:modo = $modo; $mini = ($modo -eq 'mini'); $comp = ($modo -eq 'compact')
    $velho = $script:modoAtual
    if ($velho -and $win.IsLoaded) { $script:posModo[$velho] = @($win.Left, $win.Top) }
    $dir = $win.Left + $win.ActualWidth
    $baixo = $win.Top + $win.ActualHeight
    $waA = [Windows.SystemParameters]::WorkArea
    $colaBaixo = ($waA.Bottom - $baixo) -lt 60
    $ui.Full.Visibility = $(if ($mini) { 'Collapsed' } else { 'Visible' })
    $ui.Mini.Visibility = $(if ($mini) { 'Visible' } else { 'Collapsed' })
    foreach ($k in 'Det','Acoes','Status','Rodape') { $ui[$k].Visibility = $(if ($comp) { 'Collapsed' } else { 'Visible' }) }
    $ui.ResBox.Visibility = $(if ($comp) { 'Visible' } else { 'Collapsed' })
    $ui.Gauges.Margin = '12,2,12,0'
    $ui.BComp.Content = $(if ($comp) { [string][char]0xE740 } else { [string][char]0xE73F })
    $ui.BComp.ToolTip = $(if ($comp) { 'Abrir o painel completo' } else { 'Modo compacto: mostrar só os círculos' })
    Render; $win.UpdateLayout()
    $wa = [Windows.SystemParameters]::WorkArea
    $win.Left = [math]::Max($wa.Left, [math]::Min($dir - $win.ActualWidth, $wa.Right - $win.ActualWidth))
    $novoTop = if ($colaBaixo) { $baixo - $win.ActualHeight } else { $win.Top }
    $win.Top = [math]::Max($wa.Top, [math]::Min($novoTop, $wa.Bottom - $win.ActualHeight))
    $sv = $script:posModo[$modo]
    if ($sv) {
        $win.Left = [math]::Max($wa.Left, [math]::Min($sv[0], $wa.Right - $win.ActualWidth))
        $win.Top = [math]::Max($wa.Top, [math]::Min($sv[1], $wa.Bottom - $win.ActualHeight))
    }
    $script:modoAtual = $modo
}
$ui.BMin.Add_Click({ Trocar-Modo 'mini' })
$ui.BComp.Add_Click({ Trocar-Modo $(if ($script:modo -eq 'compact') { 'full' } else { 'compact' }) })
$ui.BEstePc.Add_Click({ Start-Process explorer.exe 'shell:MyComputerFolder' })
$ui.BBibli.Add_Click({ Start-Process explorer.exe 'shell:Libraries' })
$ui.BExpandir.Add_Click({ Trocar-Modo $false })

# limpar RAM em segundo plano (não trava)
$script:limp = $null
$limpar = {
    if ($script:limp) { return }
    Msg '🚀 Limpando a RAM...'
    $ps = [powershell]::Create()
    [void]$ps.AddScript({
        $antes = (Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory; $n = 0
        foreach ($p in [Diagnostics.Process]::GetProcesses()) { try { if ([Mem]::EmptyWorkingSet($p.Handle)) { $n++ } } catch {} }
        Start-Sleep -Milliseconds 600
        @([math]::Max(0, [math]::Round(((Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory - $antes) / 1024)), $n)
    })
    $script:limp = @{ PS = $ps; H = $ps.BeginInvoke() }
}
$ui.BLimpar.Add_Click($limpar); $ui.BLimparMini.Add_Click($limpar)

# ícone da janela com o selo N
$ic = New-Object Windows.Controls.Grid; $ic.Width = 64; $ic.Height = 64; $ic.Background = (B '#04110d')
$icb = New-Object Windows.Controls.Border; $icb.BorderBrush = (B $CIANO); $icb.BorderThickness = 4; $icb.CornerRadius = 14; $icb.Margin = '4'
$ict = New-Object Windows.Controls.TextBlock; $ict.Text = 'N'; $ict.FontFamily = 'Georgia'; $ict.FontWeight = 'Bold'; $ict.FontSize = 36; $ict.Foreground = (B $CIANO); $ict.HorizontalAlignment = 'Center'; $ict.VerticalAlignment = 'Center'
$ice = New-Object Windows.Shapes.Ellipse; $ice.Width = 10; $ice.Height = 10; $ice.Fill = (B '#e0461b'); $ice.HorizontalAlignment = 'Right'; $ice.VerticalAlignment = 'Bottom'; $ice.Margin = '0,0,13,13'
[void]$ic.Children.Add($icb); [void]$ic.Children.Add($ict); [void]$ic.Children.Add($ice)
$ic.Measure((New-Object Windows.Size(64,64))); $ic.Arrange((New-Object Windows.Rect(0,0,64,64)))
$rtb = New-Object Windows.Media.Imaging.RenderTargetBitmap(64, 64, 96, 96, [Windows.Media.PixelFormats]::Pbgra32); $rtb.Render($ic)
$win.Icon = $rtb

# relógio da interface (só desenha, não coleta nada)
$timer = New-Object Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromMilliseconds(1000)
$timer.Add_Tick({
    try { Render-Atualizacao } catch {}
    if ($cfg.AutoUpd -and ((Get-Date) - $script:updChecado).TotalHours -ge 6) { Verificar-Atualizacao }
    for ($q = $script:tarefas.Count - 1; $q -ge 0; $q--) { $tk = $script:tarefas[$q]; if ($tk.H.IsCompleted) { $r = $null; try { $r = $tk.PS.EndInvoke($tk.H) } catch {}; $tk.PS.Dispose(); $script:tarefas.RemoveAt($q); try { & $tk.Fim $r } catch {} } }
    if ($sync.Data) { Render-Ferramentas $sync.Data }
    if ($script:limp -and $script:limp.H.IsCompleted) {
        $r = $script:limp.PS.EndInvoke($script:limp.H); $script:limp.PS.Dispose(); $script:limp = $null
        Msg "🚀 Liberados ~$($r[0]) MB de RAM ($($r[1]) processos)"
        if ($ui.Mini.Visibility -eq 'Visible') { $ui.MiniTxt.Text = "🚀 Liberados ~$($r[0]) MB!"; $ui.MiniTxt.Foreground = B $CIANO; return }
    }
    Render
})
# ---------- VPN e bloqueador ----------
$script:tarefas = New-Object System.Collections.ArrayList
function Em-Fundo($bloco, $fim) {
    $ps = [powershell]::Create(); [void]$ps.AddScript($bloco)
    [void]$script:tarefas.Add(@{ PS = $ps; H = $ps.BeginInvoke(); Fim = $fim })
}
$WC = "$env:ProgramFiles\Cloudflare\Cloudflare WARP\warp-cli.exe"
$ADG = @('94.140.14.14', '94.140.15.15'); $ADG6 = @('2a10:50c0::ad1:ff', '2a10:50c0::ad2:ff')
$CIDADES = @{ GIG = 'Rio de Janeiro, Brasil'; GRU = 'São Paulo, Brasil'; FOR = 'Fortaleza, Brasil'; POA = 'Porto Alegre, Brasil'; CWB = 'Curitiba, Brasil'; BSB = 'Brasília, Brasil'; SSA = 'Salvador, Brasil'; REC = 'Recife, Brasil'; BEL = 'Belém, Brasil'; CNF = 'Belo Horizonte, Brasil'; FLN = 'Florianópolis, Brasil'; MAO = 'Manaus, Brasil'; GYN = 'Goiânia, Brasil'; VCP = 'Campinas, Brasil'; EZE = 'Buenos Aires, Argentina'; SCL = 'Santiago, Chile'; LIS = 'Lisboa, Portugal'; MIA = 'Miami, EUA' }
$sync.Inst = $null
$script:ocupado = $false
function Render-Ferramentas($d) {
    $v = $d.Warp; $adsOn = [bool]($d.Dns | Where-Object { $ADG -contains $_ })
    $ui.TVpnBtn.Text = 'VPN  ·  ' + $(switch ($v) { 'Connected' { 'ligada' } 'NaoInstalado' { 'instalar' } $null { '...' } default { 'desligada' } })
    $ui.TAdsBtn.Text = 'Bloqueador  ·  ' + $(if ($adsOn) { 'ligado' } else { 'desligado' })
    if ($script:sel -eq 'VPN') {
        switch ($v) {
            'Connected'    { $ui.VDot.Fill = B $CIANO; $ui.VTit.Text = $(if ($script:recemInst) { 'Concluído! Sua VPN está ligada' } else { 'VPN ligada' }); $ui.VDet.Text = 'Sua conexão está protegida e seu IP real está escondido.'; $ui.BVpn.Content = 'Desligar VPN' }
            'NaoInstalado' { $ui.VDot.Fill = B $SUAVE; $ui.VTit.Text = 'Cloudflare WARP não está instalado'; $ui.VDet.Text = 'Clique abaixo para baixar e instalar (grátis, ~100 MB).'; $ui.BVpn.Content = 'Baixar e instalar' }
            $null          { $ui.VTit.Text = 'Verificando...' }
            default        { $ui.VDot.Fill = B $AMAR; $ui.VTit.Text = $(if ($script:recemInst) { 'Concluído! Agora você pode usar sua VPN' } else { 'VPN desligada' }); $ui.VDet.Text = $(if ($v -eq 'Connecting') { 'Conectando...' } else { 'Seu IP real está visível para os sites.' }); $ui.BVpn.Content = 'Ligar VPN' }
        }
    }
    if ($script:sel -eq 'VPN') {
        $tr = $d.Trace
        if ($tr -and $tr.colo) {
            $cid = $(if ($CIDADES[$tr.colo]) { $CIDADES[$tr.colo] } else { "código $($tr.colo), $($tr.loc)" })
            $ui.VSrv.Text = $(if ($v -eq 'Connected') { "Servidor: Cloudflare · $cid ($($tr.colo))" } else { "Servidor que será usado: Cloudflare · $cid ($($tr.colo))" })
            $ui.VIp.Text = $(if ($tr.warp -eq 'on') { "IP que os sites veem: $($tr.ip) (da Cloudflare)" } else { "Seu IP real: $($tr.ip)" })
        } else { $ui.VSrv.Text = $(if ($v -eq 'NaoInstalado') { '' } else { 'Servidor: descobrindo...' }); $ui.VIp.Text = '' }
        $in = $sync.Inst
        if ($in -and $in.Fase -ne 'pronto') {
            $ui.VProg.Visibility = 'Visible'
            switch ($in.Fase) {
                'baixando'     { $ui.VBar.IsIndeterminate = $false; $ui.VBar.Value = $in.Pct; $ui.VProgTxt.Text = "Baixando o WARP... $($in.Pct)%  ($($in.Mb))"; $ui.BVpn.Content = 'Baixando...' }
                'instalando'   { $ui.VBar.IsIndeterminate = $true; $ui.VProgTxt.Text = 'Instalando... aceite o aviso do Windows se aparecer.'; $ui.BVpn.Content = 'Instalando...' }
                'configurando' { $ui.VBar.IsIndeterminate = $true; $ui.VProgTxt.Text = 'Configurando a VPN...'; $ui.BVpn.Content = 'Quase lá...' }
                'erro'         { $ui.VBar.IsIndeterminate = $false; $ui.VBar.Value = 0; $ui.VProgTxt.Text = "Não deu certo: $($in.Erro)"; $ui.BVpn.Content = 'Tentar de novo'; $script:ocupado = $false }
            }
        } else { $ui.VProg.Visibility = 'Collapsed' }
        if ($in -and $in.Fase -eq 'pronto') { $sync.Inst = $null; $script:ocupado = $false; $script:recemInst = $true; Msg 'Concluído! Agora você pode usar sua VPN.' }
    }
    if ($script:sel -eq 'Ads') {
        if ($adsOn) { $ui.ADot.Fill = B $CIANO; $ui.ATit.Text = 'Bloqueador ligado'; $ui.ADet.Text = 'DNS atual: AdGuard (' + ($ADG -join ', ') + ')'; $ui.BAds.Content = 'Desligar bloqueador' }
        else { $ui.ADot.Fill = B $SUAVE; $ui.ATit.Text = 'Bloqueador desligado'; $ui.ADet.Text = 'DNS atual: ' + $(if ($d.Dns) { ($d.Dns | Select-Object -Unique) -join ', ' } else { 'automático do roteador' }); $ui.BAds.Content = 'Ligar bloqueador' }
    }
    if ($sync.Inst -and $sync.Inst.Fase -eq 'erro') { $script:ocupado = $false }
    $script:vpnEstado = $v; $script:adsOn = $adsOn
}
$ui.BIrVpn.Add_Click({ Selecionar 'VPN' }); $ui.BIrAds.Add_Click({ Selecionar 'Ads' })
$ui.BCfgVpn.Add_Click({ Selecionar 'VPN' }); $ui.BCfgAds.Add_Click({ Selecionar 'Ads' })
$ui.BVoltaVpn.Add_Click({ Selecionar 'Rede' }); $ui.BVoltaAds.Add_Click({ Selecionar 'Rede' })
$ui.BVpn.Add_Click({
    if ($script:ocupado) { return }
    if ($script:vpnEstado -eq 'NaoInstalado') {
        $script:ocupado = $true; $sync.Inst = [hashtable]::Synchronized(@{ Fase = 'baixando'; Pct = 0; Mb = '...'; Erro = '' })
        $rs = [runspacefactory]::CreateRunspace(); $rs.Open(); $rs.SessionStateProxy.SetVariable('sync', $sync); $rs.SessionStateProxy.SetVariable('WC', $WC)
        $ps = [powershell]::Create(); $ps.Runspace = $rs
        [void]$ps.AddScript({
            $I = $sync.Inst
            try {
                [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
                $msi = Join-Path $env:TEMP 'NascimentoDev-CloudflareWARP.msi'
                $resp = [Net.HttpWebRequest]::Create('https://1111-releases.cloudflareclient.com/windows/Cloudflare_WARP_Release-x64.msi').GetResponse()
                $tot = $resp.ContentLength; $in = $resp.GetResponseStream(); $out = [IO.File]::Create($msi); $buf = New-Object byte[] 131072; $lido = 0
                while (($n = $in.Read($buf, 0, $buf.Length)) -gt 0) { $out.Write($buf, 0, $n); $lido += $n; $I.Pct = [int](100 * $lido / $tot); $I.Mb = '{0:N0} de {1:N0} MB' -f ($lido / 1MB), ($tot / 1MB) }
                $out.Close(); $in.Close(); $resp.Close()
                $sig = Get-AuthenticodeSignature $msi
                if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch 'Cloudflare') { throw 'o arquivo baixado não tem a assinatura oficial da Cloudflare' }
                $I.Fase = 'instalando'
                try { $p = Start-Process msiexec -Verb RunAs -ArgumentList "/i `"$msi`" /qn /norestart" -Wait -PassThru } catch { throw 'a permissão de administrador foi negada' }
                if ($p.ExitCode -notin 0, 3010) { throw "o instalador retornou o código $($p.ExitCode)" }
                $I.Fase = 'configurando'
                for ($k = 0; $k -lt 30 -and -not (Test-Path $WC); $k++) { Start-Sleep 2 }
                for ($k = 0; $k -lt 15; $k++) { $o = & $WC --accept-tos registration show 2>&1 | Out-String; if ($LASTEXITCODE -eq 0) { break }; & $WC --accept-tos registration new 2>&1 | Out-Null; Start-Sleep 2 }
                Remove-Item $msi -ErrorAction SilentlyContinue
                $I.Fase = 'pronto'
            } catch { $I.Erro = $_.Exception.Message; $I.Fase = 'erro' }
        })
        [void]$ps.BeginInvoke()    } elseif ($script:vpnEstado -eq 'Connected') {
        $script:ocupado = $true; $ui.BVpn.Content = 'Desligando...'
        Em-Fundo ([scriptblock]::Create("& '$WC' --accept-tos disconnect 2>&1 | Out-String")) { $script:ocupado = $false; Msg 'VPN desligada.' }
    } else {
        $script:ocupado = $true; $ui.BVpn.Content = 'Ligando...'
        Em-Fundo ([scriptblock]::Create("& '$WC' --accept-tos registration show 2>&1 | Out-Null; if (`$LASTEXITCODE) { & '$WC' --accept-tos registration new 2>&1 | Out-Null }; & '$WC' --accept-tos connect 2>&1 | Out-String")) { $script:ocupado = $false; Msg 'VPN ligando... (leva alguns segundos)' }
    }
})
$ui.BAds.Add_Click({
    if ($script:ocupado) { return }
    $ligar = -not $script:adsOn
    if ($ligar) {
        $ant = @()
        foreach ($a in @(Get-NetAdapter -Physical | Where-Object Status -eq 'Up')) {
            $g = $a.InterfaceGuid
            $v4 = (Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\$g" -Name NameServer -ErrorAction SilentlyContinue).NameServer
            $v6 = (Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip6\Parameters\Interfaces\$g" -Name NameServer -ErrorAction SilentlyContinue).NameServer
            $ant += @{ If = $a.ifIndex; V4 = "$v4"; V6 = "$v6" }
        }
        if (-not ($ant | Where-Object { "$($_.V4)" -match '94\.140\.1[45]' })) { $cfg.DnsAnt = $ant; Salvar-Cfg }
        $lista = ($ADG + $ADG6) -join ','
        $cmd = (($ant | ForEach-Object { "Set-DnsClientServerAddress -InterfaceIndex $($_.If) -ServerAddresses $lista" }) -join '; ') + '; ipconfig /flushdns'
    } else {
        $partes = @()
        foreach ($s in @($cfg.DnsAnt)) {
            if (-not $s) { continue }
            $srv = @(("$($s.V4) $($s.V6)" -split '[ ,]+') | Where-Object { $_ })
            $partes += $(if ($srv.Count) { "Set-DnsClientServerAddress -InterfaceIndex $($s.If) -ServerAddresses $($srv -join ',')" } else { "Set-DnsClientServerAddress -InterfaceIndex $($s.If) -ResetServerAddresses" })
        }
        if (-not $partes.Count) { $partes = @("Get-NetAdapter -Physical | ForEach-Object { Set-DnsClientServerAddress -InterfaceIndex `$_.ifIndex -ResetServerAddresses }") }
        $cmd = ($partes -join '; ') + '; ipconfig /flushdns'
    }    try {
        $script:ocupado = $true
        $p = Start-Process powershell -Verb RunAs -WindowStyle Hidden -ArgumentList '-NoProfile', '-Command', $cmd -PassThru
        Em-Fundo ([scriptblock]::Create("Wait-Process -Id $($p.Id) -ErrorAction SilentlyContinue")) { $script:ocupado = $false }
        Msg $(if ($ligar) { 'Bloqueador ligado! Reabra o navegador.' } else { 'Bloqueador desligado.' })
    } catch { $script:ocupado = $false; Msg 'Cancelado (precisa da permissão de administrador).' $AMAR }
})
# ---------- configurações (salvas em config.json) ----------
$procArq = [Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
$EH_EXE = [IO.Path]::GetFileNameWithoutExtension($procArq) -notmatch '^(powershell|pwsh)$'
$PASTA = if ($EH_EXE) { Split-Path $procArq } else { $PSScriptRoot }
$cfgArq = Join-Path $PASTA 'config.json'
$todos = @('Rede','RAM','CPU','GPU','Disco','Armazenamento')
$cfg = @{ Circulos = $todos; Modo = 'full'; Topo = $true; AutoUpd = $true }
if (Test-Path $cfgArq) { try { $j = Get-Content $cfgArq -Raw | ConvertFrom-Json; if ($j.Circulos) { $cfg.Circulos = @($j.Circulos) }; if ($j.Modo) { $cfg.Modo = $j.Modo }; if ($null -ne $j.Topo) { $cfg.Topo = [bool]$j.Topo }; if ($null -ne $j.AutoUpd) { $cfg.AutoUpd = [bool]$j.AutoUpd }; if ($j.Pos) { foreach ($pp in $j.Pos.PSObject.Properties) { $script:posModo[$pp.Name] = @([double]$pp.Value[0], [double]$pp.Value[1]) } }; if ($j.DnsAnt) { $cfg.DnsAnt = @($j.DnsAnt | ForEach-Object { @{ If = $_.If; V4 = $_.V4; V6 = $_.V6 } }) } } catch {} }
$atalho = Join-Path ([Environment]::GetFolderPath('Startup')) 'NascimentoDev Hardware Monitor.lnk'
function Salvar-Cfg { $cfg | ConvertTo-Json -Depth 4 | Set-Content $cfgArq -Encoding UTF8 }
function Aplicar-Circulos {
    $vis = @($todos | Where-Object { $cfg.Circulos -contains $_ })
    foreach ($k in $todos) { $gauges[$k].Border.Visibility = $(if ($vis -contains $k) { 'Visible' } else { 'Collapsed' }) }
    $ui.Gauges.Columns = [math]::Max(1, $vis.Count)
    if ($script:sel -notin 'Config','VPN','Ads' -and $vis -notcontains $script:sel) { Selecionar $vis[0] }
}
$script:cfgPronto = $false
foreach ($k in $todos) {
    $cb = New-Object Windows.Controls.CheckBox; $cb.Content = $k; $cb.Tag = $k; $cb.Foreground = (B $TEXTO); $cb.Margin = '0,0,14,6'
    $cb.IsChecked = ($cfg.Circulos -contains $k); $cb.ToolTip = "Mostrar o círculo $k"
    $cb.Add_Click({ param($s,$e)
        $marc = @($ui.CfgCirc.Children | Where-Object { $_.IsChecked } | ForEach-Object { $_.Tag })
        if ($marc.Count -eq 0) { $s.IsChecked = $true; Msg 'Deixe pelo menos um círculo.' $AMAR; return }
        $cfg.Circulos = $marc; Salvar-Cfg; Aplicar-Circulos })
    [void]$ui.CfgCirc.Children.Add($cb)
}
foreach ($r in @(@{ C = 'RFull'; M = 'full' }, @{ C = 'RComp'; M = 'compact' }, @{ C = 'RMini'; M = 'mini' })) {
    $ui[$r.C].Tag = $r.M; $ui[$r.C].Add_Checked({ param($s,$e) if ($script:cfgPronto) { $cfg.Modo = $s.Tag; Salvar-Cfg } })
}
$ui.CTop.Add_Click({ $cfg.Topo = [bool]$ui.CTop.IsChecked; $win.Topmost = $cfg.Topo; $ui.BPin.Foreground = B $(if ($win.Topmost) { $CIANO } else { $SUAVE }); Salvar-Cfg })
$ui.CBoot.Add_Click({
    if ($ui.CBoot.IsChecked) {
        $sh = New-Object -ComObject WScript.Shell; $lk = $sh.CreateShortcut($atalho)
        if ($EH_EXE) { $lk.TargetPath = $procArq } else { $lk.TargetPath = 'wscript.exe'; $lk.Arguments = '"' + (Join-Path $PASTA 'NascimentoDev Hardware Monitor.vbs') + '"' }; $lk.WorkingDirectory = $PASTA; $lk.Save()
        Msg 'Vai abrir junto com o Windows.'
    } else { Remove-Item $atalho -ErrorAction SilentlyContinue; Msg 'Não abre mais com o Windows.' }
})
$ui.BCfg.Add_Click({ if ($script:modo -eq 'compact') { Trocar-Modo 'full' }; if ($script:sel -eq 'Config') { Aplicar-Circulos; Selecionar @($todos | Where-Object { $cfg.Circulos -contains $_ })[0] } else { Selecionar 'Config'; Mostrar-Aba 'Geral' } })
function Aplicar-Cfg {
    $ui.CfgCirc.Children | ForEach-Object { $_.IsChecked = ($cfg.Circulos -contains $_.Tag) }
    $ui[@{ full = 'RFull'; compact = 'RComp'; mini = 'RMini' }[$cfg.Modo]].IsChecked = $true
    $ui.CTop.IsChecked = $cfg.Topo; $win.Topmost = $cfg.Topo; $ui.BPin.Foreground = B $(if ($cfg.Topo) { $CIANO } else { $SUAVE })
    $ui.CBoot.IsChecked = (Test-Path $atalho)
    $ui.CAutoUpd.IsChecked = $cfg.AutoUpd; Mostrar-Aba 'Geral'
    if (-not $cfg.AutoUpd) { $ui.UTit.Text = 'Aviso automático desligado'; $ui.UDet.Text = 'Clique em Verificar agora para procurar versão nova.' }
    $script:cfgPronto = $true
    Selecionar @($todos | Where-Object { $cfg.Circulos -contains $_ })[0]; Aplicar-Circulos
    if ($cfg.Modo -ne 'full') { Trocar-Modo $cfg.Modo }
}
$REPO = 'adriannascimentodev/hardware-monitor'
$SITE = 'https://adriannascimentodev.github.io/'
$PAG = 'https://adriannascimentodev.github.io/hardware-monitor/'

function Mostrar-Aba($nome) {
    if ($script:sel -ne 'Config') { if ($script:modo -eq 'compact') { Trocar-Modo 'full' }; Selecionar 'Config' }
    foreach ($ab in 'Geral', 'Atu', 'Aval', 'Sobre') {
        $on = $ab -eq $nome
        $ui["Cfg$ab"].Visibility = $(if ($on) { 'Visible' } else { 'Collapsed' })
        $ui["Tab$ab"].Background = B $(if ($on) { '#1b3d33' } else { '#0b211a' })
        $ui["Tab$ab"].Foreground = B $(if ($on) { $CIANO } else { $TEXTO })
    }
    $script:aba = $nome
    if ($nome -eq 'Atu' -and $script:updChecado -eq [datetime]::MinValue) { Verificar-Atualizacao -Manual }
}
foreach ($ab in 'Geral', 'Atu', 'Aval', 'Sobre') { $ui["Tab$ab"].Add_Click({ param($s) Mostrar-Aba $s.Tag }) }
function Abrir-Avaliacao { Mostrar-Aba 'Aval' }

# --- avaliação ---
$AVNOMES = 'Muito ruim', 'Ruim', 'Ok', 'Bom', 'Excelente'
$script:avNota = 0
for ($k = 1; $k -le 5; $k++) {
    $sb = New-Object Windows.Controls.Button
    $sb.Content = [string][char]0x2605; $sb.FontSize = 28; $sb.Background = 'Transparent'; $sb.BorderThickness = 0
    $sb.Foreground = (B '#2a4a40'); $sb.Cursor = 'Hand'; $sb.Padding = '2,0'; $sb.Tag = $k; $sb.Focusable = $false
    $sb.Template = [Windows.Markup.XamlReader]::Parse('<ControlTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" TargetType="Button"><ContentPresenter Margin="{TemplateBinding Padding}"/></ControlTemplate>')
    $sb.Add_Click({ param($s)
        $script:avNota = [int]$s.Tag; $i = 0
        foreach ($e in $ui.AvEstrelas.Children) { $i++; $e.Foreground = B $(if ($i -le $script:avNota) { '#f5c542' } else { '#2a4a40' }) }
        $ui.AvNota.Text = "$($script:avNota) de 5 · $($AVNOMES[$script:avNota - 1])"; $ui.AvNota.Foreground = B $SUAVE })
    [void]$ui.AvEstrelas.Children.Add($sb)
}
$ui.AvEnviar.Add_Click({
    if ($script:avNota -eq 0) { $ui.AvNota.Text = 'Escolha de 1 a 5 estrelas antes de continuar'; $ui.AvNota.Foreground = B $AMAR; return }
    $n = $script:avNota
    $titulo = 'Avaliação: ' + ([string][char]0x2605 * $n) + " ($n/5)"
    $corpo = "**Nota:** $n de 5 ($($AVNOMES[$n - 1]))`n`n**Avaliação:**`n$($ui.AvTexto.Text.Trim())`n`n"
    $nm = $ui.AvNome.Text.Trim(); $ct = $ui.AvContato.Text.Trim()
    if ($nm) { $corpo += "**Nome:** $nm`n" }
    if ($ct) { $corpo += "**Contato:** $ct`n" }
    $corpo += "`n_Enviado pelo programa, versão $VERSAO._"
    Start-Process ("https://github.com/$REPO/issues/new?labels=avalia%C3%A7%C3%A3o&title=" + [uri]::EscapeDataString($titulo) + '&body=' + [uri]::EscapeDataString($corpo))
    Msg 'Abrindo o GitHub... é só clicar em "Create" para publicar. Obrigado!'
})

# --- sobre ---
$ui.SobreLogo.Source = Novo-IconeLogo 104
$ui.SobreSite.Add_MouseLeftButtonUp({ Start-Process $SITE })
$ui.BSobrePag.Add_Click({ Start-Process $PAG })
$ui.BSobreGit.Add_Click({ Start-Process "https://github.com/$REPO" })
$ui.SobreVer.Text = "NascimentoDev Hardware Monitor · versão $VERSAO" + $(if ($EH_EXE) { ' (.exe)' } else { ' (script)' })

# --- atualizações ---
$script:upd = $null; $script:updChecado = [datetime]::MinValue
function Versao-Num($v) { try { [version](($v -replace '^[vV]', '') -replace '[^0-9.].*$', '') } catch { [version]'0.0' } }
function Verificar-Atualizacao([switch]$Manual) {
    $script:updChecado = Get-Date
    if ($Manual) { $ui.UTit.Text = 'Verificando...'; $ui.UDet.Text = '' }
    Em-Fundo ([scriptblock]::Create(@"
[Net.ServicePointManager]::SecurityProtocol = 'Tls12'
try { Invoke-RestMethod -Uri 'https://api.github.com/repos/$REPO/releases/latest' -Headers @{ 'User-Agent' = 'NascimentoDev-Hardware-Monitor' } -TimeoutSec 15 } catch { 'ERRO' }
"@)) {
        param($r)
        $rel = @($r)[0]
        if (-not $rel -or $rel -eq 'ERRO' -or -not $rel.tag_name) {
            $ui.UTit.Text = 'Não deu para verificar agora'; $ui.UDet.Text = 'Sem internet ou o GitHub não respondeu. Tente de novo mais tarde.'; return
        }
        $nova = Versao-Num $rel.tag_name; $atual = Versao-Num $VERSAO
        if ($nova -gt $atual) {
            $script:upd = $rel
            $ui.UTit.Text = "Versão $($rel.tag_name -replace '^v','') disponível!"; $ui.UTit.Foreground = B $AMAR
            $ui.UDet.Text = "Você está na versão $VERSAO. A atualização leva poucos segundos e o programa reabre sozinho."
            $ui.UNotas.Text = ("$($rel.body)" -replace '\*\*', '' -replace '(?m)^- ', '• ').Trim(); $ui.UNotasBox.Visibility = 'Visible'
            $ui.BAtualizar.IsEnabled = $true; $ui.BUpd.Visibility = 'Visible'
            if (-not $script:updAvisado) { $script:updAvisado = $true; Msg "Versão nova disponível ($($rel.tag_name)). Clique em Atualizar no topo." $AMAR }
        } else {
            $script:upd = $null; $ui.BUpd.Visibility = 'Collapsed'; $ui.BAtualizar.IsEnabled = $false; $ui.UNotasBox.Visibility = 'Collapsed'
            $ui.UTit.Text = 'Você está na versão mais nova'; $ui.UTit.Foreground = B $CIANO
            $ui.UDet.Text = "Versão $VERSAO · verificado às $((Get-Date).ToString('HH:mm'))"
        }
    }
}
$ui.BVerificar.Add_Click({ Verificar-Atualizacao -Manual })
$ui.BUpd.Add_Click({ Mostrar-Aba 'Atu' })
$ui.CAutoUpd.Add_Click({ $cfg.AutoUpd = [bool]$ui.CAutoUpd.IsChecked; Salvar-Cfg })

$ui.BAtualizar.Add_Click({
    $rel = $script:upd; if (-not $rel) { return }
    $nomeArq = if ($EH_EXE) { 'NascimentoDev-Hardware-Monitor.exe' } else { 'NascimentoDev-Hardware-Monitor.zip' }
    $asset = @($rel.assets | Where-Object { $_.name -eq $nomeArq })[0]
    if (-not $asset) { Start-Process $PAG; Msg 'Abrindo a página para baixar a versão nova.'; return }
    $ui.BAtualizar.IsEnabled = $false; $ui.BVerificar.IsEnabled = $false; $ui.UProg.Visibility = 'Visible'
    $sync.Upd = @{ Fase = 'baixando'; Pct = 0; Erro = '' }
    $tmp = Join-Path $env:TEMP ('NascimentoDev-upd-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    $script:updTmp = $tmp; $script:updArq = Join-Path $tmp $nomeArq
    $rs = [runspacefactory]::CreateRunspace(); $rs.Open(); $rs.SessionStateProxy.SetVariable('sync', $sync)
    $ps = [powershell]::Create(); $ps.Runspace = $rs
    [void]$ps.AddScript({ param($url, $dest, $tam)
        try {
            [Net.ServicePointManager]::SecurityProtocol = 'Tls12'
            New-Item -ItemType Directory -Force (Split-Path $dest) | Out-Null
            $rq = [Net.HttpWebRequest]::Create($url); $rq.UserAgent = 'NascimentoDev-Hardware-Monitor'; $rp = $rq.GetResponse()
            $tot = if ($rp.ContentLength -gt 0) { $rp.ContentLength } else { $tam }
            $in = $rp.GetResponseStream(); $out = [IO.File]::Create($dest); $buf = New-Object byte[] 65536; $lido = 0
            while (($n = $in.Read($buf, 0, $buf.Length)) -gt 0) { $out.Write($buf, 0, $n); $lido += $n; if ($tot) { $sync.Upd.Pct = [int](100 * $lido / $tot) } }
            $out.Close(); $in.Close(); $rp.Close()
            if ($tam -and (Get-Item $dest).Length -ne $tam) { throw 'arquivo incompleto' }
            $sync.Upd.Fase = 'pronto'
        } catch { $sync.Upd.Erro = "$($_.Exception.Message)"; $sync.Upd.Fase = 'erro' }
    }).AddArgument($asset.browser_download_url).AddArgument($script:updArq).AddArgument([long]$asset.size)
    [void]$ps.BeginInvoke()
})

function Render-Atualizacao {
    $u = $sync.Upd; if (-not $u) { return }
    switch ($u.Fase) {
        'baixando' { $ui.UBar.Value = $u.Pct; $ui.UProgTxt.Text = "Baixando a versão nova... $($u.Pct)%" }
        'erro' {
            $sync.Upd = $null; $ui.UProg.Visibility = 'Collapsed'; $ui.BAtualizar.IsEnabled = $true; $ui.BVerificar.IsEnabled = $true
            $ui.UDet.Text = "Não deu para baixar ($($u.Erro)). Tente de novo ou baixe pela página do programa."; Msg 'Falha ao baixar a atualização.' $AMAR
        }
        'pronto' {
            $sync.Upd = $null; $ui.UBar.Value = 100; $ui.UProgTxt.Text = 'Instalando e reabrindo...'
            Aplicar-Atualizacao
        }
    }
}

function Aplicar-Atualizacao {
    # um script pequeno espera este programa fechar, troca os arquivos e abre de novo
    $meuPid = $PID; $tmp = $script:updTmp; $arq = $script:updArq
    if ($EH_EXE) {
        $alvo = $procArq
        $passo = "Copy-Item -LiteralPath '$arq' -Destination '$alvo' -Force; Start-Process -FilePath '$alvo'"
    } else {
        $vbs = Join-Path $PASTA 'NascimentoDev Hardware Monitor.vbs'
        $passo = "Expand-Archive -LiteralPath '$arq' -DestinationPath '$tmp\x' -Force; Get-ChildItem '$tmp\x' -File | Where-Object { `$_.Extension -in '.ps1','.vbs','.ico','.md' -or `$_.Name -eq 'LICENSE' } | Copy-Item -Destination '$PASTA' -Force; Start-Process wscript.exe -ArgumentList ('`"' + '$vbs' + '`"')"
    }
    $sc = "Wait-Process -Id $meuPid -Timeout 30 -ErrorAction SilentlyContinue; Start-Sleep -Milliseconds 500; try { $passo } catch { Start-Process '$PAG' }; Start-Sleep 5; Remove-Item -LiteralPath '$tmp' -Recurse -Force -ErrorAction SilentlyContinue"
    $scArq = Join-Path $tmp 'aplicar.ps1'
    [IO.File]::WriteAllText($scArq, $sc, (New-Object Text.UTF8Encoding($true)))
    Start-Process powershell.exe -WindowStyle Hidden -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$scArq`""
    $script:saindo = $true; $win.Close()
}
$ui.BAval.Add_Click({ Abrir-Avaliacao })
foreach ($lg in $ui.LogoCab, $ui.LogoMini) { $lg.Add_PreviewMouseLeftButtonDown({ $_.Handled = $true; Start-Process 'https://adriannascimentodev.github.io/' }) }
$ui.Rodape.Add_MouseLeftButtonUp({ Abrir-Avaliacao })
$win.Add_Loaded({
    $wa = [Windows.SystemParameters]::WorkArea
    $win.Left = $wa.Right - $win.ActualWidth - 16; $win.Top = $wa.Bottom - $win.ActualHeight - 16
    Aplicar-Cfg; $timer.Start()
    if (-not $script:modoAtual) { $script:modoAtual = $script:modo }
    $sv = $script:posModo[$script:modo]
    if ($sv) { $win.Left = [math]::Max($wa.Left, [math]::Min($sv[0], $wa.Right - $win.ActualWidth)); $win.Top = [math]::Max($wa.Top, [math]::Min($sv[1], $wa.Bottom - $win.ActualHeight)) }
})
$win.Add_Closed({ $sync.Parar = $true; $timer.Stop() })
[void]$win.ShowDialog()
[Environment]::Exit(0)
