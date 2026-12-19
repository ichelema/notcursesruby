# Handoff — prossima sessione

Aggiornato il 2026-12-19. Questo file dice solo cosa fare nella prossima sessione. Le regole di lavoro sono in
[CLAUDE.md](CLAUDE.md), la memoria del progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #95 (lotto 59, gruppo BO, ICH-775), merge `6b2b4f6`. ICH-775 è a Done, e la chiusura
  del lotto è fatta.
- Nessun lotto in corso: nessun worktree di lotto, nessun branch di lotto, nessuna PR aperta in questo repository.
- Ultima suite: la CI di `master` sul merge `6b2b4f6` è verde (run `50426447619`, 10 job su 10). I commit dopo sono
  solo `[skip ci]`.
- Ultima versione rilasciata: `v0.2.1` del 2026-12-19. `[Unreleased]` di `CHANGELOG.md` ha una voce non rilasciata
  (ICH-775 in `Fixed`).

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–5 di «Come riprendere il lavoro» in [CLAUDE.md](CLAUDE.md).
2. Esegui il passo 0 del lotto 60, gruppo BP (ICH-780, più file; riga BP di [memory/piano.md](memory/piano.md)).
   Poi proponi:

   ```text
   /trinity:workflow:1_create-worktree master ICH-780
   ```

3. Dopo il lotto 60, il lotto 61 è il gruppo BA (ICH-737, blocco `context.rb`).

## Decisioni che servono all'utente

- Da fare a mano, quando conviene: l'aggiornamento a notcurses 3.0.18 della macchina CachyOS, dove fino ad allora la
  suite è rossa.
