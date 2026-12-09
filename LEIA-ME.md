# DuoCam

App de iPhone que grava a câmera traseira e a frontal ao mesmo tempo. O vídeo sai num arquivo só,
com a frontal numa janelinha no canto, e vai direto pra galeria.

- Toque na janelinha (ou no botão ⟳) para trocar qual câmera fica grande. Dá pra trocar no meio da gravação.
- Vídeo 1080x1920 (vertical), 30 fps, HEVC, com áudio.

## Como é compilado (sem Mac)

Cada push no branch `main` roda o GitHub Actions num Mac da nuvem (`.github/workflows/build.yml`).
Ele gera o projeto com XcodeGen, compila sem assinatura e publica o artefato `DuoCam-ipa`.

## Como instalar no iPhone (pelo Windows)

1. Instale o **iTunes** e o **iCloud** baixados do site da Apple (não da Microsoft Store).
2. Instale o **Sideloadly** (sideloadly.io).
3. Ligue o iPhone no PC pelo cabo e toque em "Confiar".
4. No Sideloadly, arraste o `DuoCam.ipa`, informe seu Apple ID e clique em **Start**.
5. No iPhone:
   - Ajustes > Privacidade e Segurança > **Modo de Desenvolvedor**: ative e reinicie.
   - Ajustes > Geral > **VPN e Gerenciamento de Dispositivo**: confie no seu Apple ID.
6. Com Apple ID gratuito, o app vale por **7 dias**. Depois é só repetir o passo 4 (ou ativar o auto-refresh do Sideloadly pelo Wi-Fi).
