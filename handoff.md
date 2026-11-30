# Handoff — prossima sessione

Aggiornato il 2026-11-30. Questo file dice solo cosa fare nella prossima sessione. Le regole di lavoro sono in
[CLAUDE.md](CLAUDE.md), la memoria del progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #50 (lotto 21, gruppo K, ICH-609: porta esclusiva in `Guard` e rilascio del GVL nella
  scrittura del frame, keyword `release_gvl:`), merge `4951f27`. ICH-609 è Done.
- Il worktree `improvments+ICH-609-opus` e il branch sono rimossi. Nessuna PR aperta.
- Ultima suite: la CI di `master` su `4951f27` (run `46347941840`) era in corso alla fine della sessione, non
  verificata. L'ultima CI della PR, su `2516f88`, era verde su tutta la matrice.
- La «Chiusura dopo il merge» del lotto 21 è **a metà**: sono fatti solo la rimozione del worktree e questo file.
- Nato nel lotto 21: ICH-620 (Bug Low, Backlog), il gestore `trap` che aspetta un altro thread durante la scrittura
  senza GVL si blocca su ogni versione di Ruby. È documentato nello YARD di `release_gvl:` e nel `CHANGELOG`.
- `.claude/settings.local.json` ha una regola che permette le mutation di Linear con
  `python3 /home/ichelema/.claude/skills/trinity/skills/linear/scripts/linear.py mutation`: il comando deve iniziare
  esattamente così, senza variabili prima.

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–5 di «Come riprendere il lavoro» in [CLAUDE.md](CLAUDE.md).
2. Finisci la «Chiusura dopo il merge» del lotto 21 (sezione di [CLAUDE.md](CLAUDE.md)), senza avviare run della CI
  (scelta dell'utente del 2026-11-30: i commit hanno `[skip ci]`, la CI si legge soltanto):
   1. Controlli finali: la run `46347941840` di `master` deve essere verde (`gh run view 46347941840`). Il diff della
      Fase 1 contiene le 4 funzioni gemelle `_nogvl`, approvate dall'utente (regola 1).
   2. `memory/bug-notcurses.md`: nessun bug nuovo di notcurses nel lotto.
   3. Commento su ICH-609 con le decisioni dell'utente del 2026-11-30:
      - le 4 gemelle, compresa `ncplane_scrollup_child_nogvl`;
      - la keyword `release_gvl:`;
      - l'azzeramento della porta nell'hook `_fork`;
      - la regola 3 con il testo dello studio più la condizione del veto;
      - le due eccezioni al criterio (il conteggio di `coverage_spec`, gli hook di `close_guard_spec`);
      - il finding 1 corretto con «B' più veto» dopo il parere di `trinity:deep-reasoner`;
      - il finding 2 corretto con `module_eval`;
      - il limite del `trap` documentato, più ICH-620.
   4. Commento sulla PR #50 con l'esito di review e verify:
      - review soft: APPROVABILE CON RISERVE, 2 finding (MEDIUM e LOW) corretti in `511a7aa` e `b8d0fad`;
      - verify: `FAIL` sulla frase del `trap` e Ruby 4.0, corretto in `2516f88`, poi `PASS`;
      - la review mirata sui fix non è stata fatta.
   5. `memory/studio-gvl.md`:
      - D4 cambia: `ncpile_render` gira fuori dalla porta; `refresh` e lo scroll dello stdplane tengono il GVL dopo il
        primo callback di resize dell'utente;
      - il prototipo `gate.rb` ora contiene solo i contatori;
      - il caso del `fork` è risolto.
   6. `memory/piano.md`: ICH-609 fatta nel lotto 21; ICH-620 in «Gruppi», con il posto nell'ordine da far scegliere
      all'utente. `memory/fase-backlog.md`, «Avanzamento»: lotto 21 e il conteggio delle issue aperte.
   7. Committa con `docs(memory): lotto 21 (ICH-609, release_gvl) and ICH-620 [skip ci]`, poi il retain in Hindsight
      (cause radice: callback e `trap` a porta chiusa; scelte scartate: porta aperta nei callback, solo
      documentazione, attesa con scadenza) e la riscrittura di questo file.
3. Lotto successivo secondo [memory/piano.md](memory/piano.md): ICH-611 (gruppo K), poi ICH-610 (L), poi ICH-612.
   Esegui il passo 0 per ICH-611, poi proponi:

   ```text
   /trinity:workflow:1_create-worktree master ICH-611 opus
   ```

## Decisioni che servono all'utente

- Il posto di ICH-620, ICH-619, ICH-614 e ICH-603 nell'ordine dei lavori.
- Prima del fix di ICH-619, la scelta del canale di consegna su Ruby 3.x
  ([memory/studio-ractor.md](memory/studio-ractor.md), punto 5).
- Prima del fix di ICH-614, la politica dei render di `EventLoop` (riapre la scelta di ICH-606).
- ICH-603: serve una prova su Ghostty e Kitty con un display.
