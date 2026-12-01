# Handoff — prossima sessione

Aggiornato il 2026-12-01. Questo file dice solo cosa fare nella prossima sessione. Le regole di lavoro sono in
[CLAUDE.md](CLAUDE.md), la memoria del progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #52 (lotto 23, gruppo L, ICH-610: `Direct` con `output: nil` riapre il tty dello
  stdout o spegne `O_NONBLOCK` sul fd 1), merge `3a41bcd`. ICH-610 è Done. La «Chiusura dopo il merge» del lotto 23
  è completa.
- Nessun lotto in corso: nessun worktree di lotto, nessun branch di lotto, nessuna PR aperta.
- Ultima suite: la CI di `master` su `3a41bcd` (run `46580909712`) è verde.
- `.claude/settings.local.json` ha una regola che permette le mutation di Linear con
  `python3 /home/ichelema/.claude/skills/trinity/skills/linear/scripts/linear.py mutation`: il comando deve iniziare
  esattamente così, senza variabili prima.

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–5 di «Come riprendere il lavoro» in [CLAUDE.md](CLAUDE.md).
2. Lotto 24 secondo [memory/piano.md](memory/piano.md): ICH-628 (gruppo R, Bug High: su Ruby 3.1–3.4 il thread di
   init chiude `IO.for_fd(1)` di `save_init_tty` dopo `new`, `util.rb:681`, e interrompe con `IOError` le
   operazioni sul fd 1 degli altri thread), prima di ICH-612 per scelta dell'utente del 2026-12-01. Il passo 0 è
   stato spiegato all'utente il 2026-12-01; se la sessione è nuova, ripetilo in breve, poi proponi:

   ```text
   /trinity:workflow:1_create-worktree master ICH-628 opus
   ```

3. Dopo ICH-628, il lotto 25: ICH-612 (gruppo K, Performance Low: rilascio del GVL nelle scritture lunghe di
   `Direct`; [memory/studio-gvl.md](memory/studio-gvl.md), sezioni 2, 4 e 8). Una gemella `_nogvl` nuova chiede
   l'approvazione della regola 1. Nel passo 0 considera il limite EINTR di `Direct` con un `trap`
   ([memory/bug-notcurses.md](memory/bug-notcurses.md), «Bug noti non aggirati»), che tocca le stesse scritture.

## Decisioni che servono all'utente

- Il posto nell'ordine dei lavori di ICH-603, ICH-614, ICH-619, ICH-620 e dei gruppi P (ICH-621, ICH-624) e Q
  (ICH-622).
- Prima del fix di ICH-612, l'approvazione della regola 1 per la gemella `_nogvl` delle scritture di `Direct`.
- Prima del fix di ICH-619, la scelta del canale di consegna su Ruby 3.x
  ([memory/studio-ractor.md](memory/studio-ractor.md), punto 5).
- Prima del fix di ICH-614, la politica dei render di `EventLoop` (riapre la scelta di ICH-606).
- ICH-603: serve una prova su Ghostty e Kitty con un display.
- ICH-610: il ripiego su macOS non è provato; serve una prova a mano sul Mac.
