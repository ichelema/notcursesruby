# Handoff — prossima sessione

Aggiornato il 2026-11-28. Questo file dice solo cosa fare nella prossima sessione. Le regole di lavoro sono in
[CLAUDE.md](CLAUDE.md), la memoria del progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #48 (lotto 19, gruppo I, ICH-605: `LogView` disegna una volta per render durante
  `App#run`), commit `41a9e16`. Dopo `41a9e16` `master` ha solo commit di documentazione con `[skip ci]`.
- Nessun lotto in corso: nessun worktree, nessuna PR aperta. ICH-605 è Done. Il lotto ha aperto ICH-614 (Low,
  `Performance`, gruppo M di [memory/piano.md](memory/piano.md)).
- Ultima suite: la CI di `master` su `41a9e16` è verde, 10 job su 10 (run `46198009770`).
- Fase «Issue in Backlog»: lotti 1–9c, studi ICH-600, ICH-601 e ICH-602 e lotti 16–19 fatti; 35 issue aperte. Ordine
  scelto dall'utente il 2026-11-28 ([memory/piano.md](memory/piano.md)): ICH-608 (J), ICH-609 e ICH-611 (K), ICH-610
  (L), ICH-612 (K, dopo ICH-610), poi gruppi A, B, C, lotti 10–14, gruppi D, E, F, G, lotto 15. ICH-603 e ICH-614 non
  hanno ancora un posto nell'ordine. ICH-463 resta in Blocked.
- Nel checkout principale resta il branch locale `docs/claude-memory-checkpoints` della PR #46, già mergiata.

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–5 di «Come riprendere il lavoro» in [CLAUDE.md](CLAUDE.md).
2. Lotto successivo: il gruppo J, ICH-608 (`app.background` dello studio ICH-601). Leggi la issue su Linear, la sua
   riga in [memory/piano.md](memory/piano.md) e il punto 4 di [memory/studio-ractor.md](memory/studio-ractor.md):
   prima del fix l'utente sceglie il nome del controllo della cancellazione e il meccanismo di cancellazione.
3. Esegui il passo 0 del workflow per ICH-608, poi proponi il comando:

   ```text
   /trinity:workflow:1_create-worktree master ICH-608 opus
   ```

4. Nel worktree il gate si lancia con `.claude/scripts/gate`, che crea anche il link `notcurses/data`
   ([memory/comandi.md](memory/comandi.md)).

## Decisioni che servono all'utente

- Prima del fix di ICH-608: il nome del metodo con cui il job controlla la cancellazione e il meccanismo di
  cancellazione ([memory/studio-ractor.md](memory/studio-ractor.md), punto 4).
- Prima del fix di ICH-609: l'approvazione della regola 1 per le funzioni gemelle `_nogvl` della Fase 1 e il nome della
  keyword del contesto (proposta: `release_gvl:`) ([memory/studio-gvl.md](memory/studio-gvl.md), sezione 4).
- Il posto di ICH-614 nell'ordine dei lavori e, prima del fix, la politica dei render di `EventLoop` (riapre la scelta
  di ICH-606).
- Gruppo e momento di ICH-603. Prima del fix serve una prova su Ghostty e Kitty con un display: su `ncvt` lo schermo
  perde l'allineamento con lo stdplane che scorre, ma il difetto può essere di `ncvt`.
- Se eliminare il branch locale `docs/claude-memory-checkpoints` (`git branch -d docs/claude-memory-checkpoints`).
