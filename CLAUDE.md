# CLAUDE.md — notcursesruby

notcursesruby è il binding Ruby completo di notcurses 3.0.18, in Ruby puro sulla gem `ffi`: layer
FFI raw, wrapper idiomatico e framework `Notcurses::UI`. 

## Struttura delle cartelle

<!-- prettier-ignore -->
| Percorso | Contenuto |
|---|---|
| `lib/notcurses/ffi/`, `lib/notcurses/ffi.rb` | Fase 1, layer FFI raw (`Notcurses::FFI`): cambialo solo con l'approvazione dell'utente (regola 1) |
| `lib/notcurses/` | Fase 2, wrapper idiomatico: `Context`, `Plane`, `Visual`, `Direct`, `Cell`, `Guard`, `Util` e gli altri |
| `lib/notcurses/widgets/` | Widget di notcurses: `Reader`, `Menu`, `Tree`, `Tabbed`, `Plot` e gli altri |
| `lib/notcurses/ui/` | Fase 3, framework `Notcurses::UI`: `EventLoop`, `App`, contenitori, `Dialog`, `TextInput` e gli altri componenti |
| `spec/` | Suite RSpec: unità in `spec/notcurses/`, pty in `spec/integration/`, prove grafiche in `spec/graphics/` (`NC_GRAPHICS=1`), helper in `spec/support/` |
| `examples/` | `demo.rb`, nel pacchetto della gem |
| `benchmark/` | `plane_writes.rb`: scritture di `Plane` contro la FFI diretta (ICH-594); `fiber/`: thread di `Notcurses::UI` contro Fiber (studio ICH-600); `ractor/`: calcolo in Ractor contro `Thread` e handler (studio ICH-601); `gvl/`: scritture sul terminale con e senza GVL, su un terminale lento (studio ICH-602). Fuori dal pacchetto della gem |
| `bin/` | Script del progetto, fuori dal pacchetto della gem. `gate`: gate prima della PR, cioè suite con la coverage e in ordine casuale in parallelo, ognuna in 2 processi, RuboCop, link `notcurses/data` in un worktree. `pspec`: la suite divisa in processi paralleli con i tempi di `spec/support/spec_times.tsv` (4 nella CI e nella suite intera di `mutate`), coverage unita. `spec31`: spec con Ruby 3.1.7 (regola 21). `mutate`: mutanti di un fix da una lista YAML (regola 28) |
| `notcurses/` | Submodule: sorgenti C di notcurses 3.0.18, per leggere i percorsi C (regola 20) |
| `libnotcurses-sys/` | Submodule: binding Rust di notcurses, riferimento della Fase 1 |
| `.github/workflows/ci.yml` | CI: matrice Ruby 3.1–4.0 in un container Arch Linux |
| `handoff.md` | Cosa fare nella prossima sessione |
| `memory/` | Memoria del progetto, con l'indice in `memory/indice.md` |
| `CHANGELOG.md` | Una voce per ogni fix in `[Unreleased]` (regola 11); al rilascio le voci passano sotto la versione (sezione «Rilascio») |
| `hindsight.config.json` | Missioni e pagine del bank Hindsight del progetto |
| `.claude/skills/` | Skill del progetto: `notcurses-man` (man page e header di notcurses), `verify` (terminale headless `ncvt` e script `screen`), `chiusura-lotto` (chiusura dopo il merge e `handoff.md`), `hindsight-notcursesruby` (retain e reflect), `context7-mcp` |
| `.claude/rules/context7.md` | Quando usare Context7 |
| `.claude/worktrees/` | Worktree del workflow: dei lotti, creati da `1_create-worktree`, e delle review (`review+…`, temporanei e senza branch), creati da `3_independent-review` e `4_review-fix-loop` |

## Come riprendere il lavoro

Quando l'utente chiede di riprendere:

1. Controlla di essere nel checkout principale su `master`. Se sei su un altro branch o in un
   worktree, fermati e chiedi all'utente.
2. Porta `master` in pari con `git pull --ff-only origin master`.
3. Leggi [handoff.md](handoff.md) per intero. Confronta lo stato che descrive con git, la CI e
   Linear: se non coincide, vale lo stato reale; dillo all'utente in una riga.
4. Se il prossimo passo apre un lotto nuovo (il passo 0 di una issue o `2_work-issue`), fai il
   recall in Hindsight sulle issue del lotto (sezione «Hindsight»). Se il prossimo
   passo chiude un lotto o ne controlla la chiusura, non fare il recall: per sapere se il retain del
   lotto è stato fatto basta `mcp__hindsight__list_operations` con `{"type": "retain", "limit": 5}`,
   e i fatti del retain si prendono dal commit della memoria e dalla PR. Negli altri casi fai il
   recall solo se il prossimo passo ne ha bisogno.
5. Leggi per intero [memory/regole.md](memory/regole.md) e la coda in
   [memory/piano.md](memory/piano.md). Apri gli altri file solo quando `handoff.md` li cita per il
   lotto, oppure cerca il tema in [memory/indice.md](memory/indice.md) se ti serve altro. La storia
   dei lotti sta in git, nelle PR e in Linear.
6. Esegui il prossimo passo dello stato reale. Di solito è il «Prossimo passo» di `handoff.md`. Se
   al passo 3 lo stato non coincide, ricavalo dallo stato reale: per esempio, con il worktree del
   lotto già creato, il passo del workflow che segue.

## Workflow di un lotto

Un lotto è un gruppo di issue risolte insieme, con un solo worktree, un solo branch e una sola PR.
Le issue sono nel progetto Linear `notcursesruby` (team `ICH`): per leggerle e cambiarle usa la skill
`trinity:linear`. Questi file di `memory/` servono al workflow:

- [memory/piano.md](memory/piano.md): l'ordine dei lotti e i gruppi di issue.
- [memory/fase-backlog.md](memory/fase-backlog.md): i criteri per comporre un lotto e le note delle
  issue senza lotto.
- [memory/regole.md](memory/regole.md): le regole vincolanti. Leggile per intero prima di
  `2_work-issue`. Le regole valgono come quelle di questo file, anche per le review.
- [memory/comandi.md](memory/comandi.md): i comandi di suite, coverage, mutanti, script di prova,
  RuboCop, CI e Linear.

### Comandi

L'utente lancia i comandi della tabella: il modello non può invocarli. Proponi il comando con i suoi
argomenti in un blocco di codice e fermati. `<ID...>` sono gli ID delle issue del lotto, nell'ordine
di `memory/piano.md`. I passi 2–6 trovano il worktree da quegli ID, quindi passali sempre nello
stesso ordine; il passo 8 usa invece il nome del worktree (`<prefisso>+<ID-numeri>`).

<!-- prettier-ignore -->
| Passo | Comando | Cosa fa |
|---|---|---|
| 0 | — | Spiega all'utente le issue del lotto (regola del workflow «Passo 0»), poi proponi il passo 1 |
| 1 | `/trinity:workflow:1_create-worktree master <ID...>` | Crea il branch `<prefisso>/<ID-numeri>` (per esempio `bug/ICH-582-586`) e il worktree in `.claude/worktrees/` |
| 2 | `/trinity:workflow:2_work-issue <ID...>` | Porta le issue a In Progress, scrive il piano, implementa e apre la PR, senza merge |
| 3 | `/trinity:workflow:2_work-simplify <ID...>` | Semplifica il codice della PR |
| 4 | `/trinity:workflow:2_work-verify <ID...>` | Prova la PR su un terminale headless con `ncvt` (skill `.claude/skills/verify/`) |
| 5 | `/trinity:workflow:3_independent-review <ID...> model=<reviewer> verify=<verify>` | Review avversaria in sola lettura, con reviewer e verify passati sempre per esteso: di solito `model=fable-high verify=deepseek` (l'ex `soft`), per modifiche più delicate `model=fable-xhigh verify=gpt-sol-high` (l'ex `hard`). Con dei finding, correggi quelli che sceglie l'utente, poi chiedi all'utente di rilanciare lo stesso comando, con gli stessi `model=` e `verify=`, per la review mirata: nel prompt del reviewer elenca i finding del primo giro e i commit che li correggono e chiedi di concentrare l'analisi su quei commit; il changeset resta tutta la PR |
| 6 | `/trinity:workflow:4_review-fix-loop <ID...> [round=N] [model=…] [model2=…] [lastcheck=…]` | Al posto della review mirata, se l'utente lo sceglie: due review in parallelo e fix in al massimo 3 round (o `round=N`, da 1 a 5). Gli argomenti facoltativi cambiano reviewer e verify delle due review e il modello del round finale sul diff dei fix; senza, valgono quelli del comando |
| 7 | Merge della PR | Lo fa l'utente, alle condizioni della regola del workflow «Merge» |
| 8 | `/trinity:workflow:5_remove-worktree <prefisso>+<ID-numeri>` | Rimuove worktree e branch ed esegue la chiusura di `.claude/skills/chiusura-lotto/SKILL.md` |
| — | `/trinity:github-pr-release` | Rilascio: fuori dai lotti, solo quando l'utente lo chiede (sezione «Rilascio») |

### Regole del workflow

Queste regole hanno un nome (regola del workflow «Merge»); le regole con un numero (regola 14)
sono in [memory/regole.md](memory/regole.md).

- **Passo 0**: prima del worktree, per ogni issue spiega in modo chiaro il problema, la causa, i dati
  misurati e le scelte aperte. Aggiungi un esempio (codice, sequenza di eventi o figura) quando
  l'esempio rende la spiegazione più chiara. Al passo 0 non fare le domande sulle scelte aperte: le
  fai dentro `2_work-issue`, prima del piano.
- **Memoria nel piano**: aggiungi al piano di `2_work-issue` una sezione «Memoria consultata».
  Scrivi nella sezione:
  - la query del recall in Hindsight (sezione «Hindsight») e i fatti utili trovati, con la data,
    oppure «nessun fatto utile». Vale anche un recall fatto prima nella stessa sessione, se la query
    copriva le issue del lotto;
  - i file di `memory/` aperti per il lotto, dai rimandi di `handoff.md` o di
    [memory/indice.md](memory/indice.md), e cosa dicono per queste issue. Apri sempre le sezioni di
    [memory/lezioni.md](memory/lezioni.md) che toccano il codice del lotto;
  - le pagine del bank che toccano il lotto, di solito «Decisions» e «Conventions» (sezione
    «Hindsight», «Pagine»), e cosa dicono per queste issue.

  Copia questi fatti nel prompt dei subagenti (sezione «Hindsight»).

- **Prima di una domanda all'utente** (regole 14 e 16): controlla se la memoria risponde già.
  1. Cerca la risposta in «Scelte di design chiuse» di [memory/lezioni.md](memory/lezioni.md) e
     nelle pagine «Decisions» e «Conventions» del bank (sezione «Hindsight», «Pagine»). Se la
     sessione le ha già lette per il piano, usa quel testo.
  2. Se queste fonti non rispondono, fai un recall sul tema della domanda. Salta il recall per una
     scelta nuova, nata dai dati del lotto (misure, esiti di uno studio), e quando un recall della
     sessione copriva già il tema.
  3. Se una scelta chiusa risponde per questo caso, applicala e dillo all'utente in una riga, con la
     fonte. Altrimenti chiedi, e scrivi nella domanda cosa hai trovato oppure «niente in memoria».
- **Un lotto alla volta**: apri un lotto solo dopo il merge del precedente, da `master` aggiornato.
- **Implementazione con `implementer`** (prevale sulla sezione «Implementazione» di `2_work-issue`):
  1. Nel piano di `2_work-issue` scrivi una riga «Chi implementa», così l'utente può cambiarla
     prima dell'ok: `litellm-bridge:implementer`, «sessione (<motivo>)» oppure «sessione per
     <parte>, `litellm-bridge:implementer` per il resto».
  2. La sessione implementa da sé le modifiche molto complesse, ad alto impatto o su codice delicato
     (FFI e lifetime, concorrenza, GVL e Ractor, macchine a stati, segnali e lifecycle, sicurezza,
     refactor architetturali, cambi d'API non meccanici). Implementa da sé anche le modifiche
     minime, dove l'handoff costa quanto farle. Se solo una parte è delicata, la sessione tiene
     quella parte e delega il resto (spec, wrapper Ruby, documentazione).
  3. Tutto il resto va a `litellm-bridge:implementer`, dopo l'ok sul piano. Non scegliere il
     modello, né con il parametro `model` né con una riga `[litellm-model: …]`: vale il default
     dell'agente, oggi DeepSeek Flash max. Delega unità coerenti di codice e test, un agente per
     issue o parte indipendente, in parallelo se non toccano gli stessi file. Nel prompt copia le
     regole di [memory/regole.md](memory/regole.md) che toccano la issue e i comandi di
     [memory/comandi.md](memory/comandi.md).
  4. `trinity:fast-worker` serve solo per piccoli edit meccanici o puntuali.
  5. Il codice del subagente non è nel tuo contesto: rileggi sempre il suo diff contro il piano
     (eccezione alla regola del workflow «Diff prima del commit»). Per difetti grandi continua lo
     stesso subagente con `SendMessage`, che conserva contesto e cache; per difetti piccoli
     correggi tu.
- **Commit**: un commit non mescola due issue; una issue può avere più commit (fix, spec,
  refactor). I messaggi seguono Conventional Commits, in inglese e con scope (regola 15). Per ogni
  issue: prima la spec che fallisce, poi il fix, poi la suite completa (regola 11). Se il gate segue
  subito il fix (ultima issue del lotto), la suite della regola 11 è quella con la coverage del gate:
  non eseguire prima la suite senza coverage. Per un round di fix della review vale «Dopo un round di
  fix della review».
- **`[skip ci]`**: solo nel messaggio di un commit di sola documentazione o memoria. Su un branch di
  PR GitHub guarda solo l'ultimo commit: con `[skip ci]` lì la CI non parte per tutto il push,
  anche per i commit con codice. Se il push contiene codice, il suo ultimo commit non ha
  `[skip ci]`, anche quando cambia solo documenti (lotto 39: il commit di memoria che chiudeva i
  fix della review l'aveva, e la CI dei fix non sarebbe partita).
- **Diff prima del commit**: non rileggere per intero il diff del codice che hai scritto nella
  sessione, perché le modifiche sono già nel contesto. Per controllare file e perimetro bastano
  `git diff --stat origin/master` (commit e modifiche non committate) e `git status --short` (file
  nuovi); apri il diff di un solo file solo per un dubbio preciso. Il diff completo lo rileggono
  `2_work-simplify` e la review.
- **Piano e diff**: prima della PR, ogni voce del piano approvato (requisiti e modifiche previste) e
  ogni decisione pubblicata su Linear ha il punto del diff che la realizza. Una voce mancante si
  corregge; una voce realizzata in modo diverso torna al piano, oppure l'utente conferma il testo
  nuovo e il commento su Linear si aggiorna. La tabella «voce → punto» va nel corpo della PR e cita
  file e nome, senza numeri di riga: il metodo o la costante (`Plane#putstr`, `bin/mutate`
  `judge_failures`) e la spec con la sua descrizione (`spec/mutate_spec.rb` «dà ERROR se…»). Un
  numero di riga solo per un punto senza nome, per esempio una chiave di configurazione. I commit
  successivi aggiornano la tabella solo se rinominano, spostano in un altro file o tolgono un punto
  citato (lotto 39: con i numeri di riga la tabella andava ricalcolata a ogni commit).
- **Mutanti**: per i fix della regola 28, il piano di `2_work-issue` elenca i mutanti e
  `bin/mutate` li esegue prima della PR; la PR riporta i mutanti fermati sul totale.
- **Script di `bin/`**: se il lotto aggiunge o cambia uno script di `bin/`, il piano di
  `2_work-issue` elenca i casi della «Checklist di uno script di `bin/`» della skill `verify` che lo
  script incontra, ognuno con la sua spec.
- **Prima della PR** (eccezione in «Gate leggero»): suite
  completa con la coverage (vale come esecuzione in ordine normale: non ripeterla senza coverage),
  una suite in ordine casuale con un seme nuovo (`--order rand`: il seme lo sceglie rspec) e
  `bundle exec rubocop`. La CI controlla l'ordine casuale e la soglia della coverage: un controllo
  saltato in locale costa un giro di CI. Il gate si lancia con `bin/gate` (gate leggero:
  `--light`), che in un worktree crea anche il link `notcurses/data`. Se la suite in ordine casuale
  fallisce, ripetila con lo stesso seme (`--rand N`), non con un seme nuovo: un altro seme può
  nascondere la dipendenza. Se il fallimento si ripete e riguarda spec che il lotto non tocca,
  fermati e chiedi all'utente (regola 16). Se il diff tocca grapheme o Unicode, esegui le spec
  cambiate anche con `bin/spec31` (regola 21). Prova sulla superficie ogni consiglio
  nuovo nei messaggi d'errore, nello YARD o nel `CHANGELOG` (regola 22): elenca nel piano di
  `2_work-issue` i consigli e come provarli.
- **Dopo un round di fix della review** (scelta dell'utente del 2026-12-13): niente gate locale. In locale
  esegui le spec dei file del diff del round e quelle del codice che li usa (come la regola 24),
  `bin/mutate` sui mutanti dei fix con un confine (regola 28), `bin/spec31` se il round tocca grapheme
  o Unicode (regola 21) e `bundle exec rubocop`; poi fai il push. Il gate del round è la CI (suite con
  la coverage e 5 ordini casuali): seguila come dice la regola «CI», insieme alla review successiva e
  fino alla fine prima del merge. Se la CI è rossa, vale «Fallimento inatteso».
- **Fallimento inatteso**: quando una spec, il gate o la CI falliscono per un motivo che il diff non
  spiega, prima del debug apri [memory/punti-aperti.md](memory/punti-aperti.md) (spec instabili e
  difetti sospetti), la sezione «Test e coverage» di [memory/lezioni.md](memory/lezioni.md) e fai un
  recall sul sintomo (nome della spec, messaggio d'errore, job della CI). Se il fallimento è già
  noto, segui quello che dice la memoria; altrimenti applica la regola del gate sopra (ripetizione
  con `--rand N`) e la regola 16.
- **Gate leggero**: alla fine di `2_work-simplify` esegui solo la suite con la coverage
  e `bundle exec rubocop`, senza la suite in ordine casuale: il codice è già passato da un gate
  completo, e la CI prova 5 ordini casuali. Usa il gate completo se la modifica cambia file in `spec/`:
  hook, `let!` e helper condivisi possono creare una dipendenza dall'ordine.
- **PR**: nel corpo scrivi `Fixes ICH-<n>` per ogni issue che la PR risolve, ognuno sulla sua riga.
  Per una issue del lotto che la PR non risolve usa `Refs ICH-<n>`. Non citare issue fuori dal
  lotto, neanche con `Refs`: l'automazione GitHub → Linear le sposta a In Progress. Dopo ogni evento
  della PR controlla lo stato delle issue in Linear.
- **CI** (scelta dell'utente del 2026-12-13: la review parte insieme alla CI): dopo un push non aspettare
  la CI per chiudere il comando, alla fine di `2_work-issue`, di `2_work-simplify` e dei fix di verify
  o di review. Scrivi all'utente che la CI è in corso e non verificata, con il link della run, o che
  la run non c'è ancora. La run continua da sola: un push la cancella solo se è ancora in corso
  (`cancel-in-progress` in `.github/workflows/ci.yml`). All'inizio di `2_work-simplify` e prima del
  suo push guarda lo stato senza aspettare (`gh pr checks <n>`: exit 0 verde, 8 in corso, 1 se un
  check è rosso oppure se la run non è ancora partita): se un check è rosso, fermati e mostralo; se
  la run non c'è ancora, prosegui. All'inizio della review (`3_independent-review` o
  `4_review-fix-loop`) lancia subito il reviewer e intanto segui la CI in background con
  `gh pr checks <n> --watch`. Prima di mostrare il report della review guarda l'esito: un check
  rosso va nel report insieme ai finding, e il round di fix lo corregge (regola «Fallimento
  inatteso»). Prima di chiedere il merge segui la CI fino alla fine. `2_work-verify` non la aspetta.
- **Merge**: chiedi il merge all'utente (regola 13) solo quando valgono tre condizioni: CI verde
  sull'ultimo commit della PR (regola 17), nessun `FAIL` o `BLOCKED` aperto del verify, nessun
  finding BLOCKER o HIGH aperto della review. Se un fix arrivato dopo il verify cambia quello che si
  vede (schermo, messaggi, consigli della regola 22), rilancia prima `2_work-verify` sull'ultimo
  commit. Nel lavoro interattivo nessun comando attiva l'auto-merge, e il classificatore dei permessi
  blocca il merge fatto dal modello («Merge Without Review») anche con il sì dell'utente: chiedi
  all'utente di eseguire `gh pr merge <n> --merge`. Questa richiesta prevale su «Non proporre comandi
  di merge» di `3_independent-review` e `4_review-fix-loop`. Dopo il merge Linear porta le issue a
  Done.
- **Acceptance criteria**: se un criterio si rivela sbagliato o impossibile, non cambiarlo da solo.
  Proponi il testo nuovo all'utente e, dopo la conferma, aggiorna la issue su Linear.
- **Review di una macchina a stati** (scelta dell'utente del 2026-12-13): se il lotto aggiunge o cambia una macchina
  a stati, la prima review è `4_review-fix-loop`, al posto di `3_independent-review` (lotto 40: 3 giri di fix con la
  review mirata).
- **Review**: `4_review-fix-loop` lancia di default una review con `trinity:reviewer` (Fable) e una
  con `litellm-bridge:reviewer` (GPT); `model=`, `model2=` e `lastcheck=` cambiano i modelli. Il
  comando crea le issue dei finding residui senza chiedere: in questo progetto chiedi prima la
  conferma all'utente (regola 16). Le istruzioni per i reviewer sono le regole 23 e 24 di
  [memory/regole.md](memory/regole.md).
- **Worktree**: `git worktree remove` rifiuta un worktree con il submodule inizializzato. In un
  worktree di lotto usa `--force` solo se il worktree ha in più il submodule `notcurses` e
  `git status` è vuoto (scelta dell'utente del 2026-11-08); negli altri casi chiedi conferma
  all'utente. Con il link di `notcurses/data` ([memory/ambiente.md](memory/ambiente.md)) il
  submodule nei worktree non serve. Nei worktree di review rimuovi con `git worktree remove`,
  senza `--force`.

### Chiusura del lotto e handoff.md

Dopo il merge della PR, `5_remove-worktree` esegue la procedura di chiusura di
`.claude/skills/chiusura-lotto/SKILL.md`: leggi il file per intero ed eseguila in ordine, senza
aspettare che l'utente la chieda. Leggi lo stesso file per riscrivere [handoff.md](handoff.md)
quando l'utente chiude la sessione.

## Rilascio

Un rilascio non fa parte del workflow di un lotto: parte solo quando l'utente lo chiede, con
«rilascia» o con `/trinity:github-pr-release`, da `master` e senza lotti aperti. Lo guida la skill
`trinity:github-pr-release`, con lo script `git bumpversion` (`scripts/bin/git-bumpversion.mjs` di
Trinity, collegato nel PATH come `git-bumpversion`).

- **Voci**: le scrive ogni lotto in `[Unreleased]` di [CHANGELOG.md](CHANGELOG.md) (regola 11), in
  inglese (regola 15), sotto `Added`, `Changed`, `Removed`, `Fixed` o `Known limitations`. Non si
  generano dai commit. `git bumpversion --publish` copia la sezione della versione nelle note della
  GitHub Release. Le citazioni (messaggi d'errore del wrapper, anche in italiano, e di altre
  librerie) restano alla lettera tra virgolette ASCII `"…"`, e i decimali hanno il punto.
- **Numero**: `git bumpversion --dry-run` lo propone dai tipi dei commit dopo l'ultimo tag: un
  `feat` porta al MINOR, il resto al PATCH, e in `0.x` anche un cambio incompatibile porta al
  MINOR. Lo conferma l'utente (regola 13). La versione sta solo in `lib/notcurses/version.rb`.
- **Prima del bump**: CI di `master` verde sull'ultimo commit con codice, `git status` vuoto.
- **Bump**: `git bumpversion <X.Y.Z>` aggiorna versione e changelog, crea il commit
  `chore(release): X.Y.Z` e il tag `vX.Y.Z`, tutto in locale. Poi esegui
  `bundle exec rspec spec/gemspec_spec.rb`: controlla che la versione e la prima voce del
  changelog coincidano.
- **Pubblicazione**: `git bumpversion --publish` fa il push di `master` e del tag, crea la GitHub
  Release con le voci della versione e il tag `vX.Y.Z` avvia `.github/workflows/release.yml`, che
  pubblica la gem su RubyGems.org con il trusted publisher. Serve una seconda conferma esplicita
  dell'utente (regola 13). Il commit di bump contiene codice: non ha `[skip ci]`, e dopo il push
  la CI di `master` e la run `Release` del tag si seguono fino alla fine. Se il classificatore
  dei permessi blocca il push, lo lancia l'utente.
- **Firma**: la gem è firmata con la chiave privata indicata da `ENV["GEM_SIGNING_KEY"]` e il
  certificato pubblico `certs/gems.pem`, pubblicato su https://ichelema.it/gems.pem. In CI sono i
  secret `GEM_SIGNING_KEY` e `GEM_PRIVATE_KEY_PASSPHRASE`; la chiave privata non sta nel repository.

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
- La storia dei lotti sta in git, nelle PR e in Linear: `memory/` tiene solo fatti durevoli.
- Non scrivere in `memory/` il prossimo passo (va in `handoff.md`), le procedure del workflow (vanno
  in questo file) e i segreti. Le regole numerate su codice, API, test e qualità stanno solo in
  `memory/regole.md`.
- Bug nuovi e lavoro futuro vanno in Linear, con la conferma dell'utente (regola 16). In
  [memory/punti-aperti.md](memory/punti-aperti.md) stanno solo i difetti sospetti che non sono
  ancora issue: quando un punto diventa una issue o si chiude, rimuovi la sua voce.

## Hindsight

Hindsight è la memoria a lungo termine tra le sessioni: tiene cause radice, decisioni, approcci
scartati e trappole che non stanno nel repository. Per il formato completo carica la skill
`trinity:hindsight`.

- Il bank è `notcursesruby`: lo shim MCP lo ricava dal remote `origin`. Usa i tool
  `mcp__hindsight__*`, non comandi shell. Le eccezioni sono due: la lettura completa di un periodo
  con `curl` in GET, descritta nella skill, e la configurazione del bank (punto «Configurazione»).
- Recall e retain automatici sono spenti: li chiami tu. All'avvio un hook mostra solo il mental
  model «Apprendimenti ricorrenti e criticità»: è un consiglio, come il recall.
- **Recall** (`mcp__hindsight__recall`) all'inizio di ogni lotto, con una query sulle issue, sul
  codice e sui componenti del lotto; alla ripresa solo nei casi del passo 4 di «Come riprendere il
  lavoro». Riportane l'esito nel piano di `2_work-issue` (regola del workflow «Memoria nel
  piano»):

  ```json
  {
    "query": "<issue, file e componenti del lotto>",
    "budget": "high",
    "tags": ["claude-code", "repo:notcursesruby"],
    "tags_match": "any"
  }
  ```

  Fai un recall anche davanti a un fallimento inatteso (regola del workflow «Fallimento inatteso»),
  con una query sul sintomo, e prima di una domanda all'utente solo nei casi della regola del
  workflow «Prima di una domanda all'utente», con una query sul tema della domanda.

- **Pagine**: le 5 pagine di conoscenza del bank non vengono iniettate all'avvio; si leggono con
  `mcp__hindsight__get_page` e il loro id:

  <!-- prettier-ignore -->
  | Pagina | `page_id` |
  |---|---|
  | Decisions | `kp-c3dd7611dd4241e59f78a2f4c5bef7b7` |
  | Conventions | `kp-6f61308e979c4ac9af6a7bdd04380674` |
  | Feature Work | `kp-aff9265353e44ad59becc8c348866568` |
  | Components | `kp-fd4bf1b142474195ae2cc71a7a9d02c4` |
  | Concepts | `kp-28fe77ea68e142ac9bdc3db7505fc546` |

  Se `get_page` risponde che la pagina non esiste, trova l'id con `mcp__hindsight__search_pages` e
  correggi questa tabella. È testo già sintetizzato, senza chiamate LLM; come il recall, è un
  consiglio da controllare sul codice.

- **Retain e reflect**: il retain (`mcp__hindsight__retain`) al passo 6 della chiusura e alla fine
  di ogni task significativo fuori dai lotti; il reflect (`mcp__hindsight__reflect`) negli studi di
  design e negli approfondimenti chiesti dall'utente. Prima di chiamarli leggi
  `.claude/skills/hindsight-notcursesruby/SKILL.md`: formato di `context`, `content` e `tags`, cosa
  non salvare e quando il reflect serve.
- **Configurazione**: `hindsight.config.json` non arriva da solo nel bank. Dopo ogni modifica del
  file applicala al bank come dice «Configurazione del bank» di
  `.claude/skills/hindsight-notcursesruby/SKILL.md`.
- I subagenti non leggono Hindsight: copia nel loro prompt i fatti utili, con la data o la fonte.
- Se il server non risponde, prosegui e dillo in una riga.
