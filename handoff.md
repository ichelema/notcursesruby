# Handoff — prossima sessione

Aggiornato il 2026-12-02. Questo file dice solo cosa fare nella prossima sessione. Le regole di lavoro sono in
[CLAUDE.md](CLAUDE.md), la memoria del progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #54 (lotto 25, gruppo K, ICH-612: `Direct#putstr` e `Direct#print_aligned` con un
  testo oltre `Direct::LONG_WRITE` byte rilasciano il GVL mentre aspettano il terminale), merge `d2dc550`.
  ICH-612 è Done e il gruppo K è chiuso. La «Chiusura dopo il merge» del lotto 25 è completa.
- Nessun lotto in corso: nessun worktree di lotto, nessun branch di lotto, nessuna PR aperta.
- Ultima suite: la CI di `master` su `d2dc550` (run `46805512515`) è verde.
- `.claude/settings.local.json` ha una regola che permette le mutation di Linear con
  `python3 /home/ichelema/.claude/skills/trinity/skills/linear/scripts/linear.py mutation`: il comando deve iniziare
  esattamente così, senza variabili prima.

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–5 di «Come riprendere il lavoro» in [CLAUDE.md](CLAUDE.md).
2. Lotto 26 secondo [memory/piano.md](memory/piano.md): gruppo A, ICH-542 (Bug High, da sola: `Plane#qrcode` con il
   cursore fuori da (0, 0) scrive oltre il buffer dei pixel, `fill.c:612-616`). Le note sono in
   [memory/fase-backlog.md](memory/fase-backlog.md) e in [memory/bug-notcurses.md](memory/bug-notcurses.md); il
   difetto si prova solo con una build di notcurses con libqrcodegen ([memory/ambiente.md](memory/ambiente.md)).
   Dal lotto 26 il suffisso del modello è `fable`. Esegui il passo 0, poi proponi:

   ```text
   /trinity:workflow:1_create-worktree master ICH-542 fable
   ```

## Decisioni che servono all'utente

- Il posto nell'ordine dei lavori di ICH-630 (Bug Medium del lotto 24: `mute_stdout!`/`unmute_stdout!` interrompono
  con `IOError` le scritture degli altri thread durante `Direct#close`), ICH-603, ICH-614, ICH-619, ICH-620 e dei
  gruppi P (ICH-621, ICH-624) e Q (ICH-622).
- La regola 3 di [memory/regole.md](memory/regole.md) non nomina le scritture lunghe di `Direct` né
  `Direct.new(release_gvl: false)` (lotto 25): resta vera, ma l'utente può volere una frase in più.
- Prima del fix di ICH-619, la scelta del canale di consegna su Ruby 3.x
  ([memory/studio-ractor.md](memory/studio-ractor.md), punto 5).
- Prima del fix di ICH-614, la politica dei render di `EventLoop` (riapre la scelta di ICH-606).
- ICH-603: serve una prova su Ghostty e Kitty con un display.
- ICH-610: il ripiego su macOS non è provato; serve una prova a mano sul Mac.
