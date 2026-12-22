# Handoff — prossima sessione

Aggiornato il 2026-12-22. Questo file dice solo cosa fare nella prossima sessione. Le regole di lavoro sono in
[CLAUDE.md](CLAUDE.md), la memoria del progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #104 (lotto 67, gruppo BY, ICH-805), merge `3016e9f`. ICH-805 è a Done.
- Nessun lotto in corso: nessun worktree di lotto, nessun branch di lotto, nessuna PR aperta in questo repository.
- Ultima suite: la CI di `master` su `3016e9f` è verde (run `51022427660`). I commit dopo sono solo `[skip ci]`.
- Dal lotto 67 è nata ICH-806 (messaggio «egcpool pieno» impreciso), in fondo al blocco `plane.rb` della coda.
- Ultima versione rilasciata: `v0.2.3` del 2026-12-19. `[Unreleased]` di `CHANGELOG.md` ha voci non rilasciate: in
  `Changed` le copie congelate di `Cell` (ICH-794) e l'aspetto di `UI::Button`; in `Fixed` ICH-780, ICH-737, ICH-789,
  ICH-745, ICH-669, ICH-639, ICH-683 e ICH-794. Il lotto 67 non ha aggiunto voci, perché cambia solo `spec/`.

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–5 di «Come riprendere il lavoro» in [CLAUDE.md](CLAUDE.md).
2. Esegui il passo 0 del lotto 68, gruppo AX (ICH-734, Bug Low: il piano temporaneo della rotazione è fuori dalla
   guardia, e un resize dal callback dà SIGSEGV; riga AX di [memory/workflow/piano.md](memory/workflow/piano.md)). Tocca
   `plane.rb` e `context.rb`; la strada è da scegliere con l'utente (regola 14). Poi proponi:

   ```text
   /trinity:workflow:1_create-worktree master ICH-734
   ```

3. Dopo il lotto 68, il lotto 69 è il gruppo BG (ICH-759 e ICH-760, `Plane#resize_marginalized`).

## Decisioni che servono all'utente

- Da fare a mano, quando conviene: l'aggiornamento a notcurses 3.0.18 della macchina CachyOS, dove fino ad allora la
  suite è rossa.
- Quando conviene: un rilascio con le voci di `[Unreleased]` (`/trinity:github-pr-release`).
