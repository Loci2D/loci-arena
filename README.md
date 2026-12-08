# Loci Arena

> **Jogo 2D Multiplayer de Arena desenvolvido com Love2D e loci2d server.**

Este repositório contém o código do **jogo** (cliente e regras de gameplay do servidor). A engine de rede e física autoritativa ([loci2d](https://github.com/Loci2D/loci2d)) roda como um processo separado através de um binário pré-compilado, garantindo determinismo, sincronização e desacoplamento do código de rede.

---

## Estrutura de Pastas

```text
loci-arena/
├── client/                     # Jogo no Love2D (Visual, som, UI, input)
│   ├── assets/                 # Sprites, efeitos sonoros, músicas e fontes
│   │   ├── sprites/
│   │   └── audio/
│   ├── src/                    # Módulos do cliente (cenas, entidades, HUD)
│   ├── loci2d/                 # SDK Love2D do loci2d (gerenciado via setup_sdk.sh)
│   ├── conf.lua                # Configuração da janela do Love2D
│   └── main.lua                # Ponto de entrada do cliente
│
├── server/                     # Lógica autoritativa do servidor
│   ├── scripts/
│   │   └── default_arena/      # Regras do jogo em Lua (empacotadas no VFS nativo)
│   │       ├── core/           # Sistema de combate (mitigação, crítico, escudos)
│   │       ├── systems/        # Fábrica de personagens e habilidades
│   │       ├── data/           # Atributos de heróis (characters/) e skills (skills/)
│   │       ├── respawn_system.lua
│   │       └── main.lua        # Callbacks autoritativos (join, move, action, tick)
│   └── .env.example            # Configurações de porta e tick-rate
│
├── bin/                        # Binário executável do loci2d (.gitignore)
├── scripts/                    # Scripts utilitários de execução
│   ├── setup_engine.sh         # Obtém o binário correto da engine loci2d
│   ├── setup_sdk.sh            # Configura o SDK Love2D (symlink local ou GitHub release)
│   ├── setup_client.sh         # Instala e verifica dependências do cliente (Love2D, Lua e SDK)
│   ├── run_server.sh           # Inicia o servidor com os scripts locais
│   └── run_client.sh           # Inicia o cliente Love2D (com verificação automática)
│
├── .loci2d-version             # Versão travada da engine loci2d
├── .loci2d-sdk-version         # Versão travada do SDK Love2D (sdk-love2d)
└── README.md
```

---

## Como Executar

### 1. Pré-requisitos
- Bash/Terminal (Linux, macOS ou WSL/Git Bash no Windows).
- [Love2D](https://love2d.org) (v11.x+) e [Lua](https://www.lua.org) (instalados automaticamente pelo script ou manualmente).

### 2. Configurar a Engine
Para obter o binário do servidor compatível com esta versão do jogo:
```bash
./scripts/setup_engine.sh
```
*(Se você tem o repositório `loci2d` clonado na mesma pasta pai, o script copiará o binário automaticamente).*

### 3. Rodar o Servidor
Abra um terminal e execute:
```bash
./scripts/run_server.sh
```
Para escolher entre as arenas disponíveis (`mata_mata` ou `mata_mata_grande`) sem editar arquivos versionados:
```bash
./scripts/run_server.sh --list-arenas
./scripts/run_server.sh --arena mata_mata
# ou via variável de ambiente:
ARENA_MAP=mata_mata_grande ./scripts/run_server.sh
# ou duas arenas simultâneas em portas diferentes:
BIND_ADDR=0.0.0.0:8081 ./scripts/run_server.sh --arena mata_mata
```
*(A decisão arquitetural e os detalhes operacionais estão documentados em [`docs/adr/0001-multi-arena-shared-rules-wrapper.md`](docs/adr/0001-multi-arena-shared-rules-wrapper.md)).*

### 4. Rodar o Cliente
Em outro terminal (ou múltiplos para testar mais de um jogador):
```bash
./scripts/run_client.sh
```
*(Se o Love2D ou o Lua não estiverem instalados, o script executará `./scripts/setup_client.sh` para instalar automaticamente as dependências).*

### 5. Rodar os Testes Automatizados
Para executar todas as suítes de testes em Lua (combate, respawn, skills, netcode e cliente):
```bash
./scripts/run_tests.sh
```
*(Caso queira rodar apenas os testes unitários sem o SDK do cliente, use `./scripts/run_tests.sh --unit`).*

### 6. Empacotamento `.love` e Releases (Android & Desktop)
Para gerar o pacote `dist/game.love` e os empacotamentos desktop localmente:
```bash
./scripts/package_love.sh
./scripts/package_linux_appimage.sh   # AppImage x86_64
./scripts/package_windows.sh          # ZIP portátil (+ instalador NSIS se makensis estiver instalado)
./scripts/package_macos.sh --format zip  # ZIP Universal macOS (funciona no Linux; --format dmg no macOS)
```
O pipeline unificado de release (Android APK + Linux AppImage + Windows NSIS/portátil + macOS Universal ZIP + `.love`) está documentado em [`docs/client-release-pipeline.md`](docs/client-release-pipeline.md) e [`docs/android-apk-architecture.md`](docs/android-apk-architecture.md).

No Android, a **v0.4.0** é a primeira release com o botão **Atualizar** na tela de conexão. Quem estiver em uma versão anterior instala o APK assinado da v0.4.0 uma vez. Quando sair uma nova release, o botão baixa o APK e mostra **Instalar** para abrir a confirmação do Android. Use a mesma chave de assinatura nas releases de playtest para atualizar a instalação existente e preservar os dados locais.

---

## Controles Padrão
- **WASD / Setas**: Movimentação
- **Espaço**: Ataque básico (Slash)
- **Q**: Habilidade 2 (Fúria)
- **E**: Habilidade 3 (Whirlwind Dash)
- **R**: Habilidade 4 (Blade Throw / Stun)
- **K**: Trocar de personagem (modo teste: Arya -> Default -> Mage -> Warrior)
- **F1 / T**: Alternar controles virtuais touch
- **C**: Exibir ficha de atributos
- **TAB**: Exibir placar KDA
- **F3**: Alternar painel de depuração (FPS, Entidades, Ping, Jitter, Loss, Tick Rate)
- **F4**: Exportar telemetria de rede para CSV (`logs/network_stats_<timestamp>.csv`)
- **F5**: Alternar latência simulada por sentido (`0ms -> 50ms -> 100ms`)
- **F6**: Alternar perda de pacotes simulada (`0% -> 10% -> 25%`)

> **Exportação automática ao sair:** Por padrão, `auto_export_csv_on_quit` fica desativado (`false`) para evitar criação de arquivos a cada encerramento. Para exportar o CSV automaticamente ao fechar o cliente, execute com `LOCI_AUTO_EXPORT_CSV=1 ./scripts/run_client.sh`.

---

## Fluxo de Git e Branches (Guia para a Turma)

Para evitar conflitos de código e manter o projeto sempre jogável:

1. **`main`**: Versão estável. Somente código testado e funcionando vai para a `main`.
2. **`develop`**: Branch de integração onde novas funcionalidades são combinadas e testadas.
3. **Branches de Feature**: Crie uma branch a partir de `develop` para cada tarefa:
   - `git checkout develop`
   - `git checkout -b feat/nome-da-feature`
4. **Padrão de Nomenclatura**:
   - `feat/client-particle-effects` (efeitos visuais no cliente)
   - `feat/server-fireball-spell` (nova magia no servidor)
   - `feat/ui-scoreboard` (placar de pontuação)
   - `fix/hitbox-offset` (correção de bug)

### Onde devo mexer?
- **Gráficos, Sons, HUD e Efeitos Visuais**: mexa em `client/` (Love2D).
- **Dano, Vida, Pontos, Regras de Vitória e Magias**: mexa em `server/scripts/default_arena/main.lua` (Lua autoritativo).
