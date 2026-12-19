# Handoff — prossima sessione

Aggiornato il 2026-12-19. Questo file dice solo cosa fare nella prossima sessione. Le regole di lavoro sono in
[CLAUDE.md](CLAUDE.md), la memoria del progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #95 (lotto 59, gruppo BO, ICH-775), merge `6b2b4f6`. ICH-775 è a Done, e la chiusura
  del lotto è fatta.
- Nessun lotto in corso: nessun worktree di lotto, nessun branch di lotto, nessuna PR aperta in questo repository.
- Ultima suite: la CI di `master` su `4ead9b9` è verde (run `50432879411`, 10 job su 10), e la run `Release` del tag
  `v0.2.2` è verde (run `50432879944`).
- Ultima versione rilasciata: `v0.2.2` del 2026-12-19, pubblicata su GitHub e su RubyGems.org dal workflow
  `.github/workflows/release.yml` con il trusted publisher (prima run reale del workflow, riuscita). La scheda
  RubyGems ha summary e description in inglese. La 0.2.1 resta pubblicata su RubyGems (primo push manuale dal
  checkout) e contiene il fix ICH-775 come la 0.2.2, ma non coincide con il tag GitHub `v0.2.1`.

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–5 di «Come riprendere il lavoro» in [CLAUDE.md](CLAUDE.md).
2. Esegui il passo 0 del lotto 60, gruppo BP (ICH-780, più file; riga BP di [memory/piano.md](memory/piano.md)).
   Poi proponi:

   ```text
   /trinity:workflow:1_create-worktree master ICH-780
   ```

3. Dopo il lotto 60, il lotto 61 è il gruppo BA (ICH-737, blocco `context.rb`).

## Decisioni che servono all'utente

- Da fare a mano, quando conviene: l'aggiornamento a notcurses 3.0.18 della macchina CachyOS, dove fino ad allora la
  suite è rossa.
- Fare o non fare `gem yank notcursesruby -v 0.2.1`: la 0.2.1 su RubyGems non coincide con il tag GitHub `v0.2.1`;
  con la 0.2.2 già pubblicata il consiglio è di farlo, perché nessuno installi una versione diversa dal tag.
