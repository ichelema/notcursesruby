# Handoff — prossima sessione

Aggiornato il 2026-12-16. Questo file dice solo cosa fare nella prossima sessione. Le regole di lavoro sono in
[CLAUDE.md](CLAUDE.md), la memoria del progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #87 (lotto 51, gruppo BC, ICH-750 e ICH-751), merge `695f620`. ICH-750 e ICH-751
  sono a Done, e la chiusura del lotto è fatta. Il lotto ha aperto ICH-764 in Backlog (gruppo BK).
- Nessun lotto in corso: nessun worktree di lotto, nessun branch di lotto, nessuna PR aperta in questo repository.
- Ultima suite: la CI di `master` sul merge `695f620` è verde su tutta la matrice (run `49925298341`). I commit dopo
  sono memoria, metriche e handoff con `[skip ci]`.
- Ultima versione rilasciata: `v0.2.0` del 2026-12-14. `[Unreleased]` di `CHANGELOG.md` ha voci non rilasciate in
  `Fixed`, `Changed` e `Known limitations` (fino a ICH-750 e ICH-751; dal lotto 47 la gem richiede notcurses
  3.0.18, cambio incompatibile).

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–5 di «Come riprendere il lavoro» in [CLAUDE.md](CLAUDE.md).
2. Chiedi all'utente di confermare il posto di ICH-764 (gruppo BK, `Visual#create_plane`): oggi è dopo BJ, nel blocco
   di `visual.rb` ([memory/piano.md](memory/piano.md)). Con la conferma, aggiorna la nota «posto da confermare» in
   `memory/piano.md` e in `memory/fase-backlog.md`.
3. Esegui il passo 0 del lotto 52, gruppo BI (ICH-762, `visual.rb`): in `Visual#create_plane(parent:)` un genitore
   chiuso durante `Plane.build_options` arriva a `ncvisualplane_create` come puntatore liberato (riga BI di
   [memory/piano.md](memory/piano.md)). Poi proponi:

   ```text
   /trinity:workflow:1_create-worktree master ICH-762
   ```

## Decisioni che servono all'utente

- Il posto di ICH-764 nell'ordine dei lavori (passo 2).
- Da fare a mano, quando conviene: l'aggiornamento a notcurses 3.0.18 della macchina CachyOS, dove fino ad allora la
  suite è rossa.
