# Handoff — prossima sessione

Aggiornato il 2026-12-19. Questo file dice solo cosa fare nella prossima sessione. Le regole di lavoro sono in
[CLAUDE.md](CLAUDE.md), la memoria del progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #96 (lotto 60, gruppo BP, ICH-780), merge `0d38cf5`. ICH-780 è a Done, e la chiusura
  del lotto è fatta. Il lotto ha aperto ICH-789 (gruppo BR, subito dopo BA).
- Nessun lotto in corso: nessun worktree di lotto, nessun branch di lotto, nessuna PR aperta in questo repository.
- Ultima suite: la CI di `master` sul merge `0d38cf5` è verde (run `50447992018`). I commit dopo sono solo `[skip ci]`.
- Ultima versione rilasciata: `v0.2.3` del 2026-12-19 (gem firmata, su GitHub e su RubyGems.org). `[Unreleased]` di
  `CHANGELOG.md` ha due voci non rilasciate (ICH-780 in `Fixed`).

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–5 di «Come riprendere il lavoro» in [CLAUDE.md](CLAUDE.md).
2. Esegui il passo 0 del lotto 61, gruppo BA (ICH-737, blocco `context.rb`; riga BA di
   [memory/piano.md](memory/piano.md): il primo passo è il backtrace C, e se indica un altro file lo dici al passo 0).
   Poi proponi:

   ```text
   /trinity:workflow:1_create-worktree master ICH-737
   ```

3. Dopo il lotto 61, il lotto 62 è il gruppo BR (ICH-789, più file: il perimetro va scelto prima del piano).

## Decisioni che servono all'utente

- Da fare a mano, quando conviene: l'aggiornamento a notcurses 3.0.18 della macchina CachyOS, dove fino ad allora la
  suite è rossa.
