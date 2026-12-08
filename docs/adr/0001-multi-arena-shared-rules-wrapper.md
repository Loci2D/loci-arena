# ADR-0001: Coexistência de múltiplas arenas com regras compartilhadas via wrapper de inicialização

- **Status:** Aceita
- **Data:** 2026-12-07
- **Contexto relacionado:** PR #124 (`mata_mata` 300×200u e `mata_mata_grande` 450×300u)

## Contexto

O Loci Arena precisa manter duas arenas coexistindo no mesmo repositório para playtest e evolução de modos:
- `mata_mata`: mapa original 1200×800 px (300×200u);
- `mata_mata_grande`: mapa expandido 1800×1200 px (450×300u) para partidas 3v3.

Na arquitetura da engine `loci2d`, o servidor empacota no VFS (e nos replays `.loci`) apenas o diretório indicado por `--scripts-dir <dir> --map <id>` (padrão: `server/scripts/default_arena/`). Além disso, o sandbox Lua da engine não expõe `os.getenv` nem o argumento `--map` para os scripts do jogo.

Sem um mecanismo externo de seleção, alternar entre as arenas exigiria editar manualmente o arquivo versionado `server/scripts/default_arena/core/map_config.lua` (sujando o `git status` e impedindo rodar duas instâncias simultâneas em portas diferentes) ou duplicar toda a árvore de regras de combate/skills/sistemas em múltiplas pastas dentro de `server/scripts/`.

## Decisão

1. **Regras únicas e dados por mapa:**
   - Toda a lógica de gameplay (combate, heróis, skills, respawn, poços, caixas, moitas, terremoto) permanece única em `server/scripts/default_arena/`.
   - Os dados geométricos e de obstáculos de cada arena ficam separados em `core/maps/<id>.lua` (espelhados em `client/src/maps/<id>.lua`) e `data/maps/<id>_obstacles.lua`.
   - A arte de cada arena no cliente fica em `client/assets/maps/<id>/`.
2. **Replicação imediata de `map_name` no join:**
   - O servidor replica a propriedade `map_name` imediatamente em `on_player_join` (`MapEvents.on_player_join(entity_id)`), antes do primeiro tick.
   - O cliente sincroniza o mapa ativo (`follow_server_map`) antes de aplicar predição/clamp de entidade e câmera, evitando clamp incorreto no spawn e recarga dupla de arte/shaders.
3. **Seleção em runtime via wrapper `scripts/run_server.sh`:**
   - O script `scripts/run_server.sh` aceita `--arena <id>` (ou variável de ambiente `ARENA_MAP=<id>`, além de `--list-arenas`).
   - Quando uma arena é informada, o wrapper cria um diretório efêmero via `mktemp -d`, copia `server/scripts/default_arena/` para `<tmp>/<id>/`, sobrescreve `<tmp>/<id>/core/map_config.lua` apenas nessa cópia e inicia `loci2d --scripts-dir <tmp> --map <id>`.
   - Ao encerrar o processo, o `trap EXIT` remove o diretório temporário, sem alterar nenhum arquivo rastreado pelo Git.

## Alternativas Consideradas

1. **Editar `core/map_config.lua` manualmente antes de cada partida**
   - *Descartada:* suja o repositório, propenso a commits acidentais e impede subir dois servidores simultâneos com arenas diferentes no mesmo host.
2. **Duplicar `server/scripts/mata_mata/` e `server/scripts/mata_mata_grande/` no Git**
   - *Descartada:* durante playtest e balanceamento ativo, qualquer ajuste em skills, combate ou respawn teria que ser replicado manualmente em duas pastas, gerando drift rápido.
3. **Alterar a engine `loci2d` (Rust) para expor `Loci.get_map_name()` no sandbox**
   - *Adiada:* requer release e bump de versão da engine (`.loci2d-version`), enquanto o wrapper resolve a operação imediatamente sem dependência externa.

## Consequências

### Positivas
- Zero duplicação de regras de jogo no repositório.
- O mesmo cliente/APK funciona automaticamente nos dois mapas sem rebuild.
- Replays `.loci` continuam autossuficientes, pois o VFS empacota o `map_config.lua` gerado para aquela partida.
- É possível rodar as duas arenas simultaneamente no mesmo servidor em portas diferentes.

### Limitações conhecidas
- **Cópia efêmera no boot:** `--arena` copia `server/scripts/default_arena/` para `/tmp` a cada inicialização (custo irrisório para scripts Lua pequenos, e não suporta hot-reload direto da pasta fonte enquanto rodando via staging).
- **Regras específicas por modo no futuro:** se no futuro um mapa precisar de regras fundamentalmente distintas (ex.: outro modo de jogo além de Mata-mata), vale avaliar separar pastas de modo ou expor o identificador do mapa nativamente na engine `loci2d`.
- **Gerador de mapas (`scripts/build_arena_map.py`):** precisa ser mantido alinhado ao layout `core/maps/<id>.lua` e `data/maps/<id>_obstacles.lua`.

## Guia de Operação

Listar arenas disponíveis:
```bash
./scripts/run_server.sh --list-arenas
```

Iniciar servidor na arena padrão (`core/map_config.lua`, atualmente `mata_mata_grande`):
```bash
./scripts/run_server.sh
```

Iniciar explicitamente em uma arena:
```bash
./scripts/run_server.sh --arena mata_mata
# ou via variável de ambiente:
ARENA_MAP=mata_mata ./scripts/run_server.sh
```

Rodar as duas arenas ao mesmo tempo em portas diferentes:
```bash
BIND_ADDR=0.0.0.0:8080 ./scripts/run_server.sh --arena mata_mata
BIND_ADDR=0.0.0.0:8081 ./scripts/run_server.sh --arena mata_mata_grande
```
