# Handoff — prossima sessione

Aggiornato il 2026-11-28. Questo file dice solo cosa fare nella prossima sessione. Le regole di lavoro sono in
[CLAUDE.md](CLAUDE.md), la memoria del progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #47 (studio ICH-602, rilascio del GVL nelle scritture sul terminale), commit `0d8754a`.
  Prima: PR #46 (memoria nel piano e regole di `CLAUDE.md`), commit `386b237`. Dopo `0d8754a` `master` ha solo commit
  di documentazione con `[skip ci]`.
- Nessun lotto in corso: nessun worktree, nessuna PR aperta. ICH-602 è Done. Le sue issue sono in Backlog: ICH-609,
  ICH-611 e ICH-612 nel gruppo K, ICH-610 nel gruppo L di [memory/piano.md](memory/piano.md).
- Ultima suite: la CI di `master` su `0d8754a` è verde, 10 job su 10 (run `46187068070`).
- Fase «Issue in Backlog»: lotti 1–9c, studi ICH-600, ICH-601 e ICH-602 e lotti 16–18 fatti; 35 issue aperte. Ordine
  scelto dall'utente il 2026-11-28 ([memory/piano.md](memory/piano.md)): ICH-605 (gruppo I), ICH-608 (J), ICH-609 e
  ICH-611 (K), ICH-610 (L), ICH-612 (K, dopo ICH-610), poi gruppi A, B, C, lotti 10–14, gruppi D, E, F, G, lotto 15.
  ICH-603 non ha ancora un posto nell'ordine. ICH-463 resta in Blocked.
- Nel checkout principale resta il branch locale `docs/claude-memory-checkpoints` della PR #46, già mergiata.

## Prossimo passo

1. Esegui i passi 1–5 di «Come riprendere il lavoro» in [CLAUDE.md](CLAUDE.md).
2. Lotto successivo: il gruppo I, ICH-605 (`LogView#append` costa circa 450 ms di CPU per MB su uno schermo 60x200). Leggi la issue su Linear e la sua riga in «Note delle issue senza lotto» di
   [memory/fase-backlog.md](memory/fase-backlog.md): prima del fix l'utente sceglie l'obiettivo. Il prefisso del
   branch è `improvments` (riga del gruppo I in [memory/piano.md](memory/piano.md)).
3. Esegui il passo 0 del workflow per ICH-605, poi proponi il comando:

   ```text
   /trinity:workflow:1_create-worktree master ICH-605 opus
   ```

4. Nel worktree il gate si lancia con `.claude/scripts/gate`, che crea anche il link `notcurses/data`
   ([memory/comandi.md](memory/comandi.md)).

## Decisioni che servono all'utente

- Prima del fix di ICH-608: il nome del metodo con cui il job controlla la cancellazione e il meccanismo di
  cancellazione ([memory/studio-ractor.md](memory/studio-ractor.md), punto 4).
- Prima del fix di ICH-609: l'approvazione della regola 1 per le funzioni gemelle `_nogvl` della Fase 1 e il nome della
  keyword del contesto (proposta: `release_gvl:`) ([memory/studio-gvl.md](memory/studio-gvl.md), sezione 4).
- Gruppo e momento di ICH-603. Prima del fix serve una prova su Ghostty e Kitty con un display: su `ncvt` lo schermo
  perde l'allineamento con lo stdplane che scorre, ma il difetto può essere di `ncvt`.
- Se eliminare il branch locale `docs/claude-memory-checkpoints` (`git branch -d docs/claude-memory-checkpoints`).
