# Handoff — prossima sessione

Aggiornato il 2026-12-18. Questo file dice solo cosa fare nella prossima sessione. Le regole di lavoro sono in
[CLAUDE.md](CLAUDE.md), la memoria del progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #91 (lotto 55, gruppo BL, ICH-765), merge `63a09b7`. ICH-765 è a Done, e la chiusura
  del lotto è fatta. Il lotto ha aperto ICH-773 (gruppo BN, subito dopo BM).
- Nessun lotto in corso: nessun worktree di lotto, nessun branch di lotto, nessuna PR aperta in questo repository.
- Ultima suite: la CI dell'ultimo commit della PR #91 (`cf8ebea`, stesso albero del merge `63a09b7`) è verde su
  tutta la matrice (run `50317946781`). I commit dopo il merge sono memoria, handoff e metriche con `[skip ci]`.
- Ultima versione rilasciata: `v0.2.0` del 2026-12-14. `[Unreleased]` di `CHANGELOG.md` ha voci non rilasciate in
  `Fixed`, `Changed` e `Known limitations` (fino a ICH-765; dal lotto 47 la gem richiede notcurses 3.0.18, cambio
  incompatibile).

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–5 di «Come riprendere il lavoro» in [CLAUDE.md](CLAUDE.md).
2. Esegui il passo 0 del lotto 56, gruppo BM (ICH-769, `visual.rb`): lo YARD di `Visual#blit` e di `Visual#geometry`
   promette l'errore di `check_pixel_fit!` per ogni bitmap `:pixel` più largo del piano, ma senza scaling lo rifiuta
   già `ncvisual_geom`, e `Visual::Internal.keeping_glyphs_whole` chiama `ncvisual_blit` anche dopo una geometria
   fallita (riga BM di [memory/piano.md](memory/piano.md)). Poi proponi:

   ```text
   /trinity:workflow:1_create-worktree master ICH-769
   ```

## Decisioni che servono all'utente

- Da fare a mano, quando conviene: l'aggiornamento a notcurses 3.0.18 della macchina CachyOS, dove fino ad allora la
  suite è rossa.
