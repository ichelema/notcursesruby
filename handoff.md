# Handoff — prossima sessione

Aggiornato il 2026-12-08. Questo file dice solo cosa fare nella prossima sessione. Le regole di lavoro sono in
[CLAUDE.md](CLAUDE.md), la memoria del progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #69 (lotto 33, gruppo W, ICH-637), merge `d422a89`. ICH-637 è a Done.
- Chiusura del lotto 33 fatta: memoria (`8d028f2`), commento di chiusura sulla PR #69 (review hard: 3 finding
  corretti, verify non eseguito), commento su ICH-637 (il resizecb nativo `:maximize` passa dal trampolino Ruby),
  retain in Hindsight (operazione `e73a7565-ba09-42a2-ad4a-feaadfccecbc`). Il record delle metriche della PR #69 lo
  scrive `5_remove-worktree` dopo questo file.
- Nessun lotto in corso: nessun worktree di lotto, nessun branch di lotto, nessuna PR aperta in questo repository.
- Ultima suite: il merge `d422a89` ha lo stesso albero di `159115e`, con la CI verde su tutti i 12 controlli (run
  `48140176785`). I commit dopo il merge sono solo memoria, handoff e metriche, con `[skip ci]`.
- Il lotto 33 ha aperto ICH-681 (gruppo AJ di [memory/piano.md](memory/piano.md)): un blit `Visual#blit` con blitter
  `:pixel` sul piano in rotazione resta fuori dalla guardia (`visual.c:1127`), documentato nello YARD.
- Dal lotto 33 il resizecb `resize: :maximize` passa da un trampolino Ruby (`Plane#maximize_callback`); `:realign`
  resta nativo ([memory/lezioni.md](memory/lezioni.md), «Scelte di design chiuse»).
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
3. Lotto 34, gruppo AF di [memory/piano.md](memory/piano.md): ICH-668 (durante `Visual#rotate`, un gestore `trap` che
   chiude il visual e poi chiama `decode`, `decode_loop` o `stream` lo fa distruggere dall'`ensure` di `visual_guard`
   mentre `rotate` usa ancora il puntatore; strada possibile `Guard.running_here? ? Guard.defer(self) :
   release_native!`, come in `close`), prefisso `bug`. Se il passo 0 non è già stato fatto in questa sessione,
   eseguilo (problema, causa, dati, scelte aperte, con un esempio), poi proponi:

   ```text
   /trinity:workflow:1_create-worktree master ICH-668
   ```

## Decisioni che servono all'utente

- Il posto nell'ordine delle 21 issue Low ancora senza un posto: ICH-673, ICH-674 e ICH-675 (gruppo AI), ICH-681
  (gruppo AJ), ICH-671 (gruppo AH), ICH-669 (gruppo AG), ICH-651, ICH-647, ICH-646, ICH-642, ICH-643, ICH-638,
  ICH-639, ICH-635, ICH-636, ICH-603, ICH-614, ICH-620 e i gruppi P (ICH-621, ICH-624) e Q (ICH-622).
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
- Prima del fix di ICH-640, la strada (regola 14): per esempio rifiutare prima della chiamata C le sezioni che
  `write_header` non riesce a scrivere, oppure ammettere una sola sezione dopo `:right`.
- Prima del fix di ICH-643, la strada: cambiare la frase dello YARD di `Menu#offer_input`, oppure ridisegnare anche
  al clic sulla voce già selezionata.
- ICH-638: confermare la scrittura del campo privato `x` del cursore dopo i due resize di `straighten_rows!` (il
  codice su `master` la fa), oppure cercare una strada senza quella scrittura.
- La regola 3 di [memory/regole.md](memory/regole.md) non nomina le scritture lunghe di `Direct` né
  `Direct.new(release_gvl: false)` (lotto 25): resta vera, ma l'utente può volere una frase in più.
- Prima del fix di ICH-619, la scelta del canale di consegna su Ruby 3.x
  ([memory/studio-ractor.md](memory/studio-ractor.md), punto 5).
- Prima del fix di ICH-614, la politica dei render di `EventLoop` (riapre la scelta di ICH-606).
- ICH-603: serve una prova su Ghostty e Kitty con un display (Kitty ora anche con Xvfb).
- ICH-610: il ripiego su macOS non è provato; serve una prova a mano sul Mac.
- La skill `verify` del progetto potrebbe ricevere l'opzione di input e la geometria in pixel di `ncvt` (ricetta in
  [memory/ambiente.md](memory/ambiente.md)): la domanda del verify del lotto 13b è rimasta senza risposta.
