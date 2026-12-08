# Handoff — prossima sessione

Aggiornato il 2026-12-08. Questo file dice solo cosa fare nella prossima sessione. Le regole di lavoro sono in
[CLAUDE.md](CLAUDE.md), la memoria del progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #68 (lotto 15, ICH-469 e ICH-470), merge `51bbf3d`. Le issue sono a Done. Con il
  lotto 15 l'ordine dei lavori di [memory/piano.md](memory/piano.md) è finito: nessun lotto in coda.
- Chiusura del lotto 15 fatta: memoria (`ed5b964`), commento di chiusura sulla PR #68 (esito di simplify e review;
  verify non eseguito, il comportamento non cambia), decisioni dell'utente nei commenti di ICH-469 e ICH-470, retain in
  Hindsight (operazione `6e402f58-9a7f-4e44-a598-59ba4e65050e`). Il record delle metriche della PR #68 lo scrive
  `5_remove-worktree` dopo questo file.
- Nessun lotto in corso: nessun worktree di lotto, nessun branch di lotto, nessuna PR aperta in questo repository.
- Ultima suite: il merge `51bbf3d` ha lo stesso albero dell'ultimo commit della PR, `4ffe565`, con la CI verde su
  tutti i 12 controlli (run `47984857632`). I commit dopo il merge sono solo memoria, handoff e metriche, con
  `[skip ci]`.
- `CLAUDE.md` ha nel checkout principale una modifica non committata dell'utente, nella frase iniziale di «Come
  riprendere il lavoro». Per scelta dell'utente del 2026-12-08 la chiusura del lotto 15 non l'ha committata: non
  toccarla senza chiedere.
- Da questo lotto tutto il codice usa le virgolette doppie, e `.rubocop_todo.yml` elenca solo cop che RuboCop non
  corregge in sicurezza (regola 18). `.git-blame-ignore-revs` vale solo con il merge `--merge`.
- ICH-542 è in Blocked: aspetta una versione di notcurses con il fix di `ncplane_qrcode`, nella PR a monte
  [#2958](https://github.com/dankamongmen/notcurses/pull/2958) di `dankamongmen/notcurses` (ICH-634, Done), dal fork
  `/mnt/data/Sviluppo/Progetti/Fork/20261118_notcurses` (branch `fix/qrcode-cursor-overflow`, commit `5de55293e`).
  Al 2026-12-08 la PR era aperta, senza commenti né review, con la CI verde.
- Sulla VPS Kitty 0.51.1 parte su un display virtuale (`xvfb-run`): la ricetta è nella skill `verify`, sezione
  «Kitty su Xvfb». L'app Ghostty non è installata: per Ghostty vale `ncvt` con il modo 2027.
- `.claude/settings.local.json` ha una regola che permette le mutation di Linear con
  `python3 /home/ichelema/.claude/skills/trinity/skills/linear/scripts/linear.py mutation`: il comando deve iniziare
  esattamente così, senza variabili prima e fuori da un ciclo.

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
3. L'ordine dei lavori è finito: chiedi all'utente quale lavoro fare fra le issue senza un posto (prima voce di
   «Decisioni che servono all'utente»). Le note delle issue e i gruppi sono in [memory/piano.md](memory/piano.md),
   sezione «Gruppi», e in [memory/fase-backlog.md](memory/fase-backlog.md). Con la scelta dell'utente, scrivi il nuovo
   ordine in `memory/piano.md`, poi esegui il passo 0 del primo lotto e proponi `1_create-worktree`.

## Decisioni che servono all'utente

- Il prossimo lavoro e il suo ordine, fra le 27 issue in Backlog senza un posto: ICH-673, ICH-674 e ICH-675 (lotto 32,
  gruppo AI: larghezze dei grapheme indiani fra notcurses e terminali), ICH-671 (lotto 31, gruppo AH), ICH-668 e
  ICH-669 (lotto 30, gruppi AF e AG), ICH-658 e ICH-659 (lotto 13b, gruppo AE), ICH-651 (lotto 13), ICH-647 (lotto
  12), ICH-646 (lotto 11), ICH-640, ICH-642 e ICH-643 (lotto 10), ICH-637, ICH-638 e ICH-639 (lotto 28), ICH-635 e
  ICH-636 (lotto 27), ICH-630 (lotto 24), ICH-603, ICH-614, ICH-619, ICH-620 e i gruppi P (ICH-621, ICH-624) e Q
  (ICH-622).
- PR a monte #2958: se la CI a monte fallisce o il maintainer chiede modifiche, il lavoro riapre nel fork. ICH-634 è
  Done: l'utente sceglie se riaprirla, creare una issue nuova o lavorare senza issue. Restano non corretti, per
  scelta dell'utente, 3 finding LOW e 5 NIT della review (commento di chiusura di ICH-634 su Linear).
- Prima del fix di ICH-673, ICH-674 e ICH-675: la misura sull'app Ghostty (serve un display) e la strada per ognuna
  (regola 14); ICH-590 è un precedente (metodo esplicito per un solo terminale).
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
- ICH-603: serve una prova su Ghostty e Kitty con un display (Kitty ora anche con Xvfb).
- ICH-610: il ripiego su macOS non è provato; serve una prova a mano sul Mac.
- La skill `verify` del progetto potrebbe ricevere l'opzione di input e la geometria in pixel di `ncvt` (ricetta in
  [memory/ambiente.md](memory/ambiente.md)): la domanda del verify del lotto 13b è rimasta senza risposta.
- La modifica non committata di `CLAUDE.md` (frase iniziale di «Come riprendere il lavoro»): committarla, correggerla
  (manca uno spazio prima della parentesi) o scartarla.
