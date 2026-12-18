# Handoff — prossima sessione

Aggiornato il 2026-12-19. Questo file dice solo cosa fare nella prossima sessione. Le regole di lavoro sono in
[CLAUDE.md](CLAUDE.md), la memoria del progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #93 (lotto 57, gruppo BN, ICH-773), merge `ac4a688`. ICH-773 è a Done, e la chiusura
  del lotto è fatta. Il lotto ha aperto ICH-780 (gruppo BP, subito dopo BO). Dopo il rilascio v0.2.1 l'utente ha
  aperto ICH-784 (gruppo BQ), da lavorare per prima.
- Nessun lotto in corso: nessun worktree di lotto, nessun branch di lotto, nessuna PR aperta in questo repository.
- Ultima suite: la CI di `master` sul commit di rilascio `8bf06ea` (`chore(release): 0.2.1`) è verde su tutta la
  matrice (run `50406997187`). I commit dopo sono solo `[skip ci]`.
- Ultima versione rilasciata: `v0.2.1` del 2026-12-19 (GitHub Release, scelta dall'utente al posto della 0.3.0
  proposta da `git bumpversion` per il commit `build(deps)!` del lotto 47). `[Unreleased]` di `CHANGELOG.md` è vuota.

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–5 di «Come riprendere il lavoro» in [CLAUDE.md](CLAUDE.md).
2. Esegui il passo 0 del lotto 58, gruppo BQ (ICH-784, scelta dell'utente del 2026-12-19: per prima): `CHANGELOG.md`
   e le note delle GitHub Release v0.2.0 e v0.2.1 in inglese, e la regola delle voci in inglese in `CLAUDE.md`, nella
   regola 15 di `memory/regole.md` e nella memoria (riga BQ di [memory/piano.md](memory/piano.md)). Poi proponi:

   ```text
   /trinity:workflow:1_create-worktree master ICH-784
   ```

3. Dopo il lotto 58, il lotto 59 è il gruppo BO (ICH-775, `visual.rb`).

## Decisioni che servono all'utente

- Da fare a mano, quando conviene: l'aggiornamento a notcurses 3.0.18 della macchina CachyOS, dove fino ad allora la
  suite è rossa.
