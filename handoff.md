# Handoff — prossima sessione

Aggiornato il 2026-12-05. Questo file dice solo cosa fare nella prossima sessione. Le regole di lavoro sono in
[CLAUDE.md](CLAUDE.md), la memoria del progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #61 (lotto 13, ICH-231), merge `6f29fc3`. La issue è a Done. Il lotto ha aperto
  ICH-651 (Bug Low), in Backlog: gruppo AD di [memory/piano.md](memory/piano.md).
- Il lotto 13 originale è diviso per scelta dell'utente del 2026-12-05: lotto 13 (ICH-231, fatto) e lotto 13b
  (ICH-457), da fare in una sessione nuova.
- Chiusura del lotto 13 fatta: memoria (`c80016d`), metriche (`d41c80d`), commenti su Linear (due commenti con le
  decisioni su ICH-231) e sulla PR, retain in Hindsight (operazione `42ea3c29-aac2-4dad-ba40-47650727268f`).
- Nessun lotto in corso: nessun worktree di lotto, nessun branch di lotto, nessuna PR aperta in questo repository.
- Ultima suite: la CI di `master` sul merge `6f29fc3` (run `47562617605`) è verde su tutti i 10 job. I commit dopo il
  merge sono solo documentazione e metriche, con `[skip ci]`.
- La PR #61 è entrata dopo 2 giri di review (5 e 3 finding, tutti corretti) senza `2_work-verify`: il diff non cambia
  lo schermo, e i consigli dello YARD sul `trap` sono provati da spec in un processo figlio.
- ICH-542 è in Blocked: aspetta una versione di notcurses con il fix di `ncplane_qrcode`. Il fix è nella PR a monte
  [#2958](https://github.com/dankamongmen/notcurses/pull/2958) di `dankamongmen/notcurses` (ICH-634, Done), dal fork
  `/mnt/data/Sviluppo/Progetti/Fork/20261118_notcurses` (branch `fix/qrcode-cursor-overflow`, commit `5de55293e`).
  Al 2026-12-05 la PR era aperta, senza commenti né review, con i 3 controlli della CI verdi.
- `.claude/settings.local.json` ha una regola che permette le mutation di Linear con
  `python3 /home/ichelema/.claude/skills/trinity/skills/linear/scripts/linear.py mutation`: il comando deve iniziare
  esattamente così, senza variabili prima.
- Le build di notcurses con libqrcodegen (con e senza il fix), `doctest` e il programma di prova `qrprobe.c` stavano
  nello scratchpad di una sessione del 2026-12-02: se mancano, ricostruiscile con le ricette di
  [memory/ambiente.md](memory/ambiente.md). Il sorgente di `qrprobe.c` è nel corpo della PR #2958.

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–5 di «Come riprendere il lavoro» in [CLAUDE.md](CLAUDE.md).
2. Controlla la PR a monte #2958, senza cambiarla:

   ```sh
   gh pr view 2958 -R dankamongmen/notcurses --json state,mergedAt,comments,reviews
   gh pr checks 2958 -R dankamongmen/notcurses
   ```

   Riporta all'utente lo stato in una riga. Se la CI è rossa, o il maintainer ha chiesto modifiche, fermati e fai
   all'utente la seconda domanda di «Decisioni che servono all'utente». Se la PR è nel ramo principale, aggiorna la
   nota «ICH-542 in Blocked» di [memory/fase-backlog.md](memory/fase-backlog.md) e la riga di
   [memory/bug-notcurses.md](memory/bug-notcurses.md), tabella «Piani».
3. Lotto 13b di [memory/piano.md](memory/piano.md): ICH-457 (cattura del puntatore durante il trascinamento del
   mouse), funzionalità nuova con i criteri di accettazione già scritti. Esegui il passo 0. Le scelte aperte già
   viste il 2026-12-05:
   - l'API del movimento: un metodo separato del componente (per esempio `offer_drag(input)`, default false, che
     lascia invariati `Button`, `ListView` e `TextInput`) oppure un predicato sull'evento dentro `offer_input` (ogni
     componente deve ignorare il movimento, altrimenti `Button` scatta di nuovo);
   - la cattura che si interrompe: il componente si chiude o si nasconde, o si apre un `Dialog` durante il drag;
   - un rilascio perso: oggi costa un clic, con la cattura il clic dopo va come movimento al componente di prima.

   Oggi il rilascio va al componente sotto il puntatore (`App#offer`), e sulla console Linux (gpm) il drag non si
   riconosce. La issue cita `memory/fase3-design.md:323`, ma la riga del drag è nella sezione dei widget proposti
   (cerca «drag del mouse»). Dopo il passo 0 proponi:

   ```text
   /trinity:workflow:1_create-worktree master ICH-457
   ```

4. Dopo il lotto 13b l'ordine di [memory/piano.md](memory/piano.md) prosegue con il lotto 14 (ICH-483, layer FFI:
   serve l'approvazione dell'utente prima del fix, regola 1).

## Decisioni che servono all'utente

- Lotto 13b: l'API con cui un componente riconosce il movimento del drag, e cosa succede alla cattura interrotta
  (regola 14, dopo il worktree).
- PR a monte #2958: se la CI a monte fallisce o il maintainer chiede modifiche, il lavoro riapre nel fork. ICH-634 è
  Done: l'utente sceglie se riaprirla, creare una issue nuova o lavorare senza issue. Restano non corretti, per
  scelta dell'utente, 3 finding LOW e 5 NIT della review (commento di chiusura di ICH-634 su Linear).
- ICH-647 (lotto 12): confermare la strada prima del fix. Rinviare a fine scrittura i callback di resize
  dell'utente cambia un comportamento approvato; nel lotto 28 l'utente ha scartato la soppressione dei callback. La
  proposta viene da un parere fatto con la sola lettura: non c'è un prototipo.
- Prima del fix di ICH-640, la strada (regola 14): per esempio rifiutare prima della chiamata C le sezioni che
  `write_header` non riesce a scrivere, oppure ammettere una sola sezione dopo `:right`.
- Prima del fix di ICH-643, la strada: cambiare la frase dello YARD di `Menu#offer_input`, oppure ridisegnare anche
  al clic sulla voce già selezionata.
- ICH-638: confermare la scrittura del campo privato `x` del cursore dopo i due resize di `straighten_rows!` (il
  codice su `master` la fa), oppure cercare una strada senza quella scrittura.
- Il posto nell'ordine dei lavori di ICH-651 (lotto 13: i job cancellati all'uscita di `run` lasciano in coda un
  blocco che tiene il risultato), di ICH-647 (lotto 12), di ICH-646 (lotto 11: `App#close` salta la radice se la
  chiusura di un dialogo solleva), di ICH-640, ICH-642 e ICH-643 (lotto 10), di ICH-637, ICH-638 e ICH-639 (lotto
  28), di ICH-635 e ICH-636 (Bug Low del lotto 27: frame `:pixel` alto dalla riga 1 con il cursore sulla riga 2;
  blit `:pixel` con `y: :top` che sposta il piano), di ICH-630 (Bug Medium del lotto 24: `mute_stdout!`/
  `unmute_stdout!` interrompono con `IOError` le scritture degli altri thread durante `Direct#close`), di ICH-603,
  ICH-614, ICH-619, ICH-620 e dei gruppi P (ICH-621, ICH-624) e Q (ICH-622).
- Prima del fix di ICH-637, la strada: per esempio rifiutare con un errore chiaro il resize dello stesso piano fatto
  da un callback durante la rotazione (regola 14).
- La regola 3 di [memory/regole.md](memory/regole.md) non nomina le scritture lunghe di `Direct` né
  `Direct.new(release_gvl: false)` (lotto 25): resta vera, ma l'utente può volere una frase in più.
- Prima del fix di ICH-619, la scelta del canale di consegna su Ruby 3.x
  ([memory/studio-ractor.md](memory/studio-ractor.md), punto 5).
- Prima del fix di ICH-614, la politica dei render di `EventLoop` (riapre la scelta di ICH-606).
- ICH-603: serve una prova su Ghostty e Kitty con un display.
- ICH-610: il ripiego su macOS non è provato; serve una prova a mano sul Mac.
