# Handoff — prossima sessione

Aggiornato il 2026-12-18. Questo file dice solo cosa fare nella prossima sessione. Le regole di lavoro sono in
[CLAUDE.md](CLAUDE.md), la memoria del progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #90 (lotto 54, gruppo BK, ICH-764), merge `592d0cd`. ICH-764 è a Done, e la chiusura
  del lotto è fatta. Il lotto ha aperto ICH-769 (gruppo BM, dopo BL).
- Nessun lotto in corso: nessun worktree di lotto, nessun branch di lotto, nessuna PR aperta in questo repository.
- Ultima suite: la CI dell'ultimo commit della PR #90 (`8b920e8`, stesso albero del merge `592d0cd`) è verde su
  tutta la matrice (run `50290610069`). I commit dopo il merge sono memoria, handoff e metriche con `[skip ci]`.
- Ultima versione rilasciata: `v0.2.0` del 2026-12-14. `[Unreleased]` di `CHANGELOG.md` ha voci non rilasciate in
  `Fixed`, `Changed` e `Known limitations` (fino a ICH-764; dal lotto 47 la gem richiede notcurses 3.0.18, cambio
  incompatibile).

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–5 di «Come riprendere il lavoro» in [CLAUDE.md](CLAUDE.md).
2. Esegui il passo 0 del lotto 55, gruppo BL (ICH-765, `visual.rb`): `Visual#blit(plane:)` e `Visual#geometry(plane:)`
   con una regione salvano il puntatore del piano in `vopts[:n]` prima del ritaglio, come `create_plane` prima di
   ICH-762 (riga BL di [memory/piano.md](memory/piano.md)). Poi proponi:

   ```text
   /trinity:workflow:1_create-worktree master ICH-765
   ```

## Decisioni che servono all'utente

- Da fare a mano, quando conviene: l'aggiornamento a notcurses 3.0.18 della macchina CachyOS, dove fino ad allora la
  suite è rossa.
