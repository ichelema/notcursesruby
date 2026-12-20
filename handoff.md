# Handoff — prossima sessione

Aggiornato il 2026-12-21. Questo file dice solo cosa fare nella prossima sessione. Le regole di lavoro sono in
[CLAUDE.md](CLAUDE.md), la memoria del progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #101 (lotto 64, gruppo Y, ICH-639), merge `c395d03`. ICH-639 è a Done, e la chiusura
  del lotto è fatta. Il lotto ha aperto ICH-792 (gruppo BS di [memory/piano.md](memory/piano.md)).
- Nessun lotto in corso: nessun worktree di lotto, nessun branch di lotto, nessuna PR aperta in questo repository.
- Ultima suite: la CI dell'ultimo commit della PR #101 (`0907e60`, stesso albero del merge) è verde (run
  `50594646327`). I commit dopo il merge sono solo `[skip ci]`.
- Ultima versione rilasciata: `v0.2.3` del 2026-12-19. `[Unreleased]` di `CHANGELOG.md` ha voci non rilasciate
  (ICH-780, ICH-737, ICH-789, ICH-745, ICH-669 e ICH-639 in `Fixed`).

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–5 di «Come riprendere il lavoro» in [CLAUDE.md](CLAUDE.md).
2. Esegui il passo 0 del lotto 65, gruppo AL (ICH-683, `plane.rb`; riga AL di [memory/piano.md](memory/piano.md)).
   Poi proponi:

   ```text
   /trinity:workflow:1_create-worktree master ICH-683
   ```

3. Dopo il lotto 65, il lotto 66 è il gruppo AS (ICH-717, `plane.rb`).

## Decisioni che servono all'utente

- Il posto di ICH-792 (gruppo BS) nell'ordine: oggi è in coda al blocco `plane.rb`, dopo BH, con il criterio «issue
  Low per file toccato».
- Se aprire una issue per il falso «ncplane_resize fallita» di `Plane#straighten_rows!`
  ([memory/punti-aperti.md](memory/punti-aperti.md)).
- Da fare a mano, quando conviene: l'aggiornamento a notcurses 3.0.18 della macchina CachyOS, dove fino ad allora la
  suite è rossa.
- Quando conviene: un rilascio con le voci di `[Unreleased]` (`/trinity:github-pr-release`).
