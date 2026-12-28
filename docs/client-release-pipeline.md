# Pipeline de Release Multiplataforma do Cliente (Android & Desktop)

Este documento descreve como o cliente **Loci Arena** é empacotado e distribuído a partir da versão `0.4.1` para **Android**, **Linux**, **Windows**, **macOS** e pacote **`.love`** puro pelo workflow unificado [`.github/workflows/release-client.yml`](../.github/workflows/release-client.yml).

---

## 1. Artefatos Publicados por Release (`tags: v*`)

| Plataforma | Artefato | Detalhes |
| :--- | :--- | :--- |
| **Android** | `loci-arena-<versao>-release.apk` + `version.json` | APK assinado (`love-android 11.5a`) com `libpb.so` e auto-updater (`ApkUpdater.java`) |
| **Linux (x86_64)** | `loci-arena-<versao>-linux-x86_64.AppImage` | AppImage autocontido (`love 11.5` + `game.love` + `pb.so` compilado em C99 com glibc <= 2.14) |
| **Windows (x64)** | `loci-arena-<versao>-win64-setup.exe` | Instalador NSIS (instalação por usuário em `%LOCALAPPDATA%\Loci Arena`, atalhos e desinstalador) |
| **Windows (x64 portátil)** | `loci-arena-<versao>-win64-portable.zip` | Pasta portátil pronta para extrair e executar `LociArena.exe` |
| **macOS (Universal)** | `loci-arena-<versao>-macos-universal.zip` | `Loci Arena.app` Universal (`arm64` + `x86_64`) com `pb.dylib` e `README-macOS.txt`, gerado no `ubuntu-latest` (ou `.dmg` via `--format dmg` no macOS) |
| **Multiplataforma** | `loci-arena-<versao>.love` | Pacote Love2D puro para quem já possui `love` 11.5+ instalado |
| **Integridade** | `SHA256SUMS.txt` | Checksums SHA-256 unificados de todos os artefatos |

---

## 2. Adaptações do Cliente para Builds Empacotados (`fused`)

1. **Resolução de bibliotecas nativas ([`client/src/runtime_paths.lua`](../client/src/runtime_paths.lua)):**
   - Em [`client/main.lua`](../client/main.lua), `RuntimePaths.apply_native_cpaths()` é executado **antes** de `require("loci_client")` (pois `loci/network/schema.lua` carrega `pb` na inicialização do módulo).
   - Quando o jogo é aberto fora do repositório (AppImage, `.app` no Finder ou `.exe` via atalho), os caminhos absolutos baseados em `APPDIR`, `love.filesystem.getSource()` e `love.filesystem.getSourceBaseDirectory()` são adicionados no início de `package.cpath`:
     - **Linux AppImage:** `$APPDIR/lib/lua/5.1/?.so` e `$APPDIR/lib/?.so`
     - **macOS `.app`:** `Contents/Frameworks/?.dylib` e `Contents/Resources/?.dylib`
     - **Windows `.exe`:** `<pasta_do_exe>\?.dll`
2. **Tela de Conexão automática em builds empacotados:**
   - `RuntimePaths.should_show_connect_screen()` abre a `ConnectScreen` por padrão quando `love.filesystem.isFused()` é `true` (a menos que `LOCI_SERVER_IP` esteja definido ou `--quick-connect` / `LOCI_CONNECT_UI=0` sejam passados), mantendo o *fast-path* local no desenvolvimento (`./scripts/run_client.sh`).
3. **Ícone da janela desktop:**
   - [`client/conf.lua`](../client/conf.lua) define `t.window.icon = "assets/ui/hud/connect_logo_emblem.png"` para builds desktop.

---

## 3. Uso Local dos Scripts de Empacotamento

```bash
# 1. Gerar o pacote .love limpo
./scripts/package_love.sh dist/loci-arena-0.4.1.love

# 2. Gerar Linux AppImage (x86_64)
./scripts/package_linux_appimage.sh dist/loci-arena-0.4.1.love dist/release

# 3. Gerar Windows portátil (.zip) e, se `makensis` estiver instalado, instalador NSIS (.exe)
./scripts/package_windows.sh dist/loci-arena-0.4.1.love dist/release

# 4. Gerar macOS Universal ZIP (funciona no Linux) ou DMG (no macOS com --format dmg)
./scripts/package_macos.sh --format zip dist/loci-arena-0.4.1.love dist/release
```

---

## 4. Observações de Distribuição (macOS Gatekeeper & Windows SmartScreen)

- **macOS:** O `Loci Arena.app` usa os binários universais (`arm64` + `x86_64`) sem certificado Apple Developer pago nem notarização. Na primeira execução após extrair o `.zip` (ou montar `.dmg`), o Gatekeeper bloqueia a abertura automática — o pacote acompanha [`README-macOS.txt`](../packaging/macos/README-macOS.txt) com o passo a passo via **Ajustes do Sistema → Privacidade e Segurança → Abrir Mesmo Assim** (macOS Sequoia 15+, ou **Botão direito → Abrir** em versões anteriores) ou via Terminal (`xattr -dr com.apple.quarantine "/caminho/para/Loci Arena.app"`).
- **Windows:** O instalador NSIS (`LociArena.exe` e `setup.exe`) não possui assinatura Authenticode comercial, portanto o Windows SmartScreen pode pedir confirmação ("Mais informações → Executar assim mesmo").
