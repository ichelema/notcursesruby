# Handoff — prossima sessione

Aggiornato il 2026-12-24. Questo file dice solo cosa fare nella prossima sessione. Le regole di lavoro sono in
[CLAUDE.md](CLAUDE.md), la memoria del progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #113 (lotto 73, gruppo CG, ICH-833), merge `5eee982`. Il lotto è chiuso, con il retain
  fatto e la issue a Done.
- Nessun lotto in corso: nessuna PR aperta, nessun worktree, nessun branch oltre a `master`.
- Ultima suite: la CI dell'ultimo commit della PR #113 (`b6b617b`) è verde (run `51480259673`), e il merge ha lo stesso
  albero.
- Il submodule `notcurses` non c'è più. La cartella `notcurses/` del checkout principale è un clone che git ignora: non
  cancellarla. Nei worktree non serve nessun link
  ([memory/conoscenza/ambiente.md](memory/conoscenza/ambiente.md)).
- Ultima versione rilasciata: `v0.2.3` del 2026-12-19. `[Unreleased]` di `CHANGELOG.md` ha voci non rilasciate: in
  `Added` gli esempi `video`, `the_big_swallow`, `inside_the_terminal` e `monitor`, il sito della documentazione e
  l'opzione `reassemble_replies:` (ICH-820); in `Changed` una cartella per ogni esempio, le copie congelate di `Cell`
  (ICH-794), l'aspetto di `UI::Button` e il repository senza submodule (ICH-833); in `Fixed` ICH-780, ICH-789, ICH-737,
  ICH-745, ICH-669, ICH-639, ICH-683, ICH-794, ICH-734, ICH-759, ICH-760, ICH-792, ICH-816, ICH-820 e una parte di
  ICH-622; in `Known limitations` i limiti di un bitmap spostato (ICH-760), del controllo dei margini (ICH-816) e delle
  sequenze spezzate (ICH-820).

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–5 di «Come riprendere il lavoro» in [CLAUDE.md](CLAUDE.md).
2. Esegui il passo 0 del lotto 74, gruppo BT (ICH-793, Bug Low; riga BT di
   [memory/workflow/piano.md](memory/workflow/piano.md)): `Plane#straighten_rows!` dà un falso `PlaneError` quando il
   callback di un figlio riporta il piano alla misura di prima e glibc ridà l'indirizzo vecchio del framebuffer. Leggi il
   percorso C di `ncplane_resize_internal` (regola 20): serve un segno del fallimento che non dipenda dall'indirizzo.
   Poi proponi:

   ```text
   /trinity:workflow:1_create-worktree master ICH-793
   ```

3. Dopo il lotto 74, il lotto 75 è il gruppo BV (ICH-795).

## Decisioni che servono all'utente

- ICH-622: il lotto 71 ha tolto il render in più per una riga allineata, e quello che resta per un `puttext` di più righe
  serve (commento sulla issue). Da scegliere: chiuderla, oppure tenerla per quello che resta.
- ICH-832: quando fare la prova nel fork di notcurses e il commento sulla PR #2930 a monte (serve la conferma, regola 13).
- Da fare a mano, quando conviene:
  - sulla macchina CachyOS: `git pull`, poi `git config --remove-section submodule.notcurses`. Non usare
    `git submodule deinit`, che svuota `notcurses/`. Lì la suite è rossa fino all'aggiornamento a notcurses 3.0.18;
  - una prova di ICH-603 su Ghostty con un display (su Kitty il difetto c'è);
  - la rimozione di Ruby 3.2.11 e 3.3.14, installate per errore da un reviewer (724 MB):
    `mise uninstall ruby@3.2.11 ruby@3.3.14`.
- Fino al 25 dicembre alle 14:00 Fable ha raggiunto il limite di utilizzo: per una review prima di quell'ora usa
  `model=gpt-sol-high verify=deepseek`.
- Quando conviene: un rilascio con le voci di `[Unreleased]` (`/trinity:github-pr-release`).
