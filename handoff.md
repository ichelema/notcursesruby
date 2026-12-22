# Handoff — prossima sessione

Aggiornato il 2026-12-22. Questo file dice solo cosa fare nella prossima sessione. Le regole di lavoro sono in
[CLAUDE.md](CLAUDE.md), la memoria del progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #105 (lotto 68, gruppo AX, ICH-734), merge `6d2228e`. ICH-734 è a Done.
- Nessun lotto in corso: nessun worktree di lotto, nessun branch di lotto, nessuna PR aperta in questo repository.
- Ultima suite: la CI della PR #105 su `0e99660` è verde (run `51068454585`), e il merge ha lo stesso albero. I commit
  dopo il merge sono solo `[skip ci]`.
- Il lotto 68 non ha aperto issue nuove.
- Ultima versione rilasciata: `v0.2.3` del 2026-12-19. `[Unreleased]` di `CHANGELOG.md` ha voci non rilasciate: in
  `Changed` le copie congelate di `Cell` (ICH-794) e l'aspetto di `UI::Button`; in `Fixed` ICH-780, ICH-737, ICH-789,
  ICH-745, ICH-669, ICH-639, ICH-683, ICH-794 e ICH-734.

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–5 di «Come riprendere il lavoro» in [CLAUDE.md](CLAUDE.md).
2. Esegui il passo 0 del lotto 69, gruppo BG (ICH-759 e ICH-760, Bug Low su `Plane#resize_marginalized`; riga BG di
   [memory/workflow/piano.md](memory/workflow/piano.md)). ICH-759: la radice di una seconda pila resta alla misura
   vecchia dopo un resize del terminale. ICH-760: se il callback di un figlio solleva, il piano resta ridimensionato ma
   non spostato. Tocca `plane.rb`; per tutte e due la strada è da scegliere con l'utente (regola 14). Leggi anche
   «Margini dei piani» (ICH-757, ICH-758) in [memory/conoscenza/lezioni.md](memory/conoscenza/lezioni.md). Poi proponi:

   ```text
   /trinity:workflow:1_create-worktree master ICH-759 ICH-760
   ```

3. Dopo il lotto 69, il lotto 70 è il gruppo BS (ICH-792, abort con `Plane#resize(65_536, 65_536)`).

## Decisioni che servono all'utente

- Da fare a mano, quando conviene: l'aggiornamento a notcurses 3.0.18 della macchina CachyOS, dove fino ad allora la
  suite è rossa.
- Quando conviene: un rilascio con le voci di `[Unreleased]` (`/trinity:github-pr-release`).
