# Handoff — prossima sessione

Aggiornato il 2026-12-22. Questo file dice solo cosa fare nella prossima sessione. Le regole di lavoro sono in
[CLAUDE.md](CLAUDE.md), la memoria del progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #103 (lotto 66, gruppo BU, ICH-794), merge `c919b31`. Dopo il merge `master` ha ricevuto
  solo commit diretti su `examples/` e sui documenti.
- ICH-717 è a Canceled: chiusa con le misure, senza codice e senza PR. Il suo commento su Linear ha il profilo e le
  strade scartate. Dall'analisi è nata ICH-805, che è il lotto 67.
- Nessun lotto in corso e nessuna PR aperta. Può restare il worktree vuoto `improvments+ICH-717`, senza commit: la
  chiusura del lavoro è già fatta, manca solo la rimozione.
- Ultima suite: la CI di `master` su `4f8f73f` è verde (run `50947494867`). I commit dopo sono solo `[skip ci]`.
- Ultima versione rilasciata: `v0.2.3` del 2026-12-19. `[Unreleased]` di `CHANGELOG.md` ha voci non rilasciate: in
  `Changed` le copie congelate di `Cell` (ICH-794) e l'aspetto di `UI::Button`; in `Fixed` ICH-780, ICH-737, ICH-789,
  ICH-745, ICH-669, ICH-639, ICH-683 e ICH-794.

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–5 di «Come riprendere il lavoro» in [CLAUDE.md](CLAUDE.md).
2. Se `git worktree list` mostra ancora `improvments+ICH-717`, proponi:

   ```text
   /trinity:workflow:5_remove-worktree improvments+ICH-717
   ```

3. Esegui il passo 0 del lotto 67, gruppo BY (ICH-805, Performance Low: il tempo delle spec dell'egcpool in
   `spec/notcurses/plane_spec.rb`; riga BY di [memory/workflow/piano.md](memory/workflow/piano.md) e «Test e coverage»
   di [memory/conoscenza/lezioni.md](memory/conoscenza/lezioni.md)). Prima di spiegare la issue conta quante volte gira
   ogni operazione nel file: la issue ha solo il costo di una operazione. Poi proponi:

   ```text
   /trinity:workflow:1_create-worktree master ICH-805
   ```

4. Dopo il lotto 67, il lotto 68 è il gruppo AX (ICH-734, `plane.rb` e `context.rb`).

## Decisioni che servono all'utente

- Da fare a mano, quando conviene: l'aggiornamento a notcurses 3.0.18 della macchina CachyOS, dove fino ad allora la
  suite è rossa.
- Quando conviene: un rilascio con le voci di `[Unreleased]` (`/trinity:github-pr-release`).
