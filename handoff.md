# Handoff — prossima sessione

Aggiornato il 2026-12-13. Questo file dice solo cosa fare nella prossima sessione. Le regole di lavoro sono in
[CLAUDE.md](CLAUDE.md), la memoria del progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #76 (lotto 40, gruppo AE, ICH-658 e ICH-659), merge `9659acc`: un oggetto di cattura
  per ogni pressione del mouse in `Notcurses::UI::App` (`App::Capture`). ICH-658 e ICH-659 sono a Done.
- Chiusura del lotto 40 fatta: memoria (`954bbcd`), commento con l'esito di verify e review sulla PR #76, commenti
  «Decisioni del piano» (ICH-658 e ICH-659) e «Decisioni dopo la review» (ICH-658), retain in Hindsight (operazione
  `2733282b-27d0-49d2-89ed-01437af1228d`). Il record delle metriche della PR #76 lo scrive `5_remove-worktree` dopo
  questo file.
- Nessun lotto in corso: nessun worktree di lotto, nessun branch di lotto, nessuna PR aperta in questo repository.
- Ultima suite: CI di `master` sul merge `9659acc` verde su tutti i 10 job (run `49061666379`). I commit dopo sono
  solo memoria e handoff, con `[skip ci]`.
- L'ordine dei lavori scelto dall'utente finisce con il gruppo AE: le 28 issue in Backlog non hanno un posto
  nell'ordine ([memory/piano.md](memory/piano.md)).
- File di Claude nel repository pubblico, scelta dell'utente del 2026-12-12: il repository resta pubblico; quando lo
  strumento `wt` sarà operativo, i 33 file di Claude diventeranno solo locali. La riscrittura della storia pubblica
  è solo pianificata, nel piano `/home/ichelema/.claude/tmp/notcursesruby-file-claude/piano-riscrittura.md`, fuori
  dal repository: nessuna esecuzione senza una conferma esplicita dell'utente (regola 13).
- Le pagine «Decisions» e «Conventions» del bank Hindsight possono dire ancora la regola del lotto 35 sulle
  scorciatoie di sezione (somma dei `wcwidth` uguale a `ncstrwidth`): oggi è falsa. Vale la voce «Sezioni di
  `Menu.new`» di [memory/lezioni.md](memory/lezioni.md), «Scelte di design chiuse».
- ICH-542 è in Blocked: aspetta una versione di notcurses con il fix di `ncplane_qrcode`, nella PR a monte
  [#2958](https://github.com/dankamongmen/notcurses/pull/2958) di `dankamongmen/notcurses` (ICH-634, Done), dal fork
  `/mnt/data/Sviluppo/Progetti/Fork/20261118_notcurses` (branch `fix/qrcode-cursor-overflow`, commit `5de55293e`).
  Al 2026-12-13 la PR era aperta, senza commenti né review, con la CI a monte verde (3 check su 3).
- Sulla VPS Kitty 0.51.1 parte su un display virtuale (`xvfb-run`): la ricetta è nella skill `verify`, sezione
  «Kitty su Xvfb». L'app Ghostty non è installata: per Ghostty vale `ncvt` con il modo 2027.
- Le mutation di Linear passano dalla sessione principale con il comando che inizia esattamente con
  `python3 /home/ichelema/.claude/skills/trinity/skills/linear/scripts/linear.py mutation`, senza variabili prima e
  fuori da un ciclo; le variabili vanno in un file JSON (`--variables @<file>`) scritto con il tool Write
  ([memory/ambiente.md](memory/ambiente.md), «Linear»).
- `3_independent-review` dal 2026-12-13 vuole `model=` e `verify=` (per esempio `model=fable-high verify=deepseek`,
  l'ex `soft`); la tabella dei comandi di [CLAUDE.md](CLAUDE.md) lo descrive.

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
3. L'ordine dei lavori è finito: chiedi all'utente il prossimo gruppo, con AskUserQuestion, fra quelli di
   «Decisioni che servono all'utente». L'unico bug Medium rimasto è ICH-682 (gruppo AK): proponilo per primo, con la
   domanda sulla sua strada (regola 14) che va poi in `2_work-issue`. Dopo la scelta, aggiorna «Ordine dei
   lavori» di [memory/piano.md](memory/piano.md), esegui il passo 0 del lotto 41 e proponi:

   ```text
   /trinity:workflow:1_create-worktree master <ID...>
   ```

## Decisioni che servono all'utente

- Il prossimo gruppo e il posto nell'ordine delle 28 issue in Backlog: ICH-711 (gruppo AR), ICH-690 (gruppo AP),
  ICH-689 (gruppo AO), ICH-688 (gruppo AN), ICH-685 (gruppo AM), ICH-683 (gruppo AL), ICH-682 (gruppo AK, Medium),
  ICH-673, ICH-674 e ICH-675 (gruppo AI), ICH-681 (gruppo AJ), ICH-671 (gruppo AH), ICH-669 (gruppo AG), ICH-651,
  ICH-647, ICH-646, ICH-642, ICH-643, ICH-638, ICH-639, ICH-635, ICH-636, ICH-603, ICH-614, ICH-620 e i gruppi P
  (ICH-621, ICH-624) e Q (ICH-622).
- Tempi del workflow (proposte del 2026-12-13): nel lotto 40 ogni giro di fix della review è costato circa 17
  minuti di attese in serie (gate locale circa 7:15, poi CI circa 9:40), per 3 giri. Deciso il 2026-12-13: dopo i
  fix della review niente gate locale, la CI fa da gate («Dopo un round di fix della review» in
  [CLAUDE.md](CLAUDE.md), regola 11); la review parte insieme alla CI, senza aspettarla dopo un push (regola «CI»
  in [CLAUDE.md](CLAUDE.md)); la suite divisa in processi paralleli da `bin/pspec` nella CI (4), in `bin/gate`
  (2 per suite) e nella suite intera di `bin/mutate` (4), applicata direttamente su `master` senza issue (gate
  locale 3:52 invece di 7:15, mutante sopravvissuto 113 s invece di circa 410 s; [memory/comandi.md](memory/comandi.md)).
  Resta da decidere: una review più forte al primo giro (`model=fable-xhigh verify=gpt-sol-high` o
  `4_review-fix-loop`) per i lotti con una macchina a stati. Il riempimento dell'egcpool con la FFI diretta in
  `NcHelpers.fill_egcpool` è stato misurato e scartato il 2026-12-13 (2,4 s su 106,7 s di `plane_spec.rb`,
  [memory/lezioni.md](memory/lezioni.md), «Test e coverage»). L'utente può aprire una issue per il costo di
  `Plane#putstr` su testi enormi (4–7 volte la chiamata C su un EGC da 6 MB), che velocizzerebbe anche quelle spec.
- Riscrittura della storia pubblica per i file di Claude: il piano è pronto (`piano-riscrittura.md`, sopra); serve
  una conferma esplicita per eseguirla, e il momento lo sceglie l'utente, insieme al passaggio dei 33 file a «solo
  locali» quando `wt` sarà operativo.
- Prima del fix di ICH-689, la strada (regola 14): il limite nello YARD di `Menu`, un trampolino Ruby al posto del
  callback nativo `resize_menu`, oppure un fix nel C a monte.
- Prima del fix di ICH-690, la strada (regola 14): lo stesso controllo di ICH-684 per le scorciatoie delle voci
  (`Menu#find_letter` e `Plane#piece_column`), il limite nello YARD, oppure un fix nel C a monte.
- Un sospetto del lotto 38, dedotto e non provato perché il locale Latin-1 non è installato: con un locale Latin-1
  impostato dopo l'avvio, un nome di sezione come `À`, anche senza scorciatoia, potrebbe far fallire `putstr` (un
  carattere di controllo C1) e terminare il processo. L'utente sceglie se annotarlo in
  [memory/punti-aperti.md](memory/punti-aperti.md).
- Prima del fix di ICH-688, la strada (regola 14): le righe dopo `unmute_stdout!` in un `ensure`, un secondo
  tentativo del ripristino del fd 1, e cosa fare dell'errore che `Util.init_thread` oggi ignora.
- Prima del fix di ICH-685, la strada (regola 14): spegnere la categoria e prendere il lock solo finché nessun
  `Ractor.new` è riuscito (da controllare su Ruby 3.1–4.0), oppure il limite nello YARD di `background`.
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
- ICH-610: il ripiego su macOS non è provato; serve una prova a mano sul Mac. Lo stesso vale per `dup2` di ICH-630 e
  per `towlower` di ICH-684 (anche su musl).
- La skill `verify` del progetto potrebbe ricevere l'opzione di input e la geometria in pixel di `ncvt` (ricetta in
  [memory/ambiente.md](memory/ambiente.md)): la domanda del verify del lotto 13b è rimasta senza risposta. Il verify
  del lotto 40 ha provato il mouse con il terminale finto su pty ([memory/lezioni.md](memory/lezioni.md), «Test e
  coverage»).
