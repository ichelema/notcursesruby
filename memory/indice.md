# Indice della memoria

Memoria persistente di notcursesruby: i fatti durevoli che servono a più sessioni. Ogni file tratta un solo tema.
Leggi questo indice, poi apri solo i file che servono. Le regole d'uso sono in [CLAUDE.md](../CLAUDE.md), sezione
«Memoria del progetto».

I file stanno in tre cartelle, una per gruppo: `workflow/`, `conoscenza/` e `design/`. Nella radice di `memory/`
stanno solo questo indice e `metriche.jsonl`.

`metriche.jsonl` non è memoria da leggere: è il registro delle metriche delle PR, un record JSON per PR dalla #51. Lo
scrive la sezione «Metriche» di `/trinity:workflow:5_remove-worktree`, con un commit `chore(metrics)`. Il path
`memory/metriche.jsonl` è fisso in Trinity per tutti i progetti: per questo il file resta nella radice.

## Workflow

I file che servono a ogni lotto: [CLAUDE.md](../CLAUDE.md) li elenca in «Workflow di un lotto».

| File | Contenuto |
|---|---|
| [workflow/piano.md](workflow/piano.md) | Coda dei lavori della fase «Issue in Backlog»: ordine e gruppi con ID e titolo |
| [workflow/fase-backlog.md](workflow/fase-backlog.md) | Fase «Issue in Backlog»: obiettivo, criteri dei lotti, note delle issue senza lotto, ICH-542 in Blocked, consegne e controlli finali |
| [workflow/regole.md](workflow/regole.md) | Le regole vincolanti: valgono per ogni lotto e per ogni changeset di codice, anche nelle review; le regole 23–25 sono per le review e le prove |
| [workflow/comandi.md](workflow/comandi.md) | Suite, coverage, mutanti, script di prova, benchmark delle scritture, Kitty e macOS, RuboCop, YARD, gem, CI e Linear, con le note per eseguirli |

## Conoscenza

I file da aprire per tema, quando il lavoro tocca il loro argomento.

| File | Contenuto |
|---|---|
| [conoscenza/ambiente.md](conoscenza/ambiente.md) | Macchine, notcurses nei worktree e nelle build locali, passi per una versione nuova di notcurses, ruleset di GitHub, CI senza macOS, Blast Radius |
| [conoscenza/lezioni.md](conoscenza/lezioni.md) | Insidie emerse dai lotti, scelte di design chiuse, test e coverage, review |
| [conoscenza/bug-notcurses.md](conoscenza/bug-notcurses.md) | Registro dei bug e dei limiti di notcurses 3.0.18: file C, riga e gestione nel wrapper, per area; un bug nuovo va qui (regola 11) |
| [conoscenza/punti-aperti.md](conoscenza/punti-aperti.md) | Difetti sospetti e spec instabili che non sono issue |
| [conoscenza/prestazioni.md](conoscenza/prestazioni.md) | Costi misurati del wrapper, delle scritture, del render e del ciclo di `Notcurses::UI`, con il metodo di misura |

## Design

Le note di design delle fasi 3, 4 e 5 e gli studi di design ICH-600, ICH-601 e ICH-602.

| File | Contenuto |
|---|---|
| [design/fase3-design.md](design/fase3-design.md) | Design della Fase 3: `EventLoop`, focus, resize, widget composti, thread, test |
| [design/fase4-design.md](design/fase4-design.md) | Design della Fase 4: gemspec, file del pacchetto, YARD, coverage, CI |
| [design/fase5-design.md](design/fase5-design.md) | Design della Fase 5: blitter su un terminale vero, spec grafiche, piano per macOS |
| [design/studio-fiber.md](design/studio-fiber.md) | Studio ICH-600: Fiber al posto dei thread in `Notcurses::UI`, misure del prototipo `benchmark/fiber/`, design e scelte D1–D9, fatti provati nei lotti 17 e 18 (scheduler, `Task`) |
| [design/studio-ractor.md](design/studio-ractor.md) | Studio ICH-601: calcolo in Ractor per `Notcurses::UI`, misure del prototipo `benchmark/ractor/`, fatti sui Ractor di Ruby 3.1–4.0, design e scelte D1–D9 (canale di consegna di ICH-619) |
| [design/studio-gvl.md](design/studio-gvl.md) | Studio ICH-602: rilascio del GVL nelle scritture sul terminale, inventario dei percorsi di scrittura del C, misure del prototipo `benchmark/gvl/` con un terminale lento, porta esclusiva in `Guard`, scelte D1–D5 e issue ICH-609–612 |

## Fuori da `memory/`

- [CHANGELOG.md](../CHANGELOG.md): una voce per ogni fix in `[Unreleased]`; al rilascio le voci passano sotto la
  versione (`CLAUDE.md`, «Rilascio»).
- [.claude/skills/verify/SKILL.md](../.claude/skills/verify/SKILL.md): ricetta del verify con `ncvt` e dello script
  `screen`.
- Il bank Hindsight `notcursesruby`: vedi [CLAUDE.md](../CLAUDE.md), sezione «Hindsight».
