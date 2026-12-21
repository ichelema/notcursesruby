# Handoff — prossima sessione

Aggiornato il 2026-12-21. Questo file dice solo cosa fare nella prossima sessione. Le regole di lavoro sono in
[CLAUDE.md](CLAUDE.md), la memoria del progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #102 (lotto 65, gruppo AL, ICH-683), merge `0d25b40`. ICH-683 è a Done, e la chiusura
  del lotto è fatta. Il lotto ha aperto ICH-794, ICH-795, ICH-796 e ICH-797 (gruppi BU, BV, BW e BX di
  [memory/workflow/piano.md](memory/workflow/piano.md)).
- Nessun lotto in corso: nessun worktree di lotto, nessun branch di lotto, nessuna PR aperta in questo repository.
- Ultima suite: la CI di `master` sul merge `0d25b40` è verde (run `50729164507`). I commit dopo il merge sono solo
  `[skip ci]`.
- Ultima versione rilasciata: `v0.2.3` del 2026-12-19. `[Unreleased]` di `CHANGELOG.md` ha voci non rilasciate
  (ICH-780, ICH-737, ICH-789, ICH-745, ICH-669, ICH-639 e ICH-683 in `Fixed`).

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–5 di «Come riprendere il lavoro» in [CLAUDE.md](CLAUDE.md).
2. Esegui il passo 0 del lotto 66, gruppo BU (ICH-794, bug Medium: SIGSEGV con un EGC di 16 MiB o più in `Cell`,
   `Reader#write` e nelle scritture senza caratteri larghi 0; riga BU di
   [memory/workflow/piano.md](memory/workflow/piano.md)). Poi proponi:

   ```text
   /trinity:workflow:1_create-worktree master ICH-794
   ```

3. Dopo il lotto 66, il lotto 67 è il gruppo AS (ICH-717, `plane.rb`).

## Decisioni che servono all'utente

- Da fare a mano, quando conviene: l'aggiornamento a notcurses 3.0.18 della macchina CachyOS, dove fino ad allora la
  suite è rossa.
- Quando conviene: un rilascio con le voci di `[Unreleased]` (`/trinity:github-pr-release`).
