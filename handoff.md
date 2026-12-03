# Handoff — prossima sessione

Aggiornato il 2026-12-03. Questo file dice solo cosa fare nella prossima sessione. Le regole di lavoro sono in
[CLAUDE.md](CLAUDE.md), la memoria del progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #58 (lotto 10, ICH-220, ICH-221 e ICH-219), merge `8173c7a`. Le tre issue sono a
  Done. Il lotto ha aperto ICH-640 (Bug Medium), in Backlog: gruppo Z di [memory/piano.md](memory/piano.md).
- Chiusura del lotto 10 fatta: memoria (`2867304`), metriche (`8991b88`), commenti su Linear e sulla PR, retain in
  Hindsight (operazione `b6f61c36-2cc3-4684-bf91-bed173e83270`).
- Nessun lotto in corso: nessun worktree di lotto, nessun branch di lotto, nessuna PR aperta in questo repository.
- Ultima suite: la CI dell'ultimo commit della PR #58 (`765610e`, run `47181458850`) è verde, e il merge `8173c7a`
  ha lo stesso albero. I commit dopo il merge sono solo documentazione, con `[skip ci]`.
- La PR #58 è entrata dopo i fix di due giri di review (4 finding, poi 1), con gate e CI verdi, per scelta
  dell'utente: nessun reviewer ha letto l'ultimo commit di fix (`765610e`), e `2_work-verify` non è stato lanciato.
- ICH-542 è in Blocked: aspetta una versione di notcurses con il fix di `ncplane_qrcode`. Il fix è nella PR a monte
  [#2958](https://github.com/dankamongmen/notcurses/pull/2958) di `dankamongmen/notcurses` (ICH-634, Done), dal fork
  `/mnt/data/Sviluppo/Progetti/Fork/20261118_notcurses` (branch `fix/qrcode-cursor-overflow`, commit `5de55293e`).
  Al 2026-12-03 la PR è aperta, senza commenti né review, con i 3 controlli della CI verdi.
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
   all'utente la prima domanda di «Decisioni che servono all'utente». Se la PR è nel ramo principale, aggiorna la
   nota «ICH-542 in Blocked» di [memory/fase-backlog.md](memory/fase-backlog.md) e la riga di
   [memory/bug-notcurses.md](memory/bug-notcurses.md), tabella «Piani».
3. Lotto 11 di [memory/piano.md](memory/piano.md): ICH-459, ICH-460, ICH-461 e ICH-473 (Bug di `Notcurses::UI`:
   chiusura dei figli di un contenitore, pulsanti di `Dialog` su un'area stretta, focus di un componente che diventa
   visibile, esempio YARD di `App`). Esegui il passo 0, poi proponi:

   ```text
   /trinity:workflow:1_create-worktree master ICH-459 ICH-460 ICH-461 ICH-473 fable
   ```

   Prima della review scrivi un test casuale con gli invarianti delle regole, se il lotto tocca un componente che
   tiene stato fra un disegno e l'altro ([memory/lezioni.md](memory/lezioni.md), «Review», voce del lotto 10).
4. Dopo il lotto 11 l'ordine di [memory/piano.md](memory/piano.md) prosegue con i lotti 12–14.

## Decisioni che servono all'utente

- PR a monte #2958: se la CI a monte fallisce o il maintainer chiede modifiche, il lavoro riapre nel fork. ICH-634 è
  Done: l'utente sceglie se riaprirla, creare una issue nuova o lavorare senza issue. Restano non corretti, per
  scelta dell'utente, 3 finding LOW e 5 NIT della review (commento di chiusura di ICH-634 su Linear).
- Review della PR #58: aprire o no una issue per i due punti di [memory/punti-aperti.md](memory/punti-aperti.md) nati
  dalla review. Primo punto: `Tabbed` con tab e `Tree` perdono o permutano righe su un piano che ha già fatto
  scroll. Secondo punto: lo YARD di `Menu#offer_input` dice «Ridisegna il piano» anche per il clic sulla voce già
  selezionata.
- Prima del fix di ICH-640, la strada (regola 14): per esempio rifiutare prima della chiamata C le sezioni che
  `write_header` non riesce a scrivere, oppure ammettere una sola sezione dopo `:right`.
- ICH-638: confermare la scrittura del campo privato `x` del cursore dopo i due resize di `straighten_rows!` (il
  codice su `master` la fa), oppure cercare una strada senza quella scrittura.
- Il posto nell'ordine dei lavori di ICH-640 (lotto 10), di ICH-637, ICH-638 e ICH-639 (lotto 28), di ICH-635 e
  ICH-636 (Bug Low del lotto 27: frame `:pixel` alto dalla riga 1 con il cursore sulla riga 2; blit `:pixel` con
  `y: :top` che sposta il piano), di ICH-630 (Bug Medium del lotto 24: `mute_stdout!`/`unmute_stdout!` interrompono
  con `IOError` le scritture degli altri thread durante `Direct#close`), di ICH-603, ICH-614, ICH-619, ICH-620 e dei
  gruppi P (ICH-621, ICH-624) e Q (ICH-622).
- Prima del fix di ICH-637, la strada: per esempio rifiutare con un errore chiaro il resize dello stesso piano fatto
  da un callback durante la rotazione (regola 14).
- La regola 3 di [memory/regole.md](memory/regole.md) non nomina le scritture lunghe di `Direct` né
  `Direct.new(release_gvl: false)` (lotto 25): resta vera, ma l'utente può volere una frase in più.
- Prima del fix di ICH-619, la scelta del canale di consegna su Ruby 3.x
  ([memory/studio-ractor.md](memory/studio-ractor.md), punto 5).
- Prima del fix di ICH-614, la politica dei render di `EventLoop` (riapre la scelta di ICH-606).
- ICH-603: serve una prova su Ghostty e Kitty con un display.
- ICH-610: il ripiego su macOS non è provato; serve una prova a mano sul Mac.
