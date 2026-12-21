# Ambiente

## Progetto e repository

- notcursesruby è il binding Ruby completo di notcurses 3.0.18, in Ruby puro sulla gem `ffi`. Gem `notcursesruby`
  (Apache-2.0; la versione sta in `lib/notcurses/version.rb`), `require 'notcurses'`; pubblicata su rubygems.org dal
  2026-12-19; ultima versione la 0.2.3 del 2026-12-19. La 0.2.1, primo push manuale, è stata yankata perché conteneva
  ICH-775 fuori dal tag `v0.2.1`. Le versioni successive le pubblica il tag `vX.Y.Z` con
  `.github/workflows/release.yml` e il trusted publisher configurato su RubyGems (owner `ichelema`, repository
  `notcursesruby`, workflow `release.yml`, ambiente vuoto). L'account ha la MFA attiva. La gem è firmata:
  certificato pubblico in `certs/gems.pem` e su https://ichelema.it/gems.pem (`/srv/ichelema.it/gems.pem`),
  chiave privata in `~/.gem/gem-private_key.pem` dell'utente con passphrase; in CI i secret `GEM_SIGNING_KEY` e
  `GEM_PRIVATE_KEY_PASSPHRASE`. La 0.2.3 è la prima versione firmata (provata con `--trust-policy HighSecurity`);
  la 0.2.2 e le versioni precedenti non sono firmate.
- Repository https://github.com/ichelema/notcursesruby, branch `master`. Il 2026-11-23 `gh api` lo dà pubblico; i
  documenti di prima lo dicevano privato.
- GitHub cancella il branch remoto al merge (`delete_branch_on_merge`, attivo dal 2026-11-22). `5_remove-worktree` lo
  trova assente e non fa il push con `--force-with-lease`, che Blast Radius metterebbe in coda.

## Macchine

- Il checkout è in `/Dati/Sviluppo/Progetti/Personali/20261027_notcursesruby` (`/Dati` è un link a `/mnt/data`) su due
  macchine Linux x86_64: la VPS `infomaniak` (Arch Linux, hostname `ov-beb073`) e la macchina Linux locale (CachyOS).
  Il 2026-11-23 la sessione gira sulla VPS.
- L'utente può indicare un percorso della VPS con il prefisso `/Infomaniak`, come lo vede da un'altra macchina: sulla
  VPS `/Infomaniak/Dati/AI/Claude/hindsight-mod` è `/Dati/AI/Claude/hindsight-mod`.
- notcurses 3.0.18 di sistema, con `/usr/lib/libnotcurses-ffi.so.3` (sulla VPS dal `pacman -Syu` del 2026-12-15). Ruby
  4.0.7 da mise. Una macchina ancora alla 3.0.17 (per esempio la CachyOS locale prima dell'aggiornamento) ha la suite
  rossa: i workaround dei campi privati si spengono.
- Ruby 3.1.7 locale non ha `rspec` né `ffi`, e con Bundler 4 del lockfile `bundle` non parte: usa
  `bin/spec31 spec/...` dalla radice del checkout o del worktree. Lo script installa la prima volta
  `rspec` 3.13.2 e `ffi` 1.17.4 in `~/.claude/tmp/gems31`, che resta tra le sessioni, ed esegue rspec senza `bundle`.
- Su una macchina senza Ruby 3.1.7, mise lo compila con ruby-build. Da gcc 15 lo standard C di default è C23, e
  Ruby 3.1 compila solo con `CFLAGS=-std=gnu17` e `RUBY_CFLAGS=-std=gnu17`, come in `ci.yml`: mise 2026.10.19 non
  passa `RUBY_CFLAGS` a ruby-build e gcc 16 compila in C23. Metti `TMPDIR` in una
  cartella temporanea: il build scrive circa 340 MB.
- Sulla VPS la sessione di Claude Code non ha un display: il 2026-11-23 `DISPLAY`, `WAYLAND_DISPLAY` e
  `KITTY_WINDOW_ID` sono vuoti, anche se `kitty` è installato. Kitty 0.51.1 parte però su un display virtuale
  (`xvfb-run`, pacchetto `xorg-server-xvfb`, lotto 32): colonna del cursore (CSI 6n) e testo dello schermo
  (`kitty @ get-text`) sono quelli di Kitty; la ricetta è nella skill `verify`, sezione «Kitty su Xvfb». La resa
  grafica (legature, glifi) la guarda solo l'utente, con un display. L'app Ghostty non è installata: per Ghostty vale
  `ncvt` con il modo 2027. `kitty @ launch` ([comandi.md](comandi.md)) funziona solo in una sessione dentro Kitty:
  controlla prima `KITTY_WINDOW_ID`.
- Sul macOS 26.5.2 provato, Homebrew 3.0.17_1 fornisce anche `libnotcurses-ffi.3.dylib`: runtime e oracolo si caricano
  senza `DYLD_FALLBACK_LIBRARY_PATH`. Il `types.conf` arm64-darwin di ffi 1.17.4 contiene `wchar_t` e `uintmax_t`, e
  U+1FB38 non disattiva i sestanti: nessuna tabella separata per piattaforma. Sono risultati di quelle versioni.
- Con la memoria quasi finita il sistema ferma i comandi in background, e le spec dei pty e la coverage si bloccano
  (lotto 8b): prima di una suite lunga controlla `free -h`.
- Blast Radius mette in coda per la conferma dell'utente ogni comando con `rm` o `rm -rf`, anche sotto
  `~/.claude/tmp` e anche quando lo chiede `2_work-verify` (lotto 8b). Per ripetere una prova usa una cartella nuova
  (`mktemp -d`). `git worktree remove` cancella da solo le cartelle ignorate (`doc`, `.yardoc`, `coverage`,
  `.review-tmp`), senza `--force`: nella pulizia della review non serve `rm -rf` su `.review-tmp`.

## Submodule e build di notcurses

- `notcurses`: sorgenti C di notcurses 3.0.18 (tag `v3.0.18`, commit `9a508f418cd4`; fino al lotto 46
  `v3.0.17-22-gb26048eeb`), da leggere per i percorsi C (regola 20). Dopo il merge del lotto 47 il checkout principale
  va allineato una volta con `git submodule update --init --depth 1 notcurses`, altrimenti `git status` mostra
  `M notcurses`.
  `notcurses/data` contiene le immagini delle spec. Nel checkout principale il submodule è inizializzato; se manca
  `notcurses/data`, esegui `git submodule update --init --depth 1 notcurses`. In un worktree crea il link temporaneo
  `ln -s <repo>/notcurses/data <worktree>/notcurses/data` prima delle suite e non inizializzare il submodule. Git non
  vede il link, perché sta dentro il gitlink del submodule: `git status` resta vuoto, il link non entra nei commit e
  `git worktree remove` lo toglie senza `--force`, senza toccare la cartella di destinazione (prova del 2026-11-23).
  Per controllare il link usa `test -L <worktree>/notcurses/data`. Nei worktree i sorgenti C non ci sono: si
  leggono dal checkout principale (`<repo>/notcurses/src/`), in sola lettura.
- notcurses 3.0.18 (uscita il 2026-12-05, pacchetto Arch `3.0.18-1` in `extra` dal 2026-12-13) è la sola versione
  supportata dal lotto 47 (ICH-755). `Plane#internals`, `Visual::Internal.buffer`
  e `Reader#text_area` confrontano `Notcurses.lib_version_components` con `[3, 0, 18]`: con un'altra versione
  restituiscono `nil`, i workaround che leggono i campi privati si spengono senza avviso e `Visual#rotate` passa al
  percorso pixel per pixel. Le struct private (`internal.h`, `visual-details.h`, `reader.c`) sono uguali da `v3.0.17`
  a `v3.0.18`. `spec/ffi_layout_spec.rb` vede solo gli header pubblici, perché `internal.h` dipende da file generati
  dalla build (`builddef.h`, `version.h`). Per una versione nuova: diff a monte di quei tre file, poi le spec dei
  workaround dei campi privati con i controlli accesi sulla libreria nuova. Nel lotto 47 la prova è stata
  `RUBYOPT="-I<wt>/lib -r<file>"` con un file che fa restituire `[3, 0, 17, 0]` a `lib_version_components`: 633 esempi
  su 634; l'unico rosso, «l'hook at_exit ferma notcurses» di `close_guard_spec.rb`, viene dal precaricamento, che nel
  figlio registra l'hook del wrapper prima di quello della spec. I cambi della 3.0.18 che toccano il registro dei bug,
  con la mappa delle righe, sono in [bug-notcurses.md](bug-notcurses.md).
- Lezioni del passaggio alla 3.0.18 (lotto 47), per la prossima versione. Le citazioni di riga C si ricalcolano con
  gli hunk di `git diff -U0 <vecchio> <nuovo>`, ma uno script che segue solo i numeri dopo `file.c:` perde le
  continuazioni dopo una parola, a capo o fra parentesi (11 casi, più 1 trovato in review): controlla ogni numero
  confrontando la riga vecchia e quella nuova del file citante, e leggi a campione il C citato. La libreria vecchia si
  prova senza installarla: il pacchetto dell'Arch Linux Archive montato sopra i tre file di `/usr/lib` in un mount
  namespace (`unshare --map-root-user --mount`, come la ricetta della build con libqrcodegen qui sotto); così la
  review ha visto rosse con la 3.0.17 le spec del carattere spezzato. `LD_LIBRARY_PATH` non basta (`DT_RPATH` del
  Ruby di mise).
- `libnotcurses-sys`: binding Rust di notcurses, riferimento della Fase 1. Il checkout dichiara la compatibilità con
  notcurses 3.0.11: i suoi `reimplemented.rs` non sono una checklist per la 3.0.18, e helper come `ncchannel_set_r`
  non hanno una controparte pubblica, quindi non sono metodi Ruby mancanti.
- Le macro `wcwidth` e `wcswidth` di `ncport.h` sono sostituti per Hurd e MinGW: sulle piattaforme POSIX del progetto
  si collega la libc. `_Static_assert`, `RESTRICT`, `API` e `ALLOC` non sono entry point Ruby.
- Il loader tiene i nomi con ABI major (`libnotcurses.so.3`) fra le alternative: una distribuzione può installare la
  libreria runtime senza il link non versionato del pacchetto di sviluppo.
- Il Ruby di mise ha `DT_RPATH=/./lib`, che il loader cerca prima di `LD_LIBRARY_PATH`: una prova su una build locale
  può usare le librerie di sistema. Il confronto affidabile usa un mount namespace privato
  (`unshare --map-root-user --mount`), il `mount --bind` delle librerie di prova e il controllo degli inode in
  `/proc/self/maps` (lotto 4).
- La build di notcurses di Arch ha solo lo stub di `ncplane_qrcode`: la spec dei glifi larghi di `Plane#qrcode`
  resta pending. ICH-542, ICH-552 e ICH-634 si provano solo con una build con libqrcodegen (submodule,
  `-DUSE_QRCODEGEN=on`, pacchetto `qrcodegen-cmake`). Con `-DUSE_MULTIMEDIA=none` la stessa build dà 11 fallimenti
  in `spec/notcurses/visual_spec.rb`, uguali su `master`: sono dell'ambiente, non del lotto (lotto 6).
- Ricetta della build con libqrcodegen (lotto 26, circa 2 minuti): `cmake -S notcurses -B <build>
  -DCMAKE_BUILD_TYPE=None -DUSE_QRCODEGEN=on -DUSE_MULTIMEDIA=none -DUSE_PANDOC=off -DUSE_POC=off -DUSE_STATIC=off
  -DBUILD_EXECUTABLES=off -DUSE_CXX=off -DUSE_DOCTEST=off`, poi `cmake --build <build> -j3`. `LD_LIBRARY_PATH` non
  basta: il `DT_RPATH=/./lib` del Ruby di mise è `/usr/lib`, e il processo carica lo stub di sistema. Uno script
  lanciato con `unshare --map-root-user --mount bash <script> <comando>` fa il `mount --bind` dei tre file
  `libnotcurses.so.3.0.18`, `libnotcurses-core.so.3.0.18` e `libnotcurses-ffi.so.3.0.18` della build sopra quelli di
  `/usr/lib`, poi `exec` del comando. La build giusta è caricata se `/proc/self/maps` contiene `libqrcodegen`.
- Test C del fork di notcurses (ICH-634, 2026-12-02): `ctest` vuole `doctest`, che non è installato. Basta un
  prefisso locale, senza root: clone di `doctest/doctest` al tag `v2.4.12`, `cmake --install` con
  `-DCMAKE_INSTALL_PREFIX=<prefisso>`, poi per notcurses `-DCMAKE_PREFIX_PATH=<prefisso>
  -DCMAKE_CXX_FLAGS=-I<prefisso>/include`. Con `-DUSE_POC=off` `ctest` contiene solo `notcurses-tester`; con
  `USE_POC=on` e `TERM` impostato al configure i test sono 12. Tester e `ctest` girano su `ncvt` (minimo 50x24):
  `ncvt -c 80 -r 30 -t <secondi> -- ...`; un solo subcase con `notcurses-tester -p <fork>/data -tc=Fills
  -sc=<nome> --out=<file>`. Dopo un abort della heap il tester resta fermo, perché notcurses intercetta `SIGABRT`
  (`unixsig.c`): ogni prova del codice senza fix vuole un timeout con SIGKILL. Un programma C collegato alla build
  si prova contro due build con `LD_LIBRARY_PATH`: le librerie della build hanno `RUNPATH`, non `RPATH`.

## Terminale headless `ncvt`

- La ricetta è in `.claude/skills/verify/SKILL.md`, con il sorgente `ncvt.c`, l'esempio `verify_reader.rb` e lo script
  `screen` con l'helper `snap.rb` (regola 22). `ncvt` usa libghostty-vt 1.0.1, stabile dalla 1.0.
- libghostty-vt misura le larghezze dei grapheme come l'app Ghostty solo con il modo 2027 acceso: senza, conta ogni
  codepoint da solo e disegna una bandiera larga 4 invece di 2 (misura del 2026-11-23, ICH-586). `Screen.open` di
  `snap.rb` accende il modo; uno script lanciato con `ncvt` direttamente scrive `"\e[?2027h"` prima di
  `Context.open`. Kitty e l'app Ghostty si misurano con uno script che chiede la colonna del cursore (CSI 6n) prima
  e dopo il testo, su una macchina con un display; Kitty anche con Xvfb (sezione «Macchine»).
- La libreria compilata e `ncvt` sono in `~/.claude/tmp/libghostty-vt/` (`prefix` e `harness/ncvt`); se mancano, la
  ricetta li ricostruisce.
- `ncvt -m` simula un terminale muto (ICH-576). `verify_reader.rb` gira con le 24 righe di default di `ncvt`:
  lo scenario 7 usa `cursor_enable(y: 10, x: 5)`.
- Il file di controllo di `ncvt -s` si crea con un rename, come fanno `snap.rb` e `verify_reader.rb`. Con
  `File.write` a volte `ncvt` lo legge ancora vuoto e stampa "punto di controllo" al posto dell'etichetta.
- Mouse e input (ICH-457): il kernel ha `dev.tty.legacy_tiocsti = 0` (niente `TIOCSTI` senza `CAP_SYS_ADMIN`), quindi
  l'input arriva a `ncvt` con `-i FILE` (quando lo script crea FILE, i byte vanno sul master del pty e FILE si
  cancella). libghostty-vt risponde che supporta il modo 1016 (mouse in pixel), quindi notcurses legge i report SGR
  come pixel; senza `-p LxA` il pty di `ncvt` ha `ws_xpixel` e `ws_ypixel` a 0, e `pixelmouse_click` scarta ogni clic
  (`in.c:559-562`), mentre i tasti arrivano. `-p LxA` imposta i pixel di una cella nella `winsize`: con `-p 10x20` lo
  script manda le coordinate in pixel, 1-based, al centro della cella (`x*10+6`, `y*20+11`). Esempio provato:
  `verify_input.rb` della skill `verify`. Uno snapshot di `ncvt -s` aspetta 200 ms senza output: un timer che fa un
  render a ogni giro lo blocca fino alla fine del processo.

## CI

- Container `archlinux:base` fissato per digest, snapshot `2026/12/14` dell'Arch Linux Archive (notcurses 3.0.18-1,
  ffmpeg 9.1-2; fino al lotto 46 `2026/10/26`, con la 3.0.17-3), Ruby da mise, matrice
  3.1.7, 3.2.11, 3.3.13, 3.4.12, 4.0.9 per due suite (`suite: [normal, random]`): 10 job, ognuno con una sola suite,
  in parallelo (una run dura quanto il job più lento con una suite, al posto di
  circa 10 minuti con le due suite in fila). Coverage, gem, YARD e RuboCop solo nel job «4.0.9, ordine normale».
- Per una versione nuova di notcurses cambia in `ci.yml` `ARCH_SNAPSHOT` e il digest dell'immagine `archlinux:base`:
  la chiave della cache dei pacchetti cambia da sola. Insieme aggiorna lo SHA di `codecov/codecov-action` e il
  commento della versione (`gh api repos/codecov/codecov-action/commits/<tag> --jq .sha`, ICH-311). Poi controlla nei
  log della CI che `spec/ffi_layout_spec.rb` non abbia esempi `pending`: senza `gcc` o senza gli header di notcurses
  la spec va in skip e la CI resta verde (ICH-309). La spec confronta `sizeof` e offset: un campo C nuovo nel padding
  finale di una struct non cambia né l'uno né gli altri, e la spec non lo vede.
- Il minimo `ffi ~> 1.16` di gemspec e `Gemfile` non gira mai: la suite locale, la CI con Ruby 3.2–4.0 e
  `Gemfile.lock` usano ffi 1.17.4; il job Ruby 3.1 non ha lockfile. La review del lotto 15 delle correzioni del
  2026-11-06 ha letto il changelog di ffi dalla 1.16.0 alla 1.17.4 senza trovare API più recenti in uso.
- Podman riproduce in locale il container della CI: l'immagine `archlinux:base` con il digest di `ci.yml`, il mirror
  dello snapshot, poi `pacman -Syuu` con i pacchetti di `ci.yml` (senza la cache della CI). Sulla VPS c'è Podman 6.2.0 (2026-11-23).
- Soglie di coverage: 98 % totale, 90 % per file, layer FFI escluso.
- `codecov.yml` tiene `codecov/patch` e `codecov/project` come status informativi: i rami nuovi girano solo nei
  processi figli delle spec, che SimpleCov non misura.
- `release.yml` pubblica la gem su RubyGems al push di un tag `v*` con `rubygems/configure-rubygems-credentials`
  (SHA fissato, v2.2.0) e poi `gem build` e `gem push`; controlla che il tag coincida con `Notcurses::VERSION`.
  Non usa `rubygems/release-gem`: quell'azione esegue `bundle exec rake release`, che richiede un `Rakefile` e
  creerebbe di nuovo il tag che `git bumpversion --publish` ha già spinto.
- I commit di sola documentazione usano `[skip ci]`.
- Il ruleset `master-auto-merge` protegge `master`: chiede una PR e i check `ci-ok` e `trinity/review`, e vieta
  force push e cancellazione. L'account dei push ha il bypass `always`: un push diretto passa con l'avviso
  «Bypassed rule violations».
- La CI gira solo su Linux, senza un job macOS (Fase 5). Dopo un cambio a `notcurses_stop` o a
  `Context#close`, esegui la suite a mano su macOS: i 2 esempi della chiusura del contesto passano su Linux anche
  senza il fix.
- Non provati su macOS (nessuna prova a mano prevista): il ripiego di ICH-610
  (`O_NONBLOCK` spento dopo l'init), `dup2` di ICH-630 e `towlower` di ICH-684, quest'ultimo neanche su musl.
- Una CI rossa in circa 30 secondi su tutti i job indica di solito un guasto dell'infrastruttura, non il codice (lotto
  8b: `archive.archlinux.org` giù). Conferma con `gh run view <id> --log-failed` e controlla il servizio con `curl`.
- Cache dello step dei pacchetti (PR #42, 2026-11-28): la chiave `pacman-<snapshot>-v2` tiene i pacchetti e anche i
  database di pacman (`/var/lib/pacman/sync`). Con la cache lo step esegue `pacman -Suu` senza sincronizzare i
  database e non usa la rete; senza la cache esegue `-Syuu` con 3 tentativi. Prima, ogni job scaricava `core.db` ed
  `extra.db` dall'archivio, che andava in timeout: 7 run fallite su 11 fra il 2026-11-21 e il 2026-11-27. Una cache
  creata in una PR vale solo per quella PR: dopo un cambio di chiave la prima run di `master` scarica di nuovo i
  database. Non risulta un altro mirror delle snapshot datate: il wiki dell'Arch Linux Archive blocca i client
  automatici, e i nomi `*.archive.pkgbuild.com` non rispondono (prova del 2026-11-28).
- Dopo l'apertura della PR la CI può partire con qualche minuto di ritardo: il comando di attesa è in
  [comandi.md](comandi.md).

## Linear

- Progetto `notcursesruby` del team Ichelema (`ICH`). Le issue sono in italiano (label di progetto `lang:it`); quelle
  scritte fino al 2026-11-22 sono in inglese.
- Le issue della revisione (ICH-441…ICH-475) hanno `Problem`, `Acceptance criteria` e `Required tests`; per
  ICH-214…ICH-232 il formato non è controllato.
- L'automazione GitHub → Linear cambia lo stato delle issue citate da una PR. Con un `Refs ICH-<n>` nel corpo una
  issue fuori dal lotto va a In Progress (lotto 2 della revisione; lotto 6 con ICH-542). Con l'ID nel nome del
  branch e solo `Refs` la issue non si chiude (PR #55, ICH-542: collegamento `contributes`). ICH-463 è andata a
  Done al merge della PR #27 (lotto 4) per la frase «close ICH-463» nel corpo: Linear legge una magic word anche
  dentro la prosa (controllo in Linear del 2026-12-21).
- Una regola di `.claude/settings.local.json` permette le mutation di Linear (`issueCreate`, `issueUpdate`,
  `issueRelationCreate`, `commentCreate`) se il comando inizia esattamente con
  `python3 /home/ichelema/.claude/skills/trinity/skills/linear/scripts/linear.py mutation`, senza variabili prima e
  fuori da un ciclo. Senza la regola il classificatore dei permessi bloccava `issueUpdate` («External System
  Writes», 2026-11-24); con la regola `issueUpdate` è passato il 2026-12-06 (criterio di ICH-554). Il 2026-12-10 il
  classificatore ha bloccato un `commentUpdate` preparato da un subagente (`trinity:linear`, con uno script che
  scriveva il body); la stessa mutation lanciata dalla sessione principale, dopo il sì dell'utente, è passata.
  Un body lungo va in un file JSON di variabili, scritto con il tool Write e passato con `--variables @<file>`: così
  sono passati `issueCreate`, `issueUpdate`, `commentCreate` e `commentUpdate` il 2026-12-10 e il 2026-12-11. In una
  sessione isolata in un worktree un comando con un heredoc (anche `python3 - <<EOF`) viene rifiutato («too complex
  to verify»): lo script che prepara il JSON va in un file.

## Shell

- I nomi dei worktree hanno un `+` (`improvments+ICH-694`, `review+ICH-694`), che in una regex è un quantificatore:
  `ugrep "^worktree $W\$"` su `git worktree list --porcelain` non trova la voce. Cerca il percorso con `ugrep -F`.
- In tmux il pannello mostra anche il comando digitato, quindi un marcatore come `echo EXIT=$?` compare già
  nella riga del comando; e dopo un Ctrl-C il terminale stampa `^C` davanti all'output (`^CEXIT=0`). Cerca
  `EXIT=[0-9]` senza `^`: non corrisponde a `EXIT=$?` del comando e trova `^CEXIT=0`.
- `pgrep -f '<testo>'` trova anche la shell del tool Bash, perché la sua riga di comando contiene lo stesso testo.
  Scrivi il primo carattere tra parentesi quadre (`pgrep -f '[r]spec --format json'`): la regex trova ancora il
  processo, ma non la propria riga.
- Blast Radius (`~/.claude/mods/blast-radius`) lascia passare senza conferma un `rm -rf` sotto `~/.claude/tmp/`,
  anche su una variabile, se la variabile riceve un percorso letterale nella stessa riga di comando, all'inizio o
  dopo `;` (`V=$(mktemp …)`, `&&`, `|` e subshell restano in attesa). Un
  comando in attesa che l'utente conferma più tardi parte quando lui preme Yes, anche a lavoro andato avanti.
- La finestra di AskUserQuestion copre il testo della risposta sopra: l'utente non vede una tabella scritta prima
  della domanda (lotto 46: due volte la risposta è stata «mostrami la tabella dei finding»). Una domanda che rimanda
  a una tabella va fatta in chat, con la tabella nello stesso messaggio; una domanda con AskUserQuestion contiene
  già tutti i fatti che servono.
