# Handoff — prossima sessione

Aggiornato il 2026-12-07. Questo file dice solo cosa fare nella prossima sessione. Le regole di lavoro sono in
[CLAUDE.md](CLAUDE.md), la memoria del progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #66 (lotto 31, gruppo F, ICH-540 e ICH-541), merge `33eee57`. Le issue sono a Done.
  Il lotto ha aperto ICH-671 (gruppo AH di [memory/piano.md](memory/piano.md)), in Backlog.
- Chiusura del lotto 31 fatta: memoria (`dc75669`), commenti di chiusura su ICH-540, ICH-541 e sulla PR #66 (esito
  delle due review e del verify), retain in Hindsight (operazione `542db038-12af-4eef-992c-fabf759e2228`). Il record
  delle metriche della PR #66 lo scrive `5_remove-worktree` dopo questo file.
- Nessun lotto in corso: nessun worktree di lotto, nessun branch di lotto, nessuna PR aperta in questo repository.
- Ultima suite: il merge `33eee57` ha lo stesso albero dell'ultimo commit della PR, `1bc54a6`, con la CI verde su
  tutti i 12 controlli (run `47791606339`). I commit dopo il merge sono solo memoria e metriche, con `[skip ci]`.
- ICH-542 è in Blocked: aspetta una versione di notcurses con il fix di `ncplane_qrcode`. Il fix è nella PR a monte
  [#2958](https://github.com/dankamongmen/notcurses/pull/2958) di `dankamongmen/notcurses` (ICH-634, Done), dal fork
  `/mnt/data/Sviluppo/Progetti/Fork/20261118_notcurses` (branch `fix/qrcode-cursor-overflow`, commit `5de55293e`).
  Al 2026-12-07, alla chiusura del lotto 31, la PR era aperta, senza commenti né review, con la CI verde.
- `.claude/settings.local.json` ha una regola che permette le mutation di Linear con
  `python3 /home/ichelema/.claude/skills/trinity/skills/linear/scripts/linear.py mutation`: il comando deve iniziare
  esattamente così, senza variabili prima e fuori da un ciclo.
- Per provare il mouse su `ncvt` serve la ricetta di [memory/ambiente.md](memory/ambiente.md) (copia di `ncvt.c` con
  l'input e la geometria in pixel): `ncvt` da solo non fa arrivare i clic.

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–5 di «Come riprendere il lavoro» in [CLAUDE.md](CLAUDE.md).
2. Controlla la PR a monte #2958, senza cambiarla:

   ```sh
   gh pr view 2958 -R dankamongmen/notcurses --json state,mergedAt,comments,reviews
   gh pr checks 2958 -R dankamongmen/notcurses
   ```

   Riporta all'utente lo stato in una riga. Se la CI è rossa, o il maintainer ha chiesto modifiche, fermati e fai
   all'utente la domanda su #2958 di «Decisioni che servono all'utente». Se la PR è nel ramo principale, aggiorna la
   nota «ICH-542 in Blocked» di [memory/fase-backlog.md](memory/fase-backlog.md) e la riga di
   [memory/bug-notcurses.md](memory/bug-notcurses.md), tabella «Piani».
3. Lotto 32, gruppo G di [memory/piano.md](memory/piano.md): ICH-590 e ICH-596 (Bug Low; ognuna chiede una scelta
   dell'utente prima del fix). Leggi le loro note in [memory/fase-backlog.md](memory/fase-backlog.md), «Note delle
   issue senza lotto»: per ICH-590 la misura su Kitty serve all'utente, con un display. Esegui il passo 0 (problema,
   causa, dati, scelte aperte, con un esempio), poi proponi:

   ```text
   /trinity:workflow:1_create-worktree master ICH-590 ICH-596
   ```

4. Dopo il gruppo G l'ordine di [memory/piano.md](memory/piano.md) prosegue con il lotto 15 (RuboCop), che chiude la
   lista. Le issue senza un posto nell'ordine aspettano la scelta dell'utente (sotto).

## Decisioni che servono all'utente

- PR a monte #2958: se la CI a monte fallisce o il maintainer chiede modifiche, il lavoro riapre nel fork. ICH-634 è
  Done: l'utente sceglie se riaprirla, creare una issue nuova o lavorare senza issue. Restano non corretti, per
  scelta dell'utente, 3 finding LOW e 5 NIT della review (commento di chiusura di ICH-634 su Linear).
- Il posto nell'ordine dei lavori di ICH-671 (lotto 31, gruppo AH), di ICH-668 e ICH-669 (lotto 30, gruppi AF e AG),
  di ICH-658 e ICH-659 (lotto 13b, gruppo AE: identità per ogni cattura del drag), di ICH-651 (lotto 13), di ICH-647
  (lotto 12), di ICH-646 (lotto 11), di ICH-640, ICH-642 e ICH-643 (lotto 10), di ICH-637, ICH-638 e ICH-639 (lotto
  28), di ICH-635 e ICH-636 (lotto 27), di ICH-630 (lotto 24), di ICH-603, ICH-614, ICH-619, ICH-620 e dei gruppi P
  (ICH-621, ICH-624) e Q (ICH-622).
- Prima del fix di ICH-671, la strada per ogni metodo (regola 14): il rinvio di ICH-540 (`Guard.later`), oppure un
  errore dal gestore.
- ICH-647 (lotto 12): confermare la strada prima del fix. Rinviare a fine scrittura i callback di resize
  dell'utente cambia un comportamento approvato; nel lotto 28 l'utente ha scartato la soppressione dei callback. La
  proposta viene da un parere fatto con la sola lettura: non c'è un prototipo.
- Prima del fix di ICH-640, la strada (regola 14): per esempio rifiutare prima della chiamata C le sezioni che
  `write_header` non riesce a scrivere, oppure ammettere una sola sezione dopo `:right`.
- Prima del fix di ICH-643, la strada: cambiare la frase dello YARD di `Menu#offer_input`, oppure ridisegnare anche
  al clic sulla voce già selezionata.
- ICH-638: confermare la scrittura del campo privato `x` del cursore dopo i due resize di `straighten_rows!` (il
  codice su `master` la fa), oppure cercare una strada senza quella scrittura.
- Prima del fix di ICH-637, la strada: per esempio rifiutare con un errore chiaro il resize dello stesso piano fatto
  da un callback durante la rotazione (regola 14).
- La regola 3 di [memory/regole.md](memory/regole.md) non nomina le scritture lunghe di `Direct` né
  `Direct.new(release_gvl: false)` (lotto 25): resta vera, ma l'utente può volere una frase in più.
- Prima del fix di ICH-619, la scelta del canale di consegna su Ruby 3.x
  ([memory/studio-ractor.md](memory/studio-ractor.md), punto 5).
- Prima del fix di ICH-614, la politica dei render di `EventLoop` (riapre la scelta di ICH-606).
- ICH-603: serve una prova su Ghostty e Kitty con un display.
- ICH-610: il ripiego su macOS non è provato; serve una prova a mano sul Mac.
- La skill `verify` del progetto potrebbe ricevere l'opzione di input e la geometria in pixel di `ncvt` (ricetta in
  [memory/ambiente.md](memory/ambiente.md)): la domanda del verify del lotto 13b è rimasta senza risposta.
