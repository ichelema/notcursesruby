# Comandi

Esegui i comandi dalla radice del checkout o del worktree. `S` è il percorso assoluto dello scratchpad della sessione,
scritto nel prompt di sistema: assegnalo a mano. Non esiste una variabile `$SCRATCHPAD`. L'uso di `bin/gate`,
`bin/pspec`, `bin/spec31`, `bin/mutate` e `.claude/skills/verify/screen` è nell'intestazione di ogni script.

## Suite e coverage

```sh
# gate prima della PR (CLAUDE.md, «Prima della PR»): lancialo in background, dura circa 4 minuti
bin/gate
bin/gate --light   # gate leggero (CLAUDE.md, «Gate leggero»)
bin/gate --rand N  # ripete da sola, in serie, la suite casuale rossa con lo stesso seme

# fuori dal gate, la suite intera in 4 processi: dopo un fix seguito da altro codice prima del gate (regola 11)
TERM=xterm-256color COLORTERM=truecolor LANG=C.UTF-8 LC_ALL=C.UTF-8 bin/pspec < /dev/null
TERM=xterm-256color COLORTERM=truecolor LANG=C.UTF-8 LC_ALL=C.UTF-8 bin/pspec --coverage < /dev/null
TERM=xterm-256color COLORTERM=truecolor LANG=C.UTF-8 LC_ALL=C.UTF-8 bin/pspec --order rand < /dev/null
# riscrive spec/support/spec_times.tsv, solo se la corsa è verde: quando pspec elenca file senza tempo
TERM=xterm-256color COLORTERM=truecolor LANG=C.UTF-8 LC_ALL=C.UTF-8 bin/pspec --write-times < /dev/null

# il diff tocca grapheme o Unicode? Se sì, esegui le spec cambiate anche con Ruby 3.1.7 (regola 21)
git diff origin/master...HEAD | grep -E 'grapheme|\\X|\\p\{|unicode_normalize|strwidth|\\u[0-9A-Fa-f{]'
bin/spec31 spec/...

# Ruby 3.4.12 senza bundle (ffi e rspec in ~/.claude/tmp/gems34): per un comportamento di Ruby che cambia fra 3.1
# e 4.0, e per provare che una spec nuova fallisce con la lib di master (regola 11; con bundle exec la spec passava
# anche su master). rspec mette in testa al load path lib/ e spec/ della directory corrente: lancia il comando dalla
# radice del checkout da provare, oppure da una directory senza lib/ con -I <lib> e --default-path <checkout>/spec
G=$HOME/.claude/tmp/gems34
env GEM_HOME=$G GEM_PATH=$G PATH="$(mise where ruby@3.4.12)/bin:$PATH" TERM=xterm-256color LANG=C.UTF-8 \
  LC_ALL=C.UTF-8 timeout -k 5 -s KILL 300 $G/bin/rspec -I lib spec/... < /dev/null
```

- `COLORTERM=truecolor` serve alle spec dei colori RGB e delle dissolvenze: con la variabile `can_fade?` è vero anche
  con l'output su `/dev/null` (`termdesc.c:191-192`), e le spec di `fade_context_spec.rb` e dei fade di
  `plane_spec.rb` non vanno in skip. `TERM` resta fisso anche dentro Kitty o Ghostty. `bin/gate` e `bin/mutate`
  impostano da soli queste variabili.
- Fuori dal gate le suite girano una alla volta, anche fra sessioni diverse: con due suite insieme una spec può
  fallire per il carico. `bin/gate` e `bin/mutate` si fermano se gira un'altra suite; prima di `bin/pspec` controlla
  con `pgrep -af '[r]spec'`. Le parentesi quadre escludono la shell del tool Bash, che ha lo stesso testo nella riga
  di comando.
- Con una spec rossa `bin/pspec` esce con 1 anche se la coverage è sotto la soglia: dopo una spec rossa, anche
  instabile, ripeti la suite con `--coverage`.
- Prima di una suite lunga controlla `free -h`: con la memoria quasi finita il sistema ferma i comandi in
  background, e le spec dei pty e la coverage si bloccano (lotto 8b).
- Le spec con il tag `:notcurses_data` leggono le immagini di `notcurses/data`. Senza la cartella, una run che le
  contiene si ferma subito e stampa il comando che crea il link ([ambiente.md](../conoscenza/ambiente.md)). In un
  worktree `bin/gate` crea il link da solo.
- Non lanciare `rspec` con cwd in un checkout per provare il codice di un altro: `rspec` mette il `lib/` del cwd nel
  load path prima di `-I`. Senza `cd` usa `mise -C <checkout> x -- bundle exec rspec ...`, che gira con cwd in
  `<checkout>` e carica il suo `lib/`.
- Suite ferma fino al timeout: `bin/pspec` esce con 137 e stampa «ripeti il processo N» con il comando rspec del
  processo. L'esempio fermo è il successivo all'ultimo carattere del formatter `progress` nel log del processo,
  anche nella CI. Conta `.`, `*` e `F`, poi trova l'esempio con quel comando più `--dry-run --format json`, nel
  checkout della corsa e con le stesse variabili d'ambiente: con `--order rand:N` l'ordine cambia con l'insieme dei
  file. Per un albero diverso da quello della corsa esporta il commit con `git archive` in una cartella dello
  scratchpad e fai lì il dry-run.

## Mutanti

```sh
# prima della PR, per i fix e con i limiti della regola 28: lancialo in background
bin/mutate lista.yml
```

La lista YAML ha un mutante per voce; le `specs` ammettono il numero di riga (`file:riga`):

```yaml
- id: colonna-zero
  file: lib/notcurses/widgets/menu.rb
  from: "return if char.nil? || by_codepoint.negative?"
  to: "return if char.nil? || by_codepoint <= 0"
  specs: [spec/notcurses/menu_spec.rb:684]
```

- Con un `it` su più righe (descrizione lunga, poi `:aggregate_failures do` a capo) la riga da indicare è quella
  del `do`: la riga dell'`it` seleziona l'esempio precedente, e il mutante passa alla suite intera (lotto 55).
  Controlla la riga con `rspec <file>:<riga> --format documentation`.
- Un mutante fermato dalla sua spec costa pochi secondi. Un mutante che riprova sulla suite intera costa circa
  2 minuti (misura del 2026-12-13, 4 CPU).

## Script di prova

```sh
# un solo contesto per processo, output su /dev/null
TERM=xterm-256color COLORTERM=truecolor LANG=C.UTF-8 LC_ALL=C.UTF-8 timeout -k 5 -s KILL 60 ruby -Ilib "$S/prova.rb" < /dev/null
```

- Nello script apri il contesto con le opzioni di `CONTEXT_OPTIONS` (`spec/support/nc_helpers.rb`), copiate qui:
  `nc_helpers.rb` non si carica fuori da RSpec. Non scriverle a memoria (lotto 8b: `flags: [...]` è la forma del C e
  solleva "unknown keyword: :flags").

  ```ruby
  Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true, drain_input: true)
  ```

- Un piano vicino a 2^31 celle chiede 32 GiB. Per provare la creazione senza quella memoria carica con `LD_PRELOAD` una
  `calloc` che oltre 8 GiB fa `mmap` con `MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE` e per il resto chiama
  `__libc_calloc`; lo script finisce con `exit!`, perché `free` non conosce quel puntatore. I resize usano `malloc` e
  `realloc`, e non si simulano così (ICH-792).
- Le prove di un crash o di una heap corrotta girano con `timeout -s KILL 20`: dopo l'abort il gestore `[BUG]` di Ruby
  non esce (lotto 6).
- Non cambiare `lib/` mentre gira una suite in background: i figli avviati da `heap_check` caricano i sorgenti quando
  partono, e una sola corsa può provare due versioni (lotto 2c).
- Per provare l'input di notcurses 3.0.18 usa l'eseguibile `notcurses-input` alimentato da una pipe, con il timeout di
  CTest: i simboli interni di `in.c` non sono esportati a `notcurses-tester`. Con doctest in un prefisso privato
  aggiungi `-isystem <prefisso>/include` a `CMAKE_CXX_FLAGS`, perché `CMAKE_PREFIX_PATH` copre il pacchetto ma non
  l'header.

## Benchmark delle scritture

```sh
# scritture di Plane contro la FFI diretta (ICH-594): tabella markdown con tempo, rapporto e obiettivo, circa 1 minuto
TERM=xterm-256color ruby -Ilib benchmark/plane_writes.rb < /dev/null
# un altro albero (per esempio master, per i numeri «prima»): git archive del suo lib/ nello scratchpad, poi
TERM=xterm-256color ruby -I"$S/old/lib" benchmark/plane_writes.rb < /dev/null
```

- Esegui il benchmark con la macchina scarica (`uptime`), senza suite in parallelo. Il metodo di misura è in
  [prestazioni.md](../conoscenza/prestazioni.md), «Metodo».
- Su Ruby 4.0 la gem `benchmark` non è più predefinita e non è nel bundle: per cronometrare usa
  `Process.clock_gettime(Process::CLOCK_MONOTONIC)`.

## Terminale vero (Kitty)

Solo in una sessione dentro Kitty (controlla `KITTY_WINDOW_ID`). Per una prova a vista chiedi all'utente di confermare
quello che vede. Dopo la prova il terminale torna pulito (regola 25 di [regole.md](regole.md)). `kitty @ send-key`
non manda il testo associato ai tasti. Il Kitty dell'utente, anche sulla VPS, ha già `allow_remote_control yes` e
`listen_on unix:/tmp/kitty-{kitty_pid}` in `~/.config/kitty/userprefs.conf`: `kitty @` trova il socket in
`KITTY_LISTEN_ON`.

```sh
# finestra nuova di Kitty, con il PATH del Ruby di mise; --foreground evita SIGTTOU
kitty @ launch --type=os-window --cwd="$PWD" --env PATH="$(dirname "$(command -v ruby)"):$PATH" -- \
  bash -c "timeout --foreground -k 5 -s KILL 60 ruby -Ilib $S/prova.rb; echo \$? > $S/prova.exit"
# spec grafiche (Fase 5), dalla finestra di Kitty
NC_GRAPHICS=1 bundle exec rspec spec/graphics --format documentation --out "$S/graphics.log"
```

- Su macOS `ghostty -e` non apre la finestra. La forma verificata è
  `open -na /Applications/Ghostty.app --args -e <script>`; la finestra aperta da launchd vuole un `PATH` esplicito per
  il Ruby di mise e per le gem. Kitty parte con `-o allow_remote_control=yes -o listen_on=unix:<socket>` senza toccare
  la configurazione, e su Kitty prevale `TERM=xterm-kitty` anche quando eredita `TERM_PROGRAM=ghostty`.

## RuboCop, YARD e gem

```sh
bundle exec rubocop
bundle exec yard doc --fail-on-warning
bundle exec yard stats --list-undoc
ruby -w -Ilib -e 'require "notcurses"'
RUBYOPT=-W0 gem build notcursesruby.gemspec --output "$S/notcursesruby.gem"
# layer FFI invariato nel lotto (regola 1): il diff del branch è vuoto, salvo un cambio approvato dall'utente
git diff origin/master...HEAD -- lib/notcurses/ffi lib/notcurses/ffi.rb
```

- `gem build` può stampare warning di rdoc dell'installazione locale, non del gemspec: conta che la gem si costruisca.
- Non aggiungere `-q` a `yard doc`: in YARD 0.9.45 `--quiet` alza il livello a `ERROR`, e il logger scarta il warning
  prima di impostare `warned`, la variabile che controlla `--fail-on-warning`.
- Un `@` in un commento YARD apre un tag sconosciuto (`@held`), e `--fail-on-warning` fallisce. Il link a una classe
  annidata si scrive `{Direct::Image#initialize}`.
- Una correzione «sicura» di `rubocop -a` può cambiare il significato: in RuboCop 1.91.0
  `Lint/RedundantSplatExpansion` ha trasformato `[*Array.new(4) { r64 }, pick(...), pick(...), rctl]` in
  `Array.new(4) { r64 }`, togliendo tre argomenti, e le spec di `inline_reimpl_spec.rb` passavano lo stesso. Dopo un
  `rubocop -a` confronta il bytecode di ogni file cambiato prima e dopo:
  `RubyVM::InstructionSequence.compile(src, "f.rb", "f.rb", 1).to_a`, senza percorsi, `code_location` e `node_id` e,
  se la correzione sposta righe, senza numeri di riga ed eventi `RUBY_EVENT_*`. Sono forme equivalenti `alias` →
  `alias_method`, una coppia `dup`/`pop` per le parentesi attorno a una condizione con `||`,
  `rescue StandardError` → `rescue` e `.freeze` tolto da un `Range`; ogni altra differenza va letta.
  `Style/TrivialAccessors` cambia anche YARD: un `attr_reader` passa dai metodi agli attributi.
- Inventario dell'API C: confronta gli insiemi di nomi, non i conteggi. `gcc -aux-info` dà i prototipi degli header,
  `nm -D --defined-only` dà i simboli (`T` di core e multimedia per gli `attach_function`, `T` di `libnotcurses-ffi`
  per le inline). `spec/coverage_spec.rb` parte dai nomi già in Ruby e non vede una funzione mancante all'origine.

## CI e GitHub

```sh
# workflow: controllo prima del push
mise x aqua:rhysd/actionlint@1.7.12 -- actionlint -ignore SC2016 .github/workflows/*.yml
```

La CI della PR si segue come dice `commands/ci.md` di Trinity.

## Linear

Per leggere e cambiare le issue usa la skill `trinity:linear`. Per una lettura veloce da shell usa lo script della
skill (`LINEAR_API_KEY` è nell'ambiente): la forma con `mise -C` funziona anche in una sessione entrata in un worktree.
Lo script scrive su stderr una riga di rate limit: per leggere il JSON con un altro programma usa `2>/dev/null`.

```sh
lq() { mise -C /Dati/AI/Claude/Trinity/skills/linear x python -- python scripts/linear.py "$@"; }

# una issue, con stato e relazioni
lq query 'query($id: String!) { issue(id: $id) { identifier title state { name } priority estimate
  labels { nodes { name } } relations { nodes { type relatedIssue { identifier state { name } } } } description } }' \
  --variables '{"id": "ICH-582"}'

# issue aperte del progetto
lq query 'query { issues(first: 100, filter: { project: { name: { eq: "notcursesruby" } },
  state: { type: { nin: ["completed", "canceled"] } } }) { nodes { identifier title priority state { name }
  labels { nodes { name } } } } }'
```

## Editor, caratteri speciali e worktree

- Edit non trova il testo con segni combinanti o con U+2028 e U+2029 scritti come caratteri: usa come ancora le righe
  ASCII vicine.
- Nel codice di `lib/` e `spec/` scrivi questi caratteri come escape (`"\u0301"`), mai come carattere:
  `spec/source_chars_spec.rb` fallisce e indica file e riga. Nei commenti restano ammessi. Nelle regex delle spec usa
  `Regexp.escape` del valore calcolato.
- In una sessione entrata in un worktree il controllo dei permessi rifiuta un `cd` in una subshell, `git -C` verso il
  checkout principale e un comando composto che contiene `git` (`&&`, `;`, `$(...)`, un heredoc verso un programma)
  (lotti 8c e 26). Usa un comando git per chiamata, e metti script, JSON e messaggi di commit in un file creato con
  Write.
- Per un commit per issue quando un file contiene cambi di più issue: `git diff -U0`, poi
  `git apply --cached --unidiff-zero`. Con `-U1` due cambi vicini formano un hunk solo e finiscono entrambi in stage.
