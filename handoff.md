# Handoff — prossima sessione

Aggiornato il 2026-12-01. Questo file dice solo cosa fare nella prossima sessione. Le regole di lavoro sono in
[CLAUDE.md](CLAUDE.md), la memoria del progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #51 (lotto 22, gruppo K, ICH-611: rilascio del GVL quando una riga fa scorrere lo
  stdplane), merge `ad3432f`. ICH-611 è Done. La «Chiusura dopo il merge» del lotto 22 è completa.
- Nessun lotto in corso: nessun worktree di lotto, nessun branch di lotto, nessuna PR aperta.
- Ultima suite: la CI di `master` su `ad3432f` (run `46549707013`) è verde.
- `.claude/settings.local.json` ha una regola che permette le mutation di Linear con
  `python3 /home/ichelema/.claude/skills/trinity/skills/linear/scripts/linear.py mutation`: il comando deve iniziare
  esattamente così, senza variabili prima.

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–5 di «Come riprendere il lavoro» in [CLAUDE.md](CLAUDE.md).
2. Lotto 23 secondo [memory/piano.md](memory/piano.md): ICH-610 (gruppo L, Bug Medium: `Direct` con stdout che
   condivide il file aperto di stdin perde i dati su un terminale lento; fatto 8 di
   [memory/studio-gvl.md](memory/studio-gvl.md)), poi ICH-612. Esegui il passo 0 per ICH-610, poi proponi:

   ```text
   /trinity:workflow:1_create-worktree master ICH-610 opus
   ```

## Decisioni che servono all'utente

- Il posto nell'ordine dei lavori di ICH-603, ICH-614, ICH-619, ICH-620 e dei gruppi P (ICH-621, ICH-624) e Q
  (ICH-622).
- Prima del fix di ICH-619, la scelta del canale di consegna su Ruby 3.x
  ([memory/studio-ractor.md](memory/studio-ractor.md), punto 5).
- Prima del fix di ICH-614, la politica dei render di `EventLoop` (riapre la scelta di ICH-606).
- ICH-603: serve una prova su Ghostty e Kitty con un display.
