# Handoff — prossima sessione

Aggiornato il 2026-12-23. Questo file dice solo cosa fare nella prossima sessione. Le regole di lavoro sono in
[CLAUDE.md](CLAUDE.md), la memoria del progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #110 (`examples/inside_the_terminal`, fuori dai lotti), merge `c5786aa`. Subito prima
  sono entrate la PR #109 (lotto 71, gruppo CA, ICH-816, merge `d08819a`) e la PR #108 (una cartella per ogni esempio,
  merge `673ce93`).
- Il lotto 71 è unito ma non chiuso: ICH-816 è a Done, il gruppo CA è ancora in
  [memory/workflow/piano.md](memory/workflow/piano.md), e restano il worktree `bug+ICH-816` e il branch `bug/ICH-816`.
- Nessuna PR aperta. Su GitHub c'è solo il branch `master`.
- Ultima suite: la CI di `master` sul merge `c5786aa` è verde (run `51241217070`).
- Ultima versione rilasciata: `v0.2.3` del 2026-12-19. `[Unreleased]` di `CHANGELOG.md` ha voci non rilasciate: in
  `Added` gli esempi `video`, `the_big_swallow` e `inside_the_terminal`; in `Changed` una cartella per ogni esempio, le
  copie congelate di `Cell` (ICH-794) e l'aspetto di `UI::Button`; in `Fixed` ICH-780, ICH-789, ICH-737, ICH-745,
  ICH-669, ICH-639, ICH-683, ICH-794, ICH-734, ICH-759, ICH-760, ICH-792 e ICH-816; in `Known limitations` i limiti di
  un bitmap spostato (ICH-760) e del controllo dei margini (ICH-816).

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–5 di «Come riprendere il lavoro» in [CLAUDE.md](CLAUDE.md).
2. Chiudi il lotto 71. Proponi all'utente:

   ```text
   /trinity:workflow:5_remove-worktree bug+ICH-816
   ```

3. Poi esegui il passo 0 del lotto 72, gruppo BT (ICH-793; riga BT di
   [memory/workflow/piano.md](memory/workflow/piano.md)), e proponi:

   ```text
   /trinity:workflow:1_create-worktree master ICH-793
   ```

## Decisioni che servono all'utente

- Il posto nel piano di due bug aperti fuori dai lotti, da scegliere nella chiusura del lotto 71 (passo 4): ICH-819
  (dentro Zellij la conferma di un'immagine kitty arriva dopo `Context#close` e finisce nella shell) e ICH-820
  (all'apertura di `Context` una risposta spezzata del terminale arriva come tasto Esc).
- Da fare a mano, quando conviene: l'aggiornamento a notcurses 3.0.18 della macchina CachyOS, dove fino ad allora la
  suite è rossa.
- Quando conviene: un rilascio con le voci di `[Unreleased]` (`/trinity:github-pr-release`).
