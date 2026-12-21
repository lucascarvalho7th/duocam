# DuoCam

App de iPhone que grava a câmera traseira e a frontal **ao mesmo tempo**, num único vídeo.

Feito para quem quer gravar a cena e a própria reação juntas (vlogs, reviews, chamadas, tutoriais) sem editar depois.

## Funcionalidades

- Grava as duas câmeras juntas; a frontal aparece numa janelinha no canto.
- Toque na janelinha (ou no botão ⟳) para trocar qual câmera fica grande — funciona até no meio da gravação.
- Vídeo vertical 1080x1920, 30 fps, HEVC, com áudio.
- Ao parar, o vídeo é salvo direto na galeria.

Requisitos: iPhone com iOS 17 ou mais novo (e com suporte a gravação multicâmera).

## Como compilar

O projeto Xcode é gerado a partir do `project.yml` com o [XcodeGen](https://github.com/yonaskolb/XcodeGen).

Num Mac:

```bash
brew install xcodegen
xcodegen generate
open DuoCam.xcodeproj
```

Sem Mac: o repositório tem um workflow do GitHub Actions (`.github/workflows/build.yml`) que gera o projeto,
compila sem assinatura e publica o artefato `DuoCam-ipa`. O GitHub Actions está **desligado** neste
repositório no momento; para usar, reative-o em *Settings > Actions* e rode o workflow manualmente.

## Como instalar no iPhone (pelo Windows)

1. Instale o **iTunes** e o **iCloud** baixados do site da Apple (não da Microsoft Store).
2. Instale o **Sideloadly** (sideloadly.io).
3. Ligue o iPhone no PC pelo cabo e toque em "Confiar".
4. No Sideloadly, arraste o `DuoCam.ipa`, informe seu Apple ID e clique em **Start**.
5. No iPhone:
   - Ajustes > Privacidade e Segurança > **Modo de Desenvolvedor**: ative e reinicie.
   - Ajustes > Geral > **VPN e Gerenciamento de Dispositivo**: confie no seu Apple ID.
6. Com Apple ID gratuito, o app vale por **7 dias**. Depois é só repetir o passo 4 (ou ativar o auto-refresh do Sideloadly pelo Wi-Fi).

## Estrutura

```
Sources/
  DuoCamApp.swift             # entrada do app
  CameraViewController.swift  # tela: prévias, botão de gravar e troca de câmera
  CameraEngine.swift          # captura multicâmera, composição e gravação do vídeo
project.yml                   # definição do projeto para o XcodeGen
.github/workflows/build.yml   # build do .ipa na nuvem (Actions desligado)
```

## Tecnologias

Swift, SwiftUI, UIKit, AVFoundation (`AVCaptureMultiCamSession`), Core Image, Photos e XcodeGen.

## Licença

Licença a definir.
