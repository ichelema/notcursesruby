# Handoff — prossima sessione

Aggiornato il 2026-11-30. Questo file dice solo cosa fare nella prossima sessione. Le regole di lavoro sono in
[CLAUDE.md](CLAUDE.md), la memoria del progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #49 (lotto 20, gruppo J, ICH-608: `EventLoop#background` e `Notcurses::UI::Job`, il
  calcolo in un Ractor), commit `4519af5`. Dopo `4519af5` `master` ha solo commit di documentazione con `[skip ci]`.
- Nessun lotto in corso: nessun worktree, nessuna PR aperta. ICH-608 è Done. Il lotto ha aperto ICH-619 (Bug Medium,
  gruppo N di [memory/piano.md](memory/piano.md)): su Ruby 3.3 e 3.4 il thread di consegna di `background` può
  bloccare il processo con molti job concorrenti.
- Ultima suite: la CI di `master` su `4519af5` è verde, 10 job su 10 (run `46327713123`).
- Fase «Issue in Backlog»: lotti 1–9c, studi ICH-600, ICH-601 e ICH-602 e lotti 16–20 fatti; 35 issue aperte. Ordine
  scelto dall'utente il 2026-11-28 ([memory/piano.md](memory/piano.md)): ICH-609 e ICH-611 (K), ICH-610 (L), ICH-612
  (K, dopo ICH-610), poi gruppi A, B, C, lotti 10–14, gruppi D, E, F, G, lotto 15. ICH-603, ICH-614 e ICH-619 non
  hanno ancora un posto nell'ordine. ICH-463 resta in Blocked.
- `.claude/settings.local.json` ha una regola che permette le mutation di Linear con
  `python3 /home/ichelema/.claude/skills/trinity/skills/linear/scripts/linear.py mutation`: il comando deve iniziare
  esattamente così, senza variabili prima.

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–5 di «Come riprendere il lavoro» in [CLAUDE.md](CLAUDE.md).
2. Lotto successivo: il gruppo K, ICH-609 (rilascio del GVL nel render, studio ICH-602). Leggi la issue su Linear, la
   sua riga in [memory/piano.md](memory/piano.md) e la sezione 4 di [memory/studio-gvl.md](memory/studio-gvl.md):
   prima del fix l'utente approva la regola 1 per le funzioni gemelle `_nogvl` della Fase 1 e sceglie il nome della
   keyword del contesto (proposta: `release_gvl:`). Il caso del `fork` è nel commento della issue.
3. Esegui il passo 0 del workflow per ICH-609, poi proponi il comando:

   ```text
   /trinity:workflow:1_create-worktree master ICH-609 opus
   ```

4. Nel worktree il gate si lancia con `.claude/scripts/gate`, che crea anche il link `notcurses/data`
   ([memory/comandi.md](memory/comandi.md)).

## Decisioni che servono all'utente

- Prima del fix di ICH-609: l'approvazione della regola 1 per le funzioni gemelle `_nogvl` della Fase 1 e il nome della
  keyword del contesto (proposta: `release_gvl:`) ([memory/studio-gvl.md](memory/studio-gvl.md), sezione 4).
- Il posto di ICH-619 nell'ordine dei lavori. Prima del fix, la scelta del canale di consegna su Ruby 3.x, che cambia
  D5 dello studio ICH-601 ([memory/studio-ractor.md](memory/studio-ractor.md), punto 5).
- Il posto di ICH-614 nell'ordine dei lavori e, prima del fix, la politica dei render di `EventLoop` (riapre la scelta
  di ICH-606).
- Gruppo e momento di ICH-603. Prima del fix serve una prova su Ghostty e Kitty con un display: su `ncvt` lo schermo
  perde l'allineamento con lo stdplane che scorre, ma il difetto può essere di `ncvt`.
- Se provare sullo schermo, su `master`, il messaggio nuovo di `EventLoop#background` da un altro thread durante `run`
  («usa post { background(...) }»): la PR #49 è stata mergiata prima del secondo verify, e il consiglio lo prova solo
  una spec.
