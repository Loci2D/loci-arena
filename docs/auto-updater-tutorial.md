# Auto-Updater & Compatibilidade de Versão — Arquitetura e Tutorial de Testes

Este guia documenta a análise técnica de viabilidade, a arquitetura implementada para o **Auto-Updater (OTA `.love`)** do **Loci Arena** (Desktop e Android) e o roteiro prático passo a passo para **testar e analisar** todos os cenários localmente e via GitHub Releases.

---

## 1. Análise Técnica de Viabilidade (Como Funciona no Love2D e no Android)

### 1.1. É possível atualizar o jogo sem reinstalar manualmente a cada build?
**Sim — tanto no PC (Linux/Windows/macOS) quanto no Android (`.apk`)!**

Na arquitetura do Loci Arena:
* **Tudo o que muda em 99% das atualizações e playtests** — scripts do cliente (`client/main.lua`, `client/src/**`), HUD, controles touch, sprites (`assets/sprites/`), áudios (`assets/audio/`), esquema de rede (`game_packets.proto`) e o próprio SDK Lua (`client/loci2d/**`) — vive dentro do pacote multiplataforma **`game.love`**.
* O motor PhysFS do Love2D permite montar um pacote `.love` salvo no diretório gravável do aplicativo (`love.filesystem.mount("updates/current.love", "", false)`) com `appendToPath = false`, dando **prioridade máxima de leitura** aos arquivos novos sobre o `game.love` original embutido no APK ou no disco.
* Em seguida, `love.event.quit("restart")` reinicia a máquina virtual Lua dentro do **mesmo processo nativo** (inclusive dentro da `GameActivity` no Android, sem fechar o app), carregando imediatamente o novo `main.lua`, novos módulos e novos assets.

### 1.2. Fronteira Nativa (`min_native_abi`) no Android
No Android, bibliotecas C/JNI nativas (`liblove.so`, `libpb.so` do `lua-protobuf` e `libhttps.so` do `lua-https`) ficam em `jniLibs/<abi>/` do APK assinado e não podem ser sobrescritas dentro do `.love` por restrição de segurança do sistema operacional (`dlopen`).
Para cobrir até esse caso raro:
* O manifesto `version.json` declara `"min_native_abi": 1` e `"apk_url"`.
* Enquanto `min_native_abi <= Version.NATIVE_ABI`, a atualização ocorre **100% automaticamente dentro do jogo via `.love` OTA**.
* Caso uma atualização futura altere código C nativo e eleve `min_native_abi` (ex.: `2`), o `UpdaterScreen` detecta isso automaticamente, bloqueia o mount incompatível e exibe o botão **"BAIXAR NOVO APK"** apontando direto para `apk_url`.

### 1.3. Transporte HTTP/HTTPS Assíncrono em `love.thread`
O Love2D 11.5 embute `luasocket` (`socket.http`), que suporta apenas `http://` puro por padrão. Para garantir funcionamento universal sem travar a interface (60 FPS constantes):
1. **HTTP (`http://`)**: Streaming direto em chunks de 16 KB via `socket.http` + `ltn12` dentro de uma `love.thread` em background.
2. **HTTPS no Android (`https://`)**: O workflow `.github/workflows/build-android.yml` compila e injeta o módulo oficial `love2d/lua-https` (`libhttps.so` + `LuaHTTPS.java` via `HttpsURLConnection` nativo do Android), fazendo download em blocos `HTTP Range` de 256 KB para alimentar a barra de progresso em tempo real.
3. **HTTPS no Desktop Love2D 11.5 (`https://`)**: Utiliza `https` / `ssl.https` caso instalados ou faz fallback transparente para `curl` na `love.thread` enquanto a thread principal monitora `Content-Length` e o crescimento em bytes do arquivo `.part` a 60 FPS.

---

## 2. Diagrama de Fluxo da Arquitetura

```mermaid
flowchart TD
    A["Inicialização do App (client/main.lua)"] --> B{"Existe updates/current.love\ncom versão > EMBEDDED_VERSION?"}
    B -- "Sim" --> C["OtaBootstrap valida ZIP + SHA-256"]
    C -- "Íntegro" --> D["love.filesystem.mount('updates/current.love', '', false)\nExecuta main.lua atualizado (xpcall com rollback)"]
    C -- "Corrompido" --> E["Remove cache OTA inválido\nSegue com pacote base seguro"]
    B -- "Não" --> F["UpdaterScreen: Consulta Manifesto Remoto\n(version.json / GitHub Releases API)"]
    D --> F
    E --> F
    F -- "Sem rede / Timeout" --> G["Exibe aviso claro + contagem regressiva\nFallback seguro para versão instalada"]
    F -- "Versão remota <= atual" --> H["Prossegue para Tela de Conexão / Partida"]
    F -- "Versão remota > atual" --> I["Baixa pacote .love em love.thread\n(Barra de progresso % e MB em tempo real)"]
    I --> J{"SHA-256 confere e\ncontém main.lua?"}
    J -- "Não" --> K["Apaga staging.part imediatamente\nExibe alerta de integridade + Tentar Novamente"]
    J -- "Sim" --> L["Grava updates/current.love + active_manifest.json\nlove.event.quit('restart')"]
    H --> M["Conecta ao Servidor loci2d\nLê globals.required_client_version"]
    M -- "Compatível" --> N["Entra na Arena!"]
    M -- "Incompatível" --> O["Desconecta imediatamente antes da partida\nExibe versão exigida + botão ATUALIZAR!"]
```

---

## 3. Mapa dos Arquivos Criados / Modificados

| Arquivo | Responsabilidade |
| :--- | :--- |
| `VERSION` | Versão canônica atual do projeto (`0.3.2`). |
| `client/src/version.lua` | Parser/comparador SemVer (`parse`, `compare`, `is_newer`, `is_compatible`) e versão ativa (`vX.Y.Z` / `vX.Y.Z (OTA)`). |
| `client/src/sha256.lua` | Hash SHA-256 via `love.data.hash` nativo em C++ com fallback pure-Lua compatível com Lua 5.1/LuaJIT. |
| `client/src/ota_bootstrap.lua` | Valida SHA-256, monta `updates/current.love` na raiz do VFS no boot, limpa caches obsoletos e aplica rollback em falhas. |
| `client/src/auto_updater.lua` | Máquina de estados do Auto-Updater, parser de `version.json` e GitHub Releases API, worker `love.thread` e gate de compatibilidade com servidor. |
| `client/src/ui/updater_screen.lua` | Tela visual de atualização (barra de progresso, bytes/MB, notas de release e botões de erro/fallback). |
| `client/src/ui/connect_screen.lua` | Exibe badge de versão ativa (`v0.3.2` / `v0.9.9 (OTA)`) e botão **Atualizar** / **ATUALIZAR!**. |
| `server/scripts/default_arena/core/game_version.lua` | Publica `game_version` e `required_client_version` nos `globals` do servidor `loci2d`. |
| `scripts/package_love.sh` | Empacota `dist/game.love` carimbando a versão de build e gera `dist/version.json` com hash SHA-256 e tamanho. |
| `scripts/mock_update_server.py` | Servidor HTTP local para simular novas versões, limite de banda, erro de rede e corrupção de hash nos testes. |
| `android/lua-modules/libhttps/Android.mk` | NDK makefile para embutir `libhttps.so` (`love2d/lua-https`) no APK Android. |
| `.github/workflows/build-android.yml` | Compila `libhttps.so` no APK e publica `game.love`, `version.json` e `SHA256SUMS.txt` automaticamente no GitHub Releases. |
| `tests/test_auto_updater.lua` | Suíte automatizada cobrindo SemVer, SHA-256, manifestos, ciclo OTA, falhas de rede e compatibilidade de servidor. |

---

## 4. Tutorial Prático de Testes e Análise (Passo a Passo)

### Pré-requisito Rápido
Garanta que o SDK e a engine estejam configurados e rode a suíte automatizada para validar a base:
```bash
./scripts/setup_sdk.sh --download
./scripts/setup_engine.sh
./scripts/run_tests.sh
```
Você verá **`Suites passed: 8 / 8`** (incluindo `tests/test_auto_updater.lua`).

> **Dica de Limpeza entre Testes:** Os pacotes OTA baixados pelo Love2D ficam salvos no diretório de identidade `loci-arena`:
> * **Linux:** `~/.local/share/love/loci-arena/updates/`
> * **Windows:** `%APPDATA%\LOVE\loci-arena\updates\`
> * **macOS:** `~/Library/Application Support/LOVE/loci-arena/updates/`
>
> Para limpar qualquer atualização OTA instalada e voltar instantaneamente para a versão base (`v0.3.2`), basta passar `--reset-ota`:
> ```bash
> ./scripts/run_client.sh --connect-ui --reset-ota
> ```

---

### Cenário 1: Fluxo Completo de Auto-Update (`v0.3.2` → `v0.9.9`) com Barra de Progresso
Neste teste vamos simular o lançamento da versão `0.9.9` com velocidade limitada a `500 KB/s` para visualizar claramente a barra de progresso, a validação SHA-256 e o reinício automático.

**Terminal 1 — Suba o servidor simulador de atualização:**
```bash
python3 scripts/mock_update_server.py --version 0.9.9 --throttle-kbps 500 --notes "Novo patch de teste OTA v0.9.9"
```
*(Ele irá gerar um pacote real `game.love` carimbado como `0.9.9`, calcular o SHA-256 e escutar em `http://127.0.0.1:8081/version.json`).*

**Terminal 2 — Abra o cliente apontando para o manifesto de teste:**
```bash
LOCI_UPDATE_URL=http://127.0.0.1:8081/version.json ./scripts/run_client.sh --connect-ui --reset-ota
```

**O que observar e analisar:**
1. O jogo abre automaticamente na tela do **Auto-Updater** detectando `v0.3.2 -> v0.9.9`.
2. A barra de progresso avança suavemente mostrando `%` e `MB / MB` baixados em tempo real.
3. Ao atingir `100%`, valida o hash SHA-256, grava `updates/current.love`, exibe confirmação verde e **reinicia sozinho**.
4. Após o reinício automático, a tela de conexão exibe no canto superior esquerdo **`v0.9.9 (OTA)`** e a mensagem `"Atualizado automaticamente para v0.9.9 (OTA)!"`.

---

### Cenário 2: Validação de Integridade / Bloqueio de Arquivo Adulterado (SHA-256)
Vamos provar que o cliente **rejeita e apaga** qualquer pacote corrompido ou com hash inválido.

**Terminal 1 — Inicie o servidor simulador com `--corrupt-hash`:**
```bash
python3 scripts/mock_update_server.py --version 0.9.9 --throttle-kbps 1000 --corrupt-hash
```

**Terminal 2 — Inicie o cliente limpo (`--reset-ota`):**
```bash
LOCI_UPDATE_URL=http://127.0.0.1:8081/version.json ./scripts/run_client.sh --connect-ui --reset-ota
```

**O que observar e analisar:**
1. O cliente baixa o pacote, calcula o SHA-256 real e detecta divergência contra o manifesto.
2. O arquivo temporário `updates/staging.part` é **imediatamente removido**.
3. A tela fica vermelha informando **`Falha de integridade SHA-256 (esperado 000000000000..., obtido ...)`** e oferece os botões **`TENTAR NOVAMENTE`** e **`CONTINUAR (v0.3.2)`**, mantendo a versão `v0.3.2` intacta.

---

### Cenário 3: Tratamento Seguro de Falha de Rede / Modo Offline
Vamos verificar o comportamento quando o jogador está sem internet ou o endpoint está fora do ar.

**Teste A — Servidor inacessível / porta fechada (sem nenhum servidor HTTP na porta 19999):**
```bash
LOCI_UPDATE_URL=http://127.0.0.1:19999/version.json ./scripts/run_client.sh --connect-ui --reset-ota
```

**Teste B — Servidor retornando erro HTTP 503 (`--fail-check`):**
```bash
# Terminal 1:
python3 scripts/mock_update_server.py --fail-check
# Terminal 2:
LOCI_UPDATE_URL=http://127.0.0.1:8081/version.json ./scripts/run_client.sh --connect-ui --reset-ota
```

**O que observar e analisar:**
1. O cliente não trava nem fecha com erro; exibe a mensagem clara de falha de conexão e uma contagem regressiva (`Continuando com a versão local (v0.3.2) em 4s...`).
2. Você pode clicar imediatamente em **`CONTINUAR (v0.3.2)`**, clicar em **`TENTAR NOVAMENTE`**, ou aguardar os ~3.5 segundos para o fallback automático abrir a tela de conexão na versão local com um aviso informativo.

---

### Cenário 4: Compatibilidade de Versão Cliente ↔ Servidor (`loci2d`)
Vamos testar o bloqueio automático quando o cliente está em versão diferente da exigida pelo servidor da partida.

1. Primeiro, aplique o update `v0.9.9` do **Cenário 1** (para que seu cliente fique em `v0.9.9 (OTA)` enquanto o servidor local está em `v0.3.2`).
2. Em um terminal separado, inicie o servidor autoritativo do jogo (`v0.3.2`):
   ```bash
   ./scripts/run_server.sh
   ```
3. Com o cliente em `v0.9.9 (OTA)` na tela de conexão, clique em **CONECTAR** em `127.0.0.1` porta `8080`.
4. **Resultado esperado (Incompatibilidade bloqueada):**
   * Assim que recebe o primeiro snapshot do servidor (`globals.required_client_version = "0.3.2"`), o cliente **cancela a entrada na partida**, desconecta imediatamente do servidor, exibe em vermelho:
     `Versao incompativel! Cliente v0.9.9 != Servidor v0.3.2. Atualize o jogo para entrar na partida.`
   * O botão superior direito fica destacado em laranja como **`ATUALIZAR!`**.
5. Agora volte o cliente para `v0.3.2` (compatível com o servidor):
   ```bash
   ./scripts/run_client.sh --connect-ui --reset-ota --no-update
   ```
   Clique em **CONECTAR** → o log imprime `[Client] Versao compativel com o servidor (v0.3.2).` e o personagem entra normalmente na arena!

---

## 5. Como Funciona em Produção (GitHub Releases + Celular Android)

### 5.1. Fluxo Automático de Release no GitHub
Sempre que a equipe atualizar a versão:
1. Atualize a versão em:
   * `VERSION` (ex.: `0.3.3`)
   * `client/src/version.lua` (`Version.EMBEDDED_VERSION = "0.3.3"`)
   * `server/scripts/default_arena/core/game_version.lua` (`VERSION = "0.3.3"`, `REQUIRED_CLIENT_VERSION = "0.3.3"`)
2. Crie e envie a tag Git:
   ```bash
   git tag v0.3.3
   git push origin v0.3.3
   ```
3. O workflow `.github/workflows/build-android.yml` irá automaticamente:
   * Compilar o APK Android assinado **já com `libpb.so` e `libhttps.so` embutidos**;
   * Empacotar `game.love` carimbado com `0.3.3`;
   * Gerar `version.json` e `SHA256SUMS.txt` apontando para os assets da release;
   * Publicar todos os arquivos no **GitHub Releases**.
4. **Todos os jogadores (PC e Android)** que já tiverem um cliente/APK instalado (a partir desta versão com Auto-Updater) receberão a `v0.3.3` automaticamente ao abrir o app, sem precisar baixar nem instalar outro APK!

### 5.2. Testando no Celular Android via Wi-Fi Local (Antes de Publicar Tag)
Se quiser testar no celular na mesma rede Wi-Fi antes de criar uma release oficial:
1. Gere um APK `debug` pelo GitHub Actions (`Actions -> Build Android APK -> Run workflow -> debug`) a partir desta branch e instale uma única vez no celular.
2. Para apontar para um servidor LAN customizado durante desenvolvimento, defina `Version.DEFAULT_MANIFEST_URL = "http://<IP_DA_SUA_MAQUina>:8081/version.json"` (ou publique uma tag de teste no seu fork do GitHub) e rode `python3 scripts/mock_update_server.py --version 0.3.3`.

---

## 6. Referência de Flags CLI, Variáveis de Ambiente e `version.json`

### Flags e Variáveis do Cliente
| Opção / Variável | Efeito |
| :--- | :--- |
| `LOCI_UPDATE_URL=<url>` | Sobrescreve a URL do manifesto remoto (`version.json` ou API GitHub Releases). |
| `--no-update` ou `LOCI_AUTO_UPDATE=0` | Pula a verificação automática de atualização na inicialização. |
| `--reset-ota` ou `LOCI_RESET_OTA=1` | Apaga `updates/current.love` salvo localmente e volta para a versão base embutida. |
| `--no-ota` ou `LOCI_DISABLE_OTA=1` | Ignora a montagem de pacotes OTA sem apagá-los do disco. |
| `--connect-ui` ou `LOCI_CONNECT_UI=1` | Abre a tela de conexão no Desktop em vez do fast-path direto. |

### Esquema do `version.json`
```json
{
  "version": "0.3.3",
  "url": "https://github.com/Loci2D/loci-arena/releases/download/v0.3.3/game.love",
  "sha256": "756037ba6f7cd8d35b35dbd557768213f48cad9c3cf761b76470b632d4677ec5",
  "size": 4714068,
  "min_native_abi": 1,
  "apk_url": "https://github.com/Loci2D/loci-arena/releases/download/v0.3.3/loci-arena-0.3.3-release.apk",
  "notes": "Descrição curta das novidades da atualização"
}
```
