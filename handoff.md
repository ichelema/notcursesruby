# Handoff — prossima sessione

Aggiornato il 2026-12-23. Questo file dice solo cosa fare nella prossima sessione. Le regole di lavoro sono in
[CLAUDE.md](CLAUDE.md), la memoria del progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #110 (`examples/inside_the_terminal`, fuori dai lotti), merge `c5786aa`. L'ultimo lotto
  unito è il 71 (gruppo CA, ICH-816, PR #109, merge `d08819a`): è chiuso e la issue è a Done.
- Nessun lotto in corso: nessuna PR aperta, nessun worktree, nessun branch oltre a `master`.
- Ultima suite: la CI di `master` sul merge `c5786aa` è verde (run `51241217070`). I commit dopo il merge sono solo
  `[skip ci]`.
- Issue entrate nel piano con la chiusura del lotto 71: ICH-820 (Bug Medium, prossimo lotto), ICH-821 e ICH-823 in fondo
  al blocco di `plane.rb` e `context.rb`, ICH-819 in fondo al blocco di `direct.rb`.
- Ultima versione rilasciata: `v0.2.3` del 2026-12-19. `[Unreleased]` di `CHANGELOG.md` ha voci non rilasciate: in
  `Added` gli esempi `video`, `the_big_swallow` e `inside_the_terminal`; in `Changed` una cartella per ogni esempio, le
  copie congelate di `Cell` (ICH-794) e l'aspetto di `UI::Button`; in `Fixed` ICH-780, ICH-789, ICH-737, ICH-745,
  ICH-669, ICH-639, ICH-683, ICH-794, ICH-734, ICH-759, ICH-760, ICH-792, ICH-816 e una parte di ICH-622; in
  `Known limitations` i limiti di un bitmap spostato (ICH-760) e del controllo dei margini (ICH-816).

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–5 di «Come riprendere il lavoro» in [CLAUDE.md](CLAUDE.md).
2. Controlla il retain del lotto 71 con `mcp__hindsight__list_operations`: il 2026-12-23 l'estrazione falliva perché il
   server non aveva crediti OpenAI (`credit_balance_exhausted`; operazione `4e73da6e`). Se non è `completed` e i crediti
   ci sono di nuovo, rifai il retain con il testo di `~/.claude/tmp/retain-notcursesruby/lotto-71.md`. Senza crediti
   prosegui: gli stessi fatti sono in `memory/`.
3. Esegui il passo 0 del lotto 72, gruppo CC (ICH-820, Bug Medium; riga CC di
   [memory/workflow/piano.md](memory/workflow/piano.md)): all'apertura di `Context` una risposta del terminale spezzata
   fra due letture arriva come tasti, oppure fa fallire l'`assert` di `in.c:2229` e ferma il processo
   ([bug-notcurses.md](memory/conoscenza/bug-notcurses.md), «Input, eventi e segnali»). Leggi i commenti della issue: le
   frequenze misurate sono lì. Il comportamento è da scegliere (regola 14). Poi proponi:

   ```text
   /trinity:workflow:1_create-worktree master ICH-820
   ```

4. Dopo il lotto 72, il lotto 73 è il gruppo BT (ICH-793).

## Decisioni che servono all'utente

- ICH-622: il lotto 71 ha tolto il render in più per una riga allineata, e quello che resta per un `puttext` di più righe
  serve (commento sulla issue). Da scegliere: chiuderla, oppure tenerla per quello che resta.
- Da fare a mano, quando conviene:
  - i crediti OpenAI del server Hindsight, senza i quali nessun retain riesce;
  - una prova di ICH-603 su Ghostty con un display (su Kitty il difetto c'è);
  - la rimozione di Ruby 3.2.11 e 3.3.14, installate per errore da un reviewer (724 MB):
    `mise uninstall ruby@3.2.11 ruby@3.3.14`;
  - l'aggiornamento a notcurses 3.0.18 della macchina CachyOS, dove fino ad allora la suite è rossa.
- Quando conviene: un rilascio con le voci di `[Unreleased]` (`/trinity:github-pr-release`).
