# Handoff — prossima sessione

Aggiornato il 2026-12-20. Questo file dice solo cosa fare nella prossima sessione. Le regole di lavoro sono in
[CLAUDE.md](CLAUDE.md), la memoria del progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #98 (lotto 62, gruppo BR, ICH-789), merge `aec4dda`. ICH-789 è a Done, e la chiusura
  del lotto è fatta. Il lotto non ha aperto issue nuove.
- Nessun lotto in corso: nessun worktree di lotto, nessun branch di lotto, nessuna PR aperta in questo repository.
- Ultima suite: la CI di `master` sul merge `aec4dda` è verde (run `50567695790`). I commit dopo sono solo
  `[skip ci]`.
- Ultima versione rilasciata: `v0.2.3` del 2026-12-19. `[Unreleased]` di `CHANGELOG.md` ha voci non rilasciate
  (ICH-780, ICH-737 e ICH-789 in `Fixed`).

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–5 di «Come riprendere il lavoro» in [CLAUDE.md](CLAUDE.md).
2. Esegui il passo 0 del lotto 63, gruppo AG (ICH-669 e ICH-745, `plane.rb`; riga AG di
   [memory/piano.md](memory/piano.md)). Per ICH-669 lo scenario esatto va ricostruito su un pty finto (sixel e
   Kitty). Poi proponi:

   ```text
   /trinity:workflow:1_create-worktree master ICH-669 ICH-745
   ```

3. Dopo il lotto 63, il lotto 64 è il gruppo Y (ICH-639, `plane.rb`).

## Decisioni che servono all'utente

- Le note dei reviewer della PR #98, non aperte come issue (regola 16): i piani dei widget restituiti all'utente
  (`Tabbed#content_plane`, `Tablet#plane`) con `to_ptr` ridefinito; `Plane#==` chiama `other.closed?`; `Input#==`
  non valida il ritorno di `to_ffi`; `EventLoop#key_id` usa `key.ord`. Vanno aperte come issue in Backlog oppure
  lasciate? Sono nel commento di chiusura su ICH-789 e in [memory/lezioni.md](memory/lezioni.md), «Scelte di design
  chiuse».
- Da fare a mano, quando conviene: l'aggiornamento a notcurses 3.0.18 della macchina CachyOS, dove fino ad allora la
  suite è rossa.
- Quando conviene: un rilascio con le voci di `[Unreleased]` (`/trinity:github-pr-release`).
