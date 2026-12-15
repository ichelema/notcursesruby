# Handoff — prossima sessione

Aggiornato il 2026-12-15. Questo file dice solo cosa fare nella prossima sessione. Le regole di lavoro sono in
[CLAUDE.md](CLAUDE.md), la memoria del progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #85 (lotto 49, gruppo BF, ICH-757 e ICH-758), merge `5918ceb`. ICH-757 e ICH-758 sono
  a Done, e la chiusura del lotto è fatta. Il lotto ha aperto in Backlog ICH-759, ICH-760 e ICH-762.
- Nessun lotto in corso: nessun worktree di lotto, nessun branch di lotto, nessuna PR aperta in questo repository.
- Ultima suite: la CI di `master` sul merge `5918ceb` è verde (run `49644367498`). I commit dopo sono memoria,
  metriche e handoff con `[skip ci]`.
- Ultima versione rilasciata: `v0.2.0` del 2026-12-14. `[Unreleased]` di `CHANGELOG.md` ha voci non rilasciate:
  cinque in `Fixed` (ICH-681, ICH-636, ICH-736, ICH-726, ICH-463), quattro in `Changed` (ICH-755, cambio
  incompatibile: la gem richiede notcurses 3.0.18; ICH-756; ICH-757; ICH-636) e una in `Known limitations` (ICH-734
  e ICH-735).

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–5 di «Come riprendere il lavoro» in [CLAUDE.md](CLAUDE.md).
2. Esegui il passo 0 del lotto 50, gruppo BB (ICH-748, `visual.rb`): `Visual#blit` su un visual da file dopo la fine
   del media fa abortire il processo in libswscale (riga BB di [memory/piano.md](memory/piano.md) e
   [memory/bug-notcurses.md](memory/bug-notcurses.md), tabella «Visual»). La strada del solo YARD è esclusa; resta da
   scegliere in `2_work-issue` (regola 14) fra un errore prima della chiamata C e il disegno dell'ultimo frame
   valido. Poi proponi:

   ```text
   /trinity:workflow:1_create-worktree master ICH-748
   ```

## Decisioni che servono all'utente

- Il posto nell'ordine delle tre issue nuove, scelto con il criterio «issue Low per file toccato»
  ([memory/piano.md](memory/piano.md)): BG (ICH-759) e BH (ICH-760) in fondo al blocco di `plane.rb`, BI (ICH-762) dopo
  BC, nel blocco di `visual.rb`. Da confermare o cambiare.
- Da fare a mano, quando conviene: il riavvio della VPS per il kernel 7.3.8 installato con il `pacman -Syu` del
  2026-12-15, e l'aggiornamento a notcurses 3.0.18 della macchina CachyOS, dove fino ad allora la suite è rossa.
