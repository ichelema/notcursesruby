# Handoff — prossima sessione

Aggiornato il 2026-12-22. Questo file dice solo cosa fare nella prossima sessione. Le regole di lavoro sono in
[CLAUDE.md](CLAUDE.md), la memoria del progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #107 (lotto 70, gruppo BS, ICH-792), merge `dd53431`. La issue è a Done.
- Nessun lotto in corso: nessun worktree di lotto e nessun branch di lotto.
- Fuori dai lotti è aperta la PR #108 (`docs/examples-gallery`, una cartella per ogni esempio), con il worktree
  `docs+examples-gallery`: è di un'altra sessione.
- Ultima suite: la CI di `master` sul merge `dd53431` è verde (run `51178390271`). I commit dopo il merge sono solo
  `[skip ci]`.
- Il lotto 70 ha aperto ICH-817 (Bug Low: `Selector.new` con un contenuto troppo grande fa abortire il processo), in
  coda come gruppo CB in fondo ai widget.
- Ultima versione rilasciata: `v0.2.3` del 2026-12-19. `[Unreleased]` di `CHANGELOG.md` ha voci non rilasciate: in
  `Changed` le copie congelate di `Cell` (ICH-794) e l'aspetto di `UI::Button`; in `Fixed` ICH-780, ICH-789, ICH-737,
  ICH-745, ICH-669, ICH-639, ICH-683, ICH-794, ICH-734, ICH-759, ICH-760 e ICH-792; in `Known limitations` il limite di
  un bitmap spostato (ICH-760).

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–5 di «Come riprendere il lavoro» in [CLAUDE.md](CLAUDE.md).
2. Esegui il passo 0 del lotto 71, gruppo CA (ICH-816, Bug Low; riga CA di
   [memory/workflow/piano.md](memory/workflow/piano.md)): in un contesto con margini, con il terminale più piccolo dei
   margini `Context#render` solleva `RenderError` (3x80 con margini `[1, 2, 3, 4]`) o il processo abortisce (3x5),
   perché `notcurses_resize_internal` sottrae i margini da misure `unsigned` (`render.c:84-91`;
   [bug-notcurses.md](memory/conoscenza/bug-notcurses.md), «Bug noti non aggirati»). Il comportamento è da scegliere
   (regola 14): un errore prima del C, o il limite nello YARD. Il controllo deve coprire render, refresh, `render_pile`
   e lo stdplane che scorre. Prove in un processo figlio con timeout (regola 11). Poi proponi:

   ```text
   /trinity:workflow:1_create-worktree master ICH-816
   ```

3. Dopo il lotto 71, il lotto 72 è il gruppo BT (ICH-793).

## Decisioni che servono all'utente

- Da fare a mano, quando conviene: l'aggiornamento a notcurses 3.0.18 della macchina CachyOS, dove fino ad allora la
  suite è rossa.
- Quando conviene: un rilascio con le voci di `[Unreleased]` (`/trinity:github-pr-release`).
