# Handoff — prossima sessione

Aggiornato il 2026-12-20. Questo file dice solo cosa fare nella prossima sessione. Le regole di lavoro sono in
[CLAUDE.md](CLAUDE.md), la memoria del progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #99 (lotto 63, gruppo AG, ICH-669 e ICH-745), merge `dc2bde1`. ICH-669 e ICH-745 sono
  a Done, e la chiusura del lotto è fatta. Il lotto non ha aperto issue nuove.
- Nessun lotto in corso: nessun worktree di lotto, nessun branch di lotto, nessuna PR aperta in questo repository.
- Ultima suite: la CI di `master` sul merge `dc2bde1` è verde (run `50578770775`). I commit dopo sono solo
  `[skip ci]`.
- Ultima versione rilasciata: `v0.2.3` del 2026-12-19. `[Unreleased]` di `CHANGELOG.md` ha voci non rilasciate
  (ICH-780, ICH-737, ICH-789, ICH-745 e ICH-669 in `Fixed`).

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–5 di «Come riprendere il lavoro» in [CLAUDE.md](CLAUDE.md).
2. Esegui il passo 0 del lotto 64, gruppo Y (ICH-639, `plane.rb`; riga Y di [memory/piano.md](memory/piano.md)).
   Poi proponi:

   ```text
   /trinity:workflow:1_create-worktree master ICH-639
   ```

3. Dopo il lotto 64, il lotto 65 è il gruppo AL (ICH-683, `plane.rb`).

## Decisioni che servono all'utente

- Il ruleset `master-auto-merge` (creato il 2026-12-20) richiede, oltre a `ci-ok`, lo stato `trinity/review`, che
  nessuno script pubblica: nel lotto 63 l'utente l'ha pubblicato a mano prima del merge. Da decidere chi lo pubblica
  (a mano dopo la review, o un'automazione di Trinity), e se scriverlo nella regola «Merge» di `CLAUDE.md`.
- Da fare a mano, quando conviene: l'aggiornamento a notcurses 3.0.18 della macchina CachyOS, dove fino ad allora la
  suite è rossa.
- Quando conviene: un rilascio con le voci di `[Unreleased]` (`/trinity:github-pr-release`).
