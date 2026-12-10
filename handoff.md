# Handoff — prossima sessione

Aggiornato il 2026-12-10. Questo file dice solo cosa fare nella prossima sessione. Le regole di lavoro sono in
[CLAUDE.md](CLAUDE.md), la memoria del progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #72 (lotto 36, gruppo N, ICH-619), merge `c532d4f`. ICH-619 è a Done.
- Chiusura del lotto 36 fatta: memoria (`000c5fe`), commento di chiusura sulla PR #72, decisioni su ICH-619 (commento
  di chiusura e commento «Decisioni del piano» aggiornato il 2026-12-10), retain in Hindsight (operazione
  `a37a5a55-f949-40d6-984c-8979bbfb7fd4`). Il record delle metriche della PR #72 lo scrive `5_remove-worktree` dopo
  questo file.
- Nessun lotto in corso: nessun worktree di lotto, nessun branch di lotto, nessuna PR aperta in questo repository.
- Ultima suite: CI della PR #72 sull'ultimo commit `9697f4a` verde su tutti i 10 job (run `48592478501`). Il merge
  `c532d4f` ha lo stesso albero; la sua run su `master` (`48609824125`) era in corso alla chiusura. I commit dopo il
  merge sono solo memoria, handoff e metriche, con `[skip ci]`.
- Il lotto 36 non ha aperto issue. La seconda review ha lasciato un rischio residuo senza issue, presente anche prima
  del lotto: `Job.@warning_lock` resta preso per tutta la copia degli argomenti di `Ractor.new`
  ([memory/punti-aperti.md](memory/punti-aperti.md)).
- Il verify (`2_work-verify`) della PR #72 non è stato eseguito.
- ICH-542 è in Blocked: aspetta una versione di notcurses con il fix di `ncplane_qrcode`, nella PR a monte
  [#2958](https://github.com/dankamongmen/notcurses/pull/2958) di `dankamongmen/notcurses` (ICH-634, Done), dal fork
  `/mnt/data/Sviluppo/Progetti/Fork/20261118_notcurses` (branch `fix/qrcode-cursor-overflow`, commit `5de55293e`).
  Al 2026-12-10 la PR era aperta; commenti, review e CI non controllati in questa sessione.
- Sulla VPS Kitty 0.51.1 parte su un display virtuale (`xvfb-run`): la ricetta è nella skill `verify`, sezione
  «Kitty su Xvfb». L'app Ghostty non è installata: per Ghostty vale `ncvt` con il modo 2027.
- Le mutation di Linear passano dalla sessione principale con il comando che inizia esattamente con
  `python3 /home/ichelema/.claude/skills/trinity/skills/linear/scripts/linear.py mutation`, senza variabili prima e
  fuori da un ciclo. Il 2026-12-10 il classificatore ha bloccato la stessa scrittura preparata dal subagente
  `trinity:linear` ([memory/ambiente.md](memory/ambiente.md), «Linear»).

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
3. Chiedi all'utente se ICH-684 (Bug Medium, nata nel lotto 35) entra nell'ordine dei bug Medium prima del gruppo S:
   la restrizione che corregge è in `[Non rilasciato]`. Chiedi anche se il rischio residuo di `Job.@warning_lock`
   diventa una issue (regola 16).
4. Lotto 37, gruppo S di [memory/piano.md](memory/piano.md), nell'ordine dei bug Medium, se l'utente non sceglie
   altro al passo 3: ICH-630 (su Ruby 3.1–3.4 `Direct#close` con `output:` su file interrompe con `IOError` le
   scritture su `$stdout` degli altri thread), prefisso `bug`. Prima del fix l'utente sceglie il rimedio (regola 14,
   in `2_work-issue`): `dup2` chiede la regola 1, oppure il limite nello YARD. Esegui il passo 0 (problema, causa,
   dati, scelte aperte, con un esempio), poi proponi:

   ```text
   /trinity:workflow:1_create-worktree master ICH-630
   ```

## Decisioni che servono all'utente

- Il posto nell'ordine delle 24 issue ancora senza un posto: ICH-684 (gruppo Z, Medium), ICH-683 (gruppo AL),
  ICH-682 (gruppo AK, Medium), ICH-673, ICH-674 e ICH-675 (gruppo AI), ICH-681 (gruppo AJ), ICH-671 (gruppo AH),
  ICH-669 (gruppo AG), ICH-651, ICH-647, ICH-646, ICH-642, ICH-643, ICH-638, ICH-639, ICH-635, ICH-636, ICH-603,
  ICH-614, ICH-620 e i gruppi P (ICH-621, ICH-624) e Q (ICH-622).
- Il rischio residuo del lotto 36: `Job.@warning_lock` tenuto per tutta la copia degli argomenti di `Ractor.new`
  (un `background` di un altro ciclo aspetta la fine della copia). Una issue in Backlog, oppure niente (regola 16).
- Prima del fix di ICH-630, il rimedio (regola 14): `dup2` nel layer FFI (regola 1), oppure il limite nello YARD.
- Prima del fix di ICH-684, la strada (regola 14): `towlower` nel layer FFI (regola 1), con una regola per i locale
  non UTF-8, oppure un fix nel C a monte.
- Prima del fix di ICH-683, la strada (regola 14): aggiungere U+3164 e U+FFA0 alla regex, scegliere i candidati con
  `wcwidth` (costo sulle scritture da misurare), oppure una tabella fissa.
- Prima del fix di ICH-682, la strada (regola 14): «PIN» (ogni metodo di `Visual` che usa il puntatore occupa il
  visual con `visual_guard`, costo da misurare su `at`/`set`), un'altra strada, oppure documentare il limite.
- PR a monte #2958: se la CI a monte fallisce o il maintainer chiede modifiche, il lavoro riapre nel fork. ICH-634 è
  Done: l'utente sceglie se riaprirla, creare una issue nuova o lavorare senza issue. Restano non corretti, per
  scelta dell'utente, 3 finding LOW e 5 NIT della review (commento di chiusura di ICH-634 su Linear).
- Prima del fix di ICH-673, ICH-674 e ICH-675: la misura sull'app Ghostty (serve un display) e la strada per ognuna
  (regola 14); ICH-590 è un precedente (metodo esplicito per un solo terminale).
- Prima del fix di ICH-681, la strada (regola 14): rifiutare in `Internal.keeping_glyphs_whole` il blitter `:pixel`
  sul piano in rotazione, oppure documentare il limite come non supportato.
- Prima del fix di ICH-671, la strada per ogni metodo (regola 14): il rinvio di ICH-540 (`Guard.later`), oppure un
  errore dal gestore.
- ICH-647 (lotto 12): confermare la strada prima del fix. Rinviare a fine scrittura i callback di resize
  dell'utente cambia un comportamento approvato; nel lotto 28 l'utente ha scartato la soppressione dei callback. La
  proposta viene da un parere fatto con la sola lettura: non c'è un prototipo.
- Prima del fix di ICH-643, la strada: cambiare la frase dello YARD di `Menu#offer_input`, oppure ridisegnare anche
  al clic sulla voce già selezionata.
- ICH-638: confermare la scrittura del campo privato `x` del cursore dopo i due resize di `straighten_rows!` (il
  codice su `master` la fa), oppure cercare una strada senza quella scrittura.
- La regola 3 di [memory/regole.md](memory/regole.md) non nomina le scritture lunghe di `Direct` né
  `Direct.new(release_gvl: false)` (lotto 25): resta vera, ma l'utente può volere una frase in più.
- Prima del fix di ICH-614, la politica dei render di `EventLoop` (riapre la scelta di ICH-606).
- ICH-603: serve una prova su Ghostty e Kitty con un display (Kitty ora anche con Xvfb).
- ICH-610: il ripiego su macOS non è provato; serve una prova a mano sul Mac.
- La skill `verify` del progetto potrebbe ricevere l'opzione di input e la geometria in pixel di `ncvt` (ricetta in
  [memory/ambiente.md](memory/ambiente.md)): la domanda del verify del lotto 13b è rimasta senza risposta.
