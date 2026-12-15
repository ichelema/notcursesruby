# Handoff — prossima sessione

Aggiornato il 2026-12-15. Questo file dice solo cosa fare nella prossima sessione. Le regole di lavoro sono in
[CLAUDE.md](CLAUDE.md), la memoria del progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #84 (lotto 48, gruppo BE, ICH-756), merge `b25e886`. ICH-756 è a Done, e la
  chiusura del lotto è fatta.
- Nessun lotto in corso: nessun worktree di lotto, nessun branch di lotto, nessuna PR aperta in questo repository.
- Ultima suite: la CI dell'ultimo commit della PR #84, `ea29d28`, è verde su tutta la matrice (run `49593925535`,
  tentativo 2; il tentativo 1 aveva 3 esempi instabili, in `memory/punti-aperti.md`). Il merge `b25e886` ha lo stesso
  albero; la run di `master` sul merge (`49607116535`) era in corso alla chiusura. I commit dopo sono memoria,
  metriche e handoff con `[skip ci]`.
- Ultima versione rilasciata: `v0.2.0` del 2026-12-14. `[Unreleased]` di `CHANGELOG.md` ha voci non rilasciate:
  cinque in `Fixed` (ICH-681, ICH-636, ICH-736, ICH-726, ICH-463), tre in `Changed` (ICH-636; ICH-755, cambio
  incompatibile: la gem richiede notcurses 3.0.18; ICH-756) e una in `Known limitations` (ICH-734 e ICH-735).

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–5 di «Come riprendere il lavoro» in [CLAUDE.md](CLAUDE.md).
2. Controlla che la run di `master` `49607116535` sul merge `b25e886` sia verde (`gh run view 49607116535`).
3. Esegui il passo 0 del lotto 49, gruppo BF (ICH-757, ICH-758, `plane.rb`): con la 3.0.18
   `NCPLANE_OPTION_MARGINALIZED` toglie anche i margini alto e sinistro, e `ncplane_resize_marginalized` non sposta più
   il piano ma non è uguale a `Plane#resize_marginalized` (riga BF di [memory/piano.md](memory/piano.md) e
   [memory/bug-notcurses.md](memory/bug-notcurses.md), tabella «Piani»). Il primo passo è la prova con chiamate dirette
   al C; le strade si scelgono in `2_work-issue` (regola 14). Poi proponi:

   ```text
   /trinity:workflow:1_create-worktree master ICH-757 ICH-758
   ```

## Decisioni che servono all'utente

Nessuna. Da fare a mano, quando conviene: il riavvio della VPS per il kernel 7.3.8 installato con il `pacman -Syu`
del 2026-12-15, e l'aggiornamento a notcurses 3.0.18 della macchina CachyOS, dove fino ad allora la suite è rossa.
