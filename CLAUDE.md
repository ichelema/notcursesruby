# CLAUDE.md — notcursesruby

notcursesruby è il binding Ruby completo di notcurses 3.0.17, in Ruby puro sulla gem `ffi`: layer
FFI raw, wrapper idiomatico e framework `Notcurses::UI`. Questo file contiene le regole di lavoro;
le regole vincolanti sono in [memory/regole.md](memory/regole.md). Il prossimo passo è in
[handoff.md](handoff.md), i fatti del progetto sono in [memory/indice.md](memory/indice.md).

## Struttura delle cartelle

| Percorso                                     | Contenuto                                                                                                                                                                                                                                                                                                                                   |
| -------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `lib/notcurses/ffi/`, `lib/notcurses/ffi.rb` | Fase 1, layer FFI raw (`Notcurses::FFI`): cambialo solo con l'approvazione dell'utente (regola 1)                                                                                                                                                                                                                                           |
| `lib/notcurses/`                             | Fase 2, wrapper idiomatico: `Context`, `Plane`, `Visual`, `Direct`, `Cell`, `Guard`, `Util` e gli altri                                                                                                                                                                                                                                     |
| `lib/notcurses/widgets/`                     | Widget di notcurses: `Reader`, `Menu`, `Tree`, `Tabbed`, `Plot` e gli altri                                                                                                                                                                                                                                                                 |
| `lib/notcurses/ui/`                          | Fase 3, framework `Notcurses::UI`: `EventLoop`, `App`, contenitori, `Dialog`, `TextInput` e gli altri componenti                                                                                                                                                                                                                            |
| `spec/`                                      | Suite RSpec: unità in `spec/notcurses/`, pty in `spec/integration/`, prove grafiche in `spec/graphics/` (`NC_GRAPHICS=1`), helper in `spec/support/`                                                                                                                                                                                        |
| `examples/`                                  | `demo.rb`, nel pacchetto della gem                                                                                                                                                                                                                                                                                                          |
| `benchmark/`                                 | `plane_writes.rb`: scritture di `Plane` contro la FFI diretta (ICH-594); `fiber/`: thread di `Notcurses::UI` contro Fiber (studio ICH-600); `ractor/`: calcolo in Ractor contro `Thread` e handler (studio ICH-601); `gvl/`: scritture sul terminale con e senza GVL, su un terminale lento (studio ICH-602). Fuori dal pacchetto della gem |
| `notcurses/`                                 | Submodule: sorgenti C di notcurses 3.0.17, per leggere i percorsi C (regola 20)                                                                                                                                                                                                                                                             |
| `libnotcurses-sys/`                          | Submodule: binding Rust di notcurses, riferimento della Fase 1                                                                                                                                                                                                                                                                              |
| `.github/workflows/ci.yml`                   | CI: matrice Ruby 3.1–4.0 in un container Arch Linux                                                                                                                                                                                                                                                                                         |
| `handoff.md`                                 | Cosa fare nella prossima sessione                                                                                                                                                                                                                                                                                                           |
| `memory/`                                    | Memoria del progetto, con l'indice in `memory/indice.md`                                                                                                                                                                                                                                                                                    |
| `CHANGELOG.md`                               | Una voce per ogni fix in `[Non rilasciato]` (regola 11)                                                                                                                                                                                                                                                                                     |
| `hindsight.config.json`                      | Missioni e pagine del bank Hindsight del progetto                                                                                                                                                                                                                                                                                           |
| `.claude/skills/`                            | Skill del progetto: `notcurses-man` (man page e header di notcurses), `verify` (terminale headless `ncvt` e script `screen`), `context7-mcp`                                                                                                                                                                                                |
| `.claude/scripts/spec31`                     | Spec con Ruby 3.1.7 (regola 21)                                                                                                                                                                                                                                                                                                             |
| `.claude/scripts/gate`                       | Gate prima della PR: suite con la coverage e in ordine casuale in parallelo, RuboCop, link `notcurses/data` in un worktree                                                                                                                                                                                                                  |
| `.claude/rules/context7.md`                  | Quando usare Context7                                                                                                                                                                                                                                                                                                                       |
| `.claude/worktrees/`                         | Worktree del workflow: dei lotti, creati da `1_create-worktree`, e delle review (`review+…`, temporanei e senza branch), creati da `3_independent-review` e `4_review-fix-loop`                                                                                                                                                             |

## Come riprendere il lavoro

Quando l'utente chiede di riprendere o di continuare (per esempio: riprendi, continua, vai):

1. Controlla di essere nel checkout principale su `master`. Se la sessione è aperta nel worktree di
   un lotto in corso (`2_work-issue` prevede questo caso), salta il passo 2 e ai passi 3 e 6 usa
   `handoff.md` del checkout principale. Se il checkout principale è su un altro branch, fermati e
   chiedi all'utente. Se la sessione è in un worktree detached (per esempio un worktree di review),
   fermati e chiedi all'utente.
2. Porta `master` in pari con `git pull --ff-only origin master`.
3. Leggi [handoff.md](handoff.md) per intero. Confronta lo stato che descrive con git, la CI e
   Linear: se non coincide, vale lo stato reale; dillo all'utente in una riga.
4. Se il prossimo passo apre un lotto nuovo (`1_create-worktree`, `2_work-issue` o il passo 0 di una
   issue), fai il recall in Hindsight sulle issue del lotto (sezione «Hindsight»). Se il prossimo
   passo chiude un lotto o ne controlla la chiusura, non fare il recall: per sapere se il retain del
   lotto è stato fatto basta `mcp__hindsight__list_operations` con `{"type": "retain", "limit": 5}`,
   e i fatti del retain si prendono dal commit della memoria e dalla PR. Negli altri casi fai il
   recall solo se il prossimo passo ne ha bisogno.
5. Leggi per intero [memory/regole.md](memory/regole.md) e la coda in
   [memory/piano.md](memory/piano.md). Apri gli altri file solo quando `handoff.md` li cita per il
   lotto, oppure quando [memory/indice.md](memory/indice.md) te li indica. La storia dei lotti sta
   in git, nelle PR e in Linear.
6. Esegui il prossimo passo dello stato reale. Di solito è il «Prossimo passo» di `handoff.md`. Se
   al passo 3 lo stato non coincide, ricavalo dallo stato reale: per esempio, con il worktree del
   lotto già creato, il passo del workflow che segue.

## Workflow di un lotto

Un lotto è un gruppo di issue corrette in un worktree, un branch e una PR. Le issue sono nel
progetto Linear `notcursesruby` (team `ICH`): per leggerle e cambiarle usa la skill
`trinity:linear`. L'ordine dei lotti e i gruppi sono in [memory/piano.md](memory/piano.md); i
criteri per comporre un lotto e le note delle issue in
[memory/fase-backlog.md](memory/fase-backlog.md). Le regole vincolanti sono in
[memory/regole.md](memory/regole.md): leggile per intero prima di `2_work-issue`. Valgono come
regole di questo file, anche per le review. I comandi di suite, coverage e prove sono in
[memory/comandi.md](memory/comandi.md).

### Comandi

L'utente lancia i comandi della tabella: il modello non può invocarli. Proponi il comando con i suoi
argomenti in un blocco di codice e fermati. `<ID...>` sono gli ID delle issue del lotto, nell'ordine
di `memory/piano.md`. I comandi successivi trovano il worktree da quegli ID, quindi passali sempre
nello stesso ordine.

| Passo | Comando                                                      | Cosa fa                                                                                                                                                                                                                                                                                                                                                                                                                       |
| ----- | ------------------------------------------------------------ | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 0     | —                                                            | Spiega all'utente le issue del lotto (regola «Passo 0»), poi proponi il passo 1                                                                                                                                                                                                                                                                                                                                               |
| 1     | `/trinity:workflow:1_create-worktree master <ID...>`         | Crea il branch `<prefisso>/<ID-numeri>` (per esempio `bug/ICH-582-586`) e il worktree in `.claude/worktrees/`                                                                                                                                                                                                                                                                                                                 |
| 2     | `/trinity:workflow:2_work-issue <ID...>`                     | Porta le issue a In Progress, scrive il piano, implementa e apre la PR, senza merge                                                                                                                                                                                                                                                                                                                                           |
| 3     | `/trinity:workflow:2_work-simplify <ID...>`                  | Semplifica il codice della PR                                                                                                                                                                                                                                                                                                                                                                                                 |
| 4     | `/trinity:workflow:2_work-verify <ID...>`                    | Prova la PR su un terminale headless con `ncvt` (skill `.claude/skills/verify/`)                                                                                                                                                                                                                                                                                                                                              |
| 5     | `/trinity:workflow:3_independent-review <ID...> soft`        | Review avversaria in sola lettura: reviewer e modelli sono quelli che indica il comando, senza controllarli altrove. Con dei finding, correggi quelli che sceglie l'utente, poi chiedi all'utente di rilanciare lo stesso comando per la review mirata: nel prompt del reviewer elenca i finding del primo giro e i commit che li correggono e chiedi di concentrare l'analisi su quei commit; il changeset resta tutta la PR |
| 6     | `/trinity:workflow:4_review-fix-loop <ID...>`                | Al posto della review mirata, se l'utente lo sceglie: due review in parallelo e fix in al massimo 3 round                                                                                                                                                                                                                                                                                                                     |
| 7     | Merge della PR                                               | Lo fa l'utente, alle condizioni della regola «Merge»                                                                                                                                                                                                                                                                                                                                                                          |
| 8     | `/trinity:workflow:5_remove-worktree <prefisso>+<ID-numeri>` | Rimuove worktree e branch ed esegue «Chiusura dopo il merge»                                                                                                                                                                                                                                                                                                                                                                  |

I passi 3–5 sono la catena dei lotti 7, 8b e 8c. Il lotto 8 ha saltato la review: l'utente era
assente e ha autorizzato il merge.

### Regole

- **Passo 0** (scelta dell'utente del 2026-11-18): prima del worktree, per ogni issue spiega in modo
  chiaro il problema, la causa, i dati misurati e le scelte aperte. Aggiungi un esempio (codice,
  sequenza di eventi o figura) quando l'esempio rende la spiegazione più chiara. Le domande della
  regola 14 vengono dopo il worktree, prima di `2_work-issue`.
- **Memoria nel piano**: aggiungi al piano di `2_work-issue` una sezione «Memoria consultata», come
  la riga «Percorso C letto» della regola 20. Scrivi nella sezione:
  - la query del recall in Hindsight (sezione «Hindsight») e i fatti utili trovati, con la data,
    oppure «nessun fatto utile». Vale anche un recall fatto prima nella stessa sessione, se la query
    copriva le issue del lotto;
  - i file di `memory/` aperti per il lotto, dai rimandi di `handoff.md` o di
    [memory/indice.md](memory/indice.md), e cosa dicono per queste issue. Apri sempre le sezioni di
    [memory/lezioni.md](memory/lezioni.md) che toccano il codice del lotto;
  - le pagine del bank che toccano il lotto, di solito «Decisions» e «Conventions» (sezione
    «Hindsight», «Pagine»), e cosa dicono per queste issue.

  Copia questi fatti nel prompt dei subagenti (sezione «Hindsight»).

- **Prima di una domanda all'utente** (regole 14 e 16): cerca la risposta in «Scelte di design
  chiuse» di [memory/lezioni.md](memory/lezioni.md) e nella pagina «Decisions» del bank (sezione
  «Hindsight», «Pagine»); se la sessione le ha già lette per il piano, usa quel testo senza
  rileggerle. Fai un recall sul tema della domanda solo se la domanda riguarda una scelta che
  potrebbe essere già stata fatta (una convenzione, una preferenza, un approccio già scartato) e i
  due file non rispondono. Non farlo per una scelta nuova, nata dai dati del lotto (misure, esiti di
  uno studio), né se un recall della sessione copriva già il tema. Se una scelta chiusa risponde già
  per questo caso, applicala e dillo all'utente in una riga, con la fonte. Se la memoria non
  risponde, o il caso è diverso da quello deciso, chiedi e scrivi nella domanda cosa hai trovato,
  oppure «niente in memoria».
- **Un lotto alla volta**: ogni lotto parte da `master` aggiornato, dopo il merge del lotto
  precedente.
- **Commit**: un commit per issue, Conventional Commits in inglese con scope (regola 15). Per ogni
  issue la spec che fallisce, il fix e la suite completa (regola 11). Se il gate segue subito il fix
  (ultima issue del lotto, ultimo fix di un round di review), la suite della regola 11 è la suite
  con la coverage del gate: non eseguire prima la suite senza coverage.
- **Diff prima del commit**: non rileggere per intero il diff del codice che hai scritto nella
  sessione, perché le modifiche sono già nel contesto. Per controllare file e perimetro bastano
  `git diff --stat origin/master` (commit e modifiche non committate) e `git status --short` (file
  nuovi); apri il diff di un solo file solo per un dubbio preciso. Il diff completo lo rileggono
  `2_work-simplify` e la review.
- **Piano e diff**: prima della PR, ogni voce di «Cosa cambia» e ogni decisione pubblicata su Linear
  ha la riga del diff che la realizza. Una voce mancante si corregge; una voce realizzata in modo
  diverso torna al piano, oppure l'utente conferma il testo nuovo e il commento su Linear si
  aggiorna. La tabella «voce → riga» va nel corpo della PR, e i commit successivi che toccano quelle
  righe la aggiornano (lotto 30).
- **Prima della PR e dopo ogni round di fix della review** (eccezioni in «Gate leggero»): suite
  completa con la coverage (vale come esecuzione in ordine normale: non ripeterla senza coverage),
  una suite in ordine casuale con un seme nuovo (`--order rand`: il seme lo sceglie rspec) e
  `bundle exec rubocop`. La CI controlla l'ordine casuale e la soglia della coverage: un controllo
  saltato in locale costa un giro di CI. Il gate si lancia con `.claude/scripts/gate` (gate leggero:
  `--light`), che in un worktree crea anche il link `notcurses/data`. Se la suite in ordine casuale
  fallisce, ripetila con lo stesso seme (`--rand N`), non con un seme nuovo: un altro seme può
  nascondere la dipendenza. Se il fallimento si ripete e riguarda spec che il lotto non tocca,
  fermati e chiedi all'utente (regola 16). Se il diff tocca grapheme o Unicode, esegui le spec
  cambiate anche con `.claude/scripts/spec31` (regola 21). Prova sulla superficie ogni consiglio
  nuovo nei messaggi d'errore, nello YARD o nel `CHANGELOG` (regola 22): elenca nel piano di
  `2_work-issue` i consigli e come provarli.
- **Fallimento inatteso**: quando una spec, il gate o la CI falliscono per un motivo che il diff non
  spiega, prima del debug apri [memory/punti-aperti.md](memory/punti-aperti.md) (spec instabili e
  difetti sospetti), la sezione «Test e coverage» di [memory/lezioni.md](memory/lezioni.md) e fai un
  recall sul sintomo (nome della spec, messaggio d'errore, job della CI). Se il fallimento è già
  noto, segui quello che dice la memoria; altrimenti vale il resto di questa regola e la regola 16.
- **Gate leggero**: alla fine di `2_work-simplify`, e dopo un round di fix della review che non
  cambia il comportamento (refactor, rinomine, commenti, YARD), esegui solo la suite con la coverage
  e `bundle exec rubocop`, senza la suite in ordine casuale: il codice è già passato da un gate
  completo, e la CI prova 5 ordini casuali. Usa il gate completo se il round cambia file in `spec/`:
  hook, `let!` e helper condivisi possono creare una dipendenza dall'ordine.
- **PR**: nel corpo scrivi `Fixes ICH-<n>` per ogni issue che la PR risolve, ognuno sulla sua riga.
  Per una issue del lotto che la PR non risolve usa `Refs ICH-<n>` (lotto 4: ICH-463). Non citare
  issue fuori dal lotto, neanche con `Refs`: l'automazione GitHub → Linear le sposta a In Progress.
  Dopo ogni evento della PR controlla lo stato delle issue in Linear.
- **CI**: prima della review e prima di chiedere il merge, segui la CI dell'ultimo commit spinto con
  `gh pr checks <n> --watch` (ICH-465: un job rosso è emerso solo nella review). Alla fine di
  `2_work-issue` non aspettarla: scrivi all'utente che la CI è in corso e non verificata, con il
  link della run, o che la run non c'è ancora. La run continua da sola: un push la cancella solo se
  è ancora in corso (`cancel-in-progress` in `.github/workflows/ci.yml`). All'inizio di
  `2_work-simplify` e prima del suo push guarda lo stato senza aspettare (`gh pr checks <n>`: exit 0
  verde, 8 in corso, altro rosso): se è rosso, fermati e mostralo. Segui la CI alla fine di
  `2_work-simplify`, anche se simplify non spinge niente, e dopo ogni push di fix della review. Se
  l'utente salta `2_work-simplify`, seguila all'inizio della review (`3_independent-review` o
  `4_review-fix-loop`) o quando chiede il merge; `2_work-verify` non la aspetta.
- **Merge**: chiedi il merge all'utente (regola 13) solo quando valgono tre condizioni: CI verde
  sull'ultimo commit della PR (regola 17), nessun `FAIL` o `BLOCKED` aperto del verify, nessun
  finding BLOCKER o HIGH aperto della review. Se un fix arrivato dopo il verify cambia quello che si
  vede (schermo, messaggi, consigli della regola 22), rilancia prima `2_work-verify` sull'ultimo
  commit. Il classificatore dei permessi blocca il merge fatto dal modello («Merge Without Review»)
  anche con il sì dell'utente: chiedi all'utente di eseguire `gh pr merge <n> --merge`. Dopo il
  merge Linear porta le issue a Done.
- **Acceptance criteria**: se un criterio si rivela sbagliato o impossibile, non cambiarlo da solo.
  Proponi il testo nuovo all'utente e, dopo la conferma, aggiorna la issue su Linear.
- **Review**: `4_review-fix-loop` lancia una review con `litellm-bridge:reviewer` e una con
  `trinity:reviewer`, con i modelli che indica il comando. Il comando crea le issue dei finding
  residui senza chiedere: in questo progetto chiedi prima la conferma all'utente (regola 16). Le
  istruzioni per i reviewer sono le regole 23 e 24 di [memory/regole.md](memory/regole.md).
- **Worktree**: `git worktree remove` rifiuta un worktree con il submodule inizializzato. In un
  worktree di lotto usa `--force` solo se il worktree ha in più il submodule `notcurses` e
  `git status` è vuoto (scelta dell'utente del 2026-11-08); negli altri casi chiedi conferma
  all'utente. Con il link di `notcurses/data` ([memory/ambiente.md](memory/ambiente.md)) il
  submodule nei worktree non serve. Nei worktree di review vale «Dopo il report» di
  `3_independent-review`, che vieta `--force`.

### Chiusura dopo il merge

`5_remove-worktree` esegue questa procedura dopo il merge, per intero e in ordine, senza aspettare
che l'utente la chieda. La chiusura si può eseguire anche da sola, senza `5_remove-worktree`, da una
sessione nel checkout principale: in questo caso porta prima `master` in pari con
`git pull --ff-only origin master`. Prima dei controlli e prima di scrivere, controlla che il
checkout principale sia su `master`, allineato a `origin/master`, e che `git status` sia vuoto: così
i controlli provano il codice di `origin/master`. Se una condizione manca, non scrivere e non
committare: segnala all'utente che la chiusura resta da fare.

1. Esegui su `master` i «Controlli finali» di [memory/fase-backlog.md](memory/fase-backlog.md),
   compresa la CI della PR e di `master`: con lo stesso albero fra il merge e l'ultimo commit della
   PR basta la CI della PR, e la run su `master` non si aspetta. Controlla in Linear che le issue
   del lotto siano a Done, oppure nello stato scelto con l'utente (lotto 4: ICH-463 in Blocked).
2. In `memory/bug-notcurses.md` i bug di notcurses nuovi del lotto, nella tabella della loro area
   (regola 11).
3. Le decisioni dell'utente del lotto in un commento sulla issue Linear (la skill permette
   `commentCreate`; `issueUpdate` è bloccato dal classificatore dei permessi). L'esito di review e
   verify in un commento sulla PR. Le lezioni durevoli nel file del tema in `memory/`.
4. In `memory/piano.md` togli il lotto da «Lotti» e metti le issue nuove in «Gruppi». In
   [memory/fase-backlog.md](memory/fase-backlog.md) aggiorna «Avanzamento».
5. Committa i file di `memory/` dei passi 2–4 con `docs(memory): lotto <n> ... [skip ci]`.
6. Fai il retain in Hindsight (sezione «Hindsight»).
7. Riscrivi [handoff.md](handoff.md) (sezione «Come scrivere handoff.md»).

### Come scrivere handoff.md

[handoff.md](handoff.md) dice solo cosa fare nella prossima sessione. Riscrivilo per intero quando
l'utente chiude la sessione e alla fine di «Chiusura dopo il merge». Scrivilo nel checkout
principale, su `master`: la sessione nuova legge quel file. Committalo da solo con
`docs(handoff): <stato in breve> [skip ci]` e fai il push. Se la sessione è in un worktree e non può
scrivere nel checkout principale, mostra all'utente il testo nuovo e chiedigli di salvarlo da una
sessione nel checkout principale. Tre sezioni:

- **Stato**: data, ultimo merge su `master` (PR e commit), lotto, branch, worktree e PR in corso,
  ultima suite: la CI di `master` sull'ultimo merge (run e esito), o quella dell'ultimo commit della
  PR quando il merge ha lo stesso albero, o l'ultimo gate se un lotto è in corso.
- **Prossimo passo**: passi numerati, con il comando da proporre all'utente. Il primo passo rimanda
  ai passi 1–5 di «Come riprendere il lavoro» e comincia con «Se non li hai già fatti»: i passi 1–5
  sono la preparazione, il passo 6 rimanda a questa lista.
- **Decisioni che servono all'utente**: le domande aperte, oppure «Nessuna».

Non scrivere in `handoff.md` la storia del lavoro (è in git, in Linear e nelle PR) né i fatti
durevoli (vanno in `memory/`).

## Memoria del progetto

- [memory/indice.md](memory/indice.md) è l'indice: un tema per file, una riga per file. Leggi
  l'indice e apri solo i file che servono.
- La memoria è un consiglio, non la fonte di verità: controlla ogni fatto mutabile su codice, test,
  git, CI e Linear. Fa eccezione [memory/regole.md](memory/regole.md): le sue regole sono
  vincolanti.
- Scrivi solo fatti durevoli e controllati sul codice o con un test.
- Aggiorna il file del tema e non creare duplicati. Per un tema nuovo crea un file e aggiungi la sua
  riga all'indice.
- Quando un fatto cambia, correggi la riga: la storia resta in git.
- La storia dei lotti sta in git, nelle PR e in Linear: `memory/` tiene solo fatti durevoli. Come
  leggere i file di storia rimossi è in [memory/indice.md](memory/indice.md), sezione «Fuori da
  `memory/`».
- Non scrivere in `memory/` il prossimo passo (va in `handoff.md`), le regole di lavoro (vanno in
  questo file) e i segreti. Le regole vincolanti stanno solo in `memory/regole.md`.
- Bug nuovi e lavoro futuro vanno in Linear, con la conferma dell'utente (regola 16). In
  [memory/punti-aperti.md](memory/punti-aperti.md) stanno solo i difetti sospetti che non sono
  ancora issue: quando un punto diventa una issue o si chiude, rimuovi la sua voce.

## Hindsight

Hindsight è la memoria a lungo termine tra le sessioni: tiene cause radice, decisioni, approcci
scartati e trappole che non stanno nel repository. Per il formato completo carica la skill
`trinity:hindsight`.

- Il bank è `notcursesruby`: lo shim MCP lo ricava dal remote `origin`. Usa i tool
  `mcp__hindsight__*`, non comandi shell. L'unica eccezione è la lettura completa di un periodo con
  `curl` in GET, descritta nella skill.
- Recall e retain automatici sono spenti: li chiami tu. All'avvio un hook mostra le pagine di
  conoscenza del bank: sono un consiglio, come il recall.
- **Recall** (`mcp__hindsight__recall`) all'inizio di ogni lotto, con una query sulle issue, sul
  codice e sui componenti del lotto; alla ripresa solo nei casi del passo 4 di «Come riprendere il
  lavoro». Riportane l'esito nel piano di `2_work-issue` (regola «Memoria nel piano»):

  ```json
  {
    "query": "<issue, file e componenti del lotto>",
    "budget": "high",
    "tags": ["claude-code", "repo:notcursesruby"],
    "tags_match": "any"
  }
  ```

  Fai un recall anche davanti a un fallimento inatteso (regola «Fallimento inatteso»), con una query
  sul sintomo, e prima di una domanda all'utente solo nei casi della regola «Prima di una domanda
  all'utente», con una query sul tema della domanda.

- **Pagine**: all'avvio l'hook mostra solo «Apprendimenti ricorrenti e criticità». Le altre pagine
  del bank si leggono con `mcp__hindsight__get_page` e il loro id:

  | Pagina       | `page_id`                             |
  | ------------ | ------------------------------------- |
  | Decisions    | `kp-c3dd7611dd4241e59f78a2f4c5bef7b7` |
  | Conventions  | `kp-6f61308e979c4ac9af6a7bdd04380674` |
  | Feature Work | `kp-aff9265353e44ad59becc8c348866568` |
  | Components   | `kp-fd4bf1b142474195ae2cc71a7a9d02c4` |
  | Concepts     | `kp-28fe77ea68e142ac9bdc3db7505fc546` |

  Se `get_page` risponde che la pagina non esiste, trova l'id con `mcp__hindsight__search_pages` e
  correggi questa tabella. È testo già sintetizzato, senza chiamate LLM; come il recall, è un
  consiglio da controllare sul codice.

- **Retain** (`mcp__hindsight__retain`) al passo 6 della chiusura e alla fine di ogni task
  significativo fuori dai lotti: cause radice, correzioni (file e metodo), decisioni dell'utente con
  la motivazione, approcci scartati e trappole delle spec. Il retain è asincrono: restituisce un
  `operation_id`, e i fatti diventano cercabili quando l'estrazione finisce.
  - `context`: una sola riga, che inizia con `Claude Code riferisce il proprio lavoro:` e nomina il
    dominio, per esempio
    `Claude Code riferisce il proprio lavoro: notcursesruby, lotto 8c delle issue in Backlog (init con un terminale muto)`.
  - `content`: testo ricco e concreto, in italiano, in forma attiva, con soggetto `Claude Code`.
    Comandi, path, nomi di metodi e di funzioni C, hash e numeri di issue restano alla lettera.
  - `tags`: `["claude-code", "repo:notcursesruby"]`. Aggiungi `branch:<nome>` solo per un fatto
    valido su un solo branch; per un fatto valido in tutti i progetti usa solo `claude-code`. Nessun
    altro tag.
- Non salvare segreti, stato della sessione, output grezzo dei tool, fatti già nel codice o nella
  storia git, o regole già scritte in questo file o in `memory/regole.md`.
- **Reflect** (`mcp__hindsight__reflect`) quando serve una sintesi o un giudizio su molte memorie,
  non un fatto singolo:
  - negli studi di design (per esempio ICH-601 e ICH-602), prima del passo 0, per mettere insieme
    misure, decisioni e approcci scartati;
  - quando l'utente chiede un approfondimento più esaustivo («cosa sai di…», «ricostruisci tutto
    su…»), dopo le ricerche larghe e mirate di `references/consultare-memoria.md` della skill
    `trinity:hindsight`.

  ```json
  {
    "query": "<domanda>",
    "context": "<perché serve>",
    "budget": "mid",
    "max_tokens": 2000,
    "tags": ["claude-code", "repo:notcursesruby"],
    "tags_match": "any"
  }
  ```

  Fai sempre prima il recall: reflect costa più chiamate LLM. Confronta la risposta con i fatti dei
  recall: reflect mette ordine, non aggiunge fatti. Controlla sul codice ogni fatto mutabile. Per un
  fatto singolo bastano recall e pagine.

- I subagenti non leggono Hindsight: copia nel loro prompt i fatti utili, con la data o la fonte.
- Se il server non risponde, prosegui e dillo in una riga.
