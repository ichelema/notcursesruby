# Handoff — prossima sessione

Aggiornato il 2026-12-16. Questo file dice solo cosa fare nella prossima sessione. Le regole di lavoro sono in
[CLAUDE.md](CLAUDE.md), la memoria del progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #86 (lotto 50, gruppo BB, ICH-748), merge `af22166`. ICH-748 è a Done, e la chiusura
  del lotto è fatta. Il lotto ha aperto ICH-763 in Backlog.
- Nessun lotto in corso: nessun worktree di lotto, nessun branch di lotto, nessuna PR aperta in questo repository.
- Ultima suite: il merge `af22166` ha lo stesso albero dell'ultimo commit della PR, `e07d93c`, la cui CI è verde su
  tutta la matrice (run `49680067571`). I commit dopo sono memoria, metriche e handoff con `[skip ci]`.
- Ultima versione rilasciata: `v0.2.0` del 2026-12-14. `[Unreleased]` di `CHANGELOG.md` ha voci non rilasciate:
  sei in `Fixed` (ICH-681, ICH-636, ICH-736, ICH-726, ICH-463, ICH-748), quattro in `Changed` (ICH-755, cambio
  incompatibile: la gem richiede notcurses 3.0.18; ICH-756; ICH-757; ICH-636) e due in `Known limitations` (ICH-734
  e ICH-735; ICH-763).

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–5 di «Come riprendere il lavoro» in [CLAUDE.md](CLAUDE.md).
2. Esegui il passo 0 del lotto 51, gruppo BC (ICH-750 e ICH-751, `visual.rb`): blit `:pixel` con scaling di
   `Visual#blit` su un piano esistente e con `child: true` (riga BC di [memory/piano.md](memory/piano.md)). Il primo
   passo di tutte e due è riprodurre; le strade sono da scegliere in `2_work-issue` (regola 14). Poi proponi:

   ```text
   /trinity:workflow:1_create-worktree master ICH-750 ICH-751
   ```

## Decisioni che servono all'utente

- Il posto nell'ordine di ICH-763 (gruppo BJ: file decodificati senza copia in RGBA, `visual.rb`), scelto con il
  criterio «issue Low per file toccato» ([memory/piano.md](memory/piano.md)): dopo BI, nel blocco di `visual.rb`. Da
  confermare o cambiare.
- Da fare a mano, quando conviene: l'aggiornamento a notcurses 3.0.18 della macchina CachyOS, dove fino ad allora la
  suite è rossa.
