# NascimentoDev Hardware Monitor

Programinha **grátis e de código aberto** para Windows 10/11, feito pela [NascimentoDev](https://adriannascimentodev.github.io/) para mostrar o nosso trabalho.

- Rede, RAM, CPU, GPU, disco e armazenamento em tempo real, em círculos que você escolhe
- Limpar RAM com um clique
- VPN grátis (instala e controla o Cloudflare WARP)
- Bloqueador de anúncios para o PC inteiro (AdGuard DNS), que devolve o seu DNS anterior ao desligar
- Modos completo, compacto e barra mínima

**Baixar:** [página do programa](https://adriannascimentodev.github.io/hardware-monitor/) ou a [última versão](https://github.com/adriannascimentodev/hardware-monitor/releases/latest).

## Como rodar
Baixe `NascimentoDev-Hardware-Monitor.exe` e abra. Não precisa instalar nada.

Desde a v2.0 o programa é escrito em **C# (WPF, .NET Framework 4)**, com o código em `src/`. Ele usa ~30 MB de RAM e ~1% de CPU, na faixa do Gerenciador de Tarefas.
Para compilar, rode `src\build.ps1`. Ele usa o `csc.exe` que já vem no Windows e gera `build\NascimentoDev-Hardware-Monitor.exe`.
O `painel.ps1` é a versão antiga em PowerShell (até a v1.5), mantida como referência.

## Feedback
Clique na ★ do programa para dar sua nota, ou [avalie aqui](https://github.com/adriannascimentodev/hardware-monitor/issues/new?template=avaliacao.yml). Achou um bug ou tem uma ideia? [Abra uma issue](https://github.com/adriannascimentodev/hardware-monitor/issues/new/choose).
Precisa de um site ou sistema? Fale com a NascimentoDev pelo [portfólio](https://adriannascimentodev.github.io/).

Licença MIT. Cloudflare, WARP e AdGuard são marcas de seus donos; este projeto não é afiliado a eles.