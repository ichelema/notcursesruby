# Handoff — prossima sessione

Aggiornato il 2026-12-24. Questo file dice solo cosa fare nella prossima sessione. Le regole di lavoro sono in
[CLAUDE.md](CLAUDE.md), la memoria del progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #112 (`examples/monitor`, fuori dai lotti), merge `54f0774`. L'ultimo lotto unito è il 72
  (gruppo CC, ICH-820, PR #111, merge `06d5148`): è chiuso, con il retain fatto e la issue a Done.
- Nessun lotto in corso: nessuna PR aperta, nessun worktree, nessun branch oltre a `master`.
- Ultima suite: la CI di `master` sul merge `06d5148` è verde (run `51443731340`). La PR #112 è entrata con
  `[skip ci]`: su `master` RuboCop e `spec/gemspec_spec.rb` sono verdi in locale, e la suite completa la prova la CI del
  prossimo lotto.
- Issue entrate nel piano con la chiusura del lotto 72: ICH-833 (Improvement Low, prossimo lotto) e ICH-832 (Bug Low,
  fuori dall'ordine). ICH-821 resta al suo posto con una portata più piccola (commento sulla issue).
- Ultima versione rilasciata: `v0.2.3` del 2026-12-19. `[Unreleased]` di `CHANGELOG.md` ha voci non rilasciate: in
  `Added` gli esempi `video`, `the_big_swallow`, `inside_the_terminal` e `monitor`, il sito della documentazione e
  l'opzione `reassemble_replies:` (ICH-820); in `Changed` una cartella per ogni esempio, le copie congelate di `Cell`
  (ICH-794) e l'aspetto di `UI::Button`; in `Fixed` ICH-780, ICH-789, ICH-737, ICH-745, ICH-669, ICH-639, ICH-683,
  ICH-794, ICH-734, ICH-759, ICH-760, ICH-792, ICH-816, ICH-820 e una parte di ICH-622; in `Known limitations` i limiti
  di un bitmap spostato (ICH-760), del controllo dei margini (ICH-816) e delle sequenze spezzate (ICH-820).

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–5 di «Come riprendere il lavoro» in [CLAUDE.md](CLAUDE.md).
2. Esegui il passo 0 del lotto 73, gruppo CG (ICH-833, Improvement Low; riga CG di
   [memory/workflow/piano.md](memory/workflow/piano.md)): togliere il submodule `notcurses`, con le immagini in `data/` e
   i sorgenti C in un clone locale ignorato da git. Leggi la descrizione della issue: contiene l'elenco dei file da
   cambiare. Due scelte sono aperte (regola 14): dove sta il clone, e le immagini di cui va controllata la licenza. Il
   clone locale `notcurses/` non si cancella: contiene il commit `b26048eeb`, che le citazioni vecchie usano. Poi proponi:

   ```text
   /trinity:workflow:1_create-worktree master ICH-833
   ```

3. Dopo il lotto 73, il lotto 74 è il gruppo BT (ICH-793).

## Decisioni che servono all'utente

- ICH-622: il lotto 71 ha tolto il render in più per una riga allineata, e quello che resta per un `puttext` di più righe
  serve (commento sulla issue). Da scegliere: chiuderla, oppure tenerla per quello che resta.
- ICH-832: quando fare la prova nel fork di notcurses e il commento sulla PR #2930 a monte (serve la conferma, regola 13).
- Da fare a mano, quando conviene:
  - una prova di ICH-603 su Ghostty con un display (su Kitty il difetto c'è);
  - la rimozione di Ruby 3.2.11 e 3.3.14, installate per errore da un reviewer (724 MB):
    `mise uninstall ruby@3.2.11 ruby@3.3.14`;
  - l'aggiornamento a notcurses 3.0.18 della macchina CachyOS, dove fino ad allora la suite è rossa.
- Quando conviene: un rilascio con le voci di `[Unreleased]` (`/trinity:github-pr-release`).
