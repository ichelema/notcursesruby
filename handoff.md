# Handoff — prossima sessione

Aggiornato il 2026-12-19. Questo file dice solo cosa fare nella prossima sessione. Le regole di lavoro sono in
[CLAUDE.md](CLAUDE.md), la memoria del progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #94 (lotto 58, gruppo BQ, ICH-784), merge `9793dce`. ICH-784 è a Done, e la chiusura
  del lotto è fatta: `CHANGELOG.md` è in inglese, le note delle GitHub Release v0.2.0 e v0.2.1 sono le sezioni
  inglesi, e le voci nuove si scrivono in inglese (regola 15, `CLAUDE.md` «Voci»).
- Nessun lotto in corso: nessun worktree di lotto, nessun branch di lotto, nessuna PR aperta in questo repository.
- Ultima suite: la CI della PR #94 sull'ultimo commit `8deedab` è verde su tutta la matrice (run `50418724468`); il
  merge `9793dce` ha lo stesso albero. I commit dopo sono solo `[skip ci]`.
- Ultima versione rilasciata: `v0.2.1` del 2026-12-19. `[Unreleased]` di `CHANGELOG.md` è vuota.

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–5 di «Come riprendere il lavoro» in [CLAUDE.md](CLAUDE.md).
2. Controlla la pagina «Conventions» del bank (`kp-6f61308e979c4ac9af6a7bdd04380674`): dopo la riscrittura (il
   timestamp del 2026-12-18 cambia) non deve dare le voci del changelog in italiano (criterio 4 di ICH-784). Se le dà,
   correggi il fatto sorgente con `mcp__hindsight__update_memory`, come dice
   `.claude/skills/hindsight-notcursesruby/SKILL.md`, «Fatto superato».
3. Esegui il passo 0 del lotto 59, gruppo BO (ICH-775, `visual.rb`; riga BO di [memory/piano.md](memory/piano.md)).
   Poi proponi:

   ```text
   /trinity:workflow:1_create-worktree master ICH-775
   ```

4. Dopo il lotto 59, il lotto 60 è il gruppo BP (ICH-780, più file).

## Decisioni che servono all'utente

- Da fare a mano, quando conviene: l'aggiornamento a notcurses 3.0.18 della macchina CachyOS, dove fino ad allora la
  suite è rossa.
