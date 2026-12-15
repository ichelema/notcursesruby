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
2. Esegui il passo 0 del lotto 47, gruppo BB (ICH-748, `visual.rb`): `Visual#blit` su un visual da file dopo la
   fine del media fa abortire il processo in libswscale (`ffmpeg.c:595`). Il primo passo è riprodurre e leggere la
   causa nel C; la strada è da scegliere (regola 14) fra un errore prima della chiamata C e il disegno dell'ultimo
   frame valido. Attenzione: una prova che porta un visual alla fine e poi fa un blit abortisce tutto il processo,
   quindi va in un processo figlio. Poi proponi:

   ```text
   /trinity:workflow:1_create-worktree master ICH-748
   ```

## Decisioni che servono all'utente

- ICH-755 (passaggio a notcurses 3.0.18, aperta il 2026-12-15): priorità e posto nell'ordine dei lotti
  ([memory/piano.md](memory/piano.md), «Ordine dei lavori»). Fino alla scelta resta fuori dall'ordine, e il prossimo
  passo è il lotto 47.
