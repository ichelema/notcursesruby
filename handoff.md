# Handoff — prossima sessione

Aggiornato il 2026-12-19. Questo file dice solo cosa fare nella prossima sessione. Le regole di lavoro sono in
[CLAUDE.md](CLAUDE.md), la memoria del progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #97 (lotto 61, gruppo BA, ICH-737), merge `0021760`. ICH-737 è a Done, e la chiusura
  del lotto è fatta. Il lotto non ha aperto issue nuove.
- Nessun lotto in corso: nessun worktree di lotto, nessun branch di lotto, nessuna PR aperta in questo repository.
- Ultima suite: la CI della PR #97 sull'ultimo commit `d6c29e6` è verde (run `50536004440`), e il merge `0021760` ha
  lo stesso albero. La run di `master` sul merge (`50537872595`) era ancora in corso alla chiusura. I commit dopo
  sono solo `[skip ci]`.
- Ultima versione rilasciata: `v0.2.3` del 2026-12-19. `[Unreleased]` di `CHANGELOG.md` ha voci non rilasciate
  (ICH-780 e ICH-737 in `Fixed`).

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–5 di «Come riprendere il lavoro» in [CLAUDE.md](CLAUDE.md). Controlla
   anche l'esito della run `50537872595` di `master`.
2. Esegui il passo 0 del lotto 62, gruppo BR (ICH-789, più file; riga BR di [memory/piano.md](memory/piano.md)): il
   perimetro va scelto con l'utente prima del piano, perché i punti dell'audit sono circa 120 e vanno provati. Poi
   proponi:

   ```text
   /trinity:workflow:1_create-worktree master ICH-789
   ```

3. Dopo il lotto 62, il lotto 63 è il gruppo AG (ICH-669 e ICH-745, `plane.rb`).

## Decisioni che servono all'utente

- Da fare a mano, quando conviene: l'aggiornamento a notcurses 3.0.18 della macchina CachyOS, dove fino ad allora la
  suite è rossa.
- Quando conviene: un rilascio con le due voci di `[Unreleased]` (`/trinity:github-pr-release`).
