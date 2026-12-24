# Lezioni dei lotti

Insidie del codice, dei test e delle review, e scelte di design chiuse. Le lezioni diventate regole stanno solo in
[regole.md](../workflow/regole.md).

## Glifi larghi, egcpool e celle

- Le letture di `ncplane_at_yx_cell` restano tolleranti: egcpool pieno, piani con bitmap.
- I workaround di `keeping_base_cell` (ICH-531) e `blank_orphan_lefts!` (ICH-532) scrivono le celle grezze nei campi
  privati (`Plane::Internals`) e non girano senza.
- Per sapere se una scrittura con un EGC lungo entra nel pool non prevederlo con caricamenti di prova: il C rilascia la
  cella di arrivo prima di copiare, e linee, box e riempimenti fanno più copie. Prova la stessa chiamata C su una copia
  del piano (`Plane#rehearse!`, `ncplane_dup`), che ha lo stesso pool (ICH-582).
- `ncplane_at_yx` dà per una cella vuota l'EGC e lo stylemask della base (`notcurses.c:255-264`): per riscrivere una
  cella com'era leggila prima con `ncplane_at_yx_cell` (`""` per una cella vuota) e usa `ncplane_at_yx` (`strdup`) solo
  se la copia nel pool non entra, cioè per un EGC lungo (`Plane#kept_glyph`).
- Un ripristino dopo una scrittura fallita parte dalla cella che il C ha lasciato, non da quella di prima: con un EGC
  largo che non entra nel pool la cella di arrivo resta una metà destra ([bug-notcurses.md](bug-notcurses.md),
  `pool_blit_direct`). Le spec di una scrittura fallita provano un EGC stretto e uno largo.
- Le righe di `Plane#wrap_lines` non sono pezzi contigui del testo: lo spazio dove va a capo sparisce, e un segno
  combinante o uno ZWJ che formava un grapheme con quello spazio apre la riga dopo da solo. Un controllo fatto solo sul
  testo intero non vale per le righe: `puttext` ricontrolla il primo grapheme di ogni riga.
- Una regex con proprietà Unicode su un testo enorme costa: `/(?!\n)\p{Cc}/` su un EGC da 6 MB costa 150–210 ms, la
  stessa ricerca sui byte di `str.b` 5 ms (`TEXT_SUSPECTS` in `plane.rb`).
- Per svuotare un glifo tagliato da un resize che il C fa dentro un'altra chiamata (il blit `:pixel`, ICH-561) non
  leggere le celle prima per svuotare «le stesse» dopo: il resize sposta le righe con `y:` simbolico e su un piano che
  ha fatto scroll (`notcurses.c:976-994`), e su un piano 1x1 `ncplane_erase_region` copre tutto il piano e toglie il
  bitmap. Dopo il blit le celle non si leggono con `ncplane_at_yx_cell`: il wrapper scorre l'ultima colonna del
  framebuffer dai campi privati (`Plane#clear_cut_lefts!`).
- Un taglio fatto dal C sta sul bordo solo finché un altro resize non lo porta dentro il piano: il callback di resize di
  un figlio può riallargare il piano mentre il blit è ancora nel C. Per questo i resize Ruby controllano i bordi anche
  prima del resize C (`settle_cut_glyphs!`), ma non su un piano con il bitmap attaccato: lì ogni `ncplane_at_yx_cell`
  fallisce e scrive «invoked on a sprixel plane» nel log del C.
- Su un piano con un bitmap il controllo dei glifi larghi di `keep_glyphs_whole` legge le metà dal framebuffer privato
  (`Plane#fb_half`), non con `half_at`: i blitter di celle, `polyfill` e `gradient` scrivono le celle anche sotto il
  bitmap (`blit.c:1107-1215`, `fill.c:36-41`). `half_at` deve restare `nil` su quei piani: `kept_glyph` conta su quel
  `nil` (con una metà letta, una scrittura lunga fallita svuoterebbe mezzo glifo su sixel e su Kitty arriverebbe a
  `ncplane_at_yx` → `strdup(NULL)`), e `clear_cut_glyphs!` comincerebbe a svuotare i bordi a ogni `putstr`, con il
  rischio di `ncplane_erase` su un piano 1x1 (ICH-669).
- Per sapere se notcurses scrive un pezzo di larghezza zero non scegliere i caratteri con le categorie Unicode di Ruby e
  non misurare un grapheme di Ruby per volta. notcurses sceglie con `wcwidth` di libc (`egcpool.h:134`): U+3164 e U+FFA0
  sono lettere (`Lo`) con `wcwidth` 0, e un segno di Unicode 14-16 non è `Mn` per Ruby 3.1-3.4. notcurses decide dove
  finisce un pezzo confrontando ogni carattere con il primo del pezzo (`egcpool.h:123`): in
  `U+115F U+0E33 U+AC00 U+11A8` unisce i primi tre e stacca il jamo finale, mentre Ruby divide in `U+115F U+0E33` e
  `U+AC00 U+11A8`. `Menu#check_zero_width!` sceglie con `wcwidth` e fa dividere a notcurses il testo intero. Per un
  controllo che deve prevedere il C scrivi prima l'oracolo (lo stesso C sul testo intero) e confrontalo su nomi casuali:
  su 260.879 nomi la versione per grapheme dava 4 falsi negativi.
- Un pezzo solo per il C non vuol dire un grapheme solo per Ruby: la libunistring di sistema può essere più avanti di
  Ruby. La 1.5 unisce alla base 37 codepoint che Ruby 4.0.7 stacca, 130 con Ruby 3.4.12 e 285 con 3.1.7 (2026-12-22).
  Saltare `grapheme_clusters` quando `nccell_load` legge tutto il testo cambia quindi il risultato: con U+05C8 dopo gli
  accenti 1 cella invece di 2, e su Ruby 3.1 un testo con U+0897 scritto invece che rifiutato (ICH-717).
- `nc_pieces` passa al C il testo copiato una volta in un `MemoryPointer`: un `nccell_load` con il resto del testo
  (`str.byteslice(off..)`) per ogni pezzo costava il quadrato del numero dei pezzi (5,2 s per 1.048.574 pezzi da 1
  byte). Un controllo che mostra al C solo una finestra del testo (NUL temporaneo) distingue la fine naturale di un
  pezzo dal taglio (`piece_ends_at?`). Con l'egcpool del piano quasi pieno ogni pezzo di più di 4 byte cerca il posto
  nel pool un byte per volta (`egcpool.c:56-90`): 8 ms per pezzo con 8 byte liberi su 16 MiB, 0,8 ms con 64 byte liberi.
  Per `Menu` il costo è scritto nello YARD.
- Un controllo che carica testo nel C lascia una traccia anche quando lo rifiuta: l'egcpool cresciuto resta così fino a
  un `erase`, e `NcHelpers.plane_snapshot` non lo vede. `nc_pieces` divide i segmenti di almeno 8 KiB su un piano
  temporaneo, e `Cell#load_into` lascia comporre l'errore a `Plane#unloadable_cell!`, che fa lo stesso. Una spec di
  «rifiuto senza effetti» legge anche `poolsize` (`p.send(:internals, p.to_ptr)[:poolsize]`). Correggere un chiamante
  di `nc_pieces` per volta ha richiesto tre giri di review: il fix va nel metodo comune (lotto 66).
- Il C dei widget aggiunge caratteri al testo dell'utente: `" %s "` in `selector.c:103`, `630` e `718`. Dopo uno ZWJ
  iniziale `utf8_egc_len` unisce anche i due spazi (`egcpool.h:130-132`): un limite sul testo di un widget lascia 2
  byte di margine (`Util.widget_bytes!`, lotto 66).

## Gestori trap, segnali e thread

- Un thread Ruby nato con `Thread.handle_interrupt(Object => :never)` ignora anche il kill dell'uscita, e Ruby lo aspetta
  per sempre. L'hook `at_exit` del wrapper non basta a fermarlo: gira una volta sola, e non vede un contesto aperto o
  adottato dopo (i test di `minitest/autorun` girano in un hook più tardo). Il thread aspetta con un limite di tempo e
  guarda `Thread.main.alive?`, che è falso quando Ruby, finiti gli hook, aspetta gli altri thread: così fanno
  `InitRelay#wake` e `Util.watch_init` (Ruby 3.1.7, 3.4.12 e 4.0.7; ICH-820).
- Con altri thread Ruby che calcolano, ogni chiamata che rilascia il GVL costa fino a 100 ms per thread. Per molte
  scritture brevi su un pty usa `write_nonblock`, che tiene il GVL: ha dimezzato il tempo dell'init (ICH-820).
- Un `IO` dopo lo splat (`[a, *(io if c)]`) chiama `IO#to_a`, che legge fino alla fine: su un pipe aperto non torna mai.
- Un gestore `trap` gira anche al ritorno dei metodi C e dentro i blocchi, e `Thread.handle_interrupt` non lo rinvia.
  Per le finestre in review vale la regola 23.
- Nei filtri non usare `nonzero?` (guardia di ricorsione: `NameError` con un trap che lo chiama), ma `!= 0`.
- In uno stato senza lock (`Guard`) un'eccezione di un `trap` arriva dopo ogni chiamata C, anche fuori dalle attese e
  dentro l'`ensure`. Scrivi il flag locale subito prima della chiamata C che descrive, mai dopo, e tieni la chiamata
  dentro il `begin`. Evita di togliere un elemento e rimetterlo: `hand_off` lascia l'operazione in `@ops` e `exclusive`
  sottrae `@handing`. La spec di `guard_spec.rb` solleva dopo ogni scrittura di `hand_off`, una per giro (sottoclasse di
  `Array`).
- Ogni metodo che legge un puntatore C (`to_ptr`, `@ptr`, `Util.ptr_of`) comincia con `Guard.run` (oppure `visual_guard`
  o `created = Guard.run`), anche un `@api private` chiamato da un trampolino che gira già dentro `Util.guard` (per
  esempio `Plane#maximize_callback`). In `visual.rb` ogni lettura del puntatore del visual sta dentro il blocco di
  `visual_guard` (ICH-682). Senza, falliscono nel gate `spec/notcurses/guard_coverage_spec.rb` (statica) e l'audit
  `spec/support/guard_audit.rb`; le eccezioni motivate stanno nelle liste `exceptions` e `visual_pin_exceptions` della
  spec.
- Prima di Ruby 3.4 `Thread.handle_interrupt` non rinvia l'`Interrupt` di SIGINT, e Ruby consegna le interruzioni al
  ritorno dei metodi C. Un'operazione che deve sopravvivere a un secondo Ctrl+C usa uno stato condiviso recuperabile,
  non una variabile locale (schema `@claims` di `release_native!`).
- Il C chiama i callback di resize dei figli dentro `ncplane_resize`, dopo aver riscritto il framebuffer
  (`notcurses.c:1005-1009`). Una correzione di stato che il callback deve vedere (la cella base di ICH-531, `logrow` di
  ICH-214) va fatta prima del primo callback Ruby, nella lista `Context#base_restores` che `Plane.ruby_resize_function`
  esegue: fatta dopo la chiamata C, il callback vede lo stato vecchio. Prova anche un callback che ridimensiona il
  genitore e uno che fa scroll: con ICH-214 il primo rientrava nei resize senza fine, e lo scroll del secondo andava
  perso.
- Dopo un resize del C il confronto dell'indirizzo del framebuffer non prova che il resize sia fallito, se dei callback
  sono girati: glibc può ridare a un'allocazione della stessa misura l'indirizzo appena liberato (11 volte su 20 in una
  prova del 2026-12-03). Per il fallimento vale il valore di ritorno del C.
- Un `trap` che scarta i segnali delle ripetizioni non sostituisce il filtro dei tasti: per Ctrl+Z notcurses alza
  `SIGSTOP`, che non si intercetta. La distinzione fra pressione e ripetizione va prima del segnale.
- In Ruby il gestore di un segnale si legge solo sostituendolo: `Signal.trap('CONT', 'SYSTEM_DEFAULT')` in uno script di
  prova toglie la `sigaction` di notcurses, e il gestore C non riceve più il segnale. Per controllare che il wrapper non
  installi trap usa uno stub (`expect(Signal).not_to receive(:trap)`), non una lettura.
- Ruby sveglia con un segnale un thread che gira senza GVL in una chiamata C (`Thread#raise`, `trap`, `Timeout`): una
  `write` bloccata torna con EINTR, e `fputs` e `fflush` non la ripetono. Una gemella `_nogvl` di una scrittura stdio
  perde quindi dati (testo intero 21 volte su 30 con `Thread#raise`, ICH-612). Il rimedio è scrivere i byte da Ruby con
  `IO#write`, che ripete, dopo il flush del `FILE*`.
- `IO#wait_writable` prima di una scrittura vale solo per un terminale (`IO#tty?`): una pipe di Linux con l'ultimo slot
  pieno a metà non segnala `POLLOUT` ma accetta la `write`, e l'attesa resta ferma per sempre.
- Sotto `Thread.handle_interrupt(Object => :on_blocking)` Ruby consegna un'interruzione rimandata anche in due
  operazioni sulle stringhe, che non sembrano attese (ICH-227, misure del 2026-12-05). Su Ruby 3.1.7 ogni match di `\X`
  (`grapheme_clusters`, `each_grapheme_cluster`, `[/\A\X/]`, `scan(/\X/)`), anche su `"hello"`, ma non
  `match?(/\p{Cc}/)`. Da Ruby 3.2 una ricerca con una regex da 127 caratteri in su, anche ASCII, e la divisione di un
  cluster da circa 114 segni combinanti. `each_char` e le chiamate FFI non la consegnano. Un metodo che scrive più volte
  fa quindi tutte le ricerche e le divisioni prima della prima scrittura (`Plane#text_plan`), e un controllo ripetuto a
  metà scrittura usa i grapheme già calcolati o `each_char` (`Plane#narrow_plane_text!`).
- Un'interruzione che arriva in un callback Ruby chiamato dal C salta i frame C sopra di lui: dopo un `kill` nel
  callback di resize chiamato da `scroll_down` il piano è già cresciuto ma il cursore è rimasto sulla riga vecchia
  (`notcurses.c:1766` eseguita, `1771` saltata).
- Dentro un gestore `trap` `SizedQueue#push(x, true)` solleva subito `ThreadError` con la coda piena, e
  `SizedQueue#max=` funziona; la `push` bloccante non solleva ma attende, e lì Ruby rinvia gli altri segnali: Ctrl+C non
  la interrompe. Abbassare `max` sotto la dimensione non solleva, e un `kill` di un produttore in attesa non consuma
  posti (Ruby 3.1.7, 3.4.12 e 4.0.7).
- Ruby non ha un'API che dica se si è in un `trap`. La sonda `Mutex.new.synchronize { }` solleva `ThreadError` in un
  trap (anche in un Fiber o in un `Enumerator#next` dentro il trap, e in `trap('EXIT')`), mai fuori: un Mutex nuovo non
  è conteso e non passa dal Fiber scheduler. Solleva anche, non sempre, in un finalizer che il GC esegue con la stessa
  maschera dei trap. `Mutex#try_lock` non solleva e non serve come sonda. Costa circa 200 ns e un oggetto (Ruby
  3.1.7–4.0.7, `EventLoop#trap_context?`). È un comportamento dell'implementazione, non una promessa: una spec in un
  processo figlio lo segnala se cambia.
- Una scrittura in blocco da Ruby in un buffer C (`put_bytes` di `Visual#rotate`, ICH-554) chiede una guardia di
  rientranza: un gestore `trap` gira fra la lettura dei campi privati e la scrittura, e un metodo che rialloca il buffer
  farebbe scrivere in memoria liberata. Durante `rotate` i sei metodi che riallocano il buffer sollevano `VisualError`
  (`@reshaping`). Una copia del framebuffer fatta da Ruby una riga alla volta (`Plane#wide_cells`, ICH-556) rilegge
  `leny` e `lenx` prima di ogni riga, anche della prima, e torna al controllo cella per cella se sono cambiati.
- Una chiusura rinviata da un gestore `trap` protegge solo il codice che sta dentro la `Guard.run` interrotta: un metodo
  che prende il puntatore in una run (`idle!`) e lo usa dopo, fuori, lascia scoperto il resto del metodo. Ogni metodo di
  un widget che usa il puntatore è quindi una sola `Guard.run`. La chiamata in coda appartiene al Fiber interrotto: un
  Enumerator lascia quel Fiber sospeso dentro l'operazione, e la coda aspetta la sua ripresa.
- Su Ruby 3.1 con un Fiber scheduler `Util.blocking` esegue il blocco in un Fiber bloccante nuovo, e la sua pila non ha
  la `Guard.run` dell'operazione: un controllo che legge `caller_locations` (`Guard.running_here?`) risponde falso. Il
  codice che gira dentro un'operazione (chiamata C di `exclusive`, callback chiamati dal C con `Util.guard`) passa da
  `Guard.blocking`, che scrive il Fiber dell'operazione nella chiave `OP_FIBER`; il ciclo di `EventLoop`, fuori dalle
  operazioni, usa `Util.blocking`. Le spec di questi casi falliscono senza il fix solo con `bin/spec31`.
- Un rinvio che legge la pila (`Guard.running_here?`) non vede un Fiber o un thread creato dal gestore `trap`, né un
  altro thread che usa l'oggetto. Su `Visual` chi usa il puntatore lo segna sull'oggetto (il pin di `visual_guard`,
  ICH-682); su piani e widget la chiusura chiede a `Guard.deferral` come procedere (ICH-725, «Scelte di design chiuse»).
  Un controllo e un inserimento in due chiamate (`any?`, poi `<<`) lasciano una finestra a un gestore `trap`, che gira
  al ritorno del metodo C: la coda di `Guard` è un Hash per identità, e `[]=` controlla e inserisce in una sola chiamata
  C.
- Attorno a un distruttore C lo stato «chiuso» dei wrapper si scrive prima della chiamata, e dopo resta solo la pulizia
  che può mancare (callback, registro). Un'eccezione asincrona (un gestore `trap` che solleva, `Thread#raise`) arriva al
  ritorno di una chiamata qualsiasi, anche dentro un `ensure`: con lo stato scritto dopo il C restano wrapper aperti su
  piani liberati, e un lavoro rimasto in coda chiama di nuovo il distruttore. Se la scrittura prima del C è un ciclo su
  più oggetti, il ciclo ha un `rescue` che li riapre, perché il C non è partito (`Plane#family_destroy_now` con
  `Plane#mark_closed!`). La generazione del contesto avanza prima del C e di nuovo dopo. `$!` non dice se un'eccezione è
  in volo: dentro un `rescue` di chi chiama è un'eccezione già gestita. Per un fix di questo tipo scrivi la spec
  dell'interruzione sia prima sia dopo la chiamata C: con ICH-725 ogni fix di una finestra ne apriva un'altra accanto.
- Una lettura che il codice nuovo non usa più può fare anche da controllo di chiusura: togliere `parent.dims` da
  `Visual#create_plane` faceva arrivare al C il puntatore di un genitore già chiuso (ICH-757). Al posto di una lettura
  tolta resta la lettura del puntatore dello stesso oggetto, nello stesso punto.
- Un puntatore salvato prima di altro codice Ruby (`Visual::Internal.options` in `vopts[:n]`) si rilegge subito prima
  della chiamata C che lo usa, e di nuovo prima del disegno se fra la geometria e il disegno gira altro Ruby
  (`Plane#keeping_glyphs_whole`, `stream_aligner`): così fanno `create_plane`, `blit`, `geometry`, `stream` e
  `Visual.blit_buffer` (ICH-762, ICH-765). La rilettura non chiude la finestra di un Fiber ripreso in un gestore `trap`
  (dentro `to_ptr`, come in `create_child`). Dopo l'ultima rilettura la chiamata C riceve solo valori già calcolati e
  controllati: ruby-ffi esegue il `to_int` di un oggetto dell'utente dentro la conversione, dopo la rilettura (ICH-773,
  ICH-780 e ICH-789 in «Scelte di design chiuse»). Le spec intercettano la chiamata C con uno stub che solleva se riceve
  il piano chiuso: lo stub vede gli argomenti prima della conversione, quindi un `to_int` che chiude si prova
  controllando che gli argomenti siano `Integer` veri.
- Uno stato che dice «il C può aver rotto X» (il segno `@frame_spent` di `Visual`, ICH-748) si scrive prima della
  chiamata C che può romperlo, e lo toglie solo chi l'ha scritto: un oggetto nuovo per chiamata, e
  `frame_restored(mark)` lo toglie solo se è ancora quello. Un booleano scritto dopo il C, o tolto senza guardare chi
  l'ha scritto, perde il caso di un gestore `trap` o di un callback che rientrano fra la chiamata C e la scrittura.
  Durante `ncvisual_stream` il C chiama Ruby in due punti: i callback di resize dentro il blit del frame (prima del
  blocco) e il blocco; dopo il blocco decodifica il frame successivo. `Context#in_callback?` è vero per qualsiasi
  callback aperto nel thread (anche il blocco di un altro stream): per riconoscere i callback aperti da una certa
  chiamata C confronta `Context#thread_callback_depth` con quella registrata prima della chiamata.

## Test e coverage

- Una spec nuova su pty, thread o `fork` si prova anche sotto carico, prima della PR: 4 copie in parallelo sulla stessa
  CPU (`taskset -c 0`), per almeno 20 corse. Nel lotto 72 due spec passavano il gate in locale e fallivano 3 volte su 20
  e 1 su 32 così; la prima ha dato una CI rossa. Le cause: un conteggio dei fd che dipendeva da un thread che può finire
  da solo, e due scritture a 5 ms l'una dall'altra, che un processo sotto carico legge insieme. Una spec che mostra il
  difetto vecchio (con l'opzione che spegne il fix) deve ammettere ogni effetto noto del difetto, non solo il più comune.
- La spec di un limite su un prodotto (righe per colonne) usa misure asimmetriche nei due versi, per esempio 2 x 2^30 e
  2^30 x 2, in ogni metodo che fa il controllo: con le sole misure quadrate restavano verdi 5 mutanti su 7 che passavano
  due volte lo stesso argomento (ICH-792). Fra 2^31 e 2^32 - 1 celle il C fallisce senza scrivere: quelle misure girano
  nel processo di rspec anche senza il fix; da 2^32 serve un processo figlio.
- Una spec di un crash all'uscita del processo dipende da una corsa (ICH-737): il thread C deve girare fra il `dlclose`
  della pulizia e la fine del processo, e sotto carico spesso non ci arriva. La spec ripete il figlio 3 volte, e una
  spec unitaria controlla in modo deterministico il meccanismo del fix (i flag del `dlopen`): il mutante senza
  `RTLD_NODELETE` lo ferma quella. Lo script del figlio non chiude il master del pty, non usa la forma a blocco di
  `PTY.open` e non fa `fork`: ognuna di queste cose nasconde il crash.
- Il codice che gira solo nei processi figli delle spec pty non conta per SimpleCov: coprilo anche con spec nel processo
  di rspec (stub di `Process.exit!`, `Process.kill`, `Signal.trap`), come `spec/notcurses/init_exit_spec.rb`. Lo stesso
  vale per il codice di un Ractor diverso dal principale, che lasciava `lib/notcurses/ui/job.rb` sotto il 90 % per file:
  la spec esegue lo stesso corpo (`RUNNER`) nel Ractor principale, con un pipe vero.
- La coverage cambia di qualche centesimo fra una corsa e l'altra, perché alcune righe dipendono dai tempi dei thread, e
  il margine sulla soglia del 98 % delle righe (`minimum_coverage` in `spec/support/coverage_profile.rb`) è dello stesso
  ordine: 98,05 % sulla CI di `master` del 2026-12-21.
- Edit, Write e il testo dei comandi Bash (anche un heredoc) trasformano gli escape backslash-`u` con quattro cifre (per
  esempio backslash-`u0301`) nei caratteri veri; la forma con le graffe (`\u{1F1EE}`) resta. Per lo stesso motivo Edit
  non sostituisce una sequenza letterale (backslash-`u200D`) con il suo carattere: vede i due testi uguali. Riscrivi gli
  escape con uno script che costruisce i caratteri dai codici (`[92].pack('U')`, `[0x200D].pack('U')`), e nelle spec
  scrivi i codici con `pack('U*')`. `spec/source_chars_spec.rb` trova i caratteri nelle spec, ma non guarda i commenti
  YARD e il `CHANGELOG`: dopo ogni modifica controlla le righe aggiunte con
  `git diff -U0 | ugrep -P '^\+.*[\x{200C}\x{200D}]'`.
- Uno spy su `ncplane_dim_x`, `ncplane_dim_y`, `ncplane_cursor_x` o `ncplane_cursor_y` conta due volte una lettura:
  `inline_reimpl.rb` le reimplementa sopra `ncplane_dim_yx` e `ncplane_cursor_yx`, e `ncplane_halign` chiama
  `ncplane_dim_x`. Una spec che conta le letture conta solo le primitive (`plane_write_cost_spec.rb`).
- CI: allo scadere dell'attesa di `commands/ci.md` di Trinity (10 minuti) la run può ancora arrivare, e una volta GitHub
  non ha creato la run del `pull_request`: dopo 30 minuti un commit vuoto (`ci: retrigger CI`) l'ha fatta partire. Non
  dipende dal codice un job che fallisce al passo «Pacchetti dello snapshot» per un timeout di `archive.archlinux.org`,
  o al passo «Initialize containers» per il pull dell'immagine `archlinux` da Docker Hub (`Docker pull failed`):
  `gh run rerun <id> --failed`, a run conclusa. Un confronto con `headSha` di `gh run list --json` vuole lo SHA completo.
- Per le spec con un processo figlio usa `NcHelpers.run_child`: il suo commento spiega perché un `spawn` semplice o un
  process group non bastano.
- `rspec file:riga` con una riga calcolata prima di un edit esegue un altro esempio: ricalcola la riga dopo ogni edit
  del file.
- Una `TracePoint` crea il punto d'interruzione che la prova vuole osservare: con il tracing `Array#<<` appare come
  chiamata C, senza la VM usa `opt_ltlt`. Una finestra di un gestore `trap` dentro un metodo si prova con una
  `TracePoint(:line, :c_return)` limitata alle righe del metodo, che in ogni punto rientra nel metodo come farebbe il
  gestore (`guard_spec.rb`, `defer` rientrante). Una spec verde così prova che il metodo regge; una spec rossa solo al
  ritorno di `<<` o di `[]=` non prova una finestra reale: sotto una raffica di `USR1` (prova del 2026-12-15, Ruby
  3.1.7–4.0.7) il gestore non è mai girato dopo `h[k] = true` né, senza tracing, dopo `a << 1`, ed è girato dopo
  `a.push(1)`.
- `component_at(y, x)` trova sempre `root` sotto ogni punto: confronta con `equal` sul componente atteso oppure usa
  `not_to equal(root)`.
- Le spec dell'egcpool di `plane_spec.rb` costano per le scritture sotto prova con EGC da 6 MB e per i processi figli
  (circa 27 s su 75 s), non per la preparazione: riempire il pool con la FFI diretta in `NcHelpers.fill_egcpool` toglieva
  2,4 s su 106,7 s, ed è scartato (misura del 2026-12-13). Il costo cresce con i caratteri, non con i byte: un EGC da
  megabyte usa U+1D167 (4 byte), con `NcHelpers.big_egc` nel processo di rspec (ICH-805, da 126 a 79 s). Scartato il
  pool quasi pieno con EGC da 4 KB: le spec di ICH-582 e ICH-591 dipendono dal rapporto fra spazio libero ed EGC.
- `Plane#at` copia l'EGC della cella nell'egcpool, anche dalla metà destra di un glifo largo, e può far crescere il pool
  da 8 a 16 MiB: un helper di spec che legge il piano prima della scrittura provata non deve usarlo per quelle celle.
  `NcHelpers.plane_snapshot` le legge dal framebuffer (`NcHelpers.pooled_cell`). `ncplane_at_yx` non copia nel pool, ma
  su una metà destra orfana in colonna 0 richiama se stessa con x -1, il cursore (`notcurses.c:247-249`): la spec di un
  piano corrotto si bloccherebbe invece di fallire (ICH-805).
- La spec del limite esatto di 16 MiB (`plane_spec.rb`, «la misura dei pezzi larghi zero…», ICH-683) resta verde anche se
  i suoi testi diventano più corti di qualche byte: ha conteggi dispari di U+0301, che non si dimezzano per usare un
  segno da 4 byte. Dopo una modifica dei testi ricalcola i `bytesize`, perché il verde non basta (ICH-805).
- Per una prova di timer usa un `EventLoop` nuovo per ogni coppia di tasti: i timer di sicurezza dei run precedenti sono
  già scaduti e svegliano il ciclo.
- La geometria di `scale: :scale` si legge da `ncvisual_geom`: un secondo calcolo con i `Float` di Ruby non dà lo stesso
  rettangolo del C, che lavora in `float`.
- L'`open()` di una risorsa in un thread interno non dà la semantica di un'apertura bloccante: Ctrl+C interrompe
  l'attesa del chiamante, non l'`open()` del thread proprietario.
- In una spec che legge l'output di un pty ogni render, anche quello di preparazione, scrive dopo di sé un marcatore
  sullo slave e aspetta di leggerlo dal master (`bitmap_margins_script` di `spec/integration/pty_spec.rb`). Un render
  senza marcatore passava da solo e falliva sotto carico: il suo output finiva nel frame dopo (lotto 69). Una spec così
  si prova anche con la CPU satura; le misure e le suite che decidono un push girano invece con la CPU libera.
- Nel test della raffica su pty `Stats#input_errors` distingue una perdita da un ritardo: i timeout sotto carico
  coincidono con eventi scartati, e allungare il timeout non recupera il Ctrl+C perso.
- Le aspettative di rspec-mocks valgono per tutto l'esempio: uno stub `not_to receive` messo per il primo blocco di un
  esempio vale anche per il secondo. Due comportamenti con stub diversi vanno in due esempi.
- Con `-e` rspec filtra gli esempi di tutti i file passati: `rspec a_spec.rb -e "x" b_spec.rb` esegue solo gli esempi
  con «x» anche in `b_spec.rb`. I file senza filtro vanno in un comando a parte.
- In MRI una fetta in coda di una String lunga (`byteslice(cut..)`, `str[range]` che arriva alla fine) condivide il
  buffer dell'originale, anche dopo `.dup`, `.b` o `String.new`: chi tiene la fetta trattiene tutto il blocco. L'ultima
  parte di `split` condivide il buffer di tutto il testo; le parti di mezzo hanno un buffer proprio. Una copia vera è
  `''.b + fetta` (20 righe da 4 MB tagliate a 64 KiB trattengono 80 MB, con la copia 1,3 MB). Ruby copia nell'oggetto le
  fette corte: una spec della memoria (`ObjectSpace.memsize_of` più `reachable_objects_from`) usa una fetta lunga, per
  esempio 2000 byte (ICH-596, `LogView#append`).
- Una spec che misura i tempi di due thread dipende dallo scheduling: una spec così era verde 11 volte su 11 in locale e
  rossa nella CI. La spec prova la causa, non il tempo: per esempio `lock.owned?` all'ingresso di `Job.spawn`
  (`background_spec.rb`).
- Nel container della CI la suite gira come root: un `chmod 0` su un tty non impedisce di riaprirlo. Per provare un
  terminale che il wrapper non riapre, il figlio prende il pty come terminale di controllo (`setsid` + TIOCSCTTY) e apre
  stdin e stdout da `/dev/tty`.
- `Thread.list` contiene il «FFI Callback Dispatcher» di ruby-ffi, che non finisce mai: un `join` di tutti gli altri
  thread blocca il processo. Per aspettare i thread di un'operazione aspetta solo quelli nati durante l'operazione
  (`(Thread.list - prima).each(&:join)`). Per lo stesso motivo un processo che ha usato ffi non riceve mai il fatal «No
  live threads left. Deadlock?»: un `Queue#pop` senza produttori resta fermo per sempre, e una spec che in un figlio si
  ferma su una `Queue` aspetta il figlio con `Timeout.timeout` e `kill`.
- Su Ruby 3.1–3.4 `IO#close` e `IO#reopen` di un IO avvisano tutti i thread fermi sullo stesso numero di fd, anche se il
  fd resta aperto (Ruby non chiude i fd 0–2), e la loro operazione solleva `IOError` («stream closed in another
  thread»); Ruby 4.0 avvisa solo chi usa lo stesso oggetto IO. Il GC di un `IO.for_fd(n, autoclose: false)` non avvisa
  nessuno. Un IO preso in prestito non si chiude: `close` solo se `io.autoclose?` (ICH-628). Per spostare un fd che
  altri thread usano senza avvisarli serve `dup2` della libc, che Ruby non vede (ICH-630, `Direct#mute_stdout!`).
- Una spec di questa corsa ha un'operazione davvero ferma sul fd quando arriva la chiusura: `STDOUT.sync = true` (senza,
  su Ruby 3.1 una spec debole era verde 19 volte su 20 prima del fix), lo scrittore manda più del buffer della pipe (64
  KB), e il figlio aspetta `scribe.status == 'sleep'` prima dell'operazione e svuota la pipe solo dopo. Con la pipe
  piena un init che scrive sullo stdout aspetterebbe il lettore: `Context.new` non va in quella prova.
- La `TracePoint` `:c_return` vede il ritorno di una funzione attaccata con ruby-ffi, con `method_id` uguale al nome
  dato ad `attach_function` (Ruby 3.1.7–4.0.7, ffi 1.17.4): una spec si può fermare su una chiamata C, come su `dup2` in
  `direct_spec.rb`. Gli helper sono in `spec/support/nc_helpers.rb`: `NcHelpers.raise_at_c_return` ferma un thread al
  primo ritorno di un metodo e gli manda `Thread#raise`, `NcHelpers.with_other_thread_inside` esegue il blocco mentre un
  altro thread è dentro una `Guard.run`.
- Su Ruby 4.0 `Class#new` non dà `c_call` né `c_return`: per sollevare al ritorno di `FFI::NcCell.new` la `TracePoint`
  guarda il `c_return` di `initialize` con `tp.self` di quella classe, e filtra il metodo bersaglio con
  `caller_locations` (`NcHelpers.cell_interrupt_script`). Uno stress di `Thread#raise` dal thread principale con `sleep`
  brevi sembra fermo: dopo ogni `sleep` il principale aspetta il GVL fino a un quanto (100 ms) del worker, quindi 3000
  `raise` durano circa 5 minuti; 150 hanno colpito 3 volte su 3 una finestra di un solo punto (`half_at`, ICH-669).
- Per far fallire una funzione FFI in un processo figlio: `prepend` di un modulo sulla `singleton_class` di
  `Notcurses::FFI`. Il finto chiama la funzione vera con un argomento non valido (per `dup2`, `super(-1, to)`: `EBADF`
  senza toccare il fd 1) e non restituisce -1 da solo: `::FFI.errno` resterebbe quello di un'altra chiamata (`ENOTTY`),
  e la spec accetterebbe qualsiasi errno.
- Ruby crea pipe e socket già in `O_NONBLOCK`: una prova che simula un socket ereditato (inetd, socat) gli toglie il
  flag (`io.nonblock = false`), altrimenti misura un flag acceso prima del codice provato.
- Una spec o una sonda che deve vedere il rilascio del GVL alla condizione «nessun altro thread in `"run"`» aspetta
  prima che gli altri thread dormano: subito dopo `Direct.new` il thread interno dell'init è ancora `"run"`
  (`sleep 0.001 while Notcurses::Plane.computing_elsewhere?`, o `sleep 0.05`), e dopo `Thread.new` serve un
  `sleep 0.02`. Senza l'attesa la scrittura tiene il GVL e la spec misura il percorso vecchio. Un
  `Timeout.timeout(t) { d.putstr(testo) }` diretto crea o sveglia il thread di `Timeout`, quindi la scrittura tiene il
  GVL e l'errore non arriva; con il thread di `Timeout` già a riposo (`Timeout.timeout(t) { sleep 0.05; ... }`) l'errore
  arriva dopo il testo intero.
- Le lettere di prova contate nei byte del terminale non devono comparire nelle sequenze di escape dell'init e della
  chiusura: `c`, `m`, `n`, `h` e `l` ci sono (`\e[c`, `\e[39m`, `\e[6n`, i modi); con `k`, `w`, `y`, `z` e `j` i
  conteggi sono esatti.
- Una spec che chiama nel processo di rspec un metodo che deve fermarsi prima di un C che può abortire vieta la chiamata
  con `expect(Notcurses::FFI).not_to receive(:funzione)`: se il controllo regredisce la spec fallisce, e su una build
  con il C vero rspec non abortisce (`ncplane_qrcode` con libqrcodegen). La prova nel figlio con `heap_check` resta;
  quella nel processo di rspec serve alla coverage.
- Una spec che deve vedere il rilascio di un EGC dall'egcpool riempie il pool con due EGC da 6 MB (`NcHelpers.big_egc`)
  e ne scrive un terzo dopo l'operazione: con un solo EGC di pochi byte nel pool la spec resta verde anche senza
  `nccell_release`, perché una cella azzerata sembra rilasciata.
- `heap_check` (`MALLOC_CHECK_=3`) non segnala una lettura oltre un buffer: con ICH-734 sul codice sbagliato usciva
  con 0 o in crash secondo lo script, e senza `heap_check` il SIGSEGV arrivava 2 volte su 3. Per una lettura la spec
  controlla un fatto deterministico, per esempio quale piano vede il callback e su quale cade il resize. Se controlla
  il contenuto dopo una rotazione, serve un colore di testo non di default: con quello di default `█` ruota in celle
  vuote (`rotate_output`, `fill.c`).
- Una spec di una `free` con l'allocatore sbagliato (`heap_check`, `libc_malloc_debug`) libera blocchi oltre i 1032
  byte: sotto la soglia glibc 2.44 mette il blocco nella tcache senza controlli, e l'abort dipende dall'heap. Con 2000
  byte l'abort arriva alla prima `free` (`free(): invalid next size (normal)`), su Ruby 3.1–4.0. Prova la spec anche
  contro una variante che corregge solo il sintomo: le `free` dirette di 4 byte non la trovavano.
- Una spec di una lettura di memoria liberata su un buffer piccolo (pixel 8x8 di un visual, ICH-763) gira in un processo
  figlio con `GLIBC_TUNABLES=glibc.malloc.tcache_count=0` e `MALLOC_PERTURB_=165`: senza tcache il blocco liberato si
  riempie tutto del byte di `MALLOC_PERTURB_` (64 pixel su 64 sbagliati su `master`). Con la sola `MALLOC_PERTURB_`
  cambiavano solo i primi 4 (i puntatori della tcache), e la spec dipendeva dall'allocatore.
- Per fissare che il wrapper non provoca errori falsi nel log del C, lo script di una spec pty apre il contesto con
  `loglevel: :error` e la spec controlla che il messaggio non sia nell'output: `NcHelpers.run_child` unisce stdout e
  stderr del figlio (`pixel_cut_glyphs_script`).
- `spec/coverage_spec.rb` tiene l'elenco delle funzioni FFI che il wrapper non chiama: quando il wrapper comincia a
  chiamarne una va tolta dall'elenco, altrimenti la spec fallisce nel gate. Un `attach_function` nuovo cambia anche i
  due conteggi della stessa spec.
- La spec di un comportamento del C che il lotto documenta senza cambiare il codice è verde anche prima del fix: è
  un'eccezione alla regola 11 che approva l'utente, e la PR lo dice (ICH-567).
- rspec-core 3.13 calcola gli id degli esempi con una regex costruita dal percorso della directory corrente senza escape
  (`Metadata.relative_path_regex`). In un worktree con `+` nel nome (`bug+…`, `review+…`) gli id restano assoluti, e
  `--order rand:N` dà un ordine diverso da quello della CI. Per ripetere l'ordine della CI esporta l'albero in una
  directory senza `+` (`git archive <sha> | tar -x -C <dir>`) e lancia da lì
  `bin/pspec --order rand:N`, come la CI; per un solo processo rosso basta il comando rspec che `bin/pspec` stampa nel
  log («ripeti il processo»). Per lo stesso motivo in un worktree con `+` `bin/pspec --write-times` esce con 1 e
  `NoMethodError` dopo una suite verde: lancialo dalla directory esportata e copia `spec/support/spec_times.tsv`.
- Con `queue_limit:` una spec che chiama `post` dal thread principale con la coda piena, prima del primo `run`, si
  blocca: il thread principale non è ancora il thread del ciclo, e attende un `run` che lui stesso dovrebbe avviare. Il
  blocco che ferma il ciclo va accodato da un altro thread o da un blocco già in coda. Una spec che attende
  `Thread#status == "sleep"` usa una scadenza (`wait_sleeping` di `event_loop_spec.rb`), e un caso con un trap che può
  attendere gira in `NcHelpers.run_child`.
- In una sessione isolata in un worktree (`EnterWorktree`) un comando Bash con la parola `trap` viene rifiutato, anche
  come argomento di `rspec -e`: filtra le spec sul nome del contesto.
- Per provare una lettura oltre un buffer C senza crash, uno stub
  `allow_any_instance_of(FFI::Pointer).to receive(:get_bytes).and_wrap_original` confronta offset e lunghezza con la
  misura del buffer e restituisce zeri invece di leggere; `TracePoint.new(:c_return)` su una funzione C (per esempio
  `ncplane_dim_yx`) fa da `trap` in un punto preciso (spec di `wide_cells`).
- `PTY.spawn` con il blocco non chiude i due IO del pty all'uscita dal blocco: li chiude il GC più tardi, durante
  un'altra spec, e `NcHelpers.open_fd_count` di `spec/notcurses/context_spec.rb` conta due descrittori in meno. Chiudili
  nell'`ensure` della spec.
- Una regola sull'ordine dentro un `ensure` («nessuna chiamata di metodo prima del distruttore») si prova con un
  controllo statico con Prism: una `TracePoint` che interrompe un solo metodo non vedeva `if src && !plane.closed?`
  (ICH-736). Il controllo di `guard_coverage_spec.rb` chiede che la prima chiamata valutata dall'`ensure` di
  `Visual.blit_buffer` sia `ncvisual_destroy`, e ferma quella forma e `src.nil? || src.null?`.
- Un mutante che sopravvive perché la struttura dei dati garantisce già la regola (un secondo `[]=` sulla stessa chiave)
  è equivalente: la prova del fix è la spec rossa sulla versione di prima.
- Un uso dopo la distruzione si prova dalla superficie agganciando le funzioni C che usano il puntatore
  (`Notcurses::FFI`) e contando le chiamate dopo `ncvisual_destroy`, stampate prima di eseguirle. Non conta una
  distruzione «durante la chiamata dell'utente»: rinviata all'uscita della `Guard.run` del metodo, avviene ancora dentro
  la chiamata, dopo l'ultimo uso. Nella suite lo fa `use!` di `spec/integration/close_guard_spec.rb`: il figlio esce con
  6 prima di passare al C un puntatore già liberato.
- `closed?` di un oggetto con un proprietario (`Resource#closed?`: `@closed` oppure `@owner.closed?`) è vero anche solo
  perché il contesto è chiuso: dopo `Context#close` non prova che il wrapper abbia distrutto l'oggetto nel C. Una spec
  di distruzione aggancia il distruttore C (`ncvisual_destroy`) e, se conta l'ordine, anche `notcurses_stop`, nella
  stessa lista di eventi: con il solo `closed?` sopravviveva il mutante che saltava i visual in `Context#close`.
- Un rspec lanciato a mano vuole `< /dev/null`, come i comandi di [comandi.md](../workflow/comandi.md): il thread di
  input di notcurses legge il fd 0, e le spec «input da stdin chiuso» di `spec/notcurses/context_spec.rb` si aspettano
  l'evento EOF, che da `/dev/null` arriva subito.
- Una spec che legge un campo di una struct C appena allocata (per esempio `margin_b` di un piano nuovo, con
  `Plane::Internals`) può passare anche senza il fix: `malloc` ridà la memoria di un oggetto appena liberato, con i suoi
  valori (20 copie di `duplicate` avevano i margini C del piano liberato prima). La spec controlla anche la struct che
  il wrapper passa al C, con `and_wrap_original` sulla funzione FFI.
- Uno stub di una funzione C con l'oggetto creato da un `let` pigro dentro `expect { }` scatta già nella creazione
  dell'oggetto: `Visual.from_rgba` chiama `ncvisual_geom` senza contesto (le misure in pixel), e la spec passava anche
  sul codice senza fix (ICH-764). Crea l'oggetto prima dello stub (`before { visual }`) e fai agire lo stub solo sulle
  chiamate che il metodo provato fa (qui quelle con un contesto, `args.first`).
- Un calcolo ripetuto dentro il C non si prova contando le chiamate Ruby alla sua funzione FFI: con la geometria fallita
  `FFI.ncvisual_geom` partiva una volta sola anche prima del fix di ICH-769, perché il secondo calcolo è dentro
  `ncvisual_blit` (`visual.c:1155`). Le spec provano il fix con «nessuna chiamata al disegno C»
  (`expect(ffi).not_to receive(:ncvisual_blit)`) e con il log di notcurses: con `loglevel: :error` la spec conta le
  righe per chiamata.
- Una spec «il `kill` arriva dopo la prima scrittura C» aggancia `FFI.ncplane_putegc_yx` sul puntatore del piano della
  spec, non `FFI.ncplane_putstr_yx`, che è un ciclo Ruby di una `ncplane_putegc_yx` per EGC (`inline_reimpl.rb`). Una
  spec che prova che `close` aspetta legge `Thread#pending_interrupt?` del thread di lettura prima di sbloccarlo, e gira
  in un processo figlio con `NcHelpers.run_child`: una `close` bloccata nel processo di RSpec lascia un lettore vivo
  agli esempi dopo.
- Il gate esegue le due suite in parallelo: con la macchina carica (una sessione grafica, un'altra suite) una spec che
  aspetta un evento con una scadenza breve può perdere la gara. Una spec di questo tipo mette l'evento in coda prima
  della lettura che deve leggerne più di uno (`getvec` di `spec/integration/pty_spec.rb`).

## Scelte di design chiuse

- Risposte del terminale spezzate durante l'init (ICH-820): `InitRelay` (`lib/notcurses/init_relay.rb`) mette un pty
  interno al posto del fd 0 e un thread Ruby ci scrive solo sequenze intere; a init finito il fd 0 torna il terminale.
  `reassemble_replies: false` lo spegne. Scartati: il filtro dei tasti in `Context#get` (abort e blocco nascono nel C,
  dentro `notcurses_init`), la sola segnalazione a monte e il pty attivo fino a `close` (tutto l'input aspetterebbe il
  GVL, e i processi figli erediterebbero il pty come stdin). Un Esc da solo aspetta 50 ms: per questo una risposta
  tagliata nei primi 2 byte passa ancora in due pezzi. Alla fine dell'init l'attesa che notcurses svuoti il pty arriva a
  5 s: un limite corto perde tasti, e senza limite `new` potrebbe non tornare. Dopo l'init il difetto resta (ICH-832).
- Terminale più piccolo dei margini del contesto (ICH-816): `TerminalTooSmallError`, derivata da `RenderError`, prima
  del C, in ogni chiamata che disegna; `EventLoop#run` salta il frame e continua. Un terminale uguale ai margini resta
  valido. Scartati: il frame saltato in silenzio da `Context` (uno scroll perde righe, e `refresh` non ha misure da
  restituire), un `RenderError` generico (`EventLoop` non distingue il caso), il solo limite nello YARD, la scrittura dei
  margini privati del C.
- Render prima di una scrittura sullo stdplane che scorre (ICH-816, ICH-622): una riga allineata che entra non lo fa e
  si scrive con le misure dell'ultimo render, come `putstr` con `x:`; `Plane#puttext` di più righe ne fa uno solo, prima
  della prima riga e dopo i controlli del testo, poi va a capo per la larghezza nuova. Conseguenza accettata: sotto i
  margini un `puttext` di più righe che entrerebbe solleva `TerminalTooSmallError`. Scartati: il render solo se il testo
  scorre (118 combinazioni giuste su 168: il testo che entra nelle righe vecchie si perde al render dopo) e nessun
  render (46 su 168).
- Limite dell'area di un piano (ICH-792): 2^31 - 1 celle, con l'`ArgumentError` di `Plane.area!` prima del C. Vale anche
  nella creazione, dove il C sbaglia l'indice di una cella e non l'area, e nel piano intermedio di
  `Plane#resize_region`, che vicino al limite può far rifiutare misure finali valide. Scartati: `PlaneError`, perché un
  argomento sbagliato avrebbe una classe diversa dagli altri; la creazione senza controllo. In `Tree` una voce rifiutata
  resta nella colonna in cui il blocco l'ha spostata, e la toglie `Tree#delete`: scartato il ripristino della colonna da
  Ruby ([bug-notcurses.md](bug-notcurses.md), tabella «Piani»).
- Testo che non entra in nessun egcpool (16 MiB o più in un pezzo, ICH-794): `ArgumentError` ovunque, prima del C, perché
  l'argomento è sbagliato per ogni piano e `Cell.new` non ha un piano. `PlaneError` resta per l'egcpool pieno in quel
  momento. Scartati: `PlaneError` ovunque (la classe del lotto 65) e una classe per oggetto (`PlaneError`, `CellError`,
  `WidgetError`). I widget contano il testo intero e non i pezzi.
- Copie di una `Cell` (ICH-794): `dup` e `clone` danno una copia congelata (`Cell#initialize_copy`), come `Data` di Ruby.
  `Cell.own!` si fida di una `Cell` esatta e congelata, e valida ogni altra. Limite accettato: una `Cell` costruita con
  `allocate` e poi congelata può saltare `Plane#rehearse!`, senza crash perché `Cell#load_into` misura una copia della
  String.
- Un indirizzo di oggetto Ruby non è stabile, perché il GC compatta: non conservarlo in un `userptr` di notcurses. Per
  lo stesso motivo `nctab_userptr` non serve: i dati stanno in `Tab` e nella closure.
- Rilascio del GVL (regola 3): le scelte di ICH-609, ICH-611 e ICH-612, le misure, le strade scartate e i limiti aperti
  (ICH-620, ICH-624) sono in [studio-gvl.md](../design/studio-gvl.md), sezioni 4, 6 e 8–10. Lo studio non ha queste
  scelte:
  - Le scritture brevi tengono il GVL, per non aprire altre occasioni di ingresso concorrente nel C.
  - La porta esclusiva di `Guard` si chiude solo attorno a C che non può chiamare un callback Ruby dell'utente.
    Scartati: la porta aperta durante il callback e richiusa al ritorno (blocco inverso quando il thread aspettato è
    dentro il wrapper), la sola documentazione e un'attesa con scadenza (non distingue un terminale fermo). I callback
    interni (`:marginalized`, `:placewithin`) non chiedono una coda di errori per thread: rientrano dallo stesso thread,
    e l'errore viene rilanciato prima che l'operazione esca dalla porta.
  - Sullo stdplane che scorre un'eccezione asincrona arriva subito dopo l'EGC che va a capo, e il testo resta scritto
    fino a lì: per il testo intero lo YARD consiglia `Thread.handle_interrupt(Object => :never) { plane.putstr(text) }`.
  - Nelle scritture lunghe di `Direct` una `SignalException` interrompe subito la scrittura
    (`SignalException => :immediate` attorno all'attesa e a `IO#write`): senza, da Ruby 3.4 un Ctrl-C su un terminale
    fermo non uscirebbe mai. Un `Thread#raise(Interrupt)` interrompe come un Ctrl-C: Ruby non li distingue senza `trap`.
- `FFI.free` è `ncpalette_free` di libnotcurses-core (`attach_function :free, :ncpalette_free, [:pointer], :void`,
  ICH-483). `ncpalette_free` è solo `free(p)` (`notcurses.c:2594-2596`), quindi arriva all'allocatore del processo anche
  con `LD_PRELOAD`; la `free` cercata con `dlsym()` nell'handle di libc è sempre quella di glibc. Così le note `ALLOC`
  del layer FFI («liberare con free()») e la convenzione «`char*` del chiamato da liberare con `FFI.free`» sono vere.
  `Util.free` resta (ICH-449), ora equivalente. Scartati: `ncpalette_free` nel solo `ncplane_putwegc` (una ventina di
  note `ALLOC` resterebbero un consiglio sbagliato), la conversione senza `strdup` (resta aperto il contratto di
  `ncwcsrtombs`) e `FFI.free` come metodo Ruby (`NcPalette.new(nil)` alloca una struct, e cambiano i conteggi di
  `coverage_spec`). Trappola: `coverage_spec.rb` vede `free` «usata» solo per il testo `FFI.free` nel commento di
  `Util.free`; se il testo sparisce, la spec fallisce.
- `Direct#close` scarica gli stream della libc con `fflush(NULL)` prima di spostare il fd 1 su `/dev/null` (ICH-560).
  Scartato `fflush(stdout)`: serve anche il simbolo `stdout`, che su macOS si chiama `__stdoutp`. Limiti nello YARD di
  `Direct#close`, non corretti per scelta: il testo si perde se lo stdout rifiuta la scrittura; `close` aspetta con il
  GVL se uno stream è fermo; `fflush(NULL)` tocca anche gli stream che `Direct` non usa.
- `Direct#mute_stdout!` e `#unmute_stdout!` spostano il fd 1 con `dup2` della libc, non con `IO#reopen` (ICH-630): con
  uno scrittore fermo sul fd 1 `IO#reopen` dava `IOError` 20 volte su 20 su Ruby 3.1.7 e 3.4.12, `dup2` mai. Scartato:
  il limite scritto nello YARD. Un -1 di `dup2` diventa `SystemCallError` (`Util.dup2!`): ignorato nello spostamento
  (lo stop avviene con il fd 1 al suo posto), esce da `close` nel ripristino, e il registro si libera lo stesso
  (`mark_closed!` in un `ensure` di `release_native!`). Un fd 1 in sola lettura resta com'è. Il rollback dell'init
  (`undo` di `Direct#initialize`) ha ancora l'ordine vecchio: ICH-688.
- `Direct#stream` con `:pixel` e frame di altezze diverse (ICH-567): dopo un frame alto quanto lo schermo i frame
  successivi partono dalla riga 0 dello schermo, sui due modelli di terminale; il comportamento è documentato, senza
  cambi al codice. Scartato: riportare i frame bassi sulla riga di contenuto del primo. `stream` non può sapere di
  quanto è scorso lo schermo: dopo un bitmap sull'ultima riga il cursore è nello stesso punto sui terminali che scorrono
  e su quelli che non scorrono.
- Ordine delle righe dopo uno scroll (ICH-214): il wrapper corregge l'ordine, non rifiuta l'operazione. Usa funzioni
  pubbliche del C e scrive solo interi nei campi privati: `logrow` e la colonna `x` del cursore (nessuna funzione
  pubblica rimette il cursore a `x == colonne`). Il framebuffer non viene copiato né riscritto da Ruby, e la Fase 1 non
  cambia. Prima di un resize e di `autogrow = true` il wrapper fa due resize del C, il primo con una colonna in più: i
  callback di resize dei figli girano due volte in più e vedono la larghezza intermedia. `FadeContext` lega i colori
  alle righe in memoria: dopo uno scroll la riga nuova prende i colori della riga uscita. Scartati: il `PlaneError` per
  i piani che hanno fatto scroll; un helper nel layer FFI; il riordino del framebuffer da Ruby con una copia (fra la
  copia e la scrittura un `trap` o un altro thread può ridimensionare il piano); un retry senza limite dei due resize
  quando un callback fa scorrere il piano (un solo giro in più, il resto è un limite nello YARD); sopprimere i callback
  durante i due resize. Non provata: una coppia di resize che arriva direttamente alle dimensioni chieste, con un giro
  di callback in meno.
- Una guardia scritta in Ruby non copre i callback che il C installa direttamente: il resizecb nativo `:maximize`
  (`ncplane_resize_maximize`) ridimensionava il piano in rotazione e `rotate_merge` scriveva oltre il framebuffer
  (ICH-637). `:maximize` passa quindi dal trampolino Ruby `Plane#maximize_callback`, che esegue
  `Context#check_not_rotating!` e poi chiama la stessa funzione C; `:realign` resta nativo perché sposta soltanto. Una
  guardia nuova va accompagnata dalla caccia ai percorsi C che la bypassano: resizecb nativi, blit e stream `:pixel`
  (ICH-681), widget (ICH-735) e piani che il C crea durante la chiamata, come il piano temporaneo `copy` della rotazione
  (ICH-734, nascosto dal lotto 68). Una spec con un callback di resize controlla che il callback sia partito: un piano
  R x 2R ruota nelle stesse dimensioni e il C non chiama i callback (`notcurses.c:870-873`).
- Widget `Tabbed`, `Tree` e `Menu`:
  - `Tabbed` (ICH-220): l'intestazione segue il resize del piano al `redraw` successivo, non al resize stesso. Il
    wrapper non mette un callback di resize sul piano del chiamante.
  - `Tree` (ICH-221), riga del fuoco: scorrimento minimo. Il fuoco resta nella riga dell'ultimo disegno; se lì non sta
    intero, l'albero scorre solo quanto serve. Una voce non disegnata entra dal fondo se segue il fuoco dell'ultimo
    disegno, dall'alto se lo precede; per una voce cancellata vale il posto che aveva. Sopra la prima voce non restano
    righe vuote; in fondo non restano righe vuote se sopra ci sono voci nascoste o tagliate, e il fuoco scende di quelle
    righe. Scartato: lasciare il comportamento e restringere la frase dello YARD. Limite nello YARD: il wrapper
    riconosce una voce tagliata solo se il blocco restituisce più righe di quelle del suo piano.
  - `Menu` (ICH-219): un solo calcolo in Ruby del riquadro disegnato corregge insieme `mouse_selected` per le sezioni a
    destra e `offer_input` per le sezioni a destra e per quelle a sinistra che il C sposta perché non entrano. Un clic
    su un separatore, su una voce disabilitata o fuori dalle voci restituisce `false` senza chiamare il C.
- Sezioni di `Menu.new` (ICH-640): `Menu.new` solleva `ArgumentError` prima della chiamata C per le sezioni che fanno
  fallire `write_header` ([bug-notcurses.md](bug-notcurses.md), tabella «Widget A»):
  - Una sola sezione dopo `:right`. Scartati: ammettere altre sezioni che entrano in 2 colonne (nomi attaccati, e il
    clic sul secondo nome non apre) e rifiutare solo i casi che terminano il processo (restano sezioni invisibili).
  - Tre controlli sui nomi delle sezioni, non sulle voci: nessun pezzo di larghezza zero, la lettera della scorciatoia
    nella colonna del suo grapheme, al massimo 1 MiB in tutto (`Menu::SECTION_NAMES_MAX_BYTES`). Scartata la prova di
    `write_header` su un piano gemello: circa 40 righe del C da rifare in Ruby.
  - Scorciatoia (ICH-684): `Menu#find_letter` rifà `mbstr_find_codepoint` con `FFI.towlower`, e `Menu#piece_column` dà
    la colonna del pezzo della lettera; il nome è rifiutato solo se le due colonne sono diverse. Passano un nome ASCII,
    un nome senza la lettera e una lettera con la colonna per codepoint negativa (il C non sottolinea niente). Nessun
    ramo per i locale non UTF-8: notcurses parte solo con UTF-8 o ASCII, e nel locale ASCII `Widget#text!` rifiuta già i
    nomi non ASCII. Scartati: una copia di `towlower` in Ruby (dipende dal locale e dalle tabelle di glibc: un falso
    negativo è un crash); rifiutare solo quando la cella cade fuori dal piano (dipende dalla larghezza del genitore); un
    fix nel C a monte (la issue aspetterebbe una release di notcurses); la scorciatoia gestita in Ruby in `offer_input`
    (si perde la sottolineatura). Fuori perimetro: il genitore più stretto della barra (ICH-689) e le scorciatoie delle
    voci (ICH-690).
- Chiusura e focus di `Notcurses::UI`:
  - Chiusura (ICH-459): `Component#close`, `Dialog#close` e `Container#close_parts` usano `Util.run_steps`: ogni passo e
    ogni figlio si chiudono anche dopo un'eccezione, anche `Interrupt` e `SystemExit`, o un `throw`. Vince la prima
    uscita: la prima eccezione, anche se dopo dei passi escono con `throw`; senza eccezioni prima, il primo `throw`, e
    le eccezioni dei passi dopo, anche un `Interrupt`, si perdono. Durante un `Thread#kill` i passi rimasti girano e il
    thread si ferma. `App#close` non è ancora coperto: ICH-646.
  - Focus (ICH-461): un `focus(nil)` esplicito della radice non vale nel `Dialog` che si apre e torna alla sua chiusura.
    Il focus perso per un layout senza resize torna al componente che lo aveva; un componente nuovo e visibile prende il
    focus anche dopo un `focus(nil)`; una chiamata diretta a `Component#layout` non assegna il focus. Il componente da
    ridare si controlla nell'albero prima di chiedergli `focusable?`, e il primo candidato si cerca senza chiedere
    `focusable?` a quelli dopo.
  - `Dialog` stretto (ICH-460): sotto una colonna per pulsante il comportamento resta quello di prima; sopra, un
    pulsante a 0 colonne prende una colonna dal pulsante più largo.
- Un `Plane` preso in prestito (`Context#plane_for`, `tracked: false`) risulta `closed?` appena il contesto distrugge un
  altro piano, perché confronta la generazione del contesto (`Plane#closed?`). Un widget che usa un piano del C non suo
  conserva il puntatore e chiede un `Plane` nuovo a ogni uso (`Tabbed#fit_header!`): tenere il `Plane` in una variabile
  d'istanza dava `ClosedError` al `redraw` dopo la chiusura di un piano estraneo.
- Tre alternative escluse dalla superficie idiomatica: niente `Plane#putchar`, perché l'unità a schermo è l'EGC e
  `putegc` accetta già un codepoint; niente troncamento silenzioso di una riga troppo lunga, perché maschera una
  richiesta che non entra; niente seconda classe per il plot `double`, perché le due famiglie C condividono operazioni e
  opzioni e cambia il tipo del campione.
- `Direct` e `Plane` restano diversi per scelta chiusa: `channels:` in `Direct` nomina i colori della scrittura, `from:`
  in `Plane` l'inizio della sfumatura; `Direct#print_aligned` resta separato, perché `Direct#putstr` rispecchia la
  primitiva non allineata.
- Durante `App#run` `LogView#append` e `#clear` non disegnano: segnano la vista (`App#redraw_later`), e
  `App#render_frame` la ridisegna una volta prima del render (ICH-605). Scartati: un timer di 60 draw al secondo dentro
  `LogView` (seconda politica di frame) e un draw più economico senza rinvio (al massimo il 20 %: il 75 % del draw è
  `ncplane_putstr_yx`). Il limite dei render senza un task pronto è ICH-614, che riapre la scelta di ICH-606: ogni
  render rispetta `max_fps`, e un render rimandato parte anche senza eventi nuovi (timer).
- Il callback FFI può riprendere il GVL, ma `rb_rescue2` di ruby-ffi intercetta le eccezioni e non i trasferimenti
  `throw`, `break`, `return`: l'`ensure` del trampolino resta obbligatorio.
- `EventLoop#background` (ICH-608, ICH-619): scelte, misure e strade scartate sono in
  [studio-ractor.md](../design/studio-ractor.md), punti 4 e 5 e decisioni D5–D9.
- `FdPlane#close` e i metodi di testo (ICH-227): `Plane#puttext` fa tutti i controlli del testo prima della prima
  scrittura C, come `Plane#putstr`, quindi una `close` li ferma prima che scrivano, mai a metà testo. Scartate: una
  maschera `Thread.handle_interrupt(Object => :never)` nei thread di lettura di `FdPlane` e `Subprocess`, e la sola
  correzione dello YARD. `Reader`, `Cell` e `box` restano senza questa garanzia. Due limiti nello YARD di `FdPlane`: lo
  stdplane che scorre (ICH-611) e un piano con l'autogrow mentre il callback di resize Ruby di un figlio aspetta
  (quell'attesa è del blocco). Per il secondo sono scartati la crescita del piano prima della scrittura (per `putstr`
  serve scrivere il testo due volte), il rinvio del `kill` attorno al callback (`close` fa `join` senza scadenza) e il
  rinvio dei callback dell'utente a fine scrittura (ICH-647: cambia un comportamento già scelto). Dentro
  `handle_interrupt(:never)` `close` aspetta anche un callback di resize che aspetta: lo YARD lo dice. La larghezza che
  il piano ha alla chiamata è il vincolo di `puttext`: una riga più larga è rifiutata prima di scrivere, anche se un
  callback di resize allargherebbe il piano durante la scrittura. `wrap_lines` misura la parola intera e la scrittura i
  pezzi di `text_plan`: per pochi testi Unicode le due misure non coincidono, e vale quella della scrittura.
- Limite della coda di `EventLoop#post` (ICH-231): keyword `queue_limit:` di `EventLoop.new` e `App.new`, da 1 a 2**31 -
  1, default `nil` (nessun limite). Con il limite la coda è una `SizedQueue`: `post` da un altro thread attende un
  posto, anche con `run` fermo (fino al run successivo); dal thread del ciclo (quello dell'ultimo `run`, anche dopo la
  sua fine) e in un gestore `trap`, in qualunque thread giri `run`, non attende e accoda oltre il limite (`max += 1`,
  riassorbito prima del pop successivo), senza contatori a parte. `try_post` non attende mai e restituisce false con la
  coda piena, anche dal thread del ciclo. Il risultato dei job di `background` entra oltre il limite
  (`EventLoop#post_result`): il thread di consegna è uno per processo, e un'attesa fermava i job di tutti i cicli. Il
  trap si riconosce con la sonda `Mutex.new.synchronize` («Gestori trap, segnali e thread»), solo nel thread principale
  e solo con il limite. Scartati: sollevare un errore in un trap (l'eccezione arriva al thread principale nel punto
  interrotto); un thread di consegna per ciclo (su Ruby 3.x due thread non attendono insieme un Ractor); `try_post` con
  ripiego per i job; la sola documentazione. Limiti nello YARD: un thread che riempie la coda prima di chiamare `run` si
  blocca; mentre arrivano blocchi oltre il limite, un altro thread può accodare per un momento oltre il limite.
- Drag del mouse con cattura del puntatore (ICH-457; design in [fase3-design.md](../design/fase3-design.md), sezione 2,
  «Drag del mouse»). Metodo separato `Component#offer_drag`, default false; il rilascio va a `offer_input` del
  componente catturato; una cattura interrotta (chiuso, nascosto, `Dialog` aperto) manda il resto del drag solo a
  `on_input`, anche se il componente torna visibile; un movimento consumato non arriva a `on_input`. Scartati: un
  predicato sull'evento dentro `offer_input` e l'evtype `:repeat`. Uno stato che deve cadere a una transizione
  (nascosto, dialogo aperto) si azzera nel punto della transizione (`App#release_capture`, da `Component#layout(0, 0)`
  prima del resize e da `release_focus`; ramo dei dialoghi di `attached`), non si controlla al prossimo uso: il
  controllo pigro non vede un'interruzione già finita. Ogni pressione ha una cattura sua (`App::Capture`, ICH-658 e
  ICH-659): una classe semplice e non uno `Struct`, perché l'elenco dei rilasci in consegna la toglie con
  `Array#delete`, che confronta con `==`. La cattura nasce prima di `change_focus`, è pronta solo dopo, e il rilascio la
  tiene raggiungibile durante i callback: così il codice dell'utente che gira in mezzo (il `draw` del cambio di focus,
  il callback del rilascio) non può farla tornare dopo averla fatta cadere. Se dopo `change_focus` il componente della
  pressione non è più visibile o nella radice attiva, pressione e drag vanno solo a `on_input`. Un controllo che scarta
  un evento fa cadere anche lo stato legato a quell'evento (la cattura della pressione scartata), non solo il
  destinatario. Dopo `change_focus` un metodo pubblico restituisce il focus reale (`@focused`), perché i ridisegni
  dell'utente possono chiudere o cambiare il candidato (`focus_next` e `focus_prev`), mentre Tab resta consumato se
  c'era un candidato (`focus_key` chiama `cycle_focus`).
- Chiusure da un gestore `trap` e Fiber sospesi (ICH-540 e ICH-541). ICH-540, «Rinvio + errore»: da un gestore che ha
  interrotto un'operazione del thread principale (`Guard.deferral` risponde `:fiber`) `Plane#close`,
  `Plane#family_destroy` e `Widget#close` vanno in coda (`Guard.later`) e girano nella forma immediata (`close_now`,
  `family_destroy_now`) all'uscita della `Guard.run` più esterna del Fiber interrotto; fino ad allora l'oggetto risulta
  aperto. `Context#drop_planes` dal gestore solleva `ContextError`. Ogni metodo di `Tabbed`, `Tree` e `Reel` che usa il
  widget è una sola operazione, e i blocchi dei tablet di `Reel` girano dentro l'operazione. ICH-541, «Blocco fuori»: il
  blocco di `Direct#stream` e di `Visual.from_plane` gira fuori da `Guard.run`, così con un Enumerator lasciato a metà
  `close` ferma subito. Limite nello YARD: un Fiber sospeso nel blocco di un callback C (`Visual#stream`, resize) o di
  un tablet di `Reel` rinvia lo stop fino alla ripresa, perché dopo il callback il C usa ancora il contesto
  (`ffmpeg.c:513-548`). Scartati: «subito chiuso + distruzione C in coda» (double free con `family_destroy`, callback di
  un oggetto zombie); `ContextError` per tutti i metodi (circa il 98 % dei segnali in un'app che disegna sempre);
  rinviare `drop_planes` (distruggerebbe anche i piani creati dopo la richiesta); il conteggio delle operazioni per
  Fiber in `@ops` (un Fiber antenato riprende su memoria liberata, +48–50 ns per `Guard.run`); `Fiber#kill` (solo da
  Ruby 3.3); lo stop nell'hook `at_exit`; per `Reel`, una `Guard.run` solo attorno ai passi C (double free a metà di
  `wipe`). Lo stesso difetto in altri metodi che distruggono è ICH-671.
- Distruzione del visual all'uscita di `visual_guard` (ICH-668): l'`ensure` di `visual_guard` rinvia `ncvisual_destroy`
  con `Guard.defer` quando il thread è dentro un'altra operazione del wrapper (`Guard.running_here?(own: own_runs)`), e
  non rimette in coda un visual già distrutto. `running_here?(own:)` non conta le `own` `Guard.run` del chiamante:
  `Visual#stream` passa `own_runs: 1`, perché apre la sua `Guard.run` subito prima di `visual_guard`. Scartati:
  `running_here?` senza `own` (con `stream` rinvia sempre, e la coda di `Guard` si svuota solo con `@ops` vuoto in tutto
  il processo, quindi un `close` da un altro thread durante `stream` aspettava le operazioni degli altri thread); un
  rinvio solo dentro un trap (una consegna che non viene da un trap, come il `TracePoint` delle spec, lasciava il
  use-after-free); `visual_guard` fuori dalla `Guard.run` di `stream` (`ncvisual_destroy` dopo un `notcurses_stop`
  rinviato). Limite nello YARD di `Visual#close`: dentro un'altra operazione del thread la distruzione va in coda anche
  se quell'operazione non usa il visual.
- Ogni metodo di `Visual` occupa il visual (ICH-682), strada «PIN completo»: ogni metodo d'istanza che usa il puntatore
  lo legge solo dentro `visual_guard`; un `close` da un altro thread, da un gestore `trap`, o da un Fiber o un thread
  creato dal gestore, trova `@in_use` non vuoto e lascia la distruzione all'uscita del pin. Un solo pin per chiamata.
  Opzione A (`own_runs: 0`): l'uscita del pin mette la distruzione nella coda di `Guard`, eseguita quando nessuna
  operazione è in corso nel processo; `decode`, `decode_loop` e `stream` distruggono ancora al ritorno, nel loro thread.
  Costo misurato (64x64): `at`, `set` e `polyfill` invariati, `dims` +0,16–0,23 µs. Scartati: il pin solo in `rotate` e
  `with_region` (resta la finestra fra `to_ptr` e la chiamata C dei metodi brevi); «CODA», il rinvio da un trap con la
  sonda `Mutex` (restano `Thread.new { v.close }.join` nel gestore e un `close` da un altro thread fuori da un trap); un
  segno per thread o per Fiber in `Guard.run` (non vede il thread nuovo né il worker); il limite nello YARD; l'opzione
  B, `own_runs: 1` nei pin nuovi (indeboliva 6 esempi di ICH-668). Limite nello YARD: un Fiber sospeso dentro un metodo
  del visual tiene il visual e il close del contesto fino alla ripresa.
- Chiusure di piani e widget con un'operazione di altri in corso (ICH-725), strada «Rinvio, due code»: `Guard.deferral`
  risponde `nil` (chiusura subito), `:fiber` (gestore con la `run` interrotta sulla sua pila: va in `Guard.later`, come
  ICH-540) o `:idle` (un'operazione in corso non è sulla pila del chiamante, e il chiamante è in un trap o in un thread
  non principale: `Guard.defer_idle` mette un `Guard::IdleJob` nella coda `@pending`, eseguito quando `@ops` è vuoto).
  Vale per `Plane#close`, `Plane#family_destroy` e `Widget#close`. `Context#drop_planes` solleva `ContextError` solo nel
  thread principale dentro un trap; da un altro thread entra in `Guard.run` come prima, e aspetta solo la fine di una
  chiamata senza GVL di un altro thread. Il ramo `:idle` non entra in `Guard.run`: un Thread creato dal gestore durante
  una chiamata senza GVL aspetterebbe la porta del principale, fermo nel `join`; per questo `family_destroy` fa lì a
  mano i controlli «chiuso, non posseduto, callback». Un `IdleJob` trasforma un errore del wrapper in un avviso su
  stderr, perché chi svuota la coda è un'operazione estranea. Limiti nello YARD: un thread creato dal gestore
  (`Thread.new { nc.drop_planes }.join`) distrugge i piani mentre l'operazione interrotta li usa; un Fiber o un
  Enumerator creato fuori dal gestore e ripreso dentro chiude subito; un gestore diretto chiude alla fine della sua
  operazione anche se un altro thread usa il piano; un thread può entrare in un'operazione fra il controllo e la
  distruzione. Scartati: «PIN» come ICH-682 (+10–18 % su `putegc`, 135 `Guard.run` da cambiare, non copre i piani letti
  con `address_ptr`); una sola coda a riposo (rinvia anche nel thread principale e cambia 2 esempi di ICH-540); un segno
  per thread o per Fiber; il solo YARD; `drop_planes` che solleva per ogni operazione di altri (28 `ContextError` su 40
  da un thread in un'app che disegna); l'errore della distruzione a riposo che esce dall'operazione che svuota la coda.
  La stessa finestra nella pulizia di `Widget#close_now` è ICH-733.
- `Context#drop_planes` lascia aperti i `Visual` (ICH-726): `close_children(except: Visual)` chiude solo i figli con un
  piano (widget e `UI::App`); un `ncvisual` non tiene piani (`visual-details.h:22-29`), e `Context#close` lo distrugge
  ancora prima di `notcurses_stop`. Limite nello YARD: un altro thread che chiama `drop_planes` mentre un visual disegna
  su un piano diverso dallo stdplane (`Visual#blit`, o `Visual#stream` con `plane:` fra due frame) fa disegnare il C su
  un piano distrutto. Scartati: il solo YARD che dice che `drop_planes` chiude anche i visual; un `ContextError` di
  `drop_planes` con un visual in uso (copre solo i visual e lascia aperta la corsa).
- Glifo di arrivo dopo una scrittura fallita con l'egcpool pieno (ICH-591), strada B: `Plane#restore_glyph!` riscrive un
  EGC di più di 4 byte con una sola copia nel pool (`Plane#put_egc_colored`; [bug-notcurses.md](bug-notcurses.md),
  tabella «Piani»), e non costa niente quando la scrittura riesce. Scartata la prova su una copia del piano con
  `Plane#rehearse!`: +20 % su un EGC da 6 MB e circa 3 volte su 50 emoji ZWJ in un piano 60x200.
- Coniugati indiani su Kitty e limite in byte delle righe di `LogView`:
  - ICH-590: limite documentato più un metodo esplicito, `Notcurses.break_conjuncts(text)`, che l'applicazione chiama
    solo su Kitty (su Ghostty peggiora il testo: lo YARD lo dice); nessuna scrittura del wrapper cambia il testo da sola
    ([bug-notcurses.md](bug-notcurses.md), tabella «Piani»). Scartati: ZWNJ automatico solo su Kitty, ZWNJ automatico
    ovunque, la sola documentazione, il rifiuto del testo su Kitty.
  - ICH-596: una sola keyword, `max_line_bytes:` di `LogView.new` (default 65 536, minimo 4), senza alias per
    `max_partial_bytes:`, che non è mai uscita in una release. Vale per ogni riga, finita o no: due limiti diversi non
    hanno una configurazione coerente, perché la riga non finita è già tagliata a ogni `append`. Oltre il limite restano
    gli ultimi byte del testo dopo l'ultimo `"\r"`; scartato tenere l'inizio della riga.
- Piano temporaneo `copy` della rotazione (ICH-734): i sei metodi dello z-order lo saltano e danno il piano successivo
  nella stessa direzione, senza errori. Il wrapper lo riconosce da tre condizioni (non tracciato, genitore C in
  `@rotating`, nome `"copy"`), quindi salta anche un piano della FFI raw che le soddisfa. Scartati: il `PlaneError` su
  resize, rotazione e blit di `copy` (un callback che ridimensiona tutti i piani della pila riceve un errore per un
  piano non suo, e i riferimenti salvati vanno invalidati a ogni rotazione); nascondere e in più rifiutare (chi ha il
  puntatore FFI può chiamare il C); la guardia su tutti i figli del piano in rotazione (un figlio non ridimensiona più
  sé stesso).
- Blit e stream `:pixel` su un piano esistente:
  - ICH-681: sul piano in rotazione il blit `:pixel` è rifiutato prima del C con il `PlaneError` di
    `Context#check_not_rotating!` (`Visual::Internal.keeping_glyphs_whole`), e `Visual#stream` ha la sua guardia
    (`Visual::Internal.stream_not_rotating!`); scartato documentare il limite come non supportato. Restano permessi i
    blitter di celle e il blit `:pixel` con `child: true` ([bug-notcurses.md](bug-notcurses.md), tabella «Piani»).
  - ICH-636: perimetro «dentro il piano». `y:` e `x:` simbolici allineano il bitmap dentro l'area che il piano aveva
    prima del blit, come i blitter di celle e `child: true` ([bug-notcurses.md](bug-notcurses.md), tabella «Visual»);
    per allineare nel genitore serve `child: true` sul genitore. Scartati: correggere solo `:top` e `:left`;
    l'allineamento nel genitore, come dice il commento del C (`visual.c:1044-1047`). Se un callback di resize di un
    figlio sposta il piano durante il blit o un frame dello stream, sugli assi simbolici vale l'area di prima
    (`Visual::Internal.moved_since`); scartato: il move del callback ridefinisce l'origine.
- Margini dei piani:
  - ICH-757: `Plane.build_options` passa `NCPLANE_OPTION_MARGINALIZED` al C, che calcola dimensioni e posizione e scrive
    `margin_b` e `margin_r` nel piano; scartato tenere il calcolo in Ruby. `@margins` resta per
    `Plane#resize_marginalized` e `Plane#duplicate` (`ncplane_dup` crea la copia senza il flag). Con la 3.0.17 il piano
    ha la misura sbagliata: lo dice solo il `CHANGELOG`, come per ICH-756.
  - ICH-758: `Plane#resize_marginalized` e `resize: :marginalized` restano in Ruby. Scartati: la funzione C dentro le
    guardie, un cambio incompatibile (la posizione corrente fa da margine alto e sinistro: un piano spostato fuori dal
    genitore si riduce a una riga, il figlio non `fixed` di un genitore che scorre cresce a ogni ciclo); la funzione C
    come motore con la semantica di oggi (scambia il difetto della radice di ICH-759 con un altro, prima del primo
    render); il callback nativo (SIGSEGV durante la rotazione, scelta di ICH-637). Chi vuole la semantica del C la
    ottiene con un callback suo ([bug-notcurses.md](bug-notcurses.md), tabella «Piani»).
  - ICH-759: l'area di una radice è quella dell'ultimo frame, `lfdimy` e `lfdimx` di `struct notcurses`
    (`Context#area_dims`, campi privati), con `Context#dims` come ripiego prima del primo render o senza la 3.0.18.
    `Plane.fit_new_root` usa la stessa area per `Context#create_pile` e `Visual#create_plane` senza `parent:`. Scartati:
    le misure della pila nel callback e `Context#dims` nella chiamata diretta (una chiamata dopo `render_pile` riporta
    la radice alla misura vecchia, e la creazione resta sbagliata); `TIOCGWINSZ` da Ruby; il solo YARD. In
    `Context::Internals` `rasterstate` ed `egcpool` sono struct annidate: con `egcpool` appiattita FFI non conta i 4 byte
    di padding finale, e `lfdimy` legge `lfdimx`.
  - ICH-760: `Plane#resize_marginalized` riporta il piano ai margini dopo il resize in ogni caso, anche con un'eccezione
    o con il resize rifiutato in rotazione (`Util.run_steps`). Scartati: il `move` prima del `resize` (con un bitmap il C
    ridisegna le celle sbagliate, e il `move` di un callback vincerebbe sui margini); il `move` solo se il C ha
    applicato il resize (il -1 è lo stesso per una malloc fallita e per il callback nativo di un figlio); saltare il
    `move` con il bitmap ancora attaccato: il limite è nello YARD di `Plane`.
- Fine del media di un visual da file (ICH-748), strada B: `Visual#blit`, `#create_plane`, `#resize` e `#stream`
  disegnano l'ultimo frame, che il wrapper rimette valido con `ncvisual_resize_noninterpolative` alle stesse misure
  (copia esatta, una volta: circa 6 ms per 1920x1080, 25 ms per 3840x2160), come prometteva già lo YARD di `decode`.
  Scartati: un `VisualError` prima del C (cambiava la promessa di `decode`, e l'ultimo frame tornava disegnabile solo
  con `decode_loop`); il solo YARD. Uno stream fermato dal blocco, da un'eccezione o da un errore di un callback non
  copia il frame: la copia azzera la durata del frame e anticipa lo stream successivo.
- Pixel del decoder (ICH-763), strada: copia. Se il campo privato `owndata` è falso, `Visual#own_pixels!` copia i pixel
  con `ncvisual_resize_noninterpolative` alle stesse misure prima di ogni `decode` e `decode_loop` e dopo ogni frame di
  `stream` che continua (mai con uno stream fermato dal blocco). Ordine: copia, poi il segno di ICH-748, poi il C: con
  il segno prima, un gestore `trap` che disegna durante la copia toglie il segno e il C svuota il frame dopo (abort di
  libswscale). Costo solo per i formati che arrivano già in RGBA (anche PNG e APNG rgba, QOI, HAP, DXV): 3,3 ms per
  1920x1080, 12,5 ms per 3840x2160. Senza i campi privati (un'altra versione di notcurses) nessuna copia. Scartati: un
  riferimento al buffer di ffmpeg (`av_buffer_ref`: Fase 1 e layout privati di ffmpeg) e un `VisualError` dopo la fine
  (contro la scelta di ICH-748). Finestre `trap` nello YARD di `decode` (regola 23): un gestore che durante la copia
  decodifica lo stesso visual fino all'ultimo frame, o che lo ridimensiona o ruota.
- Controllo `:pixel` di `Visual#create_plane` (ICH-764), strada: Fase 2. `create_plane` esegue in Ruby i passi di
  `ncvisualplane_create`, per controllare il bitmap prima del blit; senza un blit riuscito l'`ensure` distrugge il
  piano. Un messaggio per causa: piano non creato, geometria fallita, blit NULL. Scartato: il controllo dentro
  `inline_reimpl.rb` (Fase 1, regola 1); `spec/coverage_spec.rb` esclude `ncvisualplane_create` con il motivo. Lo YARD
  promette l'errore di ICH-750 sulla larghezza solo con lo scaling (`:stretch`, `:scale`, `:scale_hires`, che il C
  tratta come `:scale`, `visual.c:352`, `373`): senza scaling (`:none`, `:none_hires`) `ncvisual_geom` rifiuta un bitmap
  che non entra nel piano, contando una riga in più con `pxoffy` e una colonna in più con `pxoffx` (`visual.c:327-339`).
- Geometria rifiutata nei disegni su un piano esistente (ICH-769): `Visual::Internal.keeping_glyphs_whole` solleva
  `VisualError` con `Visual::Internal::GEOMETRY_FAILED`, il testo di `create_plane`, quando `ncvisual_geom` fallisce, e
  il disegno C non parte: `ncvisual_blit` (anche dentro `ncblit_bgrx` e `ncblit_rgb_loose`, `blit.c:1408-1467`)
  rifarebbe lo stesso calcolo e ripeterebbe la riga di log. Vale per `Visual#blit(plane:)` senza `child:` e per i
  quattro `Visual.blit_*`; `Visual#stream` solleva prima di `ncvisual_stream` anche senza `plane:` (ICH-775). Un
  messaggio per percorso: con `plane: nil` e `child: true` il wrapper non calcola la geometria a parte, e il messaggio
  NULL di `blit` tiene i consigli sulla geometria; con `plane:` senza `child:` il NULL arriva solo dopo una geometria
  riuscita e il messaggio non ha consigli; `geometry` tiene «ncvisual_geom fallita (-1)». Una misura su 29 700
  combinazioni per scala, sixel e Kitty: senza scaling `check_pixel_fit!` non scatta mai per larghezza, e `:scale_hires`
  dà la stessa geometria di `:scale`; su sixel con celle alte meno di 6 pixel anche `:none` può dare l'errore
  «degenere», quindi lo YARD non scrive «solo» o «mai» per quel caso.
- I controlli dei valori dell'utente usano `Integer ===`, `Float ===`, `Symbol ===` e `NilClass ===` (`Module#===`, che
  un oggetto non può ingannare), non `is_a?`: un oggetto che ridefinisce `is_a?(Integer)` arrivava al C, e ruby-ffi ne
  chiama `to_int` nella conversione degli argomenti, dopo la lettura dei puntatori (ICH-773). Scartato restituire
  `Integer(value)`: i chiamanti che ignorano il ritorno passerebbero ancora il finto al C. I messaggi d'errore di questi
  controlli leggono la classe con `Util.class_name` (`Kernel#class` e `Module#to_s` con `bind_call`) e mostrano una
  `String` con `String#inspect` legato, senza chiamare metodi dell'argomento. `Util.float!` resta duck-typed (accetta
  `ActiveSupport::Duration` e un `Delegator` che si dichiara `Numeric`) e decide dall'esito delle chiamate a
  `is_a?(Numeric)`, `real?` e `to_f`, non da `respond_to?`: un `NoMethodError` diventa `TypeError` solo se ha
  l'argomento come destinatario e il nome del metodo chiesto (`Util.missing_on?`). Scartati: `Numeric ===` (accettava
  una sottoclasse che nega `is_a?(Numeric)`), `Kernel ===` (rifiutava i `Delegator`) e `Kernel#respond_to?` legato
  (rifiutava un `to_f` servito da `method_missing`).
- I controlli condivisi non chiamano metodi dell'argomento (ICH-780): `NilClass ===` al posto di `nil?` (un `nil?` che
  mente saltava la validazione, e `y || -1` passava l'oggetto al C), `String ===`, `Cell ===`, `Plane ===` e `klass ===`
  al posto di `is_a?`. `Util.string!` restituisce sempre una copia fatta con `String.new(value)`, che non chiama metodi
  dell'argomento (provato su Ruby 3.1.7 e 4.0.7 con sottoclassi e metodi singleton) e condivide il buffer. Il `value` di
  `Channels`, `Channel` e `Pixel` si legge con il reader del core legato (`Util.own_value`) e si controlla con
  `uint64!`/`uint32!`: una sottoclasse può saltare `initialize`. Gli `UnboundMethod` non stanno in costanti: un Ractor
  non principale non le legge, e un errore di contratto diventava `Ractor::IsolationError` nei job di
  `EventLoop#background`; il prezzo è che un `prepend` globale dell'utente su `String#inspect` gira nei messaggi
  (scartato: serve una monkey patch del core). `Klass ===` prova la classe, non i metodi: le sottoclassi di `Cell` e i
  `Plane` con metodi singleton li tratta ICH-789.
- Gli oggetti del wrapper ricevuti come argomento, o salvati da un argomento (il piano di un widget, di `FadeContext`,
  di `FdPlane`), si leggono senza i loro metodi (ICH-789): il puntatore con `Util.ptr_of` (`klass ===` e poi
  `Resource#to_ptr` legato), il contesto con `Util.context_of`, e le misure e le operazioni con la FFI diretta su quel
  puntatore (`ncplane_dim_yx`, non `plane.dims`). Così un `to_ptr`, un `closed?` o un `dim_x` ridefiniti non girano
  (SIGSEGV provati con un `to_ptr` che chiude o dà NULL). Lo stesso schema vale per le `Cell` (`Cell.own!`), per le
  liste e gli hash dell'utente (`Util.array!`, `Util.hash!`) e per i messaggi (`Util.shown`, senza `inspect`
  dell'argomento). Ogni metodo tiene la classe del suo primo errore di prima. Limite nello YARD di `Resource` («Metodi
  ridefiniti»): gli altri metodi ridefiniti sugli argomenti (per esempio `transfer_to`: due `ProgBar.new` con
  `def plane.transfer_to(_) = nil` danno ancora SIGSEGV) e ogni metodo ridefinito su self, sul contesto e sul
  proprietario. Scartati: le letture legate senza FFI diretta (il `to_ptr` di self girava dentro `dims` e `dim_x`) e la
  difesa anche su self (circa 440 siti, costo su ogni scrittura). Costo misurato: `putc` passa da 48 a 60 ms su 12 000
  chiamate, 108 ms con una sottoclasse di `Cell`. Non diventano issue: i piani dei widget restituiti all'utente
  (`Tabbed#content_plane`, `Tablet#plane`), `Plane#==` (chiama `other.closed?`), `Input#==` (non controlla il ritorno di
  `to_ffi`) e `EventLoop#key_id` (`key.ord`).
- Librerie fissate al caricamento (ICH-737). Con lo stop rinviato all'uscita (Fiber sospeso in un callback chiamato dal
  C, ICH-541) il thread di input di notcurses resta in `ppoll` (`in.c:2562`); la pulizia finale di Ruby libera gli
  handle di ffi, che chiama `dlclose` (ffi 1.17.4 `DynamicLibrary.c` `library_free`, non su Apple), e poi chiude gli IO:
  l'hangup di un pty posseduto dal processo svegliava il thread in codice smappato (`input_thread+682`, SIGSEGV). Al
  `require` `context.rb` riapre le librerie di `Notcurses::FFI` con `RTLD_NOW | RTLD_NOLOAD | RTLD_NODELETE`: ffi tiene
  comunque gli handle per tutta la vita del processo, quindi cambia solo la pulizia finale. Non su Apple (lì un `dlopen`
  senza `RTLD_LOCAL` rende globali i simboli, e `RTLD_NOLOAD` salta `RTLD_NODELETE`) né con un backend ffi senza le due
  costanti (JRuby: `NameError` al `require`). Il terminale resta non ripristinato. Scartati: lo stop nell'hook `at_exit`
  (riapre ICH-541), un ripristino del terminale da Ruby (parziale) e il pin nell'hook `at_exit` (un hook registrato
  prima del `require`, per esempio `minitest/autorun`, gira dopo quello del wrapper: exit 139 misurato). Lo stesso pin
  copre un contesto lasciato aperto in un hook `at_exit` tardivo.
- Submodule `notcurses` rimosso (ICH-833). I sorgenti C stanno in un clone nella radice del checkout principale, ignorato
  da git; le immagini delle spec vengono dal clone o dal pacchetto installato, cercate file per file
  (`NcHelpers.image_path`, [ambiente.md](ambiente.md)). Scartati: una cartella `data/` versionata con un'immagine
  generata da noi, un clone temporaneo a ogni uso, il fork in `Progetti/Fork` (il suo albero è su un altro branch, con
  righe diverse) e la ricerca del clone del checkout principale da un worktree (una chiamata a git per leggere gli
  stessi file del pacchetto). Un'immagine che manca ferma la spec con il suo nome: con il percorso di un file assente due
  spec passerebbero per il motivo sbagliato, perché anche quel percorso dà `DirectError`.

## Review

- Un render, un controllo o una chiamata C che una review o una issue chiama «inutile» si toglie solo dopo averne cercato
  gli effetti sullo stato: nel lotto 71 il `ncpile_render` prima di ogni riga di `Plane#puttext` portava anche lo stdplane
  alla misura del terminale. Senza, con la finestra cambiata dopo l'ultimo render, il testo perdeva righe; spec, mutanti
  e CI erano verdi, e lo ha trovato il verify su Kitty. Prima del push confronta `master` e la PR su una matrice di
  stati: misura della finestra, righe e larghezza del testo, cursore, piano nuovo o già scorso.
- Un fix di review non aggiunge un ripristino dello stato che la issue non chiede: nel lotto 70 il ritorno di una voce di
  `Tree` nella colonna di prima ha dato 4 finding nel round dopo, ed è stato tolto. Prima confronta il ripristino con un
  limite scritto nello YARD e provato da una spec.
Le istruzioni per i reviewer sono le regole 23 e 24 di [regole.md](../workflow/regole.md). Qui restano le lezioni per
preparare una review e per correggere i finding.

- Regola 24: `mise -C "<rev-path>"` serve perché rspec carica il `lib/` della directory corrente e
  `3_independent-review` vieta il `cd` nel worktree di review. Nei prompt dei reviewer vieta anche i segnali al process
  group (`Process.kill(signal, 0)`).
- In uno studio di design ogni fatto del documento ha una prova in uno script committato, e la prova usa la stessa
  configurazione del design: nello studio ICH-601 la review ha trovato 8 fatti falsi o incompleti, misurati con un
  Ractor semplice invece che con il corpo del prototipo, senza contesto invece che con il contesto aperto di
  un'applicazione, con una fase fissa invece che variabile. Un fatto detto all'utente durante una scelta va provato
  prima: il backtrace delle eccezioni copiate era dato per presente, ed era vuoto.
- Un testo che dice quali oggetti segue o salta un metodo (YARD, `CHANGELOG`) scrive la condizione che il codice
  controlla, non un elenco di esempi: con ICH-734 «creato con il wrapper» e «creato con la FFI» erano falsi per un piano
  della FFI passato a `Plane.new`, e la frase ha chiesto due giri di fix.
- I costi di una scelta si misurano nella configurazione del design, e ogni fatto si prova anche nel caso sfavorevole,
  per esempio un buffer pieno o un terminale fermo: nello studio ICH-602 i costi dati all'utente venivano dal modo
  `blocking` e non dal modo `gate`, e l'utente ha dovuto confermare la scelta di nuovo. Dopo ogni decisione dell'utente
  rileggi tutte le sezioni che nominano le stesse funzioni. Sotto 20 campioni scrivi il massimo, non il p95, e non
  presentare gli intervalli come limiti.
- Prima di correggere un percorso d'errore di `close` o del focus prova insieme: un'eccezione, `Interrupt` e
  `SystemExit`, un `throw`, un `Thread#kill`, un predicato dell'utente (`focusable?`, `draw`) che solleva sempre e uno
  che solleva una volta sola, e un secondo errore nella stessa chiusura. Con ICH-459 e ICH-461 ogni fix apriva un caso
  vicino, per 5 giri di review mirata.
- Una prova di Ractor usa più job concorrenti, risultati con molti oggetti e la scala del caso d'uso, e riporta la
  frequenza con il campione: 0 su 5 non esclude un blocco che capita una volta su quattro. Con un job alla volta
  `move: true` passava; Ruby 3.4.12 andava in segfault con 2 job concorrenti che restituiscono String, e un blocco di
  Ruby 3.3 e 3.4 appariva solo a 8 job × 20 ondate (ICH-608).
- Una review di codice che avvia Ractor o thread prova un'eccezione in ogni punto dell'avvio, con un `prepend` sul
  metodo che crea (`super` e poi `raise`, oppure `raise` al posto di `super`), e un segnale vero da un altro processo
  durante una copia lunga. Nell'avvio del job di ICH-619 erano 8 finding su 11: un Ctrl+C durante la copia degli
  argomenti, un'eccezione di un gestore `trap` alla fine di `Ractor.new`, un `Thread.new` che fallisce o è interrotto a
  thread nato, un lock tenuto durante la copia.
- Un reviewer GPT può finire senza report. Se in fondo al file di output dell'agente non c'è `usage_limit_reached` (caso
  già nei comandi di Trinity), prima di rilanciare mandagli `SendMessage` con la richiesta del report. Se risponde con
  il solo testo, il secondo messaggio chiede la chiamata al tool `SubagentHandback` e dice che il testo della risposta
  non arriva a nessuno. Se si ferma ancora, ripiega su `trinity:reviewer`, oppure lancia un agente nuovo con
  l'istruzione esplicita di consegnare il report. Sulla macchina del proxy LiteLLM lo stato si controlla con
  `systemctl --user status litellm.service` e `curl http://127.0.0.1:4000/health/liveliness`.
- Il subagente di verify di un reviewer può lasciare un file non tracciato nel checkout principale: dopo una review
  controlla anche `git status` del checkout principale, non solo il worktree di review.
- Prova ogni fix di una review anche sugli altri tipi di output (pipe, file, `FILE*` del chiamante), non solo sul caso
  del finding: il fix con `IO#wait_writable` prima del flush valeva per ogni descrittore e fermava per sempre una
  `putstr` su una pipe (ICH-612). In un elenco del `CHANGELOG` o dello YARD controlla ogni voce sul codice.
- In un metodo che chiama metodi Ruby di un oggetto dell'utente l'ordine è: tutte le chiamate sui dati (per esempio il
  `to_f` di `Util.float!`), poi `to_ptr`, poi i controlli di stato, poi il C con sole variabili locali. Un `to_ptr` da
  solo in testa al metodo tiene `ClosedError` prima degli errori degli argomenti (`Plot#add_sample`). Una sottoclasse di
  `String` che ridefinisce `b` rientra nel wrapper dallo stesso thread, perché `Guard.run` lo permette: in
  `Plane#qrcode` prima spostava il cursore dopo il controllo, poi chiudeva il piano dopo la lettura del puntatore.
- Un controllo nuovo che legge celle si prova anche su un piano con un bitmap e con `loglevel: :error`: il controllo dei
  bordi prima di ogni resize Ruby scriveva errori falsi nel log del C. Una frase con «mai» o «non» nello YARD si prova
  anche ai bordi dell'intervallo: «i frame bassi non tornano» era smentita dalla riga di partenza 0.
- Dopo un resize di servizio prova anche una scrittura senza coordinate: le scritture di prova che cominciano con `"\n"`
  o hanno le coordinate nascondono il cursore di fine riga spostato (ICH-214). La spec dei callback che cambiano il
  piano controlla l'ordine delle righe, il numero dei giri e lo spazio nel pool, non solo che il processo arrivi in
  fondo. Una spec in un processo figlio non ha asserzioni condizionate (`if out.include?('fade')`): spegni il fix a mano
  e controlla che fallisca.
- Per un widget che tiene stato fra un disegno e l'altro prova ogni regola anche dopo resize, `add` e `delete`: resize
  del genitore con una sezione del menu aperta, `delete` della voce con il fuoco, `add` sopra il fuoco, altezze delle
  voci che dipendono dalle righe del piano. Un test casuale con gli invarianti delle regole costa pochi minuti: 600
  alberi con sequenze di `next`, `prev`, `goto`, `add`, `delete` e `redraw` hanno dato 12 fallimenti (ICH-221). Una
  geometria ricalcolata in Ruby non prova che il C abbia disegnato (dopo un resize fallito `ncmenu_unroll` lascia la
  sezione aperta senza riquadro), e un metodo che restituisce `true` per «fatto» controlla lo stato dopo la chiamata C,
  non la sola chiamata (`Menu#offer_input` e `selected`).
- Prima della review di un fix che tocca `putstr` o `puttext`, prova un piano con l'autogrow e un figlio con un callback
  di resize che aspetta, restringe il piano a 1 colonna o lo allarga, con e senza scrolling. Un fix che anticipa un
  controllo si prova anche con un callback che cambia la geometria su cui il controllo si basa.
- Il caso peggiore di un costo (regola 27) si cerca dalla struttura del codice, non fra gli input già misurati: chiedi
  quale ciclo gira più volte e quale stato (egcpool, scroll, bitmap) cambia il costo di un giro. Se più passate leggono
  lo stesso input, il caso peggiore è quello che le attiva tutte. Nomina l'input con le parole che lo riproducono alla
  lettera. Per `Menu#check_zero_width!` il caso peggiore è il nome con più pezzi (pezzi da 1 byte dopo un solo codepoint
  non largo, 3 volte più lento dell'input con più segni combinanti) con l'egcpool quasi pieno; un carattere largo zero
  all'inizio del nome attiva anche la divisione di `Menu#piece_column`.
- Un commento che spiega un dato Unicode (quanti grapheme, quale larghezza) si controlla con uno script sulle tre
  versioni di Ruby prima del commit, come il codice.
- Un `litellm-bridge:deep-reasoner` può consegnare un parere dopo un minuto, con le sole man page lette e nessuna sonda:
  leggi l'elenco «controllato direttamente» del report prima di usare la raccomandazione, e controlla sul C i punti che
  il parere lascia aperti.
- Ogni metodo che lo YARD o il `CHANGELOG` di un fix nominano ha la sua spec, anche se passa dallo stesso helper degli
  altri: `Visual.blit_rgb_packed` era elencato fra i metodi che sollevano `PlaneError`, e da un callback sollevava
  `VisualError` (ICH-681, ICH-736).
- Un crash trovato da un reviewer si ripete nella sessione principale prima di aprire la issue, con il suo script per
  intero: il SIGSEGV di ICH-737 non si ripeteva con `output: '/dev/null'`, perché serve un pty come terminale. Dopo la
  rimozione del worktree di review chiedi lo script al reviewer con `SendMessage`: il suo contesto lo conserva.
- Un fix che corregge dopo la chiamata C la posizione o la geometria scelta dal C conta quello che i callback di resize
  dei figli fanno dentro quella chiamata (move, resize), in ogni percorso che chiama lo stesso C: il riferimento è la
  posizione letta prima della chiamata C (`Visual::Internal.moved_since`), non quella dopo (ICH-636). Un confronto con
  un altro percorso C si prova ai bordi della sua geometria: la promessa «come `child: true`» era falsa al bordo sixel,
  dove il C arrotonda il bitmap del figlio a bande di 6 pixel.
- Per un comportamento del C che dipende da molte opzioni (scaling, celle, protocollo, posizione) il messaggio d'errore,
  lo YARD e il `CHANGELOG` non promettono la riuscita e non danno misure generali: dicono da cosa dipende, danno un
  esempio con tutte le condizioni e rimandano alla misura effettiva (`Visual#geometry`). Una frase provata in un solo
  caso («con `pxoffx: 0` entra», «fino a 2 righe») ha dato un controesempio nuovo a ogni giro di review (ICH-750,
  ICH-751).
- Un limite del C si descrive dal meccanismo, non dalla sequenza di chiamate che l'ha mostrato: prima di scrivere lo YARD
  cerca nei sorgenti ogni chiamante della funzione C che sbaglia. Il limite di `sprixel_hide` scritto per `move` e poi
  `resize` lasciava fuori `erase`, la distruzione, il secondo blit e lo spostamento del genitore, e il rimedio
  `Context#refresh` cancellava anche i bitmap validi (ICH-760, secondo giro di review).
- Prima di correggere un controllo di tipo, scrivi la tabella degli input (valori del core, sottoclasse, duck,
  `Delegator`, `BasicObject`, `method_missing`, introspezione che mente, errore nato dentro il metodo) con l'esito
  voluto per ciascuno, e provala tutta nelle spec dello stesso commit: in `Util.float!` ogni fix di un proxy ostile ne
  rompeva un altro (ICH-773).
