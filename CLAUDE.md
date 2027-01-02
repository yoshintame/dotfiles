# Dotfiles — правила и архитектура репозитория

## Архитектура (кратко)

Декларативный конфиг macOS/Linux в три слоя: **Nix** (nix-darwin + home-manager, пакеты и системные настройки) + **nix-link** (нативные живые симлинки конфигов, вход флейка `nix-link`) + **nix-stencil** (секреты). Реально активен только хост `lasthaze-mbp` (aarch64-darwin); прочие хосты в README — планы.

- **Вся конфигурация живёт в этом репозитории, и он публичный.** Приватное (работодатель, домены, хосты, почта, токены) — только зашифрованным через nix-stencil; в именах ключей sops и файлов и в сообщениях коммитов его быть не должно.
- **Модуль** = `modules/{home,darwin,nixos}/<name>/default.nix`, обёрнут в `myLib.mkModule config "<name>" { … }`: объявляет `my.<name>.enable`, а тело (пакеты + `nixLink.links` вида `"~/.config/x" = "modules/home/x/config"`, glob — `{ path = "...**"; glob = true; }`, из другого корня — `{ root = "<имя>"; path = "..."; }`) активно только при `my.<name>.enable = true`. Импорт инертен; включает модуль манифест хоста `hosts/<host>/manifest.nix` (`myLib.enableList [ … ]`). Опция линков — `nixLink.links` (HM-модуль входа `nix-link`). Источник линка — **корень** (`nixLink.roots.<имя> = { pinned; live; }`, объявлены в `modules/home-manager.nix`): по умолчанию `dotfiles` (живой `flakeRoot`), компоненты — входы флейка. Корень с живым клоном на диске линкуется живо, иначе — копия из store с предупреждением eval; живой путь по умолчанию — `<nixLink.liveBase>/<имя>` (на `lasthaze-mbp` `liveBase` = `~/Development/yoshintame`).
- **Симлинки живые и двусторонние:** настоящий файл лежит в репо, путь в системе (`~/.config/<x>`) — симлинк на него. Правишь конфиг инструмента → правишь файл репозитория, и наоборот.
- **Применить изменения:** `mise run dot:rebuild` (= `git add -A && sudo darwin-rebuild switch --impure --flake .#lasthaze-mbp`). Два неочевидных момента: (1) флейк видит только **git-tracked** файлы — новый файл без `git add` не подхватится (для этого в задаче есть `git add -A`); (2) `--impure` **обязателен** — иначе sops-секреты молча не рендерятся (гейт по наличию age-ключа на диске).
- **Секреты:** input [nix-stencil](https://github.com/yoshintame/nix-stencil) рендерит `*.tmpl` → файл, подставляя `~{{key}}` (и `~{{ns/key}}` чужого namespace) из sops-зашифрованного `secrets.yaml` (age), а `@var@` — из Nix. Декларируется через `stencil.files."<путь назначения>" = { template; sopsFile; }`, пути отдельных секретов — `stencil.namespaces.<ns>` + `config.stencil.refs.<ns>.<key>`.
- **Зависимости сетапа и модулей — через Nix:** модуль сам объявляет нужные ему CLI в `home.packages` (или берёт путь через `lib.getExe`), а не полагается на Brewfile; Brewfile — для приложений. Исключения с путём `/opt/homebrew/...`: бинарники с доступом TCC (`restic`, `resticprofile` — путь в store меняется с обновлением, доступ слетает), CLI GUI-приложений (`op`, `hs`, `aerospace`, `paseo`) и `claude`. Проверка — `tests/tart/run.sh`: `bootstrap.sh --test` пропускает Brewfile.
- **Прочее:** `packages/` — bun/TS-тулинг (proxy-bindings, btt-gestures, dump-packages), запуск через `dot:*` mise-задачи; `lib/` — Nix-хелперы (`myLib`/`mk-module`); инфраструктурный HM-модуль nix-link — вход флейка `nix-link` (репо `~/Development/yoshintame/nix-link`, правки модуля и его тесты — там); `modules/shared/` — cross-scope конфиг-реестры под codegen (не тул-модули; `proxy-bindings.yaml`); `archive/` — старое; karabiner-config и hammerspoon-config — входы флейка (в `modules/home/karabiner/config` и `modules/home/hammerspoon/config` остались только сабмодули-указатели для GitHub; других сабмодулей нет).

## Правка симлинкнутых конфигов

Записи `nixLink.links` в `modules/home/*/default.nix` — живые симлинки: **оригинал в репо, путь в системе — симлинк на него** (резолвится через `readlink -f`). Правка содержимого уже слинкованного файла видна сразу.

Перематериализация нужна **только** при изменении самой `nixLink.links` или при добавлении файла под glob-link:

- **Folder-link** (`"~/.config/x" = "modules/home/x/config"`) — симлинк на **саму папку**: добавление/удаление файлов внутри видно сразу.
- **Glob-link** (`{ path = "...**"; glob = true; }`) — папка реальная, внутри пофайловые симлинки с момента сборки → **новый файл не слинкуется до перематериализации**.

Раскладку теперь делает нативный модуль nix-link (вход флейка, `home.file` + `mkOutOfStoreSymlink`), не dotbot. Перематериализовать:

- **`mise run dot:link`** — собирает home-generation и активирует его, **без sudo** (пишет только `$HOME`) и **без `git add`** (glob читает живое дерево под `--impure`, untracked-файл виден). Штатный путь агента для нового файла под glob.
- **`mise run dot:rebuild`** — полный системный switch (sudo): нужен для системного слоя, пакетов, sops. Сам делает `git add -A`.
  - **Запускает агент сам** (`dot rebuild`), не перекладывая на пользователя: `sudo` подтверждается Touch ID на экране Mac, этот запрос и есть одобрение. Вне песочницы и без `sudo -n` — с `-n` Touch ID не спрашивается и `sudo` сразу падает.
  - `git add -A` стейджит и чужие незакоммиченные файлы общего дерева. После rebuild верни их из индекса: `git restore --staged <файлы>`, которые не твои.

Исключение — новый **Nix-код** (`*.nix`): флейк видит только git-tracked, его надо `git add` перед любой из команд.

## Tailscale ACL

`tailscale/policy.hujson` — tailnet ACL policy, synced to Tailscale on push to `master` via `.github/workflows/tailscale-acl.yml` (OAuth client, secrets `TS_OAUTH_CLIENT_ID`/`TS_OAUTH_SECRET`/`TS_TAILNET`). Tags go in `extraUpFlags` (not `extraSetFlags` — `tailscale set` does not support `--advertise-tags`). Changing port grants or adding tags requires editing the policy file; CI applies on push, tests on PR.

## Скиллы и MCP через APM

Конфиг агентов (инструкции, `settings.json`, хуки, сабагенты, утилиты, конфиг Codex) живёт в репозитории agent-harness (клон — `$AGENT_HARNESS` из `hosts/lasthaze-mbp/facts.nix`, раскладка — в его `AGENTS.md`). agent-harness ставит себя сам: `inputs.agent-harness.homeModules.default` — общий HM-модуль всех хостов (подключён в `modules/home-manager.nix`): ссылки на клон, `~/.claude/shell-prefix`, коллектор телеметрии (launchd-агенты `agent-telemetry` и `agent-telemetry-compress-rotated`) и корень nixLink `agent-harness`, который есть, только пока включён `claude` или `codex`; `inputs.agent-harness.darwinModules.default` — только хосту `lasthaze-mbp`: `/Library/Application Support/ClaudeCode/managed-settings.json` и `/etc/codex/requirements.toml` с хуками Codex. Включение — `agentHarness.*` и `home-manager.users.<user>.agentHarness.*` в `hosts/lasthaze-mbp/manifest.nix`, путь клона — `agentHarness.checkout` на обоих уровнях в `hosts/lasthaze-mbp/default.nix`.

Скиллы Claude Code и Codex доставляет APM, а не Nix/nix-link. Глобальный manifest и lock живут в agent-harness (`$AGENT_HARNESS/shared/apm/`); project-зависимости — в `apm.yml` и `apm.lock.yaml` корня соответствующего репозитория. В dotfiles project manifest подключает ровно `lasthaze-edge-ops` и `lasthaze-edge-decoy-site` из versioned-пакета `lasthaze-edge` и разворачивает их в `.claude/skills/` и `.agents/skills/`.

Для любых запросов пользователя, связанных с прокси, используй `lasthaze-edge-ops` или `lasthaze-edge-decoy-site` по контексту.

Восстановить project deployment: `apm install --frozen`; проверить: `apm audit --ci --no-policy`. Каталоги `.claude/skills/`, `.agents/skills/` и `apm_modules/` сгенерированы и в Git не попадают. Глобальные mutating-команды запускаются через `mise run dot:apm`, чтобы сохранить lock в agent-harness и восстановить Home Manager-ссылку.

Новый релиз пакета подтягивает только `mise run dot:apm update -g -y <owner>/<repo>`: `install` разворачивает то, что записано в lock, и новую версию не видит. Смена пакета, который поставляет скил с тем же именем, требует полного `mise run dot:apm install`, а не scoped `apm update <pkg>`: scoped update удаляет файлы старого провайдера, но не разворачивает ранее затенённый новый, и скил молча пропадает до полного install. Глобальный `apm audit` на этом наборе зависает, а `apm outdated` для range-зависимости показывает `unknown` — глобальный слой проверяй через `update --dry-run` и дифф lock.

Глобальные MCP-серверы Claude Code и Codex объявлены в том же глобальном `apm.yml` (`dependencies.mcp`) и применяются `mise run dot:mcp`, который подаёт секреты из SOPS только в env install. После install он сверяет имена серверов manifest с конфигами обоих клиентов и при недостающих печатает их и завершается с ошибкой. Устройство и грабли — заметка `mcp-secrets-delivery` в vault.

## Публикация

Права агентов — в `.agents/project.toml`. Слияние — после чистого независимого ревью и зелёного CI. Оно не меняет рабочую установку: до этой машины изменение доходит после `git -C ~/.dotfiles pull --ff-only` и, если нужно, `dot:link` или `dot:rebuild`. Подтверждение для `dot:rebuild` — запрос Touch ID. Исключение — `tailscale/policy.hujson`: слияние применяет правила сетевого доступа, поэтому его подтверждает пользователь.

## Коммит-дисциплина (несколько независимых репозиториев)

Глобальное правило (коммить свои правки сам через `/git-flow`, стейджа только затронутые файлы) здесь осложнено тем, что в игре **несколько независимых git-репо** — забыл любой, и работа «теряется» (флейк не увидит / gitlink устареет):

- **Основной** — `~/.dotfiles` (`master`), живая установка: ссылки в системе ведут в его файлы. Правки — только в worktree по `/git-flow`.
- **Компоненты — input флейка** — karabiner-config и hammerspoon-config. Рабочий клон — `~/Development/yoshintame/<компонент>`, правки — там, по `/git-flow`. На `lasthaze-mbp` (корень с именем компонента, клон под `nixLink.liveBase`) конфиг — живой симлинк в клон: `~/.config/karabiner/karabiner.json` (`bun run build` в основном клоне переписывает живой файл, но Karabiner 17 не видит запись через симлинк файла: применить — `dot link` (или `dot dev kar off`) либо `launchctl kickstart -k gui/$(id -u)/org.pqrs.service.agent.Karabiner-Console-User-Server-v3`; в worktree — `dot dev kar <branch>` собирает, перелинковывает и перезагружает, `dot dev kar off` возвращает ссылку home-manager) и `~/.hammerspoon` (весь клон); без клона симлинк ведёт в `/nix/store` на ревизию из `flake.lock`.
  - Руками в dotfiles ничего не бампается: ревизию в URL входа (`flake.nix`), `flake.lock` и gitlink-указатель `modules/home/<модуль>/config` (`update = none`, флейк его не читает) двигает одним PR Renovate на компонент (`renovate.json`). hk-шаг `component-pointers` (`packages/component-pointers`) проверяет каждый сабмодуль `.gitmodules` с `update = none`: в lock должен быть корневой вход на тот же репозиторий (`owner/repo` из `url`), а gitlink — совпадать с его ревизией.
  - Правка `modules/shared/proxy-bindings.yaml` (`dot:proxy-bindings`) перегенерирует файлы в клонах karabiner-config и hammerspoon-config: проведи их в тех репо по `/git-flow`, иначе store-копия и бамп Renovate изменения не получат.
  - Ручной бамп, если нужен: поменять rev в URL, `nix flake lock`, `git update-index --add --cacheinfo 160000,<rev>,<путь>`.
  - Указатель в рабочем дереве не инициализируется: если он остался от старой схемы, `git submodule deinit -f modules/home/<модуль>/config`. Иначе после бампа Renovate его HEAD отстаёт, и `git add -A` в `dot:rebuild` откатывает gitlink.
- **Vault** — отдельный репо `~/Documents/obsidian/yoshintame`. Документация по dotfiles живёт там (см. «Документация»); коммить её в vault, а не в dotfiles.

«Стейдж только затронутые файлы» из глобального правила здесь читается как «в тех репо, которые затронул»: пройдись по всем, где были правки, и закоммить каждый.

Чтобы история не обрастала мусором:

- **Gitlink бампается один раз перед пушем**, а не после каждого коммита компонента: серия правок в компоненте — один коммит `chore(<модуль>): bump config …` в основном репо.
- **Правку dotfiles и репо компонента делай в worktree самого этого репо по `/git-flow`**.
- **Правка по ревью — новым коммитом**, без fixup, amend и rebase: SHA коммита не меняется до сервера.

## Гейты качества (flake-parts)

Флейк собран на **flake-parts + easy-hosts**; хосты перечислены таблицей `easy-hosts.hosts` в `flake.nix` (`lasthaze-mbp` aarch64/darwin, `lasthaze-homelab` x86_64/nixos). Общая home-manager-обвязка (`extraSpecialArgs` `flakeRoot`/`pkgs-unstable`/`myLib`, `sharedModules` nix-link/agent-harness/sops/nix-stencil + все тул-модули `modules/home/*`) — в `modules/home-manager.nix`; per-система glue гейтов — в `parts/dev.nix`. Поверх — слой гейтов:

- **`just`** — дискаверабельный вход (`just --list`): `just check` (= `nix flake check --impure`), `just fmt` (= `nix fmt`), `just rebuild` / `just link` (обёртки над `dot:*`), `just update`.
- **Форматирование — только treefmt** (`nixfmt-rfc-style` + `deadnix` + `statix`), не руками: `nix fmt` / `just fmt`. Сходится за два прохода (deadnix `{ ... }:` → `_:` + nixfmt). Тот же набор проверяют git-хук hk и `checks.treefmt`.
- **`nix flake check --impure`** — единый гейт: treefmt, явный eval darwin- и nixos-toplevel (проверки-обёртки над `.drvPath` через `builtins.unsafeDiscardStringContext`, чтобы форсить eval без сборки). На darwin `x86_64-linux`-проверки пропускаются («omitted incompatible systems») — это норма, linux-builder не нужен.
- **Git-хуки — hk** по общему пресету `nix.pkl` из `yoshintame/hk-config` (`hk.pkl` в корне): treefmt через форматтер флейка, betterleaks, jactionlint, хвостовые пробелы и переводы строк; `commit-msg` проверяет Conventional Commits. `archive/**` не проверяется, файлы, которые пишут сами программы (дампы пакетов, тема bat и т. п.), исключены из пробелов и переводов строк. Инструменты — в `mise.toml`, хуки ставит `hk install --mise` один раз на клон (worktree их разделяют). `hk check --all --slow` добавляет `nix flake check --impure`, вычисление системы `lasthaze-mbp` (на Linux `flake check` проверки darwin пропускает) и shellcheck скриптов `bootstrap.sh` и `tests/tart/*.sh`. CI — общий `ci.yml` из `yoshintame/workflows`: тот же `hk check --all --slow` с Nix; приватные инпуты `homelab` и `edge` он достаёт по HTTPS fine-grained токеном только на чтение из секрета `FLAKE_INPUTS_TOKEN` (токен — в 1Password, item `github | pat-fine | dotfiles-ci-flake-inputs`).
- **devShell** через `.envrc` (`use flake`, direnv) или `nix develop`: `nixd`, `just`, `nixfmt-rfc-style`.

## Скрипты (bun/TS)

Скрипты репо (`packages/*`, `modules/*/config/bin/`, скилловые `scripts/`) пишу и поддерживаю я один, и они уже требуют `bun` — «запуск где угодно без зависимостей» неприменим изначально. **Не жертвуй читаемостью ради zero-dep и не переизобретай базовое в каждом скрипте** — внешние библиотеки бери свободно: CLI-аргументы — `citty` (`defineCommand`/`runMain`), shell-операции — `dax-sh` (`$`). Обратное тоже верно: не тащи либу, которая в конкретном скрипте не нужна (напр. `dax-sh` в скрипт без шелла — мёртвый груз).

Деп декларируй в ближайшем **tracked** `package.json` + `bun.lock` (для `bin/`-скриптов — корневой `~/.dotfiles/package.json`), чтобы был запинен и воспроизводим; `node_modules` в .gitignore, ставится `bun install` / bun auto-install.

## Документация

**НЕ создавай каталог `docs/` в этом репозитории и не пиши туда документацию.** Вся документация по dotfiles живёт в Obsidian vault, а не в репо.

Vault: `/Users/yoshintame/Documents/obsidian/yoshintame/`

- Точка входа (area): `areas/dotfiles.md`
- Проект: `projects/dotfiles-architecture/` — спеки в `implementation-spec/` (существующее состояние — `repo-architecture.md`), разборы в `analysis/`, задачи в `tasks/`

Нужно что-то задокументировать по dotfiles — добавляй или обновляй заметку в vault (через skill `obsidian-vault`), а не файл в этом репозитории.
