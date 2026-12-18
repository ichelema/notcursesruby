# Handoff — prossima sessione

Aggiornato il 2026-12-18. Questo file dice solo cosa fare nella prossima sessione. Le regole di lavoro sono in
[CLAUDE.md](CLAUDE.md), la memoria del progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #92 (lotto 56, gruppo BM, ICH-769), merge `befea18`. ICH-769 è a Done, e la chiusura
  del lotto è fatta. Il lotto ha aperto ICH-775 (gruppo BO, subito dopo BN).
- Nessun lotto in corso: nessun worktree di lotto, nessun branch di lotto, nessuna PR aperta in questo repository.
- Ultima suite: la CI dell'ultimo commit della PR #92 (`b6f7db8`, stesso albero del merge `befea18`) è verde su
  tutta la matrice (run `50344361182`). I commit dopo il merge sono memoria, handoff e metriche con `[skip ci]`.
- Ultima versione rilasciata: `v0.2.0` del 2026-12-14. `[Unreleased]` di `CHANGELOG.md` ha voci non rilasciate in
  `Fixed`, `Changed` e `Known limitations` (fino a ICH-769; dal lotto 47 la gem richiede notcurses 3.0.18, cambio
  incompatibile).

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–5 di «Come riprendere il lavoro» in [CLAUDE.md](CLAUDE.md).
2. Esegui il passo 0 del lotto 57, gruppo BN (ICH-773, `util.rb`): `Util.integer!` (e `int!`, `uint!`, `uint8!`)
   accetta un oggetto che ridefinisce `is_a?(Integer)` e lo restituisce com'è, e ruby-ffi chiama il suo `to_int`
   dopo la lettura dei puntatori (riga BN di [memory/piano.md](memory/piano.md)). Poi proponi:

   ```text
   /trinity:workflow:1_create-worktree master ICH-773
   ```

## Decisioni che servono all'utente

- Da fare a mano, quando conviene: l'aggiornamento a notcurses 3.0.18 della macchina CachyOS, dove fino ad allora la
  suite è rossa.
