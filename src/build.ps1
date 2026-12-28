# Compila o NascimentoDev Hardware Monitor (C#) com o compilador que já vem no Windows
$ErrorActionPreference = 'Stop'
$aqui = $PSScriptRoot; $raiz = Split-Path $aqui
$csc = "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
$wpf = "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\WPF"
$saida = Join-Path $raiz 'build\NascimentoDev-Hardware-Monitor.exe'
New-Item -ItemType Directory -Force (Split-Path $saida) | Out-Null
& $csc /nologo /target:winexe /platform:x64 /optimize+ /codepage:65001 "/out:$saida" "/win32icon:$raiz\icone.ico" `
  "/resource:$aqui\janela.xaml,janela.xaml" `
  "/r:$wpf\PresentationFramework.dll" "/r:$wpf\PresentationCore.dll" "/r:$wpf\WindowsBase.dll" `
  /r:System.Xaml.dll /r:System.Xml.dll /r:System.Web.Extensions.dll /r:System.Core.dll /r:System.Windows.Forms.dll /r:System.Drawing.dll `
  "$aqui\App.cs" "$aqui\Coletor.cs"
if ($LASTEXITCODE -ne 0) { throw "falhou" }
"OK: $saida  ($([math]::Round((Get-Item $saida).Length/1KB)) KB)"
