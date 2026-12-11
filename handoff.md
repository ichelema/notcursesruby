# Handoff — prossima sessione

Aggiornato il 2026-12-11. Questo file dice solo cosa fare nella prossima sessione. Le regole di lavoro sono in
[CLAUDE.md](CLAUDE.md), la memoria del progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #74 (lotto 38, gruppo Z, ICH-684), merge `4662ea3`. ICH-684 è a Done.
- Chiusura del lotto 38 fatta: memoria (`42e4750`), commento di chiusura sulla PR #74, commento di chiusura su
  ICH-684 e commento «Decisioni del piano» aggiornato (R1, R3, R5), retain in Hindsight (operazione
  `1ca1acae-7642-405a-b3e0-be6c48a1532c`). Il record delle metriche della PR #74 lo scrive `5_remove-worktree` dopo
  questo file.
- Nessun lotto in corso: nessun worktree di lotto, nessun branch di lotto, nessuna PR aperta in questo repository.
- Ultima suite: CI su `master` del commit `8eba52f` verde su tutti i 10 job (run `48872530412`). Quel commit,
  fuori dai lotti su richiesta dell'utente, ha spostato `gate` e `spec31` da `.claude/scripts/` a `bin/`; prima del
  push il gate completo era verde in un worktree di prova (1855 esempi, seme 56578). I commit dopo sono solo memoria
  e handoff, con `[skip ci]`.
- ICH-694 (Improvement Medium, in Backlog) è stata aperta l'11 dicembre 2026 su richiesta dell'utente: `bin/mutate`
  e la regola dei mutanti. È il gruppo AQ di [memory/piano.md](memory/piano.md), il prossimo lotto.
- Il lotto 38 ha aperto due Bug Low, presenti anche prima: ICH-689 (gruppo AO di
  [memory/piano.md](memory/piano.md): con il genitore più stretto della barra di `Menu` la sezione dopo `:right`
  sparisce e il C sottolinea uno spazio) e ICH-690 (gruppo AP: la scorciatoia di una voce è sottolineata nella cella
  sbagliata dopo un grapheme di più codepoint).
- Le pagine «Decisions» e «Conventions» del bank Hindsight possono dire ancora la regola del lotto 35 sulle
  scorciatoie di sezione (somma dei `wcwidth` uguale a `ncstrwidth`): oggi è falsa. Vale la voce «Sezioni di
  `Menu.new`» di [memory/lezioni.md](memory/lezioni.md), «Scelte di design chiuse».
- ICH-542 è in Blocked: aspetta una versione di notcurses con il fix di `ncplane_qrcode`, nella PR a monte
  [#2958](https://github.com/dankamongmen/notcurses/pull/2958) di `dankamongmen/notcurses` (ICH-634, Done), dal fork
  `/mnt/data/Sviluppo/Progetti/Fork/20261118_notcurses` (branch `fix/qrcode-cursor-overflow`, commit `5de55293e`).
  Al 2026-12-11 la PR era aperta, senza commenti né review; la CI a monte era verde (3 check su 3) il 2026-12-10.
- Sulla VPS Kitty 0.51.1 parte su un display virtuale (`xvfb-run`): la ricetta è nella skill `verify`, sezione
  «Kitty su Xvfb». L'app Ghostty non è installata: per Ghostty vale `ncvt` con il modo 2027.
- Le mutation di Linear passano dalla sessione principale con il comando che inizia esattamente con
  `python3 /home/ichelema/.claude/skills/trinity/skills/linear/scripts/linear.py mutation`, senza variabili prima e
  fuori da un ciclo; le variabili vanno in un file JSON (`--variables @<file>`) scritto con il tool Write
  ([memory/ambiente.md](memory/ambiente.md), «Linear»).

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
3. Prima di un lotto nuovo chiedi all'utente la scelta sui file di Claude nel repository pubblico, la prima voce di
   «Decisioni che servono all'utente»: l'utente vuole chiuderla prima di riprendere i lotti.
4. Lotto 39, gruppo AQ di [memory/piano.md](memory/piano.md), scelta dell'utente del 2026-12-11: ICH-694
   (Improvement Medium), `bin/mutate` e la regola dei mutanti, prefisso `improvments`. La issue ha quattro scelte
   aperte (regola 14): chiedile dentro `2_work-issue`, prima del piano. Esegui il passo 0 (problema, causa, dati,
   scelte aperte, con un esempio), poi proponi:

   ```text
   /trinity:workflow:1_create-worktree master ICH-694
   ```

5. Dopo il lotto 39 viene il gruppo AE, il prossimo nell'ordine dei bug Medium: ICH-658 (Medium) e ICH-659 (Low),
   sulla cattura del puntatore di `App`, prefisso `bug`. Le due issue chiedono un'identità per ogni cattura, da
   progettare insieme.

## Decisioni che servono all'utente

- I file di Claude nel repository pubblico (richiesta dell'utente dell'11 dicembre 2026, da chiudere prima dei
  lotti): l'utente non vuole che `CLAUDE.md`, `handoff.md`, `.mcp.json`, `hindsight.config.json`, `memory/` e
  `.claude/` siano visibili su GitHub, con le stesse funzioni di oggi. Sono 33 file tracciati; 375 commit su 982 li
  toccano, e 27 PR su 74 li cambiano dentro il branch del lotto. Strategie confrontate, nessuna scelta: (1)
  repository privato, come `hindsight-mod`: nessun cambio per l'agente, ma la CI consuma circa 27 000 minuti in 30
  giorni (86 minuti di job per run, 320 run); (2) secondo repository privato sulla stessa cartella, e link nei
  worktree creati da un hook `post-checkout` di Git; (4) solo sul disco, senza storia. Scartata: la copia nei
  worktree (Worktrunk o un hook di Claude Code), perché perde i cambi fatti nel lotto. Scelta a parte: lasciare o
  riscrivere la storia pubblica. Il confronto è nella pagina
  `/home/ichelema/.claude/tmp/notcursesruby-file-claude/meccanismo.html`, fuori dal repository. Fatti provati su
  link di prova: Read attraverso un link riesce; Edit su un link a un file si ferma con un errore; Edit dentro un
  link a una cartella riesce; `ugrep -r` e `bfs` dalla radice non entrano nei link.
- Il posto nell'ordine delle 27 issue ancora senza un posto: ICH-690 (gruppo AP), ICH-689 (gruppo AO), ICH-688
  (gruppo AN), ICH-685 (gruppo AM), ICH-683 (gruppo AL), ICH-682 (gruppo AK, Medium), ICH-673, ICH-674 e ICH-675
  (gruppo AI), ICH-681 (gruppo AJ), ICH-671 (gruppo AH), ICH-669 (gruppo AG), ICH-651, ICH-647, ICH-646, ICH-642,
  ICH-643, ICH-638, ICH-639, ICH-635, ICH-636, ICH-603, ICH-614, ICH-620 e i gruppi P (ICH-621, ICH-624) e Q
  (ICH-622).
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
  [memory/ambiente.md](memory/ambiente.md)): la domanda del verify del lotto 13b è rimasta senza risposta.
