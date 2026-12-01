# Handoff — prossima sessione

Aggiornato il 2026-12-01. Questo file dice solo cosa fare nella prossima sessione. Le regole di lavoro sono in
[CLAUDE.md](CLAUDE.md), la memoria del progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #53 (lotto 24, gruppo R, ICH-628: il wrapper non chiude più l'IO del fd 1 preso in
  prestito, che su Ruby 3.1–3.4 interrompeva con `IOError` le scritture degli altri thread), merge `edad2bb`.
  ICH-628 è Done. La «Chiusura dopo il merge» del lotto 24 è completa.
- Nessun lotto in corso: nessun worktree di lotto, nessun branch di lotto, nessuna PR aperta.
- Ultima suite: la CI di `master` su `edad2bb` (run `46598663821`) è verde.
- `.claude/settings.local.json` ha una regola che permette le mutation di Linear con
  `python3 /home/ichelema/.claude/skills/trinity/skills/linear/scripts/linear.py mutation`: il comando deve iniziare
  esattamente così, senza variabili prima.

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–5 di «Come riprendere il lavoro» in [CLAUDE.md](CLAUDE.md).
2. Lotto 25 secondo [memory/piano.md](memory/piano.md): ICH-612 (gruppo K, Performance Low: rilascio del GVL nelle
   scritture lunghe di `Direct`; [memory/studio-gvl.md](memory/studio-gvl.md), sezioni 2, 4 e 8). Una gemella
   `_nogvl` nuova chiede l'approvazione della regola 1. Nel passo 0 considera il limite EINTR di `Direct` con un
   `trap` ([memory/bug-notcurses.md](memory/bug-notcurses.md), «Bug noti non aggirati»), che tocca le stesse
   scritture. Esegui il passo 0, poi proponi:

   ```text
   /trinity:workflow:1_create-worktree master ICH-612 opus
   ```

## Decisioni che servono all'utente

- La proposta del 2026-12-01 sulla CI: nella «Chiusura dopo il merge» accettare la CI verde della PR quando l'albero
  del merge coincide con quello provato dalla PR, senza aspettare la run su `master` (cambierebbe `CLAUDE.md` e
  `memory/fase-backlog.md`, «Controlli finali»).
- Il posto nell'ordine dei lavori di ICH-630 (Bug Medium del lotto 24: `mute_stdout!`/`unmute_stdout!` interrompono
  con `IOError` le scritture degli altri thread durante `Direct#close`), ICH-603, ICH-614, ICH-619, ICH-620 e dei
  gruppi P (ICH-621, ICH-624) e Q (ICH-622).
- Prima del fix di ICH-612, l'approvazione della regola 1 per la gemella `_nogvl` delle scritture di `Direct`.
- Prima del fix di ICH-619, la scelta del canale di consegna su Ruby 3.x
  ([memory/studio-ractor.md](memory/studio-ractor.md), punto 5).
- Prima del fix di ICH-614, la politica dei render di `EventLoop` (riapre la scelta di ICH-606).
- ICH-603: serve una prova su Ghostty e Kitty con un display.
- ICH-610: il ripiego su macOS non è provato; serve una prova a mano sul Mac.
