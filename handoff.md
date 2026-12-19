# Handoff — prossima sessione

Aggiornato il 2026-12-19. Questo file dice solo cosa fare nella prossima sessione. Le regole di lavoro sono in
[CLAUDE.md](CLAUDE.md), la memoria del progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #95 (lotto 59, gruppo BO, ICH-775), merge `6b2b4f6`. ICH-775 è a Done, e la chiusura
  del lotto è fatta.
- Nessun lotto in corso: nessun worktree di lotto, nessun branch di lotto, nessuna PR aperta in questo repository.
- Ultima suite: la CI di `master` su `dbfe141` è verde al secondo tentativo (run `50439317703`, tentativo 2; il
  primo è caduto sull'esempio instabile noto `spec/notcurses/subprocess_spec.rb:176`), e la run `Release` del tag
  `v0.2.3` è verde (run `50439318547`).
- Ultima versione rilasciata: `v0.2.3` del 2026-12-19, pubblicata su GitHub e su RubyGems.org dal workflow
  `.github/workflows/release.yml` con il trusted publisher. È la prima gem firmata: `release.yml` usa i secret
  `GEM_SIGNING_KEY` e `GEM_PRIVATE_KEY_PASSPHRASE` e il certificato in `certs/gems.pem`, pubblicato su
  https://ichelema.it/gems.pem; un'installazione con `--trust-policy HighSecurity` in un ambiente temporaneo è
  riuscita. La 0.2.2 resta pubblicata su RubyGems non firmata; la 0.2.1 è stata yankata il 2026-12-19 perché non
  coincideva con il tag GitHub `v0.2.1`.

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
