# Handoff — prossima sessione

Aggiornato il 2026-12-17. Questo file dice solo cosa fare nella prossima sessione. Le regole di lavoro sono in
[CLAUDE.md](CLAUDE.md), la memoria del progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #89 (lotto 53, gruppo BJ, ICH-763), merge `a0256e1`. ICH-763 è a Done, e la chiusura
  del lotto è fatta. Il lotto non ha aperto issue nuove.
- Nessun lotto in corso: nessun worktree di lotto, nessun branch di lotto, nessuna PR aperta in questo repository.
- Ultima suite: la CI dell'ultimo commit della PR #89 (`c869753`, stesso albero del merge `a0256e1`) è verde su
  tutta la matrice (run `50167392565`). I commit dopo il merge sono memoria e handoff con `[skip ci]`.
- Ultima versione rilasciata: `v0.2.0` del 2026-12-14. `[Unreleased]` di `CHANGELOG.md` ha voci non rilasciate in
  `Fixed`, `Changed` e `Known limitations` (fino a ICH-763; dal lotto 47 la gem richiede notcurses 3.0.18, cambio
  incompatibile).

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–5 di «Come riprendere il lavoro» in [CLAUDE.md](CLAUDE.md).
2. Esegui il passo 0 del lotto 54, gruppo BK (ICH-764, `visual.rb` e forse `ffi/inline_reimpl.rb`):
   `Visual#create_plane` con `:pixel` passa dalla reimplementazione Ruby di `ncvisualplane_create`, fuori dal
   controllo `Visual::Internal.check_pixel_fit!` di ICH-750 (riga BK di [memory/piano.md](memory/piano.md)). Il primo
   passo è riprodurre; un fix nella Fase 1 chiede l'approvazione dell'utente (regola 1). Poi proponi:

   ```text
   /trinity:workflow:1_create-worktree master ICH-764
   ```

## Decisioni che servono all'utente

- Da fare a mano, quando conviene: l'aggiornamento a notcurses 3.0.18 della macchina CachyOS, dove fino ad allora la
  suite è rossa.
