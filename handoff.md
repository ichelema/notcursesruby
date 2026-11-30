# Handoff — prossima sessione

Aggiornato il 2026-11-30. Questo file dice solo cosa fare nella prossima sessione. Le regole di lavoro sono in
[CLAUDE.md](CLAUDE.md), la memoria del progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #50 (lotto 21, gruppo K, ICH-609: porta esclusiva in `Guard` e rilascio del GVL nella
  scrittura del frame), merge `4951f27`. ICH-609 è Done. La «Chiusura dopo il merge» del lotto 21 è completa.
- Nessun lotto in corso: nessun worktree di lotto, nessun branch di lotto, nessuna PR aperta.
- Ultima suite: la CI di `master` su `4951f27` (run `46347941840`) è verde.
- `.claude/settings.local.json` ha una regola che permette le mutation di Linear con
  `python3 /home/ichelema/.claude/skills/trinity/skills/linear/scripts/linear.py mutation`: il comando deve iniziare
  esattamente così, senza variabili prima.

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–5 di «Come riprendere il lavoro» in [CLAUDE.md](CLAUDE.md).
2. Lotto 22 secondo [memory/piano.md](memory/piano.md): ICH-611 (gruppo K, rilascio del GVL quando una riga fa
   scorrere lo stdplane), poi ICH-610 (L), poi ICH-612. Esegui il passo 0 per ICH-611: la sezione 8 di
   [memory/studio-gvl.md](memory/studio-gvl.md) dice che una gemella `_nogvl` nuova chiede l'approvazione della
   regola 1 e passa da `Guard.exclusive` con il veto dei callback dell'utente. Poi proponi:

   ```text
   /trinity:workflow:1_create-worktree master ICH-611 opus
   ```

## Decisioni che servono all'utente

- Il posto di ICH-620, ICH-619, ICH-614 e ICH-603 nell'ordine dei lavori.
- Prima del fix di ICH-619, la scelta del canale di consegna su Ruby 3.x
  ([memory/studio-ractor.md](memory/studio-ractor.md), punto 5).
- Prima del fix di ICH-614, la politica dei render di `EventLoop` (riapre la scelta di ICH-606).
- ICH-603: serve una prova su Ghostty e Kitty con un display.
