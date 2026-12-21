# Comandi

Esegui i comandi dalla radice del checkout o del worktree. `S` è il percorso assoluto dello scratchpad della sessione,
scritto nel prompt di sistema: assegnalo a mano. Non esiste una variabile `$SCRATCHPAD`.

## Suite e coverage

```sh
# gate prima della PR (CLAUDE.md): la suite con la coverage e una suite in ordine casuale, in parallelo e ognuna
# divisa in 2 processi da bin/pspec (nota sotto), poi RuboCop. Lo script crea il link notcurses/data in un worktree,
# si ferma se gira un'altra suite e stampa esito, esempi, seme, coverage e spec fallite; i log vanno in GATE_DIR
# (default ~/.claude/tmp/gate.*). Exit 0 verde, 1 rosso, 2 uso sbagliato o un'altra suite in corso. Lancialo in
# background: dura ~4 minuti (3:52 il 2026-12-13, 1901 esempi, 4 CPU)
bin/gate
# Gate leggero (fine di 2_work-simplify): coverage e RuboCop. Con un cambio in spec/ serve il gate completo. Dopo un
# round di fix della review non c'è gate locale (CLAUDE.md, «Dopo un round di fix della review»)
bin/gate --light
# una suite casuale rossa: ripetila da sola, in serie, con lo stesso seme (lo script stampa il comando)
bin/gate --rand N

# bin/pspec: la suite intera divisa in N processi (default 4) con i tempi di spec/support/spec_times.tsv; la usano
# la CI (4 processi), bin/gate (2 per suite) e la suite intera di bin/mutate (4). Stampa il log di ogni processo,
# poi il totale degli esempi (l'ultima riga "N examples, ..."). Con --order rand sceglie un solo seme per tutti i
# processi: --order rand:N ripete la corsa con gli stessi gruppi. Per un processo rosso stampa il comando rspec che lo
# ripete da solo. Exit 0 verde, 1 spec rosse, 2 coverage sotto la soglia o uso sbagliato, 137 timeout di un processo.
# Altre opzioni: -j N (processi), --timeout S (per processo, default 600), --json FILE (report unito), --seed N.
# bin/spec31 legge SPEC31_GEM_HOME (default ~/.claude/tmp/gems31) e SPEC31_TIMEOUT (secondi, default 600); le
# opzioni di .claude/skills/verify/screen sono nella sua intestazione
TERM=xterm-256color COLORTERM=truecolor LANG=C.UTF-8 LC_ALL=C.UTF-8 bin/pspec --coverage < /dev/null
TERM=xterm-256color COLORTERM=truecolor LANG=C.UTF-8 LC_ALL=C.UTF-8 bin/pspec --order rand < /dev/null
# riscrive spec/support/spec_times.tsv con i tempi della corsa, solo se è verde: dopo un lotto che aggiunge o
# rallenta molte spec (un file senza tempo conta 1 s, e lo script lo elenca)
TERM=xterm-256color COLORTERM=truecolor LANG=C.UTF-8 LC_ALL=C.UTF-8 bin/pspec --write-times < /dev/null

# Una suite in un solo processo, fuori dal gate. COLORTERM serve alle 10 spec dei colori RGB, TERM fisso anche dentro
# Kitty o Ghostty
S=/percorso/dello/scratchpad   # dal prompt di sistema della sessione

# suite con la coverage, in ordine normale (report in coverage/). Eseguita su un solo file di spec fallisce per la
# soglia. Con --out il terminale non mostra l'esito delle spec: leggi il riepilogo con
# grep -E '^[0-9]+ examples?, ' "$S/coverage.log"; se la suite si blocca, il log dice quale spec. Exit 1: spec
# fallite, soglia non controllata. Exit 2: coverage sotto la soglia. Se una spec fallisce, anche quella instabile di
# punti-aperti.md, ripeti questo comando, con la coverage: la suite senza coverage non controlla la soglia
TERM=xterm-256color COLORTERM=truecolor LANG=C.UTF-8 LC_ALL=C.UTF-8 timeout -k 5 -s KILL 600 \
  bundle exec rspec --require ./spec/support/coverage.rb --format documentation --out "$S/coverage.log" < /dev/null
# in ordine casuale con un seme nuovo, come la CI. rspec stampa "Randomized with seed N" all'inizio e alla fine
# dell'output, anche se timeout ferma la suite: non filtrare l'output. Se una spec fallisce, ripeti con
# --order rand:N (stesso ordine), non con un seme nuovo
TERM=xterm-256color COLORTERM=truecolor LANG=C.UTF-8 LC_ALL=C.UTF-8 timeout -k 5 -s KILL 600 \
  bundle exec rspec --order rand < /dev/null

# fuori dal gate: suite completa senza coverage, dopo un fix seguito da altro codice prima del gate (regola 11).
# Se il gate segue subito il fix, la suite della regola 11 è quella con la coverage del gate
TERM=xterm-256color COLORTERM=truecolor LANG=C.UTF-8 LC_ALL=C.UTF-8 timeout -k 5 -s KILL 600 bundle exec rspec < /dev/null

# il diff tocca grapheme o Unicode? Se sì, esegui le spec cambiate anche con Ruby 3.1.7 (regola 21)
git diff origin/master...HEAD | grep -E 'grapheme|\\X|\\p\{|unicode_normalize|strwidth|\\u[0-9A-Fa-f{]'
bin/spec31 spec/...

# Ruby 3.4.12 in locale, senza bundle (gem ffi e rspec in ~/.claude/tmp/gems34): per un comportamento di Ruby che
# cambia fra 3.1 e 4.0, per esempio i Fiber (lotto 17: un difetto visibile solo su 3.4.12)
G=$HOME/.claude/tmp/gems34
env GEM_HOME=$G GEM_PATH=$G PATH="$(mise where ruby@3.4.12)/bin:$PATH" TERM=xterm-256color LANG=C.UTF-8 \
  LC_ALL=C.UTF-8 timeout -k 5 -s KILL 300 $G/bin/rspec -I lib spec/... < /dev/null
```

- Il gate esegue la suite con la coverage e la suite casuale **in parallelo**.
  `bin/pspec` divide ogni suite in processi: con 4
  processi la suite passa da 408 s a 107–113 s (5 corse su 5 verdi in ordine casuale, 4 CPU), perché molte spec
  aspettano pty, processi figli e terminali lenti con la CPU libera; il limite è `plane_spec.rb` (108 s da solo). La
  coverage dei processi si unisce con `SimpleCov.collate` (profilo `notcurses` di
  `spec/support/coverage_profile.rb`) e dà gli stessi valori della suite in un processo. La prova del 2026-11-23 su `master` aveva dato 1 coppia su 4 rossa in
  `spec/integration/ui_pty_spec.rb:786` (caso «coda piena», limite di 4 s); dopo il fix di ICH-595 (lotto 9b) 10
  coppie su 10 sono verdi. Se una delle due suite fallisce, ripetila da sola, in serie, con lo stesso seme
  (`--order rand:N`) prima di dichiarare un fallimento vero: un falso rosso per carico passa da solo. Altri tipi di
  suite (spec instabili, `spec31`) restano in serie. Il vincolo vale fra sessioni diverse: prima di una suite
  controlla con `pgrep -af '[r]spec'` che non giri la suite di un'altra sessione, per esempio quella del worktree di
  un lotto. Le parentesi quadre escludono la shell del tool Bash, che ha lo stesso testo nella riga di comando.
- Prima di una suite lunga controlla `free -h`: con la memoria quasi finita il sistema ferma i comandi in
  background, e le spec dei pty e la coverage si bloccano (lotto 8b).
- Le spec che leggono le immagini di `notcurses/data` hanno il tag `:notcurses_data`. Senza la cartella, una run che
  le contiene si ferma subito nel `before(:suite)` di `spec/support/nc_helpers.rb`, con il comando che la crea; una
  run senza quelle spec parte lo stesso (lotto 18: il gate senza il link dava 11 fallimenti dopo 5 minuti).
  `bin/gate` crea da solo il link di [ambiente.md](ambiente.md) in un worktree.
- Non lanciare `rspec` con cwd in un checkout per provare il codice di un altro: `rspec` mette il `lib/` del cwd nel
  load path prima di `-I`. Nei worktree esegui la suite dalla radice del worktree. Senza `cd`, usa
  `mise -C <checkout> x -- bundle exec rspec ...`: il comando gira con cwd in `<checkout>` e carica il suo `lib/`
  (prova del 2026-11-23).
- In zsh un comando in una variabile non si divide in parole: usa un array (`E=(env ...)`, `"${E[@]}"`) e scrivi
  `--order "rand:$seed"`. In zsh `echo ====` fallisce: usa `echo '----'`.
- Le spec instabili note sono in [punti-aperti.md](punti-aperti.md).
- Suite ferma fino al timeout: l'esempio fermo è il successivo all'ultimo carattere del formatter `progress`, che
  scrive con `sync = true` (`rspec-core` 3.13.6, `formatters/base_formatter.rb:57`), anche nel log della CI. Conta
  `.`, `*` e `F` delle righe di avanzamento e trova l'esempio con
  `rspec --dry-run [--order rand:N] --format json`, nel checkout della corsa (il numero di esempi cambia fra
  branch) e con le stesse variabili d'ambiente. Prova del 2026-11-23 (ICH-593). Con `--order rand:N` l'ordine
  cambia molto con il numero dei gruppi: con un file di spec in più `pty_spec.rb:744` è passato dalla posizione 1045
  alla 1268. Per un albero diverso da quello della corsa, esporta il commit con `git archive` in una cartella dello
  scratchpad e fai lì il dry-run (lotto 9b).

## Mutanti

```sh
# prima della PR, per i fix e con i limiti della regola 28
bin/mutate lista.yml
```

La lista YAML ha un mutante per voce:

```yaml
- id: colonna-zero
  file: lib/notcurses/widgets/menu.rb
  from: "return if char.nil? || by_codepoint.negative?"
  to: "return if char.nil? || by_codepoint <= 0"
  specs: [spec/notcurses/menu_spec.rb:684]
```

- `file` sta sotto `lib/`, le `specs` sotto `spec/` e ammettono il numero di riga (`file:riga`). `from` deve
  comparire una volta sola nel file: zero o più occorrenze danno `ERROR`.
- Con un `it` su più righe (descrizione lunga, poi `:aggregate_failures do` a capo) la riga da indicare è quella
  del `do`: la riga dell'`it` seleziona l'esempio precedente, e il mutante passa alla suite intera (lotto 55: un
  mutante `KILLED (suite intera)` invece che dalla sua spec). Controlla la riga con
  `rspec <file>:<riga> --format documentation`.
- Ogni mutante gira in una copia dei file di lavoro del checkout (tracciati e non ignorati), con il link
  `notcurses/data` quando c'è: le spec e i loro processi figli caricano il `lib/` della copia, non quello del
  checkout. Il checkout non viene mai modificato, la copia sta in una cartella temporanea e viene rimossa
  all'uscita, anche con Ctrl-C (exit 130). rspec gira in una sessione nuova, senza terminale di controllo: lo
  script funziona anche da un terminale interattivo, dove un process group in background si fermerebbe su
  `SIGTTOU` appena notcurses apre `/dev/tty`.
- L'output è `id: KILLED|SURVIVED|ERROR (motivo)`, con i secondi di ogni mutante. Sotto un `ERROR` lo script
  mostra i messaggi del report di rspec e l'inizio del suo stderr (per esempio un errore di sintassi o un Gemfile
  mancante); il timeout ha il suo motivo. Exit 0 se ogni mutante è `KILLED`, 1 altrimenti, 2 per un errore d'uso
  o un'altra suite in corso (lo stesso controllo di `bin/gate`: non lanciarlo mentre gira il gate).
- Un mutante che le spec indicate non fermano riprova sulla suite intera; `SURVIVED` se passa anche quella.
- Gli esempi falliti si rilanciano per id, con lo stesso seme, sul mutante e poi sul codice originale, come
  chiede la regola 28: «fallimento non ripetuto sul mutante» e «le spec fallite falliscono anche sul codice
  originale» sono `ERROR`. Un mutante che non si carica, un report senza esempi e un timeout danno `ERROR`.
- Tempi misurati il 2026-12-12 (Ruby 4.0.7, nessun'altra suite): il mutante di ICH-684 dell'esempio sopra,
  fermato dalla sola spec indicata, 1,2–1,4 s compresa la copia e le due esecuzioni di conferma (`KILLED` in 10
  esecuzioni su 10); un mutante che passa le spec indicate e riprova sulla suite intera, 406–417 s (`SURVIVED`,
  mutante di un commento). Dal 2026-12-13 la suite intera gira con `bin/pspec` in 4 processi: lo stesso mutante
  sopravvissuto costa 112,7 s (`SURVIVED`, mutante di un commento di `lib/notcurses/version.rb`, 4 CPU). Il caso
  peggiore di una lista è quindi circa 2 minuti per mutante sopravvissuto: lancia lo script in background.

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

- Il criterio 5 di ICH-594 usa la mediana di 5 esecuzioni per riga: il rapporto di `vline` oscilla fra 4,8x e 5,1x
  con lo stesso codice. Esegui il benchmark con la macchina scarica (`uptime`), senza suite in parallelo.
- `benchmark/` non entra nella gem.
- Su Ruby 4.0 la gem `benchmark` non è più predefinita e non è nel bundle: per cronometrare usa
  `Process.clock_gettime(Process::CLOCK_MONOTONIC)`.

## Terminale vero (Kitty)

Solo in una sessione dentro Kitty (controlla `KITTY_WINDOW_ID`). Per una prova a vista chiedi all'utente di confermare
quello che vede. Dopo la prova il terminale torna pulito (regola 25 di [regole.md](regole.md)). `kitty @ send-key`
non manda il testo associato ai tasti. Su Linux il Kitty dell'utente ha già `allow_remote_control yes` e
`listen_on unix:/tmp/kitty-{kitty_pid}` in `~/.config/kitty/userprefs.conf` (Fase 5; il file c'è anche sulla VPS il
2026-11-24): `kitty @` trova il socket in `KITTY_LISTEN_ON`.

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

- `gem build` può stampare warning di rdoc dell'installazione locale, non del gemspec: conta che la gem si costruisca
  e che la CI sia verde. Usa `--output` con un file nello scratchpad.
- Firma: `GEM_SIGNING_KEY=<file-chiave> GEM_PRIVATE_KEY_PASSPHRASE=<passphrase> gem build notcursesruby.gemspec`;
  il gemspec include `certs/gems.pem` come `cert_chain` quando `GEM_SIGNING_KEY` è impostata.
- Non aggiungere `-q` a `yard doc`. In YARD 0.9.45 `--quiet` alza il livello a `ERROR` e il logger scarta il warning
  prima di impostare `warned`, che è la variabile controllata da `--fail-on-warning`.
- Inventario della Fase 1: confronta gli insiemi di nomi, non i conteggi. `gcc -aux-info` dà i prototipi degli header,
  `nm -D --defined-only` dà i simboli (`T` di core e multimedia per gli `attach_function`, `T` di `libnotcurses-ffi`
  per le inline). `spec/coverage_spec.rb` parte dai nomi già in Ruby e non vede una funzione mancante all'origine.

## CI e GitHub

```sh
# workflow: controllo prima del push
mise x aqua:rhysd/actionlint@1.7.12 -- actionlint -ignore SC2016 .github/workflows/*.yml
# CI della PR: i command di Trinity la seguono come dice commands/ci.md, con le run di GitHub Actions e non
# con `gh pr checks`, che mostra anche lo status `trinity/review`. Run dell'ultimo commit spinto, attesa al massimo 10 minuti
sha=$(git -C <checkout> rev-parse HEAD)
timeout 600 bash -c "until gh run list --commit $sha --limit 1 | grep -q .; do sleep 15; done" || echo "nessuna run per $sha"
gh run list --commit $sha --json databaseId,workflowName,status,conclusion,url
gh run watch <id> --exit-status
gh run view <id> --log-failed
```

- `.github/workflows/release.yml` parte dal tag `v*` e pubblica la gem su RubyGems; per seguire la run:
  `gh run list --workflow release.yml --limit 5`.
- Un `gem push` manuale dal checkout serve solo per una versione non pubblicata dal tag
  (`gem push notcursesruby-<versione>.gem`); con la MFA dell'account chiede il codice OTP.

## Linear

Per leggere e cambiare le issue usa la skill `trinity:linear` (`LINEAR_API_KEY` è nell'ambiente). Da shell usa lo
script della skill. La forma con `mise -C` funziona anche in una sessione entrata in un worktree. Lo script scrive
su stderr una riga di rate limit: per leggere il JSON con un altro programma usa `2>/dev/null`.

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
- In una sessione entrata in un worktree il controllo rifiuta un heredoc che crea un file, un `cd` in una subshell e
  `git -C` verso il checkout principale (lotto 8c). Crea i file con Write e usa comandi semplici, come `lq` qui sopra.
  Il controllo rifiuta anche un comando composto che contiene `git` (`&&`, `;`, `$(...)`, un heredoc verso un
  programma): un comando git per chiamata, e script, JSON e messaggi di commit in un file creato con Write (lotto 26).
- Per un commit per issue quando un file contiene cambi di più issue: `git diff -U0`, poi
  `git apply --cached --unidiff-zero`. Con `-U1` due cambi vicini formano un hunk solo e finiscono entrambi in stage.
