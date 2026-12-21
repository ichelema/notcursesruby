---
name: verify
description: Ricetta per verificare a mano notcursesruby (gem Ruby, wrapper di notcurses) con l'API pubblica, quando nell'ambiente non c'è un emulatore di terminale, su un terminale headless (ncvt, libghostty-vt 1.x) che mostra lo schermo e il cursore, o su un terminale finto su pty. Usala in /trinity:workflow:2_work-verify o per provare dal vivo Context, Direct, Visual, i widget e i segnali.
---

# Verifica di notcursesruby dall'API pubblica

La superficie è il confine della gem: script d'esempio con `require 'notcurses'` e l'API pubblica, mai le
funzioni interne. Cartelle, script e log vanno in `~/.claude/tmp/verify.*`
(`mktemp -d "$HOME/.claude/tmp/verify.XXXXXX"`), mai nel repository.

## Il terminale

notcurses aspetta, senza timeout, le risposte del terminale alle query dell'init. In questo ambiente non c'è un
emulatore utilizzabile:

- tmux staccato, o con un client dentro `script`, non risponde alle query: `Context.open` resta fermo anche con
  la lib di `master`;
- non c'è un display: gli emulatori partono solo su un display virtuale (Xvfb), e oggi è provato solo Kitty
  (sezione «Kitty su Xvfb»).

Funzionano due terminali senza display, più Kitty su Xvfb:

- **ncvt** (sezione sotto): un emulatore vero (libghostty-vt, il nucleo di Ghostty) che risponde da solo alle query
  e mostra lo schermo. Usalo quando la modifica si vede sullo schermo: testo, posizione e visibilità del cursore,
  schermo alternativo.
- **il terminale finto** delle spec: risponde solo a DA1 e alla posizione del cursore, ma può trattenere DA1 fino a
  un segnale (`FAKETERM_HOLD`). Usalo per i tempi dell'init.

### ncvt (libghostty-vt)

`ncvt.c`, in questa cartella, avvia un comando su un pty con `forkpty`, gli passa le risposte di libghostty-vt
(DA1, posizione del cursore, modi) e stampa lo stato dello schermo. La libreria va compilata una volta, fuori dal
repository:

```sh
B="$HOME/.claude/tmp/libghostty-vt"; V=1.0.1
mkdir -p "$B/dl" "$B/src" "$B/prefix" "$B/harness"
for f in libghostty-vt-$V.tar.gz libghostty-vt-$V-deps.tar.gz SHA256SUMS SHA256SUMS.minisig; do
  curl -fsSL -o "$B/dl/$f" "https://release.files.ghostty.org/libghostty-vt/$V/$f"
done
minisign -V -P RWQlAjJC23149WL2sEpT/l0QKy7hMIFhYdQOFy0Z7z7PbneUgvlsnYcV -m "$B/dl/SHA256SUMS"
(cd "$B/dl" && sha256sum --ignore-missing -c SHA256SUMS)
tar -xzf "$B/dl/libghostty-vt-$V.tar.gz" -C "$B/src"; tar -xzf "$B/dl/libghostty-vt-$V-deps.tar.gz" -C "$B/src"
(cd "$B/src/libghostty-vt-$V" && mise x zig@0.17.1 -- zig build --prefix "$B/prefix" \
  --system "$B/src/libghostty-vt-$V-deps" -Doptimize=ReleaseFast)
PKG_CONFIG_PATH="$B/prefix/lib/pkgconfig" cc -O2 -Wall -Wextra -o "$B/harness/ncvt" .claude/skills/verify/ncvt.c \
  $(PKG_CONFIG_PATH="$B/prefix/lib/pkgconfig" pkg-config --cflags --libs libghostty-vt) -lutil -Wl,-rpath,"$B/prefix/lib"
```

- libghostty-vt è stabile dalla 1.0 (ABI C stabile per tutta la serie 1.x). La build vuole Zig 0.17 e si ferma con
  le altre minor. Usa i tarball di `release.files.ghostty.org`, non l'archivio dei tag GitHub, che costruisce l'app.
- `minisign` è il pacchetto di sistema (`sudo pacman -S minisign`).

Uso: `~/.claude/tmp/libghostty-vt/harness/ncvt [-c COLONNE] [-r RIGHE] [-t SECONDI] [-m] [-s FILE] [-i FILE]
[-p LxA] -- comando` (`ncvt` non è nel `PATH`).

- `-s FILE`: lo script crea FILE con un'etichetta nella prima riga; ncvt aspetta che l'output si fermi, stampa lo
  snapshot, cancella FILE e crea `FILE.done`; lo script aspetta `FILE.done`, lo cancella e prosegue. Crea FILE con
  un rename, come `snap.rb` e `verify_reader.rb`: con `File.write` ncvt a volte lo legge vuoto e stampa "punto di
  controllo" al posto dell'etichetta. ncvt aspetta 200 ms senza output: un timer che fa un render a ogni giro blocca
  lo snapshot fino alla fine del processo.
  `verify_reader.rb`, in questa cartella, è un esempio completo (Reader: colonna 0, metà destre, cursore).
- Uno snapshot ha la riga `cursor x=.. y=.. visible=0|1 screen=primary|alternate replies=N` (posizione da 0,
  `visible` è il modo 25) e le righe dello schermo numerate da 0. Alla fine stampa uno snapshot e l'exit status.
- `-m`: terminale muto, non risponde a niente; con `-t` il comando fermo nell'init viene ucciso con SIGKILL.
- `-i FILE`: input dell'utente. Lo script crea FILE con un rename; ncvt ne scrive i byte sul pty (tasti, report
  SGR del mouse) e cancella FILE; lo script aspetta che FILE sparisca prima del prossimo input.
- `-p LxA`: pixel di una cella nella `winsize` del pty (per esempio `-p 10x20`). Serve per il mouse: libghostty-vt
  dichiara il modo 1016, quindi notcurses legge i report SGR in pixel, e con i pixel a 0 (senza `-p`) scarta ogni
  clic (`in.c:559-562`). Con celle LxA lo script manda le coordinate in pixel 1-based al centro della cella:
  `x*L + L/2 + 1` e `y*A + A/2 + 1` (con 10x20: `"\e[<0;56;71M"` preme il tasto 1 nella cella y=3, x=5, e la `m`
  finale lo rilascia). `verify_input.rb`, in questa cartella, è un esempio completo (un tasto e un clic letti con
  `Context#get`). Per il mouse di `Notcurses::UI` c'è anche il terminale finto su pty di
  `spec/integration/ui_pty_spec.rb`: un thread scrive sul master del pty le sequenze SGR in base 1 (`\e[<0;x;yM`
  pressione, `\e[<32;x;yM` movimento, `\e[<0;x;ym` rilascio), poi un tasto marcatore legato con `on_key`, che dice
  quando gli eventi prima sono stati consegnati. La preparazione di ogni scenario va in `app.post`, nel thread del
  ciclo.
- Lancia lo script con `TERM=xterm-256color LANG=C.UTF-8 LC_ALL=C.UTF-8` e
  `Context.open(termtype: 'xterm-256color', suppress_banners: true)`, senza `output:`.
- Prendi lo snapshot a widget aperto: la chiusura di un Reader con `cursor: true` spegne il cursore.
- ncvt non mostra la larghezza delle celle: per i glifi larghi stampa `Plane#at` nell'etichetta. `Plane#at` mostra la
  cella di notcurses, non quanto avanza il terminale: per la larghezza disegnata da Ghostty confronta la colonna della
  riga `cursor x=..` prima e dopo la stampa.
- **Modo 2027.** libghostty-vt misura la larghezza dei grapheme come l'app Ghostty solo con il modo 2027 acceso
  (`"\e[?2027h"`, larghezza per grapheme cluster). Senza, conta ogni codepoint da solo: una bandiera è larga 4 invece
  di 2. notcurses non tocca il modo. `Screen.open` di `screen` lo accende; uno script lanciato con ncvt direttamente
  lo scrive su stdout prima di `Context.open`. Misure del 2026-11-23 (ICH-586), con la colonna del cursore prima e
  dopo il testo:

  | Testo | notcurses | Ghostty 1.4.0 | Kitty 0.51.0 | ncvt senza 2027 | ncvt con 2027 |
  | --- | --- | --- | --- | --- | --- |
  | bandiera `🇮🇹` | 2 | 2 | 2 | 4 | 2 |
  | indicatore regionale da solo `🇮` | 1 | 2 | 2 | 2 | 2 |
  | `漢` | 2 | 2 | 2 | 2 | 2 |
  | coniugato `क्ष` | 2 | 2 | 1 | 2 | 2 |

  Misure del 2026-12-07 (ICH-590), Kitty 0.51.1 su un display virtuale (sezione «Kitty su Xvfb»; colonna del
  cursore con CSI 6n, schermo con `kitty @ get-text`): i coniugati di
  devanagari, bengali, gujarati, oriya, telugu e malayalam (`क्ष` `ক্ষ` `ક્ષ` `କ୍ଷ` `క్ష` `ക്ഷ`) sono larghi 1 su
  Kitty e 2 per notcurses e per ncvt con 2027; con U+200C dopo il virama (`Notcurses.break_conjuncts`) sono larghi 2
  dappertutto. Gurmukhi, tamil e kannada sono larghi 2 anche su Kitty. Con `"क्षab|"`, un render, poi `"X"` in
  colonna 3 e un altro render, Kitty mostra `"क्षabX"`: il residuo si vede solo con due render. Una consonante con un
  segno vocalico con spaziatura (`"रा"` `"रि"` `"री"` `"रो"`) è larga 1 per notcurses e Kitty, 2 per ncvt con 2027;
  dentro un coniugato (`"त्रि"`) ncvt è giusto, ma con U+200C (`"त्"` + U+200C + `"रि"`) il testo dopo si sposta.

### Prova rapida: `screen`

Per controllare in un minuto cosa vede l'utente, anche durante l'implementazione (regola 22 di
`memory/workflow/regole.md`: un consiglio in un messaggio o nello YARD si prova sullo schermo prima del commit). Lo
script di prova usa la lib del checkout che contiene `screen` (anche un worktree) e due helper di `snap.rb`, caricato da
`screen`:

```ruby
Screen.open do |nc|
  pl = nc.stdplane.create_child(rows: 1, cols: 10, y: 2, x: 10)
  pl.putstr("A🇮🇹B", y: 0, x: 0)
  Screen.snap(nc, "bandiera: contents=#{pl.contents.inspect}")
  pl.putstr("xyz", y: 0, x: 1)
  Screen.snap(nc, "sovrascritta")   # schermo: "Axyz"; senza il modo 2027 "Axyz B", con la B vecchia (ICH-586)
end
```

```sh
.claude/skills/verify/screen -c 40 -r 6 "$S/prova.rb"   # -a per stampare anche le righe vuote
```

`Screen.snap` fa il render e aspetta lo snapshot; l'etichetta va su una riga, al massimo 255 byte. Lo script di prova
sta nello scratchpad, non nel repository.

### Kitty su Xvfb

Kitty 0.51 (`/usr/bin/kitty`) parte su un display virtuale e risponde alle query dell'init come sul desktop: la
colonna del cursore (CSI 6n) e il testo dello schermo sono quelli di Kitty, non della grafica. Serve per un
consiglio che vale solo su Kitty (regola 22), per esempio `Notcurses.break_conjuncts` (ICH-590). Ricetta del
2026-12-08:

```sh
xvfb-run -a -s '-screen 0 1280x800x24' bash orch.sh    # orch.sh fa i tre passi qui sotto
```

1. In `orch.sh` avvia Kitty in background, con il controllo remoto su un socket astratto (`@`: il path di un
   worktree supera il limite dei socket Unix):

   ```sh
   kitty --config NONE -o allow_remote_control=yes --listen-on unix:@kitty-prova \
     -o initial_window_width=60c -o initial_window_height=12c \
     env LANG=C.UTF-8 LC_ALL=C.UTF-8 mise -C "$ROOT" x -- ruby -I"$ROOT/lib" prova.rb "$DIR" &
   ```

2. `prova.rb` apre `Notcurses::Context.open(suppress_banners: true)`, scrive, fa il render, scrive in `$DIR` il
   contenuto atteso (`Plane#contents` riga per riga) e un file `ready`, poi aspetta un file `done` prima di
   chiudere il contesto: dopo la chiusura lo schermo non c'è più.
3. Quando `ready` esiste, `orch.sh` legge lo schermo e crea `done`:

   ```sh
   kitty @ --to unix:@kitty-prova get-text --extent screen
   ```

Trappole:

- `get-text` restituisce il testo delle celle, non le colonne: uno spostamento si vede solo con due render (scrivi,
  render, sovrascrivi una parte della riga, render), perché il secondo lascia un residuo. Confronta ogni riga
  dello schermo con `Plane#contents` della stessa riga.
- Usa `bash`, non la shell della sessione (zsh non ha `mapfile`), e una cartella nuova per ogni prova, così un
  `ready` vecchio non fa leggere lo schermo prima del tempo.
- Gli avvisi `glfw error 65544` (DBus) e `PARSE ERROR` sulle proprietà terminfo sono innocui.
- `nc.detected_terminal` vale `"Kitty 0.51.1"` (su ncvt `"xterm-256color"`).

### Terminale finto

Il terminale finto delle spec di integrazione (`spec/integration/pty_spec.rb`): un pty con un thread
che risponde a DA1 e alla posizione del cursore.

```ruby
require 'io/console'
require 'pty'

master, slave = PTY.open
slave.winsize = [24, 80]
STDIN.reopen(slave)
answer = Queue.new
hold = ENV['FAKETERM_HOLD'] == '1' # con 1 il terminale risponde a DA1 solo dopo answer << true
Thread.new do
  loop do
    data = master.readpartial(65_536)
    data.scan(/\e\[6n|\e\[c/) do |q|
      answer.pop if q == "\e[c" && hold
      master.write(q == "\e[6n" ? "\e[5;7R" : "\e[?62;22c")
    end
  end
rescue IOError, Errno::EIO
  nil
end
opts = { output: slave.path, termtype: 'xterm-256color' } # Context: anche suppress_banners: true
```

Lo stato del terminale si legge da `slave.echo?`; l'output arriva su `master` (salvalo in una String per
contare quello che il programma ha scritto). Per i casi senza terminale basta
`output: '/dev/null', termtype: 'xterm-256color'` (con `drain_input: true` per `Context`).

Il verify di un blit `:pixel` si fa sul terminale finto a pixel delle spec (`pixel_terminal_script` in
`spec/integration/pty_spec.rb`), perché ncvt non ha la grafica a pixel. Per vedere lo schermo lo script salva i byte
arrivati al master del pty, e `ncvt -c 80 -r 24 -- sh -c "stty -echo; cat <file>"` li riproduce: senza `stty -echo`
le risposte di Ghostty alle query dell'init finiscono sullo schermo. Una metà sinistra orfana si vede così come un
glifo largo in più; con `Plane#at` una metà orfana dà l'EGC una volta sola, un glifo intero due volte.

## Lanciare gli esempi

- Lib del branch: `ruby -I<worktree>/lib esempio.rb`.
- Confronto con il codice di prima: `git -C <worktree> archive -o <tmp>/old.tar <commit> lib`, estrai l'archivio
  in `<tmp>/old` e lancia `ruby -I<tmp>/old/lib esempio.rb`. Il difetto deve vedersi con la lib vecchia e
  sparire con quella nuova.
- Una PR che non deve cambiare il comportamento (per esempio di prestazioni): lancia lo stesso script con la lib di
  `master` e con quella della PR e confronta gli output con `diff`; deve cambiare solo il pid. `screen` usa la lib del
  checkout che lo contiene: usa lo `screen` di ciascun checkout oppure, per una lib estratta con `git archive`, lancia
  `ncvt` come fa `screen`, con `ruby -I<lib> -r<skill>/snap.rb` e le stesse variabili d'ambiente.
- Sempre con un limite di tempo: `timeout -s KILL 30 ruby ...`.

## Segnali (Ctrl-C)

- Manda i Ctrl-C da fuori, come un utente: lo script scrive il proprio pid in un file, la shell fa
  `kill -INT <pid>`.
- Trappola: uno script bash non interattivo avvia i comandi con `&` e con SIGINT e SIGQUIT ignorati
  (`grep SigIgn /proc/<pid>/status` dà `0x6`). Metti `set -m` nello script che avvia il processo.
- Un processo fermo nell'init di notcurses (terminale che non risponde mai) esce con SIGTERM o SIGINT in circa 2 s
  (ICH-576: `Util.await_init`, `INIT_GRACE`). `kill -KILL` serve per i casi fuori dal limite, per esempio
  `Thread#kill`.

## Cosa provare

- Contesti: apertura e chiusura, `echo?` prima e dopo, registro (`Notcurses.active_context`), riapertura.
- Eccezioni asincrone: `Timeout.timeout`, `Thread#raise`, `Thread#kill` e Ctrl-C esterni durante l'init e le
  letture di file. Per le letture usa una FIFO con un writer esterno lento
  (`spawn(RbConfig.ruby, '-e', 'File.open(ARGV[0], "w") { |f| sleep 1; f.write(File.binread(ARGV[1])) }', fifo, png)`)
  e conta i descrittori in `/proc/self/fd` prima e dopo.
- Le finestre di un solo punto di codice (una seconda eccezione in una riga precisa) non hanno un innesco
  affidabile dall'API pubblica: le coprono le spec con `TracePoint`.

## Script di `bin/` (CLI)

Per gli script del progetto, per esempio `bin/mutate`, la superficie è la riga di comando, non la gem.

- Lancia lo script dalla radice del worktree: `mise -C <worktree> x -- <worktree>/bin/mutate <lista>.yml`. Le
  liste YAML vanno in `~/.claude/tmp/verify.*`, fuori dal worktree.
- Provalo in due modi: senza terminale, come lo lancia l'agente con il tool Bash, e da un terminale interattivo
  dentro tmux: `tmux -L <nome> new-session -d -s v -x 160 -y 40 -c <worktree> zsh -f`, poi `send-keys` e
  `capture-pane -p`. Nel terminale un processo figlio in un process group in background si ferma su `SIGTTOU`
  quando una spec apre `/dev/tty`: guarda `ps -o pid,pgid,tpgid,stat,cmd --forest -g <sid>`, dove `T` nella
  colonna `STAT` vuol dire fermo. Alla fine `tmux -L <nome> kill-server`.
- Ctrl-C da tmux (`send-keys -t v C-c`): controlla il codice d'uscita, lo stderr, i processi rimasti
  (`pgrep -af '/bin/rspec( |$)'`) e le cartelle temporanee dello script. Per il codice d'uscita cerca `EXIT=[0-9]`
  senza `^` nell'output di `capture-pane`: il pannello mostra anche il comando `echo EXIT=$?`, e dopo un Ctrl-C la
  riga comincia con `^C` (`^CEXIT=0`).
- Il percorso della suite intera di `bin/mutate` si prova con un mutante che cambia solo un commento di `lib/`:
  circa 2 minuti con `bin/pspec` in 4 processi, in background.
- Trappole: ogni file di `lib/` viene caricato da `require "notcurses"`, quindi il caso «file non caricato» si
  prova con una spec che non carica la libreria (per esempio `spec/ci_workflow_spec.rb`). Due esecuzioni insieme
  non vanno: la seconda esce con 2 per «un'altra suite». Un `to` con backslash si prova su un progetto di prova
  (una cartella con `git init`, un file di `lib/`, una spec e una copia dello script), perché nel repository il
  testo finale del file mutato non si vede.

### Checklist di uno script di `bin/`

I casi che il verify e le due review della PR #75 hanno trovato in `bin/mutate` (21 problemi). Il piano di
`2_work-issue` elenca quelli che lo script incontra, ognuno con la sua spec; il verify li riprova dalla riga di
comando.

- **Ingresso**: argomenti mancanti o in più, file inesistente, file malformato, lista vuota, voci vuote o `null`,
  campi del tipo sbagliato. Un errore d'uso esce con 2 e un messaggio, senza stack trace; una voce sbagliata dà il
  suo errore e la lista prosegue.
- **Testo**: `LC_ALL=C` con file non ASCII (Ruby li legge come US-ASCII); byte non UTF-8 nell'output dei processi
  figli; il testo dell'utente scritto com'è (`sub` con il blocco: una stringa di sostituzione interpreta `\&` e
  `\\`).
- **Processi figli**: lancio da un terminale interattivo in tmux (`SIGTTOU`, sopra); lo stato d'uscita letto, anche
  la morte per segnale (`timeout -s KILL` muore di SIGKILL, non esce con 137); lo stderr salvato per spiegare un
  errore. Una spec del timeout usa il `timeout` vero con pochi secondi, non uno finto. Uno script lanciato sotto
  `bundle exec` eredita `RUBYOPT=-rbundler/setup` e `BUNDLER_SETUP`: per provare un `BUNDLE_GEMFILE` diverso nel suo
  `bundle exec`, lo script toglie le due variabili all'avvio, altrimenti si ferma sul Gemfile.
- **Segnali**: Ctrl-C mentre gira un processo figlio e subito dopo l'esito; exit 130, nessuno stack trace,
  nessun processo e nessuna cartella temporanea rimasti.
- **Stato**: il checkout non cambia; i file si leggono dalla copia, non dal checkout che può cambiare mentre lo
  script gira; due esecuzioni insieme.
- **Esiti**: ogni esito positivo ha una spec che fallisce su una variante rotta dello script (un ramo tolto o un
  confine spostato), come un mutante della regola 28; un fallimento non confermato non dà mai un esito positivo.
