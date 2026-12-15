# Handoff — prossima sessione

Aggiornato il 2026-12-15. Questo file dice solo cosa fare nella prossima sessione. Le regole di lavoro sono in
[CLAUDE.md](CLAUDE.md), la memoria del progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #82 (lotto 46, gruppo AV, ICH-726), merge `844127b`. ICH-726 è a Done e la chiusura
  del lotto è fatta.
- Nessun lotto in corso: nessun worktree di lotto, nessun branch di lotto, nessuna PR aperta in questo repository.
- Ultima suite: la CI dell'ultimo commit della PR #82, `ccb4c01`, è verde su tutta la matrice (run `49449872590`); il
  merge `844127b` ha lo stesso albero, e anche la run di `master` (`49450249226`) è verde. I commit dopo sono
  memoria e handoff con `[skip ci]`.
- Ultima versione rilasciata: `v0.2.0` del 2026-12-14. `[Unreleased]` di `CHANGELOG.md` ha voci non rilasciate:
  quattro in `Fixed` (ICH-681, ICH-636, ICH-736, ICH-726), una in `Changed` (ICH-636) e una in `Known limitations`
  (ICH-734 e ICH-735).

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–5 di «Come riprendere il lavoro» in [CLAUDE.md](CLAUDE.md).
2. Esegui il passo 0 del lotto 47, gruppo BD (ICH-755): portare il progetto a notcurses 3.0.18, che è in Arch `extra`
   dal 2026-12-13 e corregge quattro voci di [memory/bug-notcurses.md](memory/bug-notcurses.md), fra cui ICH-463.
   Con una libreria diversa dalla 3.0.17 il wrapper spegne i workaround dei campi privati (tre controlli di
   `Notcurses.lib_version_components`). Niente è provato con la 3.0.18: il primo passo è eseguire la suite con la
   libreria nuova. Un `pacman -Syu` la installa su tutta la macchina: prima di aggiornare chiedi all'utente. Le scelte
   aperte sono nella riga BD di [memory/piano.md](memory/piano.md) e vengono in `2_work-issue` (regola 14). I tre
   workaround Ruby che la 3.0.18 rende superflui restano invariati in questo lotto: sono ICH-756 (lotto 48) e ICH-757
   con ICH-758 (lotto 49). Poi proponi:

   ```text
   /trinity:workflow:1_create-worktree master ICH-755
   ```

## Decisioni che servono all'utente

- ICH-755 non ha una priorità in Linear: l'utente ha scelto il posto nell'ordine (lotto 47), non la priorità.
- ICH-756, ICH-757 e ICH-758 hanno la priorità Low, messa dalla sessione che le ha create: l'utente ha scelto il
  posto nell'ordine (lotti 48 e 49), non la priorità.
