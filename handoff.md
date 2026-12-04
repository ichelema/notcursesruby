# Handoff — prossima sessione

Aggiornato il 2026-12-04. Questo file dice solo cosa fare nella prossima sessione. Le regole di lavoro sono in
[CLAUDE.md](CLAUDE.md), la memoria del progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #59 (lotto 11, ICH-459, ICH-460, ICH-461 e ICH-473), merge `be19cea`. Le quattro
  issue sono a Done. Il lotto ha aperto ICH-646 (Bug Low), in Backlog: gruppo AB di
  [memory/piano.md](memory/piano.md).
- Chiusura del lotto 11 fatta: memoria (`78154df` e `58f9b62`), metriche (`27a34aa`), commenti su Linear (decisioni
  su ICH-459) e sulla PR, retain in Hindsight (operazione `7ca465d1-79a5-4bfd-9ecf-c4f520b37ec5`).
- Nessun lotto in corso: nessun worktree di lotto, nessun branch di lotto, nessuna PR aperta in questo repository.
- Ultima suite: la CI di `master` sul merge `be19cea` (run `47387687305`) è verde su tutti i 10 job. Il merge ha un
  albero diverso dall'ultimo commit della PR per il commit di memoria `78154df`, quindi la run su `master` è servita.
  I commit dopo il merge sono solo documentazione, con `[skip ci]`.
- La PR #59 è entrata dopo i fix di 5 giri di review mirata, con gate e CI verdi: `2_work-verify` non è stato
  rilanciato dopo i fix della review, e nessun reviewer ha letto gli ultimi due commit (`7e94a5e` e `3c4d03d`).
- Al 2026-12-04 GPT (`litellm-bridge:*`) non aveva crediti: gli ultimi due giri di review del lotto 11 sono girati
  su `trinity:reviewer` con `model: fable` e il verify su `opus`, per scelta dell'utente.
- ICH-542 è in Blocked: aspetta una versione di notcurses con il fix di `ncplane_qrcode`. Il fix è nella PR a monte
  [#2958](https://github.com/dankamongmen/notcurses/pull/2958) di `dankamongmen/notcurses` (ICH-634, Done), dal fork
  `/mnt/data/Sviluppo/Progetti/Fork/20261118_notcurses` (branch `fix/qrcode-cursor-overflow`, commit `5de55293e`).
  Al 2026-12-03 la PR era aperta, senza commenti né review, con i 3 controlli della CI verdi.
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
3. Lotto 12 di [memory/piano.md](memory/piano.md): ICH-227 (le interruzioni di `close` di `FdPlane` non devono
   raggiungere i metodi di testo del wrapper su Ruby 3.1). Esegui il passo 0, poi proponi:

   ```text
   /trinity:workflow:1_create-worktree master ICH-227
   ```

   Il lotto tocca le interruzioni durante una chiusura: prima della review prova i casi della voce del lotto 11 in
   [memory/lezioni.md](memory/lezioni.md), «Review» (eccezione, `Interrupt`, `throw`, `Thread#kill`, errore che
   capita una volta sola, secondo errore nella stessa chiusura).
4. Dopo il lotto 12 l'ordine di [memory/piano.md](memory/piano.md) prosegue con i lotti 13–14.

## Decisioni che servono all'utente

- Il reviewer dei comandi di review, se GPT è ancora senza crediti: nel lotto 11 l'utente ha scelto
  `trinity:reviewer` con `model: fable` e il verify su `opus`.
- PR a monte #2958: se la CI a monte fallisce o il maintainer chiede modifiche, il lavoro riapre nel fork. ICH-634 è
  Done: l'utente sceglie se riaprirla, creare una issue nuova o lavorare senza issue. Restano non corretti, per
  scelta dell'utente, 3 finding LOW e 5 NIT della review (commento di chiusura di ICH-634 su Linear).
- Prima del fix di ICH-640, la strada (regola 14): per esempio rifiutare prima della chiamata C le sezioni che
  `write_header` non riesce a scrivere, oppure ammettere una sola sezione dopo `:right`.
- Prima del fix di ICH-643, la strada: cambiare la frase dello YARD di `Menu#offer_input`, oppure ridisegnare anche
  al clic sulla voce già selezionata.
- ICH-638: confermare la scrittura del campo privato `x` del cursore dopo i due resize di `straighten_rows!` (il
  codice su `master` la fa), oppure cercare una strada senza quella scrittura.
- Il posto nell'ordine dei lavori di ICH-646 (lotto 11: `App#close` salta la radice se la chiusura di un dialogo
  solleva), di ICH-640, ICH-642 e ICH-643 (lotto 10), di ICH-637, ICH-638 e ICH-639 (lotto 28), di ICH-635 e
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
