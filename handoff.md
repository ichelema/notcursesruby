# Handoff — prossima sessione

Aggiornato il 2026-12-19. Questo file dice solo cosa fare nella prossima sessione. Le regole di lavoro sono in
[CLAUDE.md](CLAUDE.md), la memoria del progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #93 (lotto 57, gruppo BN, ICH-773), merge `ac4a688`. ICH-773 è a Done, e la chiusura
  del lotto è fatta. Il lotto ha aperto ICH-780 (gruppo BP, subito dopo BO).
- Nessun lotto in corso: nessun worktree di lotto, nessun branch di lotto, nessuna PR aperta in questo repository.
- Ultima suite: la CI di `master` sul commit di rilascio `8bf06ea` (`chore(release): 0.2.1`) è verde su tutta la
  matrice (run `50406997187`). I commit dopo sono solo `[skip ci]`.
- Ultima versione rilasciata: `v0.2.1` del 2026-12-19 (GitHub Release, scelta dall'utente al posto della 0.3.0
  proposta da `git bumpversion` per il commit `build(deps)!` del lotto 47). `[Unreleased]` di `CHANGELOG.md` è vuota.

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–5 di «Come riprendere il lavoro» in [CLAUDE.md](CLAUDE.md).
2. Esegui il passo 0 del lotto 58, gruppo BO (ICH-775, `visual.rb`): `Visual#stream` senza `plane:`, con le opzioni
   che `ncvisual_geom` rifiuta, scrive tre volte la riga di log di notcurses (riga BO di
   [memory/piano.md](memory/piano.md)); restano da scegliere il messaggio dell'errore e il controllo della geometria
   senza `plane:`. Poi proponi:

   ```text
   /trinity:workflow:1_create-worktree master ICH-775
   ```

## Decisioni che servono all'utente

- Da fare a mano, quando conviene: l'aggiornamento a notcurses 3.0.18 della macchina CachyOS, dove fino ad allora la
  suite è rossa.
