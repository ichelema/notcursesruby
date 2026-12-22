# Handoff — prossima sessione

Aggiornato il 2026-12-22. Questo file dice solo cosa fare nella prossima sessione. Le regole di lavoro sono in
[CLAUDE.md](CLAUDE.md), la memoria del progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #103 (lotto 66, gruppo BU, ICH-794), merge `c919b31`. ICH-794 è a Done, e la chiusura del
  lotto è fatta. Il lotto non ha aperto issue nuove.
- Nessun lotto in corso: nessun worktree di lotto, nessun branch di lotto, nessuna PR aperta in questo repository.
- Ultima suite: la CI della PR #103 sul suo ultimo commit `6a34ef3` è verde (run `50937691461`), e il merge ha lo stesso
  albero. I commit dopo il merge sono solo `[skip ci]`.
- Alla chiusura il checkout principale aveva modifiche non committate di un'altra sessione: `CLAUDE.md`, `README.md`,
  `examples/demo.rb` e file nuovi in `examples/`. La chiusura non le ha toccate.
- Ultima versione rilasciata: `v0.2.3` del 2026-12-19. `[Unreleased]` di `CHANGELOG.md` ha voci non rilasciate: in
  `Changed` le copie congelate di `Cell` (ICH-794) e l'aspetto di `UI::Button`; in `Fixed` ICH-780, ICH-737, ICH-789,
  ICH-745, ICH-669, ICH-639, ICH-683 e ICH-794.

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–5 di «Come riprendere il lavoro» in [CLAUDE.md](CLAUDE.md). Se
   `git status` mostra ancora le modifiche in `examples/`, chiedi all'utente prima di toccarle.
2. Esegui il passo 0 del lotto 67, gruppo AS (ICH-717, Performance Low: il costo di `Plane#putstr` su un testo enorme;
   riga AS di [memory/workflow/piano.md](memory/workflow/piano.md) e
   [memory/conoscenza/prestazioni.md](memory/conoscenza/prestazioni.md)). Il lotto 66 ha cambiato quei controlli: misura
   di nuovo prima di spiegare la issue. Poi proponi:

   ```text
   /trinity:workflow:1_create-worktree master ICH-717
   ```

3. Dopo il lotto 67, il lotto 68 è il gruppo AX (ICH-734, `plane.rb` e `context.rb`).

## Decisioni che servono all'utente

- Da fare a mano, quando conviene: l'aggiornamento a notcurses 3.0.18 della macchina CachyOS, dove fino ad allora la
  suite è rossa.
- Quando conviene: un rilascio con le voci di `[Unreleased]` (`/trinity:github-pr-release`).
