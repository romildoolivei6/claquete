# Claquete

Aplicativo para Windows que cria vídeos com inteligência artificial no próprio computador: sem conta, sem assinatura e sem internet depois de baixar os modelos.

- **Conversa com dois caminhos:** conte a ideia e a IA escreve o roteiro em cenas, ou cole um prompt pronto.
- **Calendário:** marque os dias, dê um tema para cada um e o aplicativo cria o vídeo na hora escolhida.
- **Identifica o computador:** placa de vídeo, processador, memória e disco. Escolhe o modelo e a qualidade, e confere se a placa cria a imagem certa antes de usá-la.
- **Ajustes:** formato deitado, em pé ou quadrado, estilo, qualidade, duração das cenas, foto inicial e trilha sonora.
- **Vídeo pronto:** baixar, refazer só uma cena, trocar a trilha, criar outra versão ou passar do rascunho para a qualidade padrão.
- **Nada se perde:** se a criação parar no meio, as cenas prontas ficam guardadas e dá para continuar dali.
- **Conferência:** cada cena é verificada. Cores piscando, imagem preta ou parada são refeitas uma vez e, se continuarem, o aplicativo avisa.

## Requisitos

Windows 10 (1903) ou 11 de 64 bits, 8 GB de memória (16 GB recomendados) e cerca de 15 GB livres. Uma placa de vídeo com Vulkan deixa tudo muito mais rápido; sem ela, o processador faz o trabalho, devagar.

## Como funciona

| Parte | Programa | Licença |
| --- | --- | --- |
| Vídeo | [stable-diffusion.cpp](https://github.com/leejet/stable-diffusion.cpp), com Vulkan e processador | MIT |
| Ideias e roteiros | [llama.cpp](https://github.com/ggml-org/llama.cpp) | MIT |
| Montagem | [FFmpeg](https://ffmpeg.org), versão LGPL | LGPL 3+ |
| Modelos de vídeo | FastWan 2.2 e Wan 2.2 TI2V 5B, com UMT5-XXL | Apache 2.0 |
| Modelos de texto | Gemma 4 e Qwen 3.5 | Apache 2.0 |

Cada motor roda como processo separado e termina junto com o aplicativo. Os modelos vêm do Hugging Face e são conferidos por SHA-256. Vídeos, conversas e modelos ficam em `%LOCALAPPDATA%\Claquete`.

## Compilar

O GitHub Actions faz tudo em `.github/workflows/windows.yml`: compila os motores (`scripts/compilar-*-windows.ps1`), o aplicativo Flutter, o instalador e a versão portátil, e testa com os modelos de verdade. Não há chaves nem senhas no repositório.
