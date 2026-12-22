# Handoff — prossima sessione

Aggiornato il 2026-12-22. Questo file dice solo cosa fare nella prossima sessione. Le regole di lavoro sono in
[CLAUDE.md](CLAUDE.md), la memoria del progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #106 (lotto 69, gruppo BG, ICH-759 e ICH-760), merge `719d322`. Le due issue sono a Done.
- Nessun lotto in corso: nessun worktree di lotto, nessun branch di lotto, nessuna PR aperta in questo repository.
- Ultima suite: la CI della PR #106 su `39a6c63` è verde (run `51121617590`), e il merge ha lo stesso albero. I commit
  dopo il merge sono solo `[skip ci]`.
- Il lotto 69 ha aperto ICH-816 (Bug Low: con il terminale più piccolo dei margini del contesto il render fallisce o fa
  abortire il processo), in coda come gruppo CA dopo ICH-792.
- Ultima versione rilasciata: `v0.2.3` del 2026-12-19. `[Unreleased]` di `CHANGELOG.md` ha voci non rilasciate: in
  `Changed` le copie congelate di `Cell` (ICH-794) e l'aspetto di `UI::Button`; in `Fixed` ICH-780, ICH-789, ICH-737,
  ICH-745, ICH-669, ICH-639, ICH-683, ICH-794, ICH-734, ICH-759 e ICH-760; in `Known limitations` il limite di un
  bitmap spostato (ICH-760).

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–5 di «Come riprendere il lavoro» in [CLAUDE.md](CLAUDE.md).
2. Esegui il passo 0 del lotto 70, gruppo BS (ICH-792, Bug Low; riga BS di
   [memory/workflow/piano.md](memory/workflow/piano.md)): `Plane#resize(65_536, 65_536)` fa abortire il processo, perché
   il C calcola l'area del framebuffer in `int`/`unsigned` (`notcurses.c:883-884`). Da fare: trovare il limite esatto
   anche nella creazione dei piani (`ncplane_new_internal`, `ncpile_create`; regola 20) e rifiutare prima del C in
   `Plane#resize`, `#resize_region` e nella creazione. Dal lotto 69 anche `Plane.fit_new_root` ridimensiona una radice
   nuova. Prove in un processo figlio con timeout (regola 11). Poi proponi:

   ```text
   /trinity:workflow:1_create-worktree master ICH-792
   ```

3. Dopo il lotto 70, il lotto 71 è il gruppo CA (ICH-816).

## Decisioni che servono all'utente

- `README.md` ha modifiche dell'utente non committate nel checkout principale (al 2026-12-22, dopo il lotto 69): non
  toccarle. Vanno committate o annullate prima della prossima chiusura di un lotto, che chiede `git status` vuoto.
- Da fare a mano, quando conviene: l'aggiornamento a notcurses 3.0.18 della macchina CachyOS, dove fino ad allora la
  suite è rossa.
- Quando conviene: un rilascio con le voci di `[Unreleased]` (`/trinity:github-pr-release`).
