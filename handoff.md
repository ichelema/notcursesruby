# Handoff — prossima sessione

Aggiornato il 2026-12-17. Questo file dice solo cosa fare nella prossima sessione. Le regole di lavoro sono in
[CLAUDE.md](CLAUDE.md), la memoria del progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #88 (lotto 52, gruppo BI, ICH-762), merge `ac562ef`. ICH-762 è a Done, e la chiusura
  del lotto è fatta. Il lotto ha aperto ICH-765 in Backlog (gruppo BL).
- Nessun lotto in corso: nessun worktree di lotto, nessun branch di lotto, nessuna PR aperta in questo repository.
- Ultima suite: la CI dell'ultimo commit della PR #88 (`56c59ca`, stesso albero del merge `ac562ef`) è verde su
  tutta la matrice (run `49946802823`). I commit dopo il merge sono memoria e handoff con `[skip ci]`.
- Ultima versione rilasciata: `v0.2.0` del 2026-12-14. `[Unreleased]` di `CHANGELOG.md` ha voci non rilasciate in
  `Fixed`, `Changed` e `Known limitations` (fino a ICH-762; dal lotto 47 la gem richiede notcurses 3.0.18, cambio
  incompatibile).

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–5 di «Come riprendere il lavoro» in [CLAUDE.md](CLAUDE.md).
2. Chiedi all'utente di confermare il posto di ICH-765 (gruppo BL): dopo BK, nel blocco di `visual.rb` di
   [memory/piano.md](memory/piano.md). Se l'utente sceglie un altro posto, aggiorna `memory/piano.md` e
   `memory/fase-backlog.md` («Avanzamento»).
3. Esegui il passo 0 del lotto 53, gruppo BJ (ICH-763, `visual.rb`): con un file che ffmpeg decodifica senza copia
   in RGBA, a fine media `Visual#at` e `#blit` leggono pixel già liberati (riga BJ di
   [memory/piano.md](memory/piano.md); la strada è da scegliere con l'utente, regola 14). Poi proponi:

   ```text
   /trinity:workflow:1_create-worktree master ICH-763
   ```

## Decisioni che servono all'utente

- Il posto di ICH-765 nell'ordine (passo 2).
- Da fare a mano, quando conviene: l'aggiornamento a notcurses 3.0.18 della macchina CachyOS, dove fino ad allora la
  suite è rossa.
