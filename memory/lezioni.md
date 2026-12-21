# Lezioni dei lotti

Insidie del codice, dei test e delle review emerse dai lotti, da applicare ai lotti futuri. La storia di ogni lotto è
in git, nelle PR e in Linear. Le lezioni diventate regole sono in [regole.md](regole.md) (regole 20–22 e 26–28).

## Glifi larghi, egcpool e celle

- Le letture di `ncplane_at_yx_cell` restano tolleranti: egcpool pieno, piani con bitmap (lotti 1 e 2).
- I workaround di `keeping_base_cell` (ICH-531) e `blank_orphan_lefts!` (ICH-532) scrivono le celle grezze nei campi
  privati (`Plane::Internals`) e non girano senza (lotto 2c).
- `rotate_2x1_cw` e `rotate_2x1_ccw` di notcurses non rilasciano le copie nel pool quando rifiutano un carattere: il
  bug è in [bug-notcurses.md](bug-notcurses.md), tabella «Piani», non aggirato (lotto 2c).
- Per sapere se una scrittura con un EGC lungo entra nel pool non prevederlo con caricamenti di prova: il C rilascia
  la cella di arrivo prima di copiare, e linee, box e riempimenti fanno più copie. Prova la stessa chiamata C su una
  copia del piano (`Plane#rehearse!`, `ncplane_dup`), che ha lo stesso pool (lotto 8d, ICH-582).
- `ncplane_at_yx` dà per una cella vuota l'EGC e lo stylemask della base (`notcurses.c:255-264`): per riscrivere una
  cella com'era leggila prima con `ncplane_at_yx_cell` (`""` per una cella vuota) e usa `ncplane_at_yx` (`strdup`)
  solo se la copia nel pool non entra, cioè per un EGC lungo (`Plane#kept_glyph`, review della PR #64, lotto 29).
- Un ripristino dopo una scrittura fallita parte dalla cella che il C ha lasciato, non da quella di prima: con un EGC
  largo che non entra nel pool la cella di arrivo resta una metà destra ([bug-notcurses.md](bug-notcurses.md),
  `pool_blit_direct`), e la review della PR #64 l'ha trovato solo con un EGC largo. Le spec di una scrittura fallita
  provano un EGC stretto e uno largo (lotto 29).
- Una misura delle larghezze su `ncvt` vale per Ghostty solo con il modo 2027 acceso ([ambiente.md](ambiente.md)):
  nel lotto 8b la bandiera larga 4 di `ncvt` sembrava un difetto di Ghostty, e Ghostty 1.4 e Kitty la disegnano
  larga 2 (lotto 8d, ICH-586).
- Le righe di `Plane#wrap_lines` non sono pezzi contigui del testo: lo spazio dove va a capo sparisce, e un segno
  combinante o uno ZWJ che formava un grapheme con quello spazio apre la riga dopo da solo. Un controllo fatto solo
  sul testo intero non vale per le righe: `puttext` ricontrolla il primo grapheme di ogni riga (review del lotto 9c).
  Un carattere `Prepend` (U+0600) staccato a fine riga dà lo stesso risultato di `master`.
- Una regex con proprietà Unicode su un testo enorme costa: `/(?!\n)\p{Cc}/` su un EGC da 6 MB costa 150–210 ms, la
  stessa ricerca sui byte di `str.b` 5 ms (`TEXT_SUSPECTS` in `plane.rb`, lotto 9c).
- Per svuotare un glifo tagliato da un resize che fa il C dentro un'altra chiamata (il blit `:pixel`, ICH-561) non
  leggere le celle prima e svuotare «le stesse» dopo: il resize sposta le righe con `y:` simbolico e su un piano che
  ha fatto scroll (`notcurses.c:976-994`), e su un piano 1x1 `ncplane_erase_region` copre tutto il piano e toglie il
  bitmap. Dopo il blit le celle non si leggono con `ncplane_at_yx_cell`: il wrapper scorre l'ultima colonna del
  framebuffer dai campi privati (`Plane#clear_cut_lefts!`). Design scartato dalla revisione del piano con
  `trinity:deep-reasoner` (lotto 27).
- Un taglio fatto dal C sta sul bordo solo finché un altro resize non lo porta dentro il piano: il callback di resize
  di un figlio può riallargare il piano mentre il blit è ancora nel C. Per questo i resize Ruby controllano i bordi
  anche prima del resize C (`settle_cut_glyphs!`), ma non su un piano con il bitmap attaccato: lì ogni
  `ncplane_at_yx_cell` fallisce e scrive «invoked on a sprixel plane» nel log del C (review della PR #56, lotto 27).
- Su un piano con un bitmap il controllo dei glifi larghi di `keep_glyphs_whole` legge le metà dal framebuffer
  privato (`Plane#fb_half`), non con `half_at`: i blitter di celle, `polyfill` e `gradient` scrivono le celle anche
  sotto il bitmap (`blit.c:1107-1215`, `fill.c:36-41`). `half_at` deve restare `nil` su quei piani: `kept_glyph`
  conta su quel `nil` (con una metà letta, una scrittura lunga fallita svuoterebbe mezzo glifo su sixel e su Kitty
  arriverebbe a `ncplane_at_yx` → `strdup(NULL)`), e `clear_cut_glyphs!` comincerebbe a svuotare i bordi a ogni
  `putstr`, con il rischio di `ncplane_erase` su un piano 1x1 (piano di ICH-669 rivisto da `trinity:deep-reasoner`,
  lotto 63). Il costo del blit `:braille` su un piano 20x80 con un bitmap è sceso da 7 a 2-3 ms.
- Per sapere se notcurses scrive un pezzo di larghezza zero non scegliere i caratteri con le categorie Unicode di
  Ruby e non misurare un grapheme di Ruby per volta (lotto 35, review della PR #71). notcurses sceglie con `wcwidth`
  di libc (`egcpool.h:134`): U+3164 e U+FFA0 sono lettere (`Lo`) con `wcwidth` 0, e un segno di Unicode 14-16 non è
  `Mn` per Ruby 3.1-3.4. notcurses decide dove finisce un pezzo confrontando ogni carattere con il primo del pezzo
  (`egcpool.h:123`): in `U+115F U+0E33 U+AC00 U+11A8` unisce i primi tre e stacca il jamo finale, mentre Ruby divide
  in `U+115F U+0E33` e `U+AC00 U+11A8`, con Unicode 13.0, 15.0 e 17.0. `Menu#check_zero_width!` sceglie con
  `wcwidth` e fa dividere a notcurses il testo intero. Un confronto con la segmentazione di notcurses su 260.879 nomi
  ha trovato 4 falsi negativi nella versione per grapheme: per un controllo che deve prevedere il C, scrivi prima
  l'oracolo (lo stesso C sul testo intero) e confrontalo su nomi casuali.
- Fino al lotto 64 `nc_pieces` passava a ogni `nccell_load` il resto del testo (`str.byteslice(off..)`): il costo
  cresceva con il quadrato del numero dei pezzi (5,2 s per 1.048.574 pezzi da 1 byte, Ruby 4.0.7). Dal lotto 65 il
  testo si copia una volta in un `MemoryPointer` e `nccell_load_ptr` riceve il puntatore al pezzo successivo (0,36 s
  per 1 MiB con un carattere largo 0 in coda). Un controllo che mostra al C solo una finestra del testo (NUL
  temporaneo) deve distinguere la fine naturale di un pezzo dal taglio: la review ha trovato un falso rifiuto
  quando il pezzo finiva proprio al taglio (`piece_ends_at?`). Con l'egcpool del piano quasi pieno ogni
  pezzo di più di 4 byte cerca il posto nel pool un byte per volta (`egcpool.c:56-90`): 8 ms per pezzo con 8 byte
  liberi su 16 MiB, 0,8 ms con 64 byte liberi (lotto 35). Per `Menu` l'utente ha scelto di scrivere il costo nello
  YARD e di non cambiare il codice.

## Gestori trap, segnali e thread

- Un gestore `trap` gira anche al ritorno dei metodi C e dentro i blocchi, e `Thread.handle_interrupt` non lo
  rinvia. I workaround che leggono i campi privati restringono le finestre, e lo YARD lo dice: per questo la regola 23
  chiede di non rincorrere ogni finestra in review (decisione dell'utente nel lotto 2).
- Nei filtri non usare `nonzero?` (guardia di ricorsione: `NameError` con un trap che lo chiama), ma `!= 0`.
- In uno stato senza lock (`Guard`) un'eccezione di un `trap` arriva dopo ogni chiamata C, anche fuori dalle attese e
  dentro l'ensure. Scrivi il flag locale subito prima della chiamata C che descrive, mai dopo, e tieni la chiamata
  dentro il `begin`. Evita di togliere un elemento e rimetterlo: `hand_off` lascia l'operazione in `@ops` e
  `exclusive` sottrae `@handing`. Tre giri di review della PR #51 hanno trovato finestre nuove a ogni riordino; la
  spec di `guard_spec.rb` solleva dopo ogni scrittura di `hand_off`, una per giro (sottoclasse di `Array`).
- `Notcurses::Guard` (`lib/notcurses/guard.rb`) conta le operazioni del wrapper in corso. Ogni metodo nuovo che legge
  un puntatore C (`to_ptr`, `@ptr`, `Util.ptr_of`) inizia con `Guard.run`, altrimenti falliscono
  `spec/notcurses/guard_coverage_spec.rb` (statico) e l'audit `spec/support/guard_audit.rb` (lotto 5). La spec
  statica accetta come inizio anche `visual_guard` e `created = Guard.run`. Un suo secondo esempio chiede che in
  `visual.rb` ogni lettura del puntatore del visual stia dentro il blocco di `visual_guard` (ICH-682).
- Prima di Ruby 3.4 `Thread.handle_interrupt` non rinvia l'`Interrupt` di SIGINT, e Ruby consegna le interruzioni al
  ritorno dei metodi C. Per un'operazione che deve sopravvivere a un secondo Ctrl+C serve uno stato condiviso
  recuperabile, non una variabile locale (schema `@claims` di `release_native!`) (lotto 5).
- Con kitty `run` spegne il flag dei segnali di notcurses e lo lascia spento dopo `run` (scelta dell'utente, lotto 3).
- Con la coda di input piena (8192 eventi) notcurses scarta il tasto nuovo (`in.c:523`). Sotto carico della CPU anche
  il Ctrl+C dopo 10000 tasti si è perso, di rado (commento su ICH-536, lotto 3).
- Dopo uno scroll non riordinare il framebuffer da Ruby copiandolo e riscrivendolo: fra la copia e la scrittura un
  `trap` o un altro thread può ridimensionare il piano e invalidare la destinazione (lotto 2 delle issue in Backlog).
  Il registro dei bug descrive `logrow`; questa è la ragione per cui il rimedio è scartato. Il lotto 28 (ICH-214) ha
  corretto l'ordine senza copie, con resize del C e la scrittura di due interi privati («Scelte di design chiuse»).
- Il C chiama i callback di resize dei figli dentro `ncplane_resize`, dopo aver riscritto il framebuffer
  (`notcurses.c:1005-1008`). Una correzione di stato che il callback deve vedere (la cella base di ICH-531, `logrow`
  di ICH-214) va fatta prima del primo callback Ruby, nella lista `Context#base_restores` che
  `Plane.ruby_resize_function` esegue; fatta dopo la chiamata C, il callback vede lo stato vecchio. Nel lotto 28 un
  callback che ridimensionava il genitore rientrava nei due resize senza fine, e uno scroll fatto dal callback andava
  perso (finding 2 e 3 della review della PR #57).
- Dopo un resize del C il confronto dell'indirizzo del framebuffer non prova che il resize sia fallito, se dei
  callback sono girati: glibc può ridare a un'allocazione della stessa misura l'indirizzo appena liberato, e un
  callback che riporta il piano alla misura di prima può riottenere l'indirizzo di prima (11 volte su 20 in una prova
  del 2026-12-03, piani da 4x6 a 23x6). Per il fallimento vale il valore di ritorno del C (finding 5 della stessa
  review).
- Un `trap` che scarta i segnali delle ripetizioni non sostituisce il filtro dei tasti: per Ctrl+Z notcurses alza
  `SIGSTOP`, che non si intercetta. La distinzione fra pressione e ripetizione va prima del segnale (lotto 3).
- In Ruby il gestore di un segnale si legge solo sostituendolo: `Signal.trap('CONT', 'SYSTEM_DEFAULT')` in uno script
  di prova toglie la `sigaction` di notcurses, e il gestore C non riceve più il segnale. Per controllare che il wrapper
  non installi trap usa uno stub (`expect(Signal).not_to receive(:trap)`), non una lettura (correzioni del
  2026-11-06, lotto 6).
- Ruby sveglia con un segnale un thread che gira senza GVL in una chiamata C (`Thread#raise`, `trap`, `Timeout`): una
  `write` bloccata torna con EINTR, e `fputs` e `fflush` non la ripetono. Una gemella `_nogvl` di una scrittura
  stdio perde quindi dati (ICH-612: testo intero 21 volte su 30 con `Thread#raise`, 0 su 30 con un `trap`). Il
  rimedio è scrivere i byte da Ruby con `IO#write`, che ripete, dopo il flush del `FILE*` (lotto 25).
- `IO#wait_writable` prima di una scrittura vale solo per un terminale (`IO#tty?`): una pipe di Linux con l'ultimo
  slot pieno a metà non segnala `POLLOUT` ma accetta la `write`, e l'attesa resta ferma per sempre. Il difetto è
  entrato con un fix della review della PR #54 e l'ha trovato la review mirata (lotto 25).
- Sotto `Thread.handle_interrupt(Object => :on_blocking)` Ruby consegna un'interruzione rimandata anche in due
  operazioni sulle stringhe, che non sembrano attese (ICH-227, misure del 2026-12-05). Su Ruby 3.1.7 ogni match di
  `\X` (`grapheme_clusters`, `each_grapheme_cluster`, `[/\A\X/]`, `scan(/\X/)`), anche su `"hello"`; lì
  `match?(/\p{Cc}/)` non la consegna. Da Ruby 3.2 (3.2.11, 3.3.13, 3.4.12, 4.0.7) una ricerca con una regex da 127
  caratteri in su, anche ASCII, e la divisione di un cluster da circa 114 segni combinanti. `each_char` e le
  chiamate FFI non la consegnano. Un fatto del 2026-10-26 in Hindsight («`scan` e `match?` non consegnano mai») è
  falso per i testi lunghi da Ruby 3.2. Un metodo che scrive più volte fa quindi tutte le ricerche e le divisioni
  prima della prima scrittura (`Plane#text_plan`), e un controllo ripetuto a metà scrittura usa i grapheme già
  calcolati o `each_char` (`Plane#narrow_plane_text!`, finding N1 della review della PR #60).
- Un'interruzione che arriva in un callback Ruby chiamato dal C salta i frame C sopra di lui: dopo un `kill` nel
  callback di resize chiamato da `scroll_down` il piano è già cresciuto ma il cursore è rimasto sulla riga vecchia
  (`notcurses.c:1766` eseguita, `1771` saltata; lotto 12).
- Dentro un gestore `trap` `SizedQueue#push(x, true)` solleva subito `ThreadError` con la coda piena, e
  `SizedQueue#max=` funziona; la `push` bloccante non solleva ma attende, e lì Ruby rinvia gli altri segnali: Ctrl+C
  non la interrompe. Abbassare `max` sotto la dimensione non solleva, e un `kill` di un produttore in attesa non
  consuma posti (provato il 2026-12-05 su Ruby 3.1.7, 3.4.12 e 4.0.7; lotto 13).
- Ruby non ha un'API che dica se si è in un `trap`. La sonda `Mutex.new.synchronize { }` solleva `ThreadError` in un
  trap (anche in un Fiber o in un `Enumerator#next` dentro il trap, e in `trap('EXIT')`), mai fuori: un Mutex nuovo
  non è conteso, e non passa dal Fiber scheduler. Solleva anche, non sempre, in un finalizer che il GC esegue con la
  stessa maschera dei trap. `Mutex#try_lock` non solleva e non serve come sonda. Costo circa 200 ns e un oggetto
  (provato su Ruby 3.1.7, 3.2.11, 3.3.13, 3.4.12 e 4.0.7; lotto 13, `EventLoop#trap_context?`). È un comportamento
  dell'implementazione, non una promessa: una spec in un processo figlio lo segnala se cambia.
- Una scrittura in blocco da Ruby in un buffer C (`put_bytes` di `Visual#rotate`, lotto 30, ICH-554) chiede una
  guardia di rientranza: un gestore `trap` gira fra la lettura dei campi privati e la scrittura, e un metodo che
  rialloca il buffer farebbe scrivere in memoria liberata. Durante `rotate` i sei metodi che riallocano il buffer
  sollevano `VisualError` (`@reshaping`). Una copia del framebuffer fatta da Ruby una riga alla volta
  (`Plane#wide_cells`, ICH-556) rilegge `leny` e `lenx` prima di ogni riga e torna al controllo cella per cella se
  sono cambiati, anche prima della prima riga: la review della PR #65 ha trovato prima il SIGSEGV fra due righe,
  poi il `NoMethodError` con il piano rimpicciolito fra il ritaglio del rettangolo e la prima copia.
- Una chiusura rinviata da un gestore `trap` protegge solo il codice che sta dentro la `Guard.run` interrotta: un
  metodo che prende il puntatore in una run (`idle!`) e lo usa dopo, fuori, lascia scoperto il resto del metodo. Ogni
  metodo di un widget che usa il puntatore è quindi una sola `Guard.run` (finding HIGH della review della PR #66, su
  `Tabbed`, `Tree` e `Reel`). La chiamata in coda appartiene al Fiber interrotto: un Enumerator lascia quel Fiber
  sospeso dentro l'operazione, e la coda aspetta la sua ripresa (lotto 31).
- Su Ruby 3.1 con un Fiber scheduler `Util.blocking` esegue il blocco in un Fiber bloccante nuovo, e la sua pila non
  ha la `Guard.run` dell'operazione: un controllo che legge `caller_locations` (`Guard.running_here?`) risponde
  falso. Il codice che gira dentro un'operazione (chiamata C di `exclusive`, callback chiamati dal C con
  `Util.guard`) passa da `Guard.blocking`, che scrive il Fiber dell'operazione nella chiave `OP_FIBER`; il ciclo di
  `EventLoop`, fuori dalle operazioni, usa `Util.blocking`. Le due review della PR #66 hanno trovato il caso prima in
  `exclusive`, poi nei callback; le spec falliscono senza il fix solo con `bin/spec31` (lotto 31).
- Un rinvio che legge la pila (`Guard.running_here?`) non vede un Fiber o un thread creato dal gestore `trap`, né un
  altro thread che usa l'oggetto. I rimedi sono due, secondo l'oggetto. Su `Visual` chi usa il puntatore lo segna
  sull'oggetto (il pin di `visual_guard`, ICH-682). Su piani e widget non c'è un pin: `Plane#close`,
  `Plane#family_destroy` e `Widget#close` chiedono a `Guard.deferral` come chiudere, e con `:idle` la chiusura
  aspetta in coda che nessuna operazione sia in corso nel processo (`Guard.defer_idle`, ICH-725). Un
  controllo e un inserimento in due chiamate (`any?`, poi `<<`) lasciano una finestra a un gestore `trap`, che gira
  al ritorno del metodo C: la coda di `Guard` è un Hash per identità, e `[]=` controlla e inserisce in una sola
  chiamata C (review della PR #77).
- Attorno a un distruttore C lo stato «chiuso» dei wrapper si scrive prima della chiamata, e dopo resta solo la
  pulizia che può mancare (callback, registro). Un'eccezione asincrona (un gestore `trap` che solleva,
  `Thread#raise`) arriva al ritorno di una chiamata qualsiasi, anche dentro un `ensure`: con lo stato scritto dopo
  il C restano wrapper aperti su piani liberati, e un lavoro rimasto in coda chiama di nuovo il distruttore. Se la
  scrittura prima del C è un ciclo su più oggetti, il ciclo ha un `rescue` che li riapre, perché il C non è partito
  (`Plane#family_destroy_now` con `Plane#mark_closed!`). La generazione del contesto avanza prima del C e di nuovo
  dopo. `$!` non dice se un'eccezione è in volo: dentro un `rescue` di chi chiama è un'eccezione già gestita. Nelle
  tre review della PR #78 ogni fix di una finestra ne ha aperta un'altra accanto: per un fix di questo tipo scrivi
  la spec dell'interruzione sia prima sia dopo la chiamata C (lotto 42).
- Una lettura che il codice nuovo non usa più può fare anche da controllo di chiusura: `parent.dims` in
  `Visual#create_plane` rileggeva il puntatore del genitore e dava `ClosedError` se era stato chiuso dopo
  `Visual::Internal.options`, che ne aveva già salvato l'indirizzo. Nel lotto 49 il commit di ICH-757 l'ha tolta con
  `parent_dims:` e ha lasciato solo `ctx.to_ptr`: un genitore chiuso in quel punto arrivava al C come puntatore
  liberato (finding HIGH della prima review della PR #85, `f90a4a8`). Al posto di una lettura tolta resta la lettura
  del puntatore dello stesso oggetto, nello stesso punto. Un puntatore salvato in una struct di opzioni prima di altro
  codice Ruby (`Visual::Internal.options` in `vopts[:n]`) si rilegge subito prima della chiamata C che lo usa: dal
  lotto 52 (ICH-762) `create_plane` lo fa come primo passo del blocco di `with_region`, prima di `refresh_frame!`, che
  resta l'ultimo. La rilettura non chiude la finestra di un Fiber ripreso in un gestore `trap` (dentro `to_ptr`, come
  in `create_child`). Nel lotto 55 (ICH-765) una rilettura sola non bastava: fra la geometria e il disegno gira altro
  Ruby (`Plane#keeping_glyphs_whole`, `stream_aligner`), e la coda di `Internal.options` apre la finestra anche senza
  regione. `blit`, `geometry`, `stream` e `Visual.blit_buffer` rileggono prima della geometria e prima del disegno;
  dopo `ncvisual_geom` anche `ncplane_dim_x`, `ncplane_valign` e `ncplane_halign` prendono `plane.to_ptr`. Dopo
  l'ultima rilettura la chiamata C riceve solo valori calcolati prima: un oggetto dell'utente passato al C esegue il
  suo `to_int` dentro la conversione di ruby-ffi, dopo la rilettura (dal lotto 57, ICH-773, `Util.integer!` e gli
  altri controlli rifiutano gli interi finti, e `blit_bgrx` e `blit_rgb_loose` passano al C `cols * 4` e `alpha` già
  validati; dal lotto 60, ICH-780, anche i controlli condivisi e i casi provati: vedi «Scelte di design chiuse»; dal
  lotto 62, ICH-789, gli oggetti del wrapper con metodi ridefiniti). Le spec intercettano la chiamata C con uno stub
  che solleva se riceve il piano chiuso: lo stub vede gli argomenti Ruby prima della conversione, quindi un `to_int`
  che chiude si prova controllando che gli argomenti siano `Integer` veri.
- Uno stato che dice «il C può aver rotto X» (lotto 50, ICH-748, il segno `@frame_spent` di `Visual`) si scrive
  prima della chiamata C che può romperlo, e lo toglie solo chi l'ha scritto: un oggetto nuovo per chiamata, e
  `frame_restored(mark)` lo toglie solo se è ancora quello. Un booleano scritto dopo il C, o tolto senza guardare chi
  l'ha scritto, perde il caso di un gestore `trap` o di un callback che rientrano fra la chiamata C e la scrittura:
  le tre review della PR #86 hanno trovato tre varianti dello stesso errore. Durante `ncvisual_stream` il C chiama
  Ruby in due punti: i callback di resize dentro il blit del frame (prima del blocco) e il blocco; dopo il blocco
  decodifica il frame successivo. `Context#in_callback?` è vero per qualsiasi callback aperto nel thread (anche il
  blocco di un altro stream): per riconoscere i callback aperti da una certa chiamata C si confronta
  `Context#thread_callback_depth` con quella registrata prima della chiamata.

## Test e coverage

- Una spec di un crash all'uscita del processo dipende da una corsa (lotto 61, ICH-737): il thread C deve girare
  fra il `dlclose` della pulizia e la fine del processo, e sotto carico non ci arriva (1 uscita buona su 20 con 4
  processi di carico, 5 su 15 con 12). La spec ripete il figlio 3 volte, e una spec unitaria controlla in modo
  deterministico il meccanismo del fix (i flag del `dlopen`): il mutante senza `RTLD_NODELETE` lo ferma quella.
  Lo script del figlio non chiude il master del pty, non usa la forma a blocco di `PTY.open` e non fa `fork`:
  ognuna di queste cose nasconde il crash.
- Il codice che gira solo nei processi figli delle spec pty non conta per SimpleCov: coprilo anche con spec nel
  processo di rspec (stub di `Process.exit!`, `Process.kill`, `Signal.trap`), come
  `spec/notcurses/init_exit_spec.rb` (lotto 8c).
- La coverage varia di qualche centesimo fra una corsa e l'altra (da 98,33 a 98,41 % nel lotto 3): alcune righe
  dipendono dai tempi dei thread. Al 2026-12-15 il margine sulla soglia del 98 % delle righe (`minimum_coverage` in
  `spec/support/coverage_profile.rb`) è dello stesso ordine: 98,08 % nel gate della PR #78, 98,11 % nella #79,
  98,06 % nelle #80, #81 e #82.
- Lo strumento Edit di Claude Code e il testo dei comandi Bash (anche un heredoc) trasformano `\u0301` e gli altri escape `\uXXXX` del testo nuovo nei caratteri veri;
  la forma con le graffe (`\u{1F1EE}`) resta. `spec/source_chars_spec.rb` lo trova: riscrivi gli escape con uno script
  che costruisce i caratteri dai codici, senza scriverli nel testo (lotto 8d). Vale anche per Write e per il testo da
  cercare: Edit non sostituisce una sequenza letterale backslash-`u200D` con il carattere, perché vede i due testi
  uguali. Nel lotto 9c lo script Ruby ha costruito i due testi con `[92].pack('U')` e `[0x200D].pack('U')`. Nel
  lotto 32 è successo anche nei commenti YARD e nel `CHANGELOG`, dove `source_chars_spec` non guarda: dopo ogni
  modifica controlla le righe aggiunte con `git diff -U0 | ugrep -P '^\+.*[\x{200C}\x{200D}]'`, e nelle spec scrivi
  i codici con `pack('U*')`.
- Uno spy su `ncplane_dim_x`, `ncplane_dim_y`, `ncplane_cursor_x` o `ncplane_cursor_y` conta due volte una lettura:
  `inline_reimpl.rb` le reimplementa sopra `ncplane_dim_yx` e `ncplane_cursor_yx`, e `ncplane_halign` chiama
  `ncplane_dim_x`. Una spec che conta le letture conta solo le primitive (`plane_write_cost_spec.rb`, lotto 9c).
- Un rapporto con la FFI diretta oscilla fra un'esecuzione e l'altra del benchmark: con lo stesso codice `vline` ha
  dato da 4,8x a 5,1x. Un obiettivo vicino alla soglia si misura sulla mediana di 5 esecuzioni (criterio 5 di
  ICH-594). Per sapere quale commit cambia un tempo, esporta il `lib/` di ogni commit con `git archive` e alterna lo
  stesso micro-benchmark su tutti, per 3 giri: nel lotto 9c una semplificazione con `slice_when` costava il 17 % su
  `putstr` con gli accenti, e il benchmark completo da solo non distingueva il commit dal rumore.
- Se subito dopo un push `gh run list --commit <sha>` è vuoto, aspetta che compaia la run (i command di Trinity la
  aspettano al massimo 10 minuti). Nel lotto 8d GitHub non ha creato la run del `pull_request`: dopo 30 minuti un
  commit vuoto (`ci: retrigger CI`, scelta dell'utente) l'ha fatta partire. Un job che fallisce al passo «Pacchetti
  dello snapshot» per un timeout di `archive.archlinux.org`, o al passo «Initialize containers» per il pull
  dell'immagine `archlinux` da Docker Hub (lotto 51, `Docker pull failed`), o al passo «Submodule notcurses» per un
  timeout del clone da GitHub (lotto 59, `Connection timed out after 300100 milliseconds`), non dipende dal codice:
  `gh run rerun <id> --failed`, a run conclusa. Nel lotto 27 la run è comparsa più di 10 minuti dopo il push, cioè
  oltre il limite dell'attesa di [comandi.md](comandi.md), «CI e GitHub»: allo scadere la run può ancora arrivare. Un
  confronto con `headSha` di `gh run list --json` vuole lo SHA completo: con lo SHA breve non trova niente.

- Un processo nipote che eredita la pipe dell'output di un figlio tiene la pipe aperta finché vive: chi legge fino
  alla fine della pipe resta fermo anche dopo la morte del figlio. Prima di ICH-593 (lotto 9b) questo fermava
  l'intera suite in `fifo_raise_script`. Per le spec con un processo figlio usa `NcHelpers.run_child`
  (`spec/support/nc_helpers.rb`): al timeout uccide il figlio e tutti i discendenti (`kill_tree`, con `ps`), e dopo
  l'uscita del figlio aspetta l'output al massimo `grace` secondi, poi su Linux uccide chi tiene ancora la pipe
  (`pipe_holders`, da `/proc/*/fd`: un orfano non si trova più dal ppid).
- `spawn(..., pgroup: true)` non serve a fermare i discendenti: nel figlio capo del gruppo `Process.setsid`
  solleva `Errno::EPERM`, e tre script di `spec/integration/ui_pty_spec.rb` lo chiamano per avere un terminale di
  controllo. Inoltre notcurses apre `/dev/tty` quando l'output non è un terminale (`fd.c:469-470`): un figlio in un
  gruppo in background, lanciato da un terminale vero, si fermerebbe su `SIGTTOU` (lotto 9b).
- `rspec file:riga` con una riga calcolata prima di un edit esegue un altro esempio, quello che precede la riga
  nuova: ricalcola la riga dopo ogni edit del file. Nel lotto 9b una misura sbagliata («l'esempio è più rapido di
  1,3 s») è finita nel corpo della PR per questo motivo.
- `TracePoint` crea il punto d'interruzione che la prova vuole osservare: con il tracing `Array#<<` appare come
  chiamata C, senza il tracing la VM usa `opt_ltlt`. Un'eccezione iniettata a un `:c_return` non dimostra una finestra
  per un SIGINT reale (lotto 5).
- Con `COLORTERM=truecolor` `can_fade?` è vero anche con l'output su `/dev/null`: `notcurses_canfade` chiede la
  palette modificabile oppure `rgb` (`notcurses.h:1725-1727`), e la variabile accende `rgb` (`termdesc.c:191-192`).
  `bin/gate`, `bin/spec31`, `bin/mutate` e la CI la impostano: le spec di `fade_context_spec.rb` e dei fade di
  `plane_spec.rb` girano nel processo di rspec e non vanno in skip. Nel gate la suite ha un solo pending (PR #82):
  la spec di `qrcode` di `plane_spec.rb`, perché notcurses 3.0.18-1 di Arch è compilato senza qrcodegen.
- `component_at(y, x)` trova sempre `root` sotto ogni punto: confronta con `equal` sul componente atteso oppure usa
  `not_to equal(root)` (lotto 12).
- Le spec dell'egcpool di `plane_spec.rb` costano per le scritture sotto prova (più EGC da 6 MB con `Plane#putstr`,
  0,25–0,42 s l'una contro 0,06 s della chiamata C, e le istantanee del piano), non per la preparazione: riempire il
  pool con la FFI diretta in `NcHelpers.fill_egcpool` (12 usi) ha tolto 2,4 s su 106,7 s, ed è stato scartato
  (2026-12-13).
- Il mouse di `Notcurses::UI` si verifica dall'API pubblica con il terminale finto di `spec/integration/ui_pty_spec.rb`
  (su `ncvt` l'input arriva con `-i FILE`, e il mouse vuole anche `-p LxA`: [ambiente.md](ambiente.md), «Terminale
  headless `ncvt`»). Sul terminale finto un thread scrive sul master del pty le sequenze SGR in base 1 (`ESC[<0;x;yM`
  pressione, `ESC[<32;x;yM` movimento, `ESC[<0;x;ym` rilascio) e poi un tasto marcatore legato con `on_key`, che
  dice quando gli eventi prima sono stati consegnati; la preparazione di ogni scenario va in `app.post`, nel thread
  del ciclo (verify del lotto 40).
- Per una prova di timer usa un `EventLoop` nuovo per ogni coppia di tasti: i timer di sicurezza dei run precedenti
  sono già scaduti e svegliano il ciclo (lotto 13).
- YARD: un `@` in un commento apre un tag sconosciuto (`@held`) e `--fail-on-warning` fallisce; il link a una classe
  annidata si scrive `{Direct::Image#initialize}`.
- Nei prompt dei reviewer vieta i segnali al process group (`Process.kill(signal, 0)`); per `rm` vale la regola 24
  (lotto 7).
- La geometria di `scale: :scale` si legge da `ncvisual_geom`: un secondo calcolo con i `Float` di Ruby non dà lo
  stesso rettangolo del C, che lavora in `float` (lotto 6).
- L'`open()` di una risorsa in un thread interno non dà la semantica di un'apertura bloccante: Ctrl+C interrompe
  l'attesa del chiamante, non l'`open()` del thread proprietario (lotto 7).
- Nel test della raffica su pty `Stats#input_errors` distingue una perdita da un ritardo: i timeout sotto carico
  coincidono con eventi scartati, e allungare il timeout non recupera il Ctrl+C perso (lotto 9b).
- Le aspettative di rspec-mocks valgono per tutto l'esempio: uno stub `not_to receive` messo per il primo blocco di
  un esempio vale anche per il secondo. Due comportamenti con stub diversi vanno in due esempi.
- RSpec mette in testa al load path `lib/` e `spec/` della directory corrente: il comando Ruby 3.4.12 di
  [comandi.md](comandi.md) con `-I <worktree>/lib`, lanciato dal checkout principale, carica il `lib/` di `master` e
  dà un rosso falso (review del lotto 19). Lancialo dalla radice del worktree da provare, oppure aggiungi
  `--default-path <worktree>/spec` e lancialo da una directory senza `lib/`. Con `bundle exec` non basta (lotto
  20). La causa non è il `Gemfile`: non ha `gemspec`, e `bundle exec` da solo non mette `lib/` nel load path
  (controllato il 2026-12-08). Per provare che una spec nuova fallisce con la lib di `master` (regola 11) usa l'rspec di Ruby 3.4.12 senza bundle,
  con `-I <lib di master>`, da una directory senza `lib/` (lotto 20: con `bundle exec` la spec passava anche su master).
- Con `-e` rspec filtra gli esempi di tutti i file passati, non solo di quello vicino: `rspec a_spec.rb -e "x"
  b_spec.rb` esegue solo gli esempi con «x» anche in `b_spec.rb` (lotto 44, due volte, anche un reviewer). I file
  senza filtro vanno in un comando a parte.
- Coverage non conta il codice che gira in un Ractor diverso dal principale, come quello dei processi figli: il corpo
  del Ractor dei job lasciava `lib/notcurses/ui/job.rb` all'89,66%, sotto il 90% per file. La spec esegue lo stesso
  corpo (`RUNNER`) nel Ractor principale, con un pipe vero (lotto 20; dal lotto 36 il ripiego per le eccezioni che non
  si copiavano non c'è più, `background_spec.rb`).
- In MRI una fetta in coda di una String lunga (`byteslice(cut..)`, `str[range]` che arriva alla fine) condivide il
  buffer dell'originale, anche dopo `.dup`, `.b` o `String.new`: chi tiene la fetta trattiene tutto il blocco. L'ultima
  parte di `split` condivide il buffer di tutto il testo, le parti di mezzo hanno un buffer proprio. Una copia vera è
  `''.b + fetta` (Ruby 3.1.7 e 4.0.7: 20 righe da 4 MB tagliate a 64 KiB trattengono 80 MB, con la copia 1,3 MB).
  Ruby copia nell'oggetto le fette corte: una spec della memoria (`ObjectSpace.memsize_of` più
  `reachable_objects_from`) usa una fetta lunga, per esempio 2000 byte (lotto 32, ICH-596, `LogView#append`).
- Dal lotto 36 (ICH-619) una spec può attendere un Ractor dal Ractor principale (`take`, `value`) anche dopo un job
  di `EventLoop#background`: il thread di consegna non attende più un Ractor vivo (spec `background_spec.rb:602`).
  Fino al lotto 35 su Ruby 3.x l'attesa si bloccava (lotto 32: il job «Ruby 3.2.11, ordine casuale» della CI, seme
  59634, finito al timeout di 600 s). Su Ruby 3.3 e 3.4 resta il difetto di Ruby nelle attese di Ractor con molti
  job al lavoro (YARD di `background`).
- Una spec che misura i tempi di due thread durante una copia lunga dipende dallo scheduling: nel lotto 36 la spec
  «il ciclo B consegna prima della fine della copia del ciclo A» è passata 11/11 in locale ed è fallita in CI (Ruby
  4.0.9, ordine casuale, seme 18773). Il controllo deterministico prova la causa, non il tempo: `lock.owned?`
  all'ingresso di `Job.spawn` (`background_spec.rb:114`).
- Nel container della CI la suite gira come root: un `chmod 0` su un tty non impedisce di riaprirlo. Per provare un
  terminale che il wrapper non riapre, il figlio prende il pty come terminale di controllo (`setsid` + TIOCSCTTY) e
  apre stdin e stdout da `/dev/tty` (lotto 23: la prova del ripiego con `chmod 0` passava in locale e falliva in CI).
- `Thread.list` contiene il «FFI Callback Dispatcher» di ruby-ffi, che non finisce mai: un `join` di tutti gli altri
  thread blocca il processo. Per aspettare i thread di un'operazione aspetta solo quelli nati durante l'operazione
  (`(Thread.list - prima).each(&:join)`; lotto 23, prima del fix di ICH-628). Per lo stesso motivo un processo che
  ha usato ffi non riceve mai il fatal «No live threads left. Deadlock?»: un `Queue#pop` senza produttori resta fermo
  per sempre. Una spec che in un figlio si ferma su una `Queue` aspetta il figlio con `Timeout.timeout` e `kill`
  (review della PR #73).
- Su Ruby 3.1–3.4 `IO#close` e `IO#reopen` di un IO avvisano tutti i thread fermi sullo stesso numero di fd, anche
  se il fd resta aperto (Ruby non chiude i fd 0–2), e la loro operazione solleva `IOError` («stream closed in another
  thread»); Ruby 4.0 avvisa solo chi usa lo stesso oggetto IO. Il GC di un `IO.for_fd(n, autoclose: false)` non
  avvisa nessuno. Un IO preso in prestito non si chiude: `close` solo se `io.autoclose?` (ICH-628, lotto 24). Per
  spostare un fd che altri thread usano senza avvisarli serve `dup2` della libc, che Ruby non vede (ICH-630, lotto
  37: `Direct#mute_stdout!`).
- Una spec di questa corsa deve avere un'operazione davvero ferma sul fd quando arriva la chiusura. Con `$stdout` non
  sync, su Ruby 3.1 l'errore è raro (una spec debole è verde 19 volte su 20 prima del fix): usa
  `STDOUT.sync = true`. Per renderla deterministica, lo scrittore manda più del buffer della pipe (64 KB), il figlio
  aspetta `scribe.status == 'sleep'` prima dell'operazione e svuota la pipe solo dopo (lotto 24, finding della
  review). Con la pipe piena un init che scrive sullo stdout aspetterebbe il lettore: `Context.new` non va in quella
  prova.
- Il `TracePoint` `:c_return` vede il ritorno di una funzione attaccata con ruby-ffi, con `method_id` uguale al nome
  dato ad `attach_function` (Ruby 3.1.7–4.0.7, ffi 1.17.4): una spec si può fermare su una chiamata C, come su
  `dup2` in `direct_spec.rb` (lotto 37). Gli helper condivisi sono in `spec/support/nc_helpers.rb`:
  `NcHelpers.raise_at_c_return` ferma un thread al primo ritorno di un metodo e gli manda `Thread#raise`,
  `NcHelpers.with_other_thread_inside` esegue il blocco mentre un altro thread è dentro una `Guard.run`.
- Su Ruby 4.0 `Class#new` non dà `c_call` né `c_return`: per sollevare al ritorno di `FFI::NcCell.new` la
  `TracePoint` guarda il `c_return` di `initialize` con `tp.self` di quella classe, e filtra il metodo bersaglio con
  `caller_locations` (`NcHelpers.cell_interrupt_script`, lotto 63). Uno stress di `Thread#raise` dal thread
  principale con `sleep` brevi sembra fermo: dopo ogni `sleep` il principale aspetta il GVL fino a un quanto (100 ms)
  del worker, quindi 3000 `raise` durano circa 5 minuti; con 150 lo stress del verify del lotto 63 ha colpito la
  finestra di un solo punto di `half_at` 3 volte su 3 su `master`.
- Per far fallire una funzione FFI in un processo figlio: `prepend` di un modulo sulla `singleton_class` di
  `Notcurses::FFI`. Il finto chiama la funzione vera con un argomento non valido (per `dup2`, `super(-1, to)`: `EBADF`
  senza toccare il fd 1) e non restituisce -1 da solo: `::FFI.errno` resterebbe quello di un'altra chiamata
  (`ENOTTY`), e la spec accetterebbe qualsiasi errno (review mirata della PR #73).
- Ruby crea pipe e socket già in `O_NONBLOCK`: una prova che simula un socket ereditato (inetd, socat) gli toglie il
  flag (`io.nonblock = false`), altrimenti misura un flag acceso prima del codice provato (lotto 23).
- La shell dei comandi di Claude Code è zsh: una variabile con più file (`F="a.rb b.rb"`, poi `rspec $F`) non si
  divide in parole, e rspec riceve un solo nome («No examples found», LoadError). Scrivi i file per esteso o usa un
  array (lotto 24).
- Una spec o una sonda che deve vedere il rilascio del GVL alla condizione «nessun altro thread in `"run"`» aspetta
  prima che gli altri thread dormano: subito dopo `Direct.new` il thread interno dell'init è ancora `"run"`
  (`sleep 0.001 while Notcurses::Plane.computing_elsewhere?`, o `sleep 0.05`), e dopo `Thread.new` serve un
  `sleep 0.02`. Senza l'attesa la scrittura tiene il GVL e la spec misura il percorso vecchio (lotto 25: l'ordine dei
  byte nelle spec era `[5, 4000, 4, 2000, 4]`). Un `Timeout.timeout(t) { d.putstr(testo) }` diretto crea o sveglia il
  thread di `Timeout`, quindi la scrittura tiene il GVL e l'errore non arriva, come su `master`; con il thread di
  `Timeout` già a riposo (`Timeout.timeout(t) { sleep 0.05; ... }`) l'errore arriva dopo il testo intero.
- Le lettere di prova contate nei byte del terminale non devono comparire nelle sequenze di escape dell'init e della
  chiusura: `c`, `m`, `n`, `h` e `l` ci sono (`\e[c`, `\e[39m`, `\e[6n`, i modi); con `k`, `w`, `y`, `z` e `j` i
  conteggi del verify del lotto 25 sono risultati esatti.
- Una spec che chiama nel processo di rspec un metodo che deve fermarsi prima di un C che può abortire vieta la
  chiamata con `expect(Notcurses::FFI).not_to receive(:funzione)`: se il controllo regredisce la spec fallisce, e
  su una build con il C vero rspec non abortisce (lotto 26, `ncplane_qrcode` con libqrcodegen). La prova nel figlio
  con `heap_check` resta; quella nel processo di rspec serve alla coverage.
- Una spec che deve vedere il rilascio di un EGC dall'egcpool riempie il pool con due EGC da 6 MB
  (`NcHelpers.big_egc`) e ne scrive un terzo dopo l'operazione: con un solo EGC di pochi byte nel pool la spec resta verde
  anche senza `nccell_release`, perché una cella azzerata sembra rilasciata (review della PR #56, lotto 27).
- Una spec di una `free` con l'allocatore sbagliato (`heap_check`, `libc_malloc_debug`) libera blocchi oltre i 1032
  byte: sotto la soglia glibc 2.44 mette il blocco nella tcache senza controlli e l'abort dipende dall'heap (misurato:
  ok fino a 1020 caratteri, abort da 1030; con «漢» da 4 byte il codice rotto passava 6 volte su 10). Con 2000 byte
  l'abort arriva alla prima `free` (`free(): invalid next size (normal)`), su Ruby 3.1–4.0. Prova la spec anche
  contro una variante «mutante» che corregge solo il sintomo: nel lotto 14 le `free` dirette di 4 byte non la
  trovavano (finding della review della PR #63).
- Una spec di una lettura di memoria liberata su un buffer piccolo (pixel 8x8 di un visual, ICH-763) gira in un
  processo figlio con `GLIBC_TUNABLES=glibc.malloc.tcache_count=0` e `MALLOC_PERTURB_=165`: senza tcache il blocco
  liberato si riempie tutto del byte di `MALLOC_PERTURB_`, e su `master` 64 pixel su 64 erano sbagliati. Con la sola
  `MALLOC_PERTURB_` cambiavano solo i primi 4 (i puntatori della tcache), e la spec dipendeva dall'allocatore (parere
  di `trinity:deep-reasoner` sul piano del lotto 53).
- Per fissare che il wrapper non provoca errori falsi nel log del C, lo script di una spec pty apre il contesto con
  `loglevel: :error` e la spec controlla che il messaggio non sia nell'output: `NcHelpers.run_child` unisce stdout e
  stderr del figlio (`pixel_cut_glyphs_script`, lotto 27).
- `spec/coverage_spec.rb` tiene l'elenco delle funzioni FFI che il wrapper non chiama: quando il wrapper comincia a
  chiamarne una (`nccell_init` nel lotto 27) va tolta dall'elenco, altrimenti la spec fallisce nel gate. Un
  `attach_function` nuovo cambia anche i due conteggi della stessa spec.
- La spec di un comportamento del C che il lotto documenta senza cambiare il codice è verde anche prima del fix: è
  un'eccezione alla regola 11 che approva l'utente (ICH-567, lotto 27), e la PR lo dice.
- rspec-core 3.13 calcola gli id degli esempi con una regex costruita dal percorso della directory corrente senza
  escape (`Metadata.relative_path_regex`). In un worktree con `+` nel nome (`bug+…`, `review+…`) il percorso non
  corrisponde, gli id restano assoluti e `--order rand:N` dà un ordine diverso da quello della CI. Per ripetere
  l'ordine della CI esporta l'albero in una directory senza `+` (`git archive <sha> | tar -x -C <dir>`, più il link
  `notcurses/data`) e lancia da lì `bin/pspec --order rand:N`, come la CI, che divide la suite in 4 processi con un
  solo seme; per un solo processo rosso basta il comando rspec che `bin/pspec` stampa nel log («ripeti il
  processo»). Con un rspec solo e il seme 55347 l'ordine era risultato uguale a quello della CI della PR #59 (lotto
  11), che non usava ancora `bin/pspec`. In quel log lo stderr arrivava prima dei punti di rspec, e la posizione di
  un messaggio su stderr non diceva in quale esempio era nato; oggi `bin/pspec` scrive stdout e stderr di ogni
  rspec nello stesso file di log, e l'osservazione non è stata ripetuta.
- Con `queue_limit:` una spec che chiama `post` dal thread principale con la coda piena, prima del primo `run`, si
  blocca: il thread principale non è ancora il thread del ciclo, e attende un `run` che lui stesso dovrebbe avviare.
  Il blocco che ferma il ciclo va accodato da un altro thread o da un blocco già in coda (lotto 13). Una spec che
  attende `Thread#status == "sleep"` usa una scadenza (`wait_sleeping` di `event_loop_spec.rb`), e un caso con un
  trap che può attendere gira in `NcHelpers.run_child` (finding 4 della review della PR #61).
- In una sessione di Claude Code isolata in un worktree (`EnterWorktree`) un comando Bash con la parola `trap` viene
  rifiutato, anche come argomento di `rspec -e`: filtra le spec sul nome del contesto (lotto 13).
- Per provare una lettura oltre un buffer C senza crash, uno stub
  `allow_any_instance_of(FFI::Pointer).to receive(:get_bytes).and_wrap_original` confronta offset e lunghezza con la
  misura del buffer e restituisce zeri invece di leggere; `TracePoint.new(:c_return)` su una funzione C (per esempio
  `ncplane_dim_yx`) fa da `trap` in un punto preciso (spec di `wide_cells`, PR #65).
- Una correzione «sicura» di `rubocop -a` può cambiare il significato: in RuboCop 1.91.0
  `Lint/RedundantSplatExpansion` ha trasformato `[*Array.new(4) { r64 }, pick(...), pick(...), rctl]` in
  `Array.new(4) { r64 }`, togliendo tre argomenti, e le spec di `inline_reimpl_spec.rb` passavano lo stesso senza
  provare le funzioni (lotto 15, PR #68). Dopo un `rubocop -a` confronta il bytecode di ogni file cambiato prima e
  dopo il commit: `RubyVM::InstructionSequence.compile(src, "f.rb", "f.rb", 1).to_a`, togli percorsi,
  `code_location`, `node_id` e, per le correzioni che spostano righe, i numeri di riga e gli eventi `RUBY_EVENT_*`.
  Le differenze attese sono forme equivalenti: `alias` → `alias_method`, una coppia `dup`/`pop` per le parentesi
  attorno a una condizione con `||`, `rescue StandardError` → `rescue`, `.freeze` tolto da un `Range`. Ogni altra
  differenza va letta. `Style/TrivialAccessors` cambia anche YARD: un `attr_reader` passa dai metodi agli attributi.
- `.git-blame-ignore-revs` elenca i due commit di formattazione del lotto 15 per SHA: vale solo con il merge
  `--merge`, che li conserva. Un rebase, uno squash o un amend di quei commit lo svuota senza errori.
- `spec/notcurses/guard_coverage_spec.rb` vuole `Guard.run` (oppure `visual_guard` o `created = Guard.run`) come
  prima istruzione di ogni metodo che legge un puntatore (`to_ptr`, `@ptr`, `Util.ptr_of`), anche un `@api private`
  chiamato da un trampolino (per esempio `Plane#maximize_callback`): senza, il gate fallisce anche se il metodo gira
  già dentro `Util.guard` (lotto 33, ICH-637). Le eccezioni motivate stanno nella lista `exceptions` della spec;
  quelle dell'esempio su `visual.rb` (letture del puntatore fuori da `visual_guard`) nella lista
  `visual_pin_exceptions`.
- Con `bin/spec31` gli esempi statici di `guard_coverage_spec.rb` vanno in pending: la spec salta il gruppo se
  `require "prism"` fallisce, e `bin/spec31` installa solo rspec e ffi (con il suo `GEM_HOME` Ruby 3.1.7 non carica
  `prism`, provato il 2026-12-15). Con bundle la gem c'è (`Gemfile.lock`, da `rubocop-ast`).
- Ogni guard di un controllo che evita un crash (e ogni confine di una condizione, `< 0` contro `<= 0`) si prova
  prima della PR con un mutante che la toglie o la sposta: una spec deve diventare rossa. Una spec casuale non basta:
  nel lotto 38 senza la guard sui `wcwidth` negativi la suite restava verde (il `double free` di ICH-640 tornava),
  e il mutante `<= 0` passava circa un'esecuzione locale su cinque. Trovati nelle due review della PR #74: ora ci
  sono spec fisse, in un processo figlio quando il mutante termina il processo. Dal lotto 39 i mutanti si eseguono
  con `bin/mutate` (regola 28).
- `PTY.spawn` con il blocco non chiude i due IO del pty all'uscita dal blocco: li chiude il GC più tardi, durante
  un'altra spec, e `NcHelpers.open_fd_count` di `spec/notcurses/context_spec.rb` (rollback del thread di init) conta
  due descrittori in meno. Chiudili nell'`ensure` della spec (lotto 39: 3 fallimenti su 3 con `spec/mutate_spec.rb` e
  `context_spec.rb` in ordine definito).
- Un processo avviato da uno script in un process group in background (per esempio da `timeout` senza
  `--foreground`) si ferma su `SIGTTOU` se lo script parte da un terminale interattivo e una spec apre `/dev/tty`
  e ne cambia il modo, come fa notcurses: resta nello stato `T` fino al timeout. Senza terminale, come lo lancia un
  agente, non succede, quindi lo vede solo una prova da tmux (lotto 39: `bin/mutate` avvia rspec con `fork`,
  `Process.setsid` ed `exec`; dal commit `d96a886` lo fa anche `bin/pspec`, quindi `bin/gate`). Prova da tmux di
  ICH-711 (2026-12-13): il `bin/gate` di `d96a886^` aveva rspec in `T` dopo 14 s; quello attuale finisce verde, e
  Ctrl-C ferma tutti e 4 gli rspec.
- Allo scadere `timeout -s KILL` senza `--foreground` manda il segnale al suo process group e muore anche lui di
  SIGKILL: chi lo aspetta con `Process.wait2` vede `termsig == 9` e `exitstatus == nil`, non 137 (il 137 lo vede
  solo una shell). Una spec del timeout usa il `timeout` vero con pochi secondi, non uno finto che esce con 137
  (lotto 39, review mirata della PR #75).
- Uno script lanciato da una spec sotto `bundle exec` eredita `RUBYOPT=-rbundler/setup` e `BUNDLER_SETUP`: per
  provare un `BUNDLE_GEMFILE` diverso nel `bundle exec` dello script, togli tutte e due le variabili all'avvio dello
  script, altrimenti lo script stesso si ferma sul Gemfile (lotto 39).
- Una finestra di un gestore `trap` dentro un metodo del wrapper si prova con una `TracePoint(:line, :c_return)`
  limitata alle righe del metodo, che in ogni punto rientra nel metodo come farebbe il gestore (`guard_spec.rb`,
  `defer` rientrante; review della PR #77). La `TracePoint` prova più punti di quelli in cui il gestore gira
  davvero, come dice la voce sulla `TracePoint` del lotto 5: in 200.000 righe di codice lineare sotto una raffica di
  `USR1` (prova del 2026-12-15) il gestore non è mai girato dopo `h[k] = true` (Ruby 3.1.7, 3.4.12 e 4.0.7) né dopo
  `a << 1` (3.4.12 e 4.0.7; su 3.1.7 nessuna consegna registrata), è girato dopo `a.push(1)` e, con una
  `TracePoint(:c_return)` accesa, anche dopo `a << 1`. Una spec verde così prova che il metodo regge; una spec
  rossa solo al ritorno di `<<` o di `[]=` non prova una finestra reale.
- Una regola sull'ordine dentro un `ensure` («nessuna chiamata di metodo prima del distruttore») si prova con un
  controllo statico con Prism, non con una `TracePoint` che interrompe un solo metodo: nel lotto 45 (ICH-736) la spec
  che fermava il thread al secondo `null?` sul temporaneo non vedeva `if src && !plane.closed?`. Il controllo di
  `guard_coverage_spec.rb` («nell'ensure di Visual.blit_buffer nessuna chiamata precede ncvisual_destroy») chiede che
  la prima chiamata valutata dall'`ensure` sia il distruttore, e ferma quella forma e `src.nil? || src.null?`
  (review della PR #81).
- `bin/mutate` accetta un mutante fermato da una spec solo se la spec carica il file mutato: per questo
  `guard_coverage_spec.rb`, che legge i sorgenti con Prism, fa `require "notcurses"` (lotto 41). Un mutante che
  sopravvive perché la struttura dei dati garantisce già la regola (un secondo `[]=` sulla stessa chiave) è
  equivalente: la prova del fix è la spec rossa sulla versione di prima.
- Un uso dopo la distruzione si prova dalla superficie agganciando le funzioni C che usano il puntatore
  (`Notcurses::FFI`) e contando le chiamate dopo `ncvisual_destroy`, stampate prima di eseguirle. Non conta una
  distruzione «durante la chiamata dell'utente»: rinviata all'uscita della `Guard.run` del metodo, avviene ancora
  dentro la chiamata, dopo l'ultimo uso (verify del lotto 41, segnali mandati con `kill -USR1` dalla shell). Nella
  suite lo fa `use!` di `spec/integration/close_guard_spec.rb`: il figlio esce con 6 prima di passare al C un
  puntatore già liberato.
- `closed?` di un oggetto con un proprietario (`Resource#closed?`: `@closed` oppure `@owner.closed?`) è vero anche
  solo perché il contesto è chiuso: dopo `Context#close` non prova che il wrapper abbia distrutto l'oggetto nel C.
  Una spec di distruzione aggancia il distruttore C (`ncvisual_destroy`) e, se conta l'ordine, anche
  `notcurses_stop`, nella stessa lista di eventi (lotto 46: con il solo `closed?` il mutante che saltava i visual in
  `Context#close` sopravviveva alle spec indicate).
- Un rspec lanciato a mano vuole `< /dev/null`, come i comandi di [comandi.md](comandi.md): il thread di input di
  notcurses legge il fd 0 (`spec/support/nc_helpers.rb`), e le spec «input da stdin chiuso» di
  `spec/notcurses/context_spec.rb` si aspettano l'evento EOF, che da `/dev/null` arriva subito.
- Una spec che legge un campo di una struct C appena allocata (per esempio `margin_b` di un piano nuovo, con
  `Plane::Internals`) può passare anche senza il fix: `malloc` ridà la memoria di un oggetto appena liberato, con i suoi
  valori (prova del 2026-12-15: 20 copie di `duplicate` avevano i margini C del piano liberato prima). La spec
  controlla anche la struct che il wrapper passa al C, con `and_wrap_original` sulla funzione FFI (lotto 49, review
  della PR #85, `3435089`).
- Uno stub di una funzione C con l'oggetto creato da un `let` pigro dentro `expect { }`: `Visual.from_rgba` chiama
  `ncvisual_geom` senza contesto (le misure in pixel), quindi lo stub di `ncvisual_geom` scattava già nella creazione
  del visual, prima del metodo provato, e la spec passava anche sul codice senza fix (lotto 54, ICH-764, trovato
  perché la regola 11 chiede la spec rossa prima del fix). Crea l'oggetto prima dello stub (`before { visual }`) e fai
  agire lo stub solo sulle chiamate che il metodo provato fa (qui quelle con un contesto, `args.first`).
- Un calcolo ripetuto dentro il C non si prova contando le chiamate Ruby alla sua funzione FFI: con la geometria
  fallita `FFI.ncvisual_geom` partiva una volta sola anche prima del fix di ICH-769 (lotto 56), perché il secondo
  calcolo è dentro `ncvisual_blit` (`visual.c:1155`). Le spec provano il fix con «nessuna chiamata al disegno C»
  (`expect(ffi).not_to receive(:ncvisual_blit)`) e con il log di notcurses: `NcHelpers.run_child` unisce lo stderr
  del figlio all'output, e con `loglevel: :error` la spec conta le righe per chiamata.

## Scelte di design chiuse

- Un indirizzo di oggetto Ruby non è stabile, perché il GC compatta: non conservarlo in un `userptr` di notcurses. Per
  lo stesso motivo `nctab_userptr` non serve: i dati stanno in `Tab` e nella closure (Fase 2).
- Le scritture brevi non rilasciano il GVL, per non aprire altre occasioni di ingresso concorrente nel C (Fase 2). La
  scrittura del frame (`Context#render`, `#refresh`, `Plane#render_pile`, e `Plane#scrollup` e `#scrollup_child`
  sullo stdplane) lo rilascia dalla porta esclusiva di `Guard`, attiva di default e spenta da
  `Context.new(release_gvl: false)` (ICH-609, scelte dell'utente del 2026-11-30; design in
  [studio-gvl.md](studio-gvl.md), sezioni 4 e 6). La porta si chiude solo attorno a C che non può chiamare un callback
  Ruby dell'utente (review della PR #50, scelta dell'utente del 2026-11-30 dopo il parere di `trinity:deep-reasoner`):
  un callback di resize che aspetta un altro thread che usa il wrapper bloccava il processo. `ncpile_render` gira
  fuori dalla porta; `refresh` e lo scroll dello stdplane tengono il GVL dopo il primo callback dell'utente
  (`Context#user_resize!`, flag monotono), e il rasterize anche con il gestore di SIGWINCH di notcurses
  (`render.c:1538-1541`). Scartati: la porta aperta durante il callback e richiusa al ritorno (blocco inverso quando
  il thread aspettato è dentro il wrapper), la sola documentazione e un'attesa con scadenza (non distingue un
  terminale fermo). Resta un limite documentato, ICH-620 (Low): un gestore `trap` gira dentro la scrittura senza GVL,
  e se aspetta un altro thread che usa il wrapper si blocca, con ogni versione di Ruby (verify della PR #50: 5 corse
  su 5 su Ruby 4.0.7; una prima corsa isolata su 4.0 sembrava dire il contrario). Per i callback interni
  (`:marginalized`, `:placewithin`) non serve una coda di errori per thread: rientrano dallo stesso thread, e l'errore
  viene rilanciato prima che l'operazione esca dalla porta. Fuori dalla porta resta il frame di `Visual#stream`; le
  scritture lunghe di `Direct` passano dalla porta dal lotto 25 (voce su ICH-612, più sotto).
- Le righe che fanno scorrere lo stdplane rilasciano il GVL solo nell'EGC che va a capo, in una chiamata C sua (ciclo
  per EGC di `Plane#put_breaking_lines`; gemelle `_nogvl` di `putegc_yx`, `putc_yx` e `hline_interp`), e solo se
  nessun altro thread ha lo stato `"run"` (ICH-611, scelta dell'utente del 2026-11-30, opzione (b), dopo il parere di
  `trinity:deep-reasoner`). Scartati: il rilascio per ogni EGC (nessun vantaggio in più) e il rilascio anche con un
  thread che calcola, opzione (a): ogni a capo torna solo al turno del GVL, circa 5 s per 50 righe. Limite
  documentato, ICH-624: un thread appena creato o svegliato (`Queue#push`, `Thread#wakeup`) ha lo stato `"run"` e
  fa tenere il GVL alla riga. Un'eccezione asincrona arriva subito dopo l'EGC che va a capo: il testo resta scritto
  fino a lì; per il testo intero lo YARD consiglia `Thread.handle_interrupt(Object => :never) { plane.putstr(text) }`. Nel figlio di un `fork` la porta riparte vuota (hook di `Process._fork`, scelto al posto del
  controllo `Thread#alive?` nel ciclo di attesa).
- Le scritture lunghe di `Direct` (`putstr` e `print_aligned` oltre `Direct::LONG_WRITE`, 1024 byte) rilasciano il
  GVL senza una gemella `_nogvl` (ICH-612, scelte dell'utente del 2026-12-01, dopo il parere di
  `trinity:deep-reasoner`): `Direct#write_text` chiama `ncdirect_putstr` con `""` per i colori, `ncdirect_flush`, poi
  `IO#write` sul fd dato da `fileno` (Fase 1, approvato), dentro `Guard.exclusive` e alla condizione di ICH-611
  (nessun altro thread in `"run"`). La keyword è `Direct.new(release_gvl: true)`. Una `SignalException` interrompe
  subito la scrittura (`SignalException => :immediate` attorno all'attesa e a `IO#write`): senza, da Ruby 3.4 un
  Ctrl-C su un terminale fermo non uscirebbe mai. Un `Thread#raise(Interrupt)` interrompe come un Ctrl-C (limite
  approvato: Ruby non li distingue senza `trap`). Scartati, con le misure in [studio-gvl.md](studio-gvl.md),
  sezione 10: la gemella `_nogvl` di `ncdirect_putstr` (perde testo con EINTR), un open separato dell'output senza
  `fileno` (su un file regolare sovrascrive il testo), `pthread_sigmask` attorno alla gemella, i pezzi con
  `wait_writable` (pausa ancora 165–330 ms), `setvbuf` e un thread dedicato. I limiti che restano sono documentati
  per scelta dell'utente, secondo la regola 23 ([bug-notcurses.md](bug-notcurses.md), «Bug noti non aggirati»).
- `FFI.free` è `ncpalette_free` di libnotcurses-core (`attach_function :free, :ncpalette_free, [:pointer], :void`;
  ICH-483, scelta dell'utente del 2026-12-06: cambio della Fase 1 approvato, dopo i pareri di
  `trinity:deep-reasoner` e `litellm-bridge:deep-reasoner`). `ncpalette_free` è solo `free(p)`
  (`notcurses.c:2594-2596`; nel binario è `jmp *free@GOT`), quindi arriva all'allocatore del processo anche con
  `LD_PRELOAD`; la `free` cercata con `dlsym()` nell'handle di libc è sempre quella di glibc. Così le note `ALLOC` del
  layer FFI («liberare con free()») e la convenzione «`char*` del chiamato da liberare con `FFI.free`» sono vere.
  `Util.free` resta (ICH-449), ora equivalente. Scartati: `ncpalette_free` nel solo `ncplane_putwegc` (una ventina di
  note `ALLOC` resterebbero un consiglio sbagliato), la conversione senza `strdup` (resta aperto il contratto di
  `ncwcsrtombs`) e `FFI.free` come metodo Ruby (`NcPalette.new(nil)` alloca una struct, e cambiano i conteggi di
  `coverage_spec`). Trappola: `coverage_spec.rb` vede `free` «usata» solo per il testo `FFI.free` nel commento di
  `Util.free`; se il testo sparisce, la spec fallisce.
- `Direct#close` scarica gli stream della libc con `fflush(NULL)` prima di spostare il fd 1 su `/dev/null` (ICH-560,
  scelte dell'utente del 2026-12-02: cambio della Fase 1 approvato per `attach_function :fflush`). Scartato
  `fflush(stdout)`: serve anche il simbolo `stdout`, che su macOS si chiama `__stdoutp`. Limiti scritti nello YARD di
  `Direct#close`, non corretti per scelta: il testo si perde se lo stdout rifiuta la scrittura; `close` aspetta con il
  GVL se uno stream è fermo (2,8 s misurati con una pipe piena; un SIGINT fa uscire `close` con `Interrupt` e quel
  testo si perde); `fflush(NULL)` tocca anche gli stream che `Direct` non usa, e se uno rifiuta la scrittura glibc
  ne scarta il buffer (finding della review, corretto solo nel testo).
- `Direct#mute_stdout!` e `#unmute_stdout!` spostano il fd 1 con `dup2` della libc, non con `IO#reopen` (ICH-630,
  scelta dell'utente del 2026-12-10: cambio della Fase 1 approvato per `attach_function :dup2`). Prototipo con uno
  scrittore fermo sul fd 1, 20 corse per versione: `IOError` in 20 su 20 con `IO#reopen` su Ruby 3.1.7 e 3.4.12, 0
  su 4.0.7; con `dup2` 0 su tutte. Scartato: il limite scritto nello YARD. Un -1 di `dup2` diventa `SystemCallError`
  (`Direct#dup2!`): ignorato nello spostamento (lo stop avviene con il fd 1 al suo posto), esce da `close` nel
  ripristino, e il registro si libera lo stesso (`mark_closed!` in un `ensure` di `release_native!`, review mirata
  della PR #73). Un fd 1 in sola lettura resta com'è, come prima. Il rollback dell'init (`undo` di
  `Direct#initialize`) ha ancora l'ordine vecchio: ICH-688.
- `Direct#stream` con `:pixel` e frame di altezze diverse ha un esito definito e documentato, senza cambi al codice
  (ICH-567, scelta dell'utente del 2026-12-02): dopo un frame alto quanto lo schermo i frame successivi partono
  dalla riga 0 dello schermo, sui due modelli di terminale. Scartato: riportare i frame bassi sulla riga di contenuto
  del primo. `stream` non può sapere di quanto è scorso lo schermo, perché dopo un bitmap sull'ultima riga il cursore
  è nello stesso punto sui terminali che scorrono e su quelli che non scorrono. Il ritorno sulle righe del primo
  frame non è garantito, ma capita (dalla riga 0 senza scorrimento).
- Ordine delle righe dopo uno scroll (ICH-214, lotto 28, scelte dell'utente del 2026-12-02 e del 2026-12-03): il
  wrapper corregge l'ordine, non rifiuta l'operazione, e non aggiunge `PlaneError` per i piani che hanno fatto
  scroll. Usa funzioni pubbliche del C e scrive solo interi nei campi privati: `logrow` e, dal giro di fix della
  review, la colonna `x` del cursore (nessuna funzione pubblica rimette il cursore a `x == colonne`; scrittura
  confermata dall'utente il 2026-12-13, ICH-638 chiusa). Il framebuffer non viene copiato né
  riscritto da Ruby e la Fase 1 non cambia. Prima di un resize e di `autogrow = true` il wrapper fa due resize del C,
  il primo con una colonna in più: i callback di resize dei figli girano due volte in più e vedono la larghezza
  intermedia (approvato). `FadeContext` lega i colori alle righe in memoria: dopo uno scroll la riga nuova prende i
  colori della riga uscita (approvato). Scartati: il `PlaneError` chiaro che la issue ammetteva; un helper nel layer
  FFI; un retry senza limite dei due resize quando un callback fa scorrere il piano (un solo giro in più, il resto è
  un limite scritto nello YARD); sopprimere i callback durante i due resize (cambierebbe il comportamento approvato).
  Non provata: una coppia di resize che arriva direttamente alle dimensioni chieste, con un giro di callback in meno.
- Una guardia scritta in Ruby non copre i callback che il C installa direttamente: il resizecb nativo `:maximize`
  (`ncplane_resize_maximize`) ridimensionava il piano in rotazione e `rotate_merge` scriveva oltre il framebuffer,
  anche se `resize` e `resize_maximize` erano guardati (lotto 33, ICH-637). Dal lotto 33 `:maximize` passa dal
  trampolino Ruby `Plane#maximize_callback`, che esegue `Context#check_not_rotating!` e poi chiama la stessa
  funzione C; `:realign` resta nativo perché sposta soltanto. Una guardia nuova va accompagnata dalla caccia ai
  percorsi C che la bypassano: resizecb nativi, blit e stream `:pixel` (corretti nel lotto 43, ICH-681), widget
  (ICH-735) e piani che il C crea durante la chiamata, come il piano temporaneo `copy` della rotazione (ICH-734).
  Una spec con un callback di resize controlla che il callback sia partito: un piano R x 2R ruota nelle stesse
  dimensioni e il C non chiama i callback (`notcurses.c:870-873`).
- Widget `Tabbed`, `Tree` e `Menu` (lotto 10, PR #58, scelte dell'utente del 2026-12-03):
  - `Tabbed` (ICH-220): l'intestazione segue il resize del piano al `redraw` successivo, non al resize stesso. Il
    wrapper non mette un callback di resize sul piano del chiamante.
  - `Tree` (ICH-221), riga del fuoco: scorrimento minimo. Il fuoco resta nella riga dell'ultimo disegno; se lì non
    sta intero, l'albero scorre solo quanto serve. Una voce non disegnata entra dal fondo se segue il fuoco
    dell'ultimo disegno, dall'alto se lo precede; per una voce cancellata vale il posto che aveva. Sopra la prima
    voce non restano righe vuote. Dopo la seconda review: in fondo non restano righe vuote se sopra ci sono voci
    nascoste o tagliate, e il fuoco scende di quelle righe. Scartato: lasciare il comportamento e restringere la
    frase dello YARD. Limite scritto nello YARD: il wrapper riconosce una voce tagliata solo se il blocco
    restituisce più righe di quelle del suo piano.
  - `Menu` (ICH-219): un solo calcolo in Ruby del riquadro disegnato corregge insieme `mouse_selected` per le
    sezioni a destra, `offer_input` per le sezioni a destra e le sezioni a sinistra che il C sposta perché non
    entrano (due criteri aggiunti alla issue). Un clic su un separatore, su una voce disabilitata o fuori dalle voci
    restituisce `false` senza chiamare il C.
- Sezioni di `Menu.new` (lotto 35, ICH-640, PR #71, scelte dell'utente del 2026-12-09). `Menu.new` solleva
  `ArgumentError` prima della chiamata C per le sezioni che fanno fallire `write_header`
  ([bug-notcurses.md](bug-notcurses.md), tabella «Widget A»):
  - Una sola sezione dopo `:right`. Scartati: ammettere altre sezioni che entrano in 2 colonne (nomi attaccati, e il
    clic sul secondo nome non apre), e rifiutare solo i casi che terminano il processo (restano sezioni invisibili).
  - Tre controlli sui nomi delle sezioni, non sulle voci: nessun pezzo di larghezza zero, la lettera della
    scorciatoia nella colonna del suo grapheme, al massimo 1 MiB in tutto (`Menu::SECTION_NAMES_MAX_BYTES`).
    Scartata la prova di `write_header` su un piano gemello: circa 40 righe del C da rifare in Ruby.
  - Regola della scorciatoia (lotto 38, ICH-684, PR #74, scelte dell'utente del 2026-12-11). Il lotto 35 rifiutava
    ogni nome con colonne per codepoint diverse da `ncstrwidth`, anche un nome in hindi con Alt+F. Ora
    `Menu#find_letter` rifà `mbstr_find_codepoint` con `FFI.towlower` (aggiunta al layer FFI con l'approvazione
    dell'utente, regola 1) e `Menu#piece_column` dà la colonna del pezzo della lettera: il nome è rifiutato solo se
    le due colonne sono diverse. Passano un nome ASCII, un nome senza la lettera e una lettera con la colonna per
    codepoint negativa (un codepoint con `wcwidth` -1 prima: il C non sottolinea niente, scelta dopo la review).
    Nessun ramo per i locale non UTF-8: notcurses parte solo con UTF-8 o ASCII, e nel locale ASCII `Widget#text!`
    rifiuta già i nomi non ASCII. Scartati: una copia di `towlower` in Ruby (dipende dal locale e dalle tabelle di
    glibc: un falso negativo è un crash); rifiutare solo quando la cella cade fuori dal piano (dipende dalla
    larghezza del genitore); un fix nel C a monte (ICH-684 resterebbe Blocked con la 3.0.17); la scorciatoia gestita
    in Ruby in `offer_input` (si perde la sottolineatura); un ramo per il locale non UTF-8 (irraggiungibile, e il
    consiglio «shortcut: nil» non vale lì); `nc_pieces` lineare (serviva un cambio FFI: fatto nel lotto 65).
    Fuori perimetro: il genitore più stretto della barra (ICH-689) e le scorciatoie delle voci (ICH-690).
  - Il costo di `Menu#check_zero_width!` era quadratico se un codepoint ha `wcwidth` ≤ 0: l'utente ha scelto di
    scriverlo nello YARD. Dal lotto 65 `nc_pieces` è lineare (1,5 s invece di 11,3 s per un nome di 1 MiB).
- Chiusura e focus di `Notcurses::UI` (lotto 11, PR #59, scelte dell'utente del 2026-12-04):
  - Chiusura (ICH-459): `Component#close`, `Dialog#close` e `Container#close_parts` usano `Util.run_steps`: ogni
    passo e ogni figlio si chiudono anche dopo un'eccezione, anche `Interrupt` e `SystemExit`, o un `throw`. Vince la
    prima uscita: la prima eccezione, anche se dopo dei passi escono con `throw`; senza eccezioni prima, il primo
    `throw`, e le eccezioni dei passi dopo, anche un `Interrupt`, si perdono (scelta A, dopo la quinta review).
    Durante un `Thread#kill` i passi rimasti girano e il thread si ferma. `App#close` non è ancora coperto: ICH-646.
  - Focus (ICH-461): un `focus(nil)` esplicito della radice non vale nel `Dialog` che si apre e torna alla sua
    chiusura. Il focus perso per un layout senza resize torna al componente che lo aveva; un componente nuovo e
    visibile prende il focus anche dopo un `focus(nil)`; una chiamata diretta a `Component#layout` non assegna il
    focus. Il componente da ridare si controlla nell'albero prima di chiedergli `focusable?`, e il primo candidato si
    cerca senza chiedere `focusable?` a quelli dopo.
  - `Dialog` stretto (ICH-460): sotto una colonna per pulsante il comportamento resta quello di prima; sopra, un
    pulsante a 0 colonne prende una colonna dal pulsante più largo.
- Un `Plane` preso in prestito (`Context#plane_for`, `tracked: false`) risulta `closed?` appena il contesto
  distrugge un altro piano, perché confronta la generazione del contesto (`Plane#closed?`). Un widget che usa un
  piano del C non suo conserva il puntatore e chiede un `Plane` nuovo a ogni uso (`Tabbed#fit_header!`, lotto 10):
  tenere il `Plane` in una variabile d'istanza dava `ClosedError` al `redraw` dopo la chiusura di un piano estraneo.
- Tre alternative escluse dalla superficie idiomatica: niente `Plane#putchar`, perché l'unità a schermo è l'EGC e
  `putegc` accetta già un codepoint; niente troncamento silenzioso di una riga troppo lunga, perché maschera una
  richiesta che non entra; niente seconda classe per il plot `double`, perché le due famiglie C condividono operazioni e
  opzioni e cambia il tipo del campione (Fase 2).
- `Direct` e `Plane` restano diversi per scelta chiusa: `channels:` in `Direct` nomina i colori della scrittura,
  `from:` in `Plane` l'inizio della sfumatura; `Direct#print_aligned` resta separato, perché `Direct#putstr` rispecchia
  la primitiva non allineata (review della Fase 2).
- Durante `App#run` `LogView#append` e `#clear` non disegnano: segnano la vista (`App#redraw_later`) e
  `App#render_frame` la ridisegna una volta prima del render (ICH-605, scelta dell'utente del 2026-11-28, dopo il
  parere di due deep-reasoner). Scartati: un timer di 60 draw al secondo dentro `LogView` (seconda politica di frame)
  e un draw più economico senza rinvio (al massimo il 20%: il 75% del draw è `ncplane_putstr_yx`). Il limite dei render
  senza un task pronto è ICH-614, che riapre la scelta di ICH-606: politica scelta dall'utente il 2026-12-13, ogni
  render rispetta `max_fps` e un render rimandato parte anche senza eventi nuovi (timer).
- Il callback FFI può riprendere il GVL, ma `rb_rescue2` di ruby-ffi intercetta le eccezioni e non i trasferimenti
  `throw`, `break`, `return`: l'`ensure` del trampolino resta obbligatorio (review della Fase 2).
- `EventLoop#background` (ICH-608, scelte dell'utente del 2026-11-29; ICH-619, lotto 36, scelte del 2026-12-09 e
  del 2026-12-10): il job controlla la cancellazione leggendo un byte di memoria nativa (`Job.cancelled?`), senza un
  secondo thread nel suo Ractor. Il job scrive il suo id in un pipe per processo e restituisce il risultato come
  valore finale del Ractor, che passa senza copia; il thread di consegna, uno per processo, lo prende con `take` su
  Ruby 3.x, solo a Ractor finito (`inspect` finisce con `terminated>`, ripiego dopo 1 s), e con `value` su 4.0.
  Scartati: `Ractor.receive` (blocca il processo su 3.3/3.4), un pipe con `Marshal` (ferma il thread del ciclo fino a
  609 ms), `take` subito dopo l'id (22/30 blocchi su 3.1.7 con un'attesa dell'applicazione), `move: true` (segfault su
  3.4.12). Un'eccezione dell'avvio non dice se il Ractor è partito: un `ensure` di `Job.start` annulla il job, lo
  toglie dai due registri e non libera più il byte (`Job#abandon`, `autorelease = false`). Scartati: la maschera
  `handle_interrupt` (su 3.1–3.3 non rinvia l'Interrupt di un segnale), la classe dell'eccezione come prova
  dell'avvio, il solo byte nel registro fino all'id ([studio-ractor.md](studio-ractor.md), punti 4 e 5, D5–D9).
- `FdPlane#close` e i metodi di testo (ICH-227, lotto 12, scelte dell'utente del 2026-12-05). `Plane#puttext` fa
  tutti i controlli del testo prima della prima scrittura C, come `Plane#putstr`: una `close` li ferma prima che
  scrivano, mai a metà testo. Scartate: una maschera `Thread.handle_interrupt(Object => :never)` nei thread di
  lettura di `FdPlane` e `Subprocess`, e la sola correzione dello YARD. `Reader`, `Cell` e `box` restano senza
  questa garanzia. Due limiti documentati nello YARD di `FdPlane`: lo stdplane che scorre (ICH-611) e un piano con
  l'autogrow mentre il callback di resize Ruby di un figlio aspetta (quell'attesa è del blocco). Per il secondo,
  dopo il parere di `trinity:deep-reasoner`, scartate la crescita del piano prima della scrittura (per `putstr`
  serve scrivere il testo due volte) e il rinvio del `kill` attorno al callback (`close` fa `join` senza scadenza);
  la strada che lo toglierebbe, il rinvio dei callback dell'utente a fine scrittura (ICH-647), è scartata
  dall'utente il 2026-12-13: cambia un comportamento approvato, e il limite resta. Dentro
  `handle_interrupt(:never)` `close` aspetta anche un callback di resize che aspetta: lo YARD lo dice. La larghezza
  che il piano ha alla chiamata è il vincolo di `puttext`: una riga più larga è rifiutata prima di scrivere, anche
  se un callback di resize allargherebbe il piano durante la scrittura (su `master` in quel caso la riga entrava).
  `wrap_lines` misura la parola intera e la scrittura i pezzi di `text_plan`: per pochi testi Unicode le due misure
  non coincidono, e vale quella della scrittura.
- Limite della coda di `EventLoop#post` (ICH-231, lotto 13, PR #61, scelte dell'utente del 2026-12-05). Keyword
  `queue_limit:` di `EventLoop.new` e `App.new`, da 1 a 2**31 - 1, default `nil` (nessun limite). Con il limite la
  coda è una `SizedQueue`: `post` da un altro thread attende un posto, anche con `run` fermo (fino al run
  successivo); dal thread del ciclo (quello dell'ultimo `run`, anche dopo la sua fine) e in un gestore `trap`, in
  qualunque thread giri `run`, non attende e accoda oltre il limite: `max += 1`, e `run_posted` riporta `max` verso
  il limite prima di ogni pop. Niente contatori a parte: un trap o un `kill` fra due passi lascia al più un posto in
  più, riassorbito al pop successivo. `try_post` non attende mai e restituisce false con la coda piena, anche dal
  thread del ciclo. Il risultato dei job di `background` entra oltre il limite (`EventLoop#post_result`, `@api
  private`): il thread di consegna è uno per processo, e un'attesa fermava i job di tutti i cicli. Il trap si
  riconosce con la sonda `Mutex.new.synchronize` (sezione «Gestori trap, segnali e thread»), solo nel thread
  principale e solo con il limite. Scartati, dopo il parere di `trinity:deep-reasoner`: sollevare un errore in un
  trap (l'eccezione arriva al thread principale nel punto interrotto); un thread di consegna per ciclo (su Ruby 3.x
  due thread non attendono insieme un Ractor); `try_post` con ripiego per i job; la sola documentazione. Limiti
  scritti nello YARD: un thread che riempie la coda prima di chiamare `run` si blocca; mentre arrivano blocchi oltre
  il limite, un altro thread può accodare per un momento oltre il limite (26 blocchi su 70658 su Ruby 3.1.7, 0 su
  3.4.12 e 4.0.7, review della PR #61).
- Drag del mouse con cattura del puntatore (ICH-457, lotto 13b, PR #62, scelte dell'utente del 2026-12-06; design in
  [fase3-design.md](fase3-design.md), sezione 2, «Drag del mouse»). Metodo separato `Component#offer_drag`, default
  false; il rilascio va a `offer_input` del componente catturato; una cattura interrotta (chiuso, nascosto, `Dialog`
  aperto) manda il resto del drag solo a `on_input`, anche se il componente torna visibile; un movimento consumato non
  arriva a `on_input`. Scartati: un predicato sull'evento dentro `offer_input` e l'evtype `:repeat`. Lezione dei 3
  giri di review: uno stato che deve cadere a una transizione (nascosto, dialogo aperto) va azzerato nel punto della
  transizione (`App#release_capture`, da `Component#layout(0, 0)` prima del resize e da `release_focus`; ramo dei
  dialoghi di `attached`), non controllato al prossimo uso: il controllo pigro non vede un'interruzione già finita.
  Dal lotto 40 (ICH-658 e ICH-659, PR #76) ogni pressione ha una cattura sua (`App::Capture`, una classe semplice e
  non uno `Struct`: l'elenco dei rilasci in consegna la toglie con `Array#delete`, che confronta con `==`). Nasce
  prima di `change_focus`, è pronta solo dopo, e il rilascio la tiene raggiungibile durante i callback: così il
  codice dell'utente che gira in mezzo (il `draw` del cambio di focus, il callback del rilascio) non può farla
  tornare dopo averla fatta cadere. Scelta dell'utente del 2026-12-13: se dopo `change_focus` il componente della
  pressione non è più visibile o nella radice attiva, pressione e drag vanno solo a `on_input`. Lezioni delle 3
  review della PR #76: un controllo che scarta un evento fa cadere anche lo stato legato a quell'evento (la cattura
  della pressione scartata), non solo il destinatario; dopo `change_focus` un metodo pubblico restituisce il focus
  reale (`@focused`), perché i ridisegni dell'utente possono chiudere o cambiare il candidato (`focus_next` e
  `focus_prev`), mentre Tab resta consumato se c'era un candidato (`focus_key` chiama `cycle_focus`).
- Chiusure da un gestore `trap` e Fiber sospesi (ICH-540 e ICH-541, lotto 31, PR #66, scelte dell'utente del
  2026-12-07 dopo il parere di `trinity:deep-reasoner`). ICH-540, «Rinvio + errore»: da un gestore che ha interrotto
  un'operazione del thread principale (`Guard.deferral` risponde `:fiber`, dal lotto 42; prima era
  `Guard.interrupting?`: sonda `Mutex.new.synchronize` più `running_here?`),
  `Plane#close`, `Plane#family_destroy` e `Widget#close` vanno in coda (`Guard.later`) e girano nella forma immediata
  (`close_now`, `family_destroy_now`) all'uscita della `Guard.run` più esterna del Fiber interrotto; fino ad allora
  l'oggetto risulta aperto. `Context#drop_planes` dal gestore solleva `ContextError`. Ogni metodo di `Tabbed`, `Tree`
  e `Reel` che usa il widget è una sola operazione, e i blocchi dei tablet di `Reel` girano dentro l'operazione
  (scelta «Reel in un'operazione» della review). ICH-541, «Blocco fuori»: il blocco di `Direct#stream` e di
  `Visual.from_plane` gira fuori da `Guard.run`, così con un Enumerator lasciato a metà `close` ferma subito.
  Limite documentato nello YARD: un Fiber sospeso nel blocco di un callback C (`Visual#stream`, resize) o di un
  tablet di `Reel` rinvia lo stop fino alla ripresa, perché dopo il callback il C usa ancora il contesto
  (`ffmpeg.c:513-548`). Scartati: «subito chiuso + distruzione C in coda» (double free con `family_destroy`, callback
  di un oggetto zombie); `ContextError` per tutti i metodi (circa il 98% dei segnali in un'app che disegna sempre);
  rinviare `drop_planes` (distruggerebbe anche i piani creati dopo la richiesta); il conteggio delle operazioni per
  Fiber in `@ops` (un Fiber antenato riprende su memoria liberata, +48–50 ns per `Guard.run`); `Fiber#kill` (solo
  da Ruby 3.3); lo stop nell'hook `at_exit`; per `Reel`, una `Guard.run` solo attorno ai passi C (double free a metà
  di `wipe`). Lo stesso difetto in altri metodi che distruggono è ICH-671.
- Distruzione del visual all'uscita di `visual_guard` (ICH-668, lotto 34, PR #70, scelta dell'utente del 2026-12-09
  dopo i pareri di `trinity:deep-reasoner` e `litellm-bridge:deep-reasoner`). L'`ensure` di `visual_guard` rinvia
  `ncvisual_destroy` con `Guard.defer` quando il thread è dentro un'altra operazione del wrapper
  (`Guard.running_here?(own: own_runs)`), e non rimette in coda un visual già distrutto. `running_here?(own:)` non
  conta le `own` `Guard.run` del chiamante: `Visual#stream` passa `own_runs: 1`, perché apre la sua `Guard.run`
  subito prima di `visual_guard`. Scartati: `running_here?` senza `own` (la proposta della issue: con `stream` rinvia
  sempre, e la coda di `Guard` si svuota solo con `@ops` vuoto in tutto il processo, quindi un `close` da un altro
  thread durante `stream` aspettava le operazioni degli altri thread); `Guard.interrupting?` (dal lotto 42
  `Guard.deferral`; vero solo in un trap:
  una consegna che non viene da un trap, come il `TracePoint` delle spec, lasciava il use-after-free); `visual_guard`
  fuori dalla `Guard.run` di `stream` (`ncvisual_destroy` dopo un `notcurses_stop` rinviato). Limite nello YARD di
  `Visual#close`: dentro un'altra operazione del thread la distruzione va in coda anche se quell'operazione non usa
  il visual. Il Fiber nuovo nel gestore e il trap mentre un altro thread usa il visual li chiude ICH-682 (voce
  sotto).
- Ogni metodo di `Visual` occupa il visual (ICH-682, lotto 41, PR #77, scelta dell'utente del 2026-12-13 dopo i
  pareri di `trinity:deep-reasoner` e `litellm-bridge:deep-reasoner`). Strada «PIN completo»: ogni metodo d'istanza
  che usa il puntatore lo legge solo dentro `visual_guard`, dentro la sua `Guard.run` (`decode` e `decode_loop` usano
  solo `visual_guard`, senza `Guard.run`); un `close` da un altro thread,
  da un gestore `trap`, o da un Fiber o un thread creato dal gestore, trova `@in_use` non vuoto e lascia la
  distruzione all'uscita del pin. Un solo pin per chiamata: `point!`, `rotate` e `with_region` leggono le dimensioni
  con `Internal.pixel_dims(ptr)`, e `point!` prende il puntatore da un blocco dopo i controlli sugli interi. Opzione
  A (`own_runs: 0`): l'uscita del pin mette la distruzione nella coda di `Guard`, eseguita quando nessuna operazione
  è in corso nel processo; `decode`, `decode_loop` e `stream` distruggono ancora al ritorno, nel loro thread. Un
  esempio statico di `guard_coverage_spec.rb` controlla che ogni `to_ptr` del visual e ogni lettura di `@ptr` stiano
  dentro il blocco di `visual_guard`. Costo misurato (64x64, Ruby 4.0.7 e 3.1.7): `at`, `set` e `polyfill`
  invariati, `dims` +0,16–0,23 µs, `dims` su un visual chiuso +0,6–0,9 µs. Scartati: il pin solo in `rotate` e
  `with_region` (resta la finestra fra `to_ptr` e la chiamata C dei metodi brevi); «CODA», il rinvio da un trap con
  la sonda `Mutex` (restano `Thread.new { v.close }.join` nel gestore e un `close` da un altro thread fuori da un
  trap); un segno per thread o per Fiber in `Guard.run` (non vede il thread nuovo né il worker); il limite nello
  YARD; l'opzione B, `own_runs: 1` nei pin nuovi (indeboliva 6 esempi di ICH-668). Limite nello YARD: un Fiber
  sospeso dentro un metodo del visual tiene il visual e il close del contesto fino alla ripresa. Lo stesso difetto
  per `Plane#close` lo chiude ICH-725 (voce sotto).
- Chiusure di piani e widget con un'operazione di altri in corso (ICH-725, lotto 42, PR #78, scelte dell'utente del
  2026-12-13 dopo i pareri di `trinity:deep-reasoner` e `litellm-bridge:deep-reasoner`). Strada «Rinvio, due code»:
  `Guard.deferral` risponde `nil` (chiusura subito), `:fiber` (gestore con la `run` interrotta sulla sua pila: va in
  `Guard.later`, come ICH-540) o `:idle` (un'operazione in corso non è sulla pila del chiamante, e il chiamante è in
  un trap o in un thread non principale: `Guard.defer_idle` mette un `Guard::IdleJob` nella coda `@pending`, eseguito
  quando `@ops` è vuoto). Vale per `Plane#close`, `Plane#family_destroy` e `Widget#close`; `Context#drop_planes`
  solleva `ContextError` solo nel thread principale dentro un trap. Da un altro thread entra in `Guard.run` come
  prima: aspetta solo la fine di una chiamata senza GVL di un altro thread, non le operazioni in corso. Limite nello
  YARD: un thread creato dal gestore (`Thread.new { nc.drop_planes }.join`) distrugge i piani mentre l'operazione
  interrotta li usa. Il ramo
  `:idle` non entra in `Guard.run`: un Thread creato dal gestore durante una chiamata senza GVL aspetterebbe la
  porta del principale, fermo nel `join` (blocco provato, anche su `master`); per questo `family_destroy` fa lì a
  mano i controlli «chiuso, non posseduto, callback». Un `IdleJob` resta in coda finché non ha finito, ha un solo
  esecutore (`@claims`, rilasciato con una sola chiamata C) e trasforma un errore del wrapper in un avviso su
  stderr: chi svuota la coda è un'operazione estranea. Ordine fra le due code: un lavoro aspetta solo le chiamate di
  `later` chieste prima di lui (`IdleJob#after`, non riscritto da una richiesta ripetuta), e `Guard.resume` esegue i
  lavori pronti dopo ogni chiamata di `later`. Costo: `putegc("x")` invariato (36,3–36,7 ms sul branch, 35,1–36,5 ms
  su `master` con `benchmark/plane_writes.rb`). Limiti nello YARD, accettati dall'utente: un Fiber o un Enumerator
  creato fuori dal gestore e ripreso dentro chiude subito; un gestore diretto chiude alla fine della sua operazione
  anche se un altro thread usa il piano (resta ICH-540); un thread può entrare in un'operazione fra il controllo e
  la distruzione; con un altro thread dentro un'operazione un `Widget#close` chiesto prima da un Fiber nuovo aspetta
  quel thread e il `family_destroy` del gestore no, e solleva `PlaneError`. Scartati: «PIN» come ICH-682 (+10–18%
  su `putegc`, 135 `Guard.run` da cambiare, non copre i piani letti con `address_ptr`); una sola coda a riposo
  (rinvia anche nel thread principale e cambia 2 esempi di ICH-540); un segno per thread o per Fiber; il solo YARD;
  `drop_planes` che solleva per ogni operazione di altri (28 `ContextError` su 40 da un thread in un'app che
  disegna); l'errore della distruzione a riposo che esce dall'operazione che svuota la coda. La stessa finestra
  nella pulizia di `Widget#close_now` è ICH-733.
- `Context#drop_planes` lascia aperti i `Visual` (ICH-726, lotto 46, PR #82, scelta dell'utente del 2026-12-15):
  `close_children(except: Visual)` chiude solo i figli con un piano (widget e `UI::App`); un `ncvisual` non tiene
  piani (`visual-details.h:22-29`), e `Context#close` lo distrugge ancora prima di `notcurses_stop`. Limite nello
  YARD, accettato dall'utente: un altro thread che chiama `drop_planes` mentre un visual disegna su un piano diverso
  dallo stdplane (`Visual#blit`, o `Visual#stream` con `plane:` fra due frame) fa disegnare il C su un piano
  distrutto; prima la chiusura del visual lo trasformava in `ClosedError`, per caso. Scartati: il solo YARD che dice
  che `drop_planes` chiude anche i visual; un `ContextError` di `drop_planes` con un visual in uso (copre solo i
  visual e lascia aperta la corsa).
- Glifo di arrivo dopo una scrittura fallita con l'egcpool pieno (ICH-591, lotto 29, PR #64, scelta dell'utente del
  2026-12-06). Strada B: `Plane#restore_glyph!` riscrive un EGC di più di 4 byte con una sola copia nel pool
  (`Plane#put_egc_colored`; [bug-notcurses.md](bug-notcurses.md), tabella «Piani»), e non costa niente quando la
  scrittura riesce. Scartata la prova su una copia del piano con `Plane#rehearse!`: +20% su un EGC da 6 MB e circa
  3 volte su 50 emoji ZWJ in un piano 60x200 (misure su `master` del 2026-12-06).
- Coniugati indiani su Kitty e limite in byte delle righe di `LogView` (ICH-590 e ICH-596, lotto 32, PR #67, scelte
  dell'utente del 2026-12-07):
  - ICH-590: limite documentato più un metodo esplicito, `Notcurses.break_conjuncts(text)`, che l'applicazione
    chiama solo su Kitty (su Ghostty peggiora il testo: lo YARD lo dice); nessuna scrittura del wrapper cambia il
    testo da sola ([bug-notcurses.md](bug-notcurses.md), tabella «Piani»). Scartati: ZWNJ automatico solo su Kitty,
    ZWNJ automatico ovunque, la sola documentazione, il rifiuto del testo su Kitty.
  - ICH-596: una sola keyword, `max_line_bytes:` di `LogView.new` (default 65 536, minimo 4, nessun alias), al posto
    di `max_partial_bytes:`, mai uscita in una release. Vale per ogni riga, finita o no: due limiti diversi non hanno
    una configurazione coerente, perché la riga non finita è già tagliata a ogni `append` (parere di
    `trinity:deep-reasoner`). Oltre il limite restano gli ultimi byte del testo dopo l'ultimo `"\r"`; scartato
    tenere l'inizio della riga.
- Blit e stream `:pixel` su un piano esistente (lotti 43 e 44, PR #79 e #80):
  - ICH-681 (scelte dell'utente del 2026-12-13 e del 2026-12-14): sul piano in rotazione il blit `:pixel` è
    rifiutato prima del C con il `PlaneError` di `Context#check_not_rotating!`
    (`Visual::Internal.keeping_glyphs_whole`); scartato documentare il limite come non supportato. `Visual#stream`
    è nel fix, anche se la issue nominava solo `Visual#blit`, con la sua guardia
    (`Visual::Internal.stream_not_rotating!`). Restano permessi i blitter di celle e il blit `:pixel` con
    `child: true` ([bug-notcurses.md](bug-notcurses.md), tabella «Piani»).
  - ICH-636 (scelte dell'utente del 2026-12-14): perimetro «dentro il piano». `y:` e `x:` simbolici allineano il
    bitmap dentro l'area che il piano aveva prima del blit, come i blitter di celle e `child: true`
    ([bug-notcurses.md](bug-notcurses.md), tabella «Visual»); per allineare nel genitore serve `child: true` sul
    genitore. Scartati: correggere solo `:top` e `:left`; l'allineamento nel genitore, come dice il commento del C
    (`visual.c:1044-1047`). Se un callback di resize di un figlio sposta il piano durante il blit o un frame dello
    stream, sugli assi simbolici vale l'area di prima (`Visual::Internal.moved_since`); scartato: il move del
    callback ridefinisce l'origine.
- Margini dei piani con notcurses 3.0.18 (lotto 49, PR #85, scelte dell'utente del 2026-12-15):
  - ICH-757: `Plane.build_options` passa `NCPLANE_OPTION_MARGINALIZED` al C, che calcola dimensioni e posizione e
    scrive `margin_b` e `margin_r` nel piano; scartato tenere il calcolo in Ruby. `@margins` resta per
    `Plane#resize_marginalized` e `Plane#duplicate` (`ncplane_dup` crea la copia senza il flag). Con la 3.0.17 il piano
    ha la misura sbagliata: lo scrive solo il `CHANGELOG`, come per ICH-756.
  - ICH-758: `Plane#resize_marginalized` e `resize: :marginalized` restano in Ruby (strada 1, dopo i pareri di
    `trinity:deep-reasoner` e di GPT). Scartati: la funzione C dentro le guardie, un cambio incompatibile (la
    posizione corrente fa da margine alto e sinistro: un piano spostato fuori dal genitore si riduce a una riga, il
    figlio non `fixed` di un genitore che scorre cresce a ogni ciclo); la funzione C come motore con la semantica di
    oggi (scambia il difetto della radice di ICH-759 con un altro, prima del primo render); il callback nativo
    (SIGSEGV durante la rotazione, scelta di ICH-637). Chi vuole la semantica del C la ottiene con un callback suo
    ([bug-notcurses.md](bug-notcurses.md), tabella «Piani»).
- Fine del media di un visual da file (ICH-748, lotto 50, PR #86, scelte dell'utente del 2026-12-15). Strada B:
  `Visual#blit`, `#create_plane`, `#resize` e `#stream` disegnano l'ultimo frame, che il wrapper rimette valido con
  `ncvisual_resize_noninterpolative` alle stesse misure (copia esatta, una volta: circa 6 ms per 1920x1080, 25 ms
  per 3840x2160), come prometteva già lo YARD di `decode`. Scartati: un `VisualError` prima del C (cambiava la
  promessa di `decode`, e l'ultimo frame tornava disegnabile solo con `decode_loop`); il solo YARD. Perimetro esteso
  a `create_plane`, `resize` e `stream`, stessa causa. I file che ffmpeg decodifica senza copia in RGBA (rawvideo
  rgba), dove il C libera anche i pixel a fine media, li corregge ICH-763 (voce sotto). Uno stream
  fermato dal blocco, da un'eccezione o da un errore di un callback non copia il frame: la copia azzera la durata
  del frame e anticipa lo stream successivo.
- Pixel del decoder (ICH-763, lotto 53, PR #89, scelta dell'utente del 2026-12-17). Strada: copia. Se il campo
  privato `owndata` è falso, `Visual#own_pixels!` copia i pixel con `ncvisual_resize_noninterpolative` alle stesse
  misure prima di ogni `decode` e `decode_loop` e dopo ogni frame di `stream` che continua (mai con uno stream
  fermato dal blocco). Ordine: copia, poi il segno di ICH-748, poi il C: con il segno prima, un gestore `trap` che
  disegna durante la copia toglie il segno e il C svuota il frame dopo (abort di libswscale). Costo solo per i
  formati che arrivano già in RGBA (anche PNG e APNG rgba, QOI, HAP, DXV): 3,3 ms per 1920x1080, 12,5 ms per
  3840x2160. Senza i campi privati (un'altra versione di notcurses) nessuna copia. Scartati: un riferimento al
  buffer di ffmpeg (`av_buffer_ref`: Fase 1 e layout privati di ffmpeg) e un `VisualError` dopo la fine (contro la
  scelta di ICH-748). Finestre `trap` nello YARD di `decode` (regola 23): un gestore che durante la copia decodifica
  lo stesso visual fino all'ultimo frame, o che lo ridimensiona o ruota (la copia usa le misure lette prima).
- Controllo `:pixel` di `Visual#create_plane` (ICH-764, lotto 54, PR #90, scelte dell'utente del 2026-12-18). Strada:
  Fase 2. `create_plane` non chiama più `ncvisualplane_create` (crea il piano e fa subito il blit) ma ne esegue i
  passi: `ncplane_create` o `ncpile_create`, `ncvisual_geom` sul piano nuovo e sulla regione ritagliata,
  `check_pixel_fit!` se il blitter è `:pixel`, `refresh_frame!`, `ncvisual_blit`. Senza un blit riuscito l'`ensure`
  distrugge il piano, con `ncplane_destroy` come prima chiamata; con la geometria fallita il blit non parte (il C
  rifarebbe lo stesso calcolo e ripeterebbe il log, review della PR #90). Un messaggio per causa: piano non creato,
  geometria fallita, blit NULL. Scartato: il controllo dentro `inline_reimpl.rb` (Fase 1, regola 1);
  `spec/coverage_spec.rb` esclude `ncvisualplane_create` con il motivo. Lo YARD promette l'errore di ICH-750 sulla
  larghezza solo con lo scaling (`:stretch`, `:scale`, `:scale_hires`, che il C tratta come `:scale`,
  `visual.c:352`, `373`): senza scaling (`:none`, `:none_hires`) `ncvisual_geom` rifiuta un bitmap che non entra
  nel piano, contando una riga in più con `pxoffy` e una colonna in più con `pxoffx` (`visual.c:327-339`).
- Geometria rifiutata nei disegni su un piano esistente (ICH-769, lotto 56, PR #92, scelte dell'utente del
  2026-12-18). `Visual::Internal.keeping_glyphs_whole` solleva `VisualError` con `Visual::Internal::GEOMETRY_FAILED`,
  il testo di `create_plane`, quando `ncvisual_geom` fallisce, e il disegno C non parte: `ncvisual_blit` (anche
  dentro `ncblit_bgrx` e `ncblit_rgb_loose`, `blit.c:1408-1467`) rifarebbe lo stesso calcolo e ripeterebbe la riga
  di log. Vale per `Visual#blit(plane:)` senza `child:` e per i quattro `Visual.blit_*`. Un messaggio per percorso:
  con `plane: nil` e `child: true` il wrapper non calcola la geometria a parte, e il messaggio NULL di `blit` tiene i
  consigli sulla geometria; con `plane:` senza `child:` il NULL arriva solo dopo una geometria riuscita e il
  messaggio non ha consigli; `geometry` tiene «ncvisual_geom fallita (-1)». Misura del parere di
  `trinity:deep-reasoner` (29 700 combinazioni per scala, sixel e Kitty): senza scaling `check_pixel_fit!` non
  scatta mai per larghezza, e `:scale_hires` dà la stessa geometria di `:scale`; su sixel con celle alte meno di 6
  pixel anche `:none` può dare l'errore «degenere», quindi lo YARD non scrive «solo» o «mai» per quel caso.
  Fuori dal lotto: `Visual#stream` senza `plane:` ha lo stesso difetto (ICH-775).
- I controlli dei valori dell'utente usano `Integer ===`, `Float ===`, `Symbol ===` e `NilClass ===` (`Module#===`,
  che un oggetto non può ingannare), non `is_a?`: un oggetto che ridefinisce `is_a?(Integer)` arrivava al C, e
  ruby-ffi ne chiama `to_int` nella conversione degli argomenti, dopo la lettura dei puntatori (lotto 57, ICH-773,
  scelta dell'utente del 2026-12-18; scartato restituire `Integer(value)`, perché i chiamanti che ignorano il ritorno
  passerebbero ancora il finto al C). I messaggi d'errore di questi controlli leggono la classe con `Util.class_name`
  (`Kernel#class` e `Module#to_s` con `bind_call`) e mostrano una `String` con `String#inspect` legato, senza chiamare
  metodi dell'argomento. `Util.float!` resta duck-typed (accetta `ActiveSupport::Duration` e un `Delegator` che si
  dichiara `Numeric`) e decide dall'esito delle chiamate a `is_a?(Numeric)`, `real?` e `to_f`, non da `respond_to?`:
  un `NoMethodError` diventa `TypeError` solo se ha l'argomento come destinatario e il nome del metodo chiesto
  (`Util.missing_on?`). Scartati nelle review della PR #93: `Numeric ===` (accettava una sottoclasse che nega
  `is_a?(Numeric)`), `Kernel ===` (rifiutava i `Delegator`) e `Kernel#respond_to?` legato (rifiutava un `to_f` servito
  da `method_missing`). Le altre vie in cui codice dell'utente gira fra `to_ptr` e il C le tratta il lotto 62 (ICH-789).
- Dal lotto 60 (ICH-780, scelte dell'utente del 2026-12-19) i controlli condivisi non chiamano metodi dell'argomento:
  `NilClass ===` al posto di `nil?` (un `nil?` che mente saltava la validazione, e `y || -1` passava l'oggetto al C),
  `String ===`, `Cell ===`, `Plane ===` e `klass ===` al posto di `is_a?`. `Util.string!` restituisce sempre una
  copia fatta con `String.new(value)`, che non chiama metodi dell'argomento (provato su Ruby 3.1.7 e 4.0.7 con
  sottoclassi e metodi singleton) e condivide il buffer: i `Delegator` erano già rifiutati (`is_a?(String)` è
  false). Il `value` di `Channels`, `Channel` e `Pixel` si legge con il reader del core legato (`Util.own_value`) e si
  valida con `uint64!`/`uint32!`: una sottoclasse può saltare `initialize`. Il codice dell'utente che gira per
  contratto (il `to_f` di `Util.float!`) va prima di `to_ptr`, con un `to_ptr` iniziale da solo per dare
  `ClosedError` prima degli errori degli argomenti (`Plot#add_sample`). Gli `UnboundMethod` non stanno in costanti:
  un Ractor non principale non le legge, e un errore di contratto diventava `Ractor::IsolationError` nei job di
  `EventLoop#background`; il prezzo è che un `prepend` globale dell'utente su `String#inspect` gira nei messaggi
  (scartato: serve una monkey patch del core). `Klass ===` prova la classe, non i metodi: le sottoclassi di `Cell` e
  i `Plane` con metodi singleton li tratta il lotto 62 (voce sotto).
- Dal lotto 62 (ICH-789, PR #98, scelte dell'utente del 2026-12-20) un oggetto del wrapper ricevuto come argomento, o
  salvato da un argomento (il piano di un widget, di `FadeContext`, di `FdPlane`), si legge senza i suoi metodi: il
  puntatore con `Util.ptr_of` (`klass ===` e poi `Resource#to_ptr` legato), il contesto con `Util.context_of`, e le
  misure e le operazioni con la FFI diretta su quel puntatore (`ncplane_dim_yx`, non `plane.dims`). Così un `to_ptr`,
  un `closed?` o un `dim_x` ridefiniti non girano (SIGSEGV provati con un `to_ptr` che chiude o dà NULL).
  `Context#tracked_planes` legge `closed?` legato; le `Cell` passano da `Cell.own!` (sottoclassi convertite in
  valori); le liste e gli hash dell'utente da `Util.array!` e `Util.hash!`; i messaggi mostrano i byte originali con
  `Util.shown`, senza `inspect` dell'argomento. Ogni metodo tiene la classe del suo primo errore di prima.
  Limite nello YARD di `Resource` («Metodi ridefiniti»): gli altri metodi ridefiniti sugli argomenti (per esempio
  `transfer_to`: due `ProgBar.new` con `def plane.transfer_to(_) = nil` danno ancora SIGSEGV) e ogni metodo
  ridefinito su self, sul contesto e sul proprietario. Scartati: le letture legate senza FFI diretta (il `to_ptr` di
  self girava dentro `dims` e `dim_x`) e la difesa anche su self (circa 440 siti, costo su ogni scrittura). Costo
  misurato: `putc` passa da 48 a 60 ms su 12 000 chiamate, 108 ms con una sottoclasse di `Cell`. Non diventano issue
  (scelta dell'utente del 2026-12-20): le note dei reviewer sui piani dei widget restituiti all'utente
  (`Tabbed#content_plane`, `Tablet#plane`), su `Plane#==` (chiama `other.closed?`), su `Input#==` (non valida il
  ritorno di `to_ffi`) e su `EventLoop#key_id` (`key.ord`).
- Librerie fissate al caricamento (ICH-737, lotto 61, scelte dell'utente del 2026-12-19). Con lo stop rinviato
  all'uscita (Fiber sospeso in un callback chiamato dal C, ICH-541) il thread di input di notcurses resta in `ppoll`
  (`in.c:2562`); la pulizia finale di Ruby libera gli handle di ffi, che chiama `dlclose` (ffi 1.17.4
  `DynamicLibrary.c` `library_free`, non su Apple), e poi chiude gli IO: l'hangup di un pty posseduto dal processo
  svegliava il thread in codice smappato (`input_thread+682`, SIGSEGV). Al `require` `context.rb` riapre le
  librerie di `Notcurses::FFI` con `RTLD_NOW | RTLD_NOLOAD | RTLD_NODELETE`: ffi tiene comunque gli handle per tutta
  la vita del processo, quindi cambia solo la pulizia finale. Non su Apple (lì un `dlopen` senza `RTLD_LOCAL`
  rende globali i simboli, e `RTLD_NOLOAD` salta `RTLD_NODELETE`) né con un backend ffi senza le due costanti
  (JRuby: `NameError` al `require`), finding della prima review della PR #97. Il terminale resta non ripristinato.
  Scartati: lo stop nell'hook `at_exit` (riapre ICH-541), un ripristino del terminale da Ruby (parziale) e il pin
  nell'hook `at_exit` (un hook registrato prima del `require`, per esempio `minitest/autorun`, gira dopo quello del
  wrapper: exit 139 misurato). Lo stesso pin copre un contesto lasciato aperto in un hook `at_exit` tardivo.

## Review

Le istruzioni per i reviewer sono le regole 23 e 24 di [regole.md](regole.md). Qui restano i casi e i motivi.

- La lista dei casi della regola 23 viene dalle review dei lotti 1 e 2, che hanno provato questi casi.
- `mise -C "<rev-path>"` (regola 24) serve perché rspec carica il `lib/` del cwd ([comandi.md](comandi.md)) e
  `3_independent-review` vieta il `cd` nel worktree di review. `.review-tmp/` è l'unico posto in cui il comando ammette
  file; dal 2026-11-22 la cartella è in `.gitignore`. `rm` resta fuori per Blast Radius ([ambiente.md](ambiente.md)).
- Il controllo con `pgrep` (regola 24) viene dal lotto 8c: gli script di prova del reviewer su terminali muti hanno
  lasciato processi orfani fermi nell'init, fermati con SIGTERM e usciti in meno di 3 s.
- In uno studio di design ogni fatto del documento ha una prova in uno script committato, e la prova usa la stessa
  configurazione del design. Nello studio ICH-601 la review (PR #45) ha trovato 8 fatti falsi o incompleti: l'`exit`
  era misurato con un Ractor semplice invece che con il corpo del prototipo (1 s contro 2 ms), `ncvisual_from_file`
  senza contesto invece che con il contesto aperto di un'applicazione, la cancellazione con una fase fissa (50 ms
  invece di fino a 100 ms). Un fatto detto all'utente durante una scelta va provato prima: nella scelta sugli errori
  dello stesso studio il backtrace delle eccezioni copiate era dato per presente, ed era vuoto.
- Nello studio ICH-602 (PR #47) la review ha trovato 7 finding dello stesso tipo, tutti nel documento o nella sua
  prova:
  - i costi dati all'utente per una scelta venivano dal modo `blocking` e non dal modo `gate` del design (−9/−36%
    contro −17/−54% di render al secondo): l'utente ha dovuto confermare la scelta di nuovo;
  - «le escape brevi non aspettano» era provato solo con spazio libero nel buffer del pty;
  - dopo una decisione dell'utente sul perimetro due sezioni si contraddicevano;
  - un p95 su 1–3 campioni era presentato come p95, e gli intervalli come limiti.
- Nel lotto 11 (PR #59) i percorsi d'errore della chiusura e del focus hanno chiesto 5 giri di review mirata: ogni fix
  apriva un caso vicino. Prima di correggere un percorso d'errore di `close` o del focus, prova insieme: un'eccezione,
  `Interrupt` e `SystemExit`, un `throw`, un `Thread#kill`, un predicato dell'utente (`focusable?`, `draw`) che
  solleva sempre e uno che solleva una volta sola, e un secondo errore nella stessa chiusura.

  Dopo ogni decisione dell'utente rileggi tutte le sezioni che nominano le stesse funzioni. Prova ogni fatto anche nel
  caso sfavorevole: un buffer pieno o un terminale fermo. Sotto 20 campioni scrivi il massimo, non il p95.
- Nel lotto 20 (ICH-608) le due review hanno trovato nei Ractor difetti che le prove con un job alla volta non vedono:
  `move: true` passava da solo, e Ruby 3.4.12 andava in segfault con 2 job concorrenti che restituiscono String;
  dopo il fix, un blocco di Ruby 3.3/3.4 appariva solo a 8 job × 20 ondate (a 3 ondate 0 su 120). Una prova di
  Ractor usa più job concorrenti, risultati con molti oggetti e la scala del caso d'uso, e riporta la frequenza con
  il campione: 0 su 5 non esclude un blocco che capita una volta su quattro.
- Nel lotto 36 (ICH-619) i due giri di review hanno trovato 8 finding su 11 nell'avvio del job (`Job.start` e
  `Job.channel`): un Ctrl+C durante la copia degli argomenti, un'eccezione di un gestore `trap` alla fine di
  `Ractor.new`, un `Thread.new` che fallisce o è interrotto a thread nato, un lock tenuto durante la copia. Una review di codice che avvia Ractor o thread prova
  un'eccezione in ogni punto dell'avvio, con un `prepend` sul metodo che crea (`super` e poi `raise`, oppure `raise`
  al posto di `super`), e un segnale vero da un altro processo durante una copia lunga.
- Il verify di una PR che non deve cambiare il comportamento (lotto 9c, prestazioni) lancia lo stesso script con la
  lib di `master` e con quella della PR, e confronta gli output con `diff`: deve cambiare solo il pid. `screen` usa la
  lib del proprio checkout: per il confronto lancia `ncvt` direttamente con `ruby -I<lib> -r<skill>/snap.rb`,
  con le variabili d'ambiente di `screen`.
- Dal 2026-12-13 `3_independent-review` vuole sempre `model=` e `verify=`, con nomi brevi o alias LiteLLM (per
  esempio `model=gemini-neon verify=sonnet-high`): per un modello LiteLLM non serve più lanciare a mano
  `litellm-bridge:reviewer` con la riga `[litellm-model: <alias>]`, come nello studio ICH-600 (Gemini 4 Neon).
  `trinity:linear` dentro un reviewer LiteLLM non fallisce più con 404 `model_not_found`: dal commit `d41e35e` di
  Trinity il fork della skill gira su Sonnet. Fino al 2026-12-04 la mod si chiamava `gpt-bridge` e la riga
  `[gpt-model: ...]`.
- Un reviewer GPT può finire senza report. Cause viste nel 2026-11: il tunnel SSH verso LiteLLM (porta 4000, host
  `litellm-vps`) cadeva dopo pochi minuti, con `ssh` uscito con 144 e nessun errore; il modello rispondeva
  `usage_limit_reached`; il subagente non chiamava l'hand-back. Il tunnel esiste solo sulle macchine con la variabile
  `LITELLM_SSH_TUNNEL` (hook `hooks/litellm/litellm-ensure-up.sh` di Trinity). Sulla macchina dove gira il proxy la
  causa non vale (controllato il 2026-12-15: unit utente `litellm.service` attiva, `127.0.0.1:4000` in ascolto,
  variabile non impostata, nessuna unit `litellm-tunnel.service`): lì il proxy si controlla con
  `systemctl --user status litellm.service` e `curl http://127.0.0.1:4000/health/liveliness`. Per prima cosa cerca
  `usage_limit_reached` in fondo al file di output dell'agente: se c'è, non mandargli messaggi e riporta all'utente
  l'ora di `resets_at` (comandi `3_independent-review` e `4_review-fix-loop` di Trinity). Solo se quell'errore non
  c'è, prima di rilanciare manda all'agente `SendMessage` con la richiesta del report: dopo una caduta del tunnel ha
  recuperato il report. Se l'agente risponde con il solo testo, il secondo messaggio chiede la chiamata al tool
  `SubagentHandback` e dice che il testo della risposta non arriva a nessuno. Se l'agente si ferma ancora, ripiega
  su `trinity:reviewer`, oppure lancia un agente nuovo con l'istruzione esplicita di consegnare il report.
- Il subagente di verify di un reviewer può lasciare un file non tracciato nel checkout principale (lotto 24: `e`,
  una riga di grep): dopo una review controlla anche `git status` del checkout principale, non solo il worktree di
  review.
- Nel lotto 25 (PR #54) tre giri di review hanno dato 4, 7 e 1 finding. Il fix di un finding del primo giro
  (`IO#wait_writable` prima del flush) ha introdotto l'unico HIGH del secondo: valeva per ogni descrittore e fermava
  per sempre una `putstr` su una pipe. Prova ogni fix di una review anche sugli altri tipi di output (pipe, file,
  `FILE*` del chiamante), non solo sul caso del finding. Il finding del terzo giro era una frase del `CHANGELOG` che
  metteva tre chiamate C sotto la stessa garanzia, vera solo per due: in un elenco controlla ogni voce sul codice.
- Nel lotto 26 (PR #55) due giri di review hanno dato 3 e 2 finding, con un HIGH per giro nello stesso punto:
  `Plane#qrcode` chiama `data.b` sui dati dell'utente, e una sottoclasse di `String` che lo ridefinisce rientra nel
  wrapper dallo stesso thread (`Guard.run` lo permette). Nel primo giro `b` spostava il cursore dopo il controllo; il
  fix (controllo dopo `data.b`) ha lasciato il puntatore preso prima, e nel secondo giro `b` chiudeva il piano. In un
  metodo che chiama metodi Ruby di un oggetto dell'utente l'ordine è: tutte le chiamate sui dati, poi `to_ptr`, poi i
  controlli di stato, poi il C con sole variabili locali. Un `to_ptr` da solo in testa al metodo tiene `ClosedError`
  prima degli errori degli argomenti.
- Nel lotto 27 (PR #56) due giri di review hanno dato 4 e 2 finding. L'HIGH del primo giro era un callback di resize
  di un figlio che riallarga il piano durante il blit `:pixel`. Il suo fix, un controllo dei bordi prima di ogni
  resize Ruby, ha introdotto un LOW del secondo giro: errori falsi nel log del C su un piano con un bitmap. Un
  controllo nuovo che legge celle si prova anche su un piano con un bitmap e con `loglevel: :error`. L'altro LOW era
  un assoluto nello YARD («i frame bassi non tornano») smentito da una riga di partenza non provata, la 0: una
  frase con «mai» o «non» si prova anche ai bordi dell'intervallo.
- Nel lotto 28 (PR #57) la review ha dato 7 finding in un giro, 3 HIGH, tutti nati dai due resize in più di
  `straighten_rows!`. Le spec del lotto non li vedevano per tre motivi. Ogni scrittura di prova dopo il resize
  cominciava con `"\n"` o aveva le coordinate, e nascondeva il cursore di fine riga spostato dal secondo resize: dopo
  un resize di servizio prova anche una scrittura senza coordinate. La spec dei callback che cambiano il piano
  controllava solo che il processo arrivasse in fondo, non l'ordine delle righe, il numero dei giri e lo spazio nel
  pool. Una spec in un processo figlio aveva un'asserzione condizionata (`if out.include?('fade')`) e il fade veniva
  dopo un'operazione che aveva già corretto lo stato: passava anche con il fix spento. Per una spec di questo tipo
  spegni il fix a mano e controlla che fallisca.
- Nel lotto 10 (PR #58) due giri di review hanno dato 4 finding (1 HIGH) e 1 finding MEDIUM. Tutti e cinque
  nascevano da un cambio fatto dopo il primo disegno, che le spec del lotto non costruivano: resize del genitore con
  una sezione del menu aperta, `delete` della voce con il fuoco, `add` sopra il fuoco, altezze delle voci che
  dipendono dalle righe del piano. Per un widget che tiene stato fra un disegno e l'altro prova ogni regola anche
  dopo resize, `add` e `delete`. Il secondo reviewer ha trovato il suo finding con un test casuale: 600 alberi,
  sequenze di `next`, `prev`, `goto`, `add`, `delete` e `redraw`, con gli invarianti delle regole (fuoco intero nel
  piano, nessuna riga vuota in alto, voci impilate quando entrano tutte): 12 fallimenti. Un test così, scritto
  prima della review, costa pochi minuti. Altre due lezioni dei finding: una geometria ricalcolata in Ruby non prova
  che il C abbia disegnato (dopo un resize fallito `ncmenu_unroll` lascia la sezione aperta senza riquadro); un
  metodo che restituisce `true` per «fatto» controlla lo stato dopo la chiamata C, non la sola chiamata
  (`Menu#offer_input` e `selected`).
- Il verify di un blit `:pixel` si fa sul terminale finto a pixel delle spec, perché `ncvt` non ha la grafica a
  pixel. Per vedere lo schermo, lo script salva i byte arrivati al master del pty e `ncvt` li riproduce:
  `ncvt -c 80 -r 24 -- sh -c "stty -echo; cat file"`. Senza `stty -echo` le risposte di Ghostty alle query
  dell'init finiscono sullo schermo. Una metà sinistra orfana si vede così come un glifo largo in più; con
  `Plane#at` una metà orfana dà l'EGC una volta sola, un glifo intero due volte (lotto 27).
- Nel lotto 12 (PR #60) due giri di review hanno dato 5 e 5 finding, quasi tutti su un callback di resize che
  cambia o ferma il piano durante una scrittura: aspetta, restringe il piano a 1 colonna, lo allarga. Prima della
  review di un fix che tocca `putstr` o `puttext`, prova un piano con l'autogrow e un figlio con un callback di
  resize, con e senza scrolling. Un fix che anticipa un controllo va provato anche con un callback che cambia la
  geometria su cui il controllo si basa (finding N2).
- Una spec «il `kill` arriva dopo la prima scrittura C» aggancia `FFI.ncplane_putegc_yx` sul puntatore del piano
  della spec, non `FFI.ncplane_putstr_yx`, che è un ciclo Ruby di una `ncplane_putegc_yx` per EGC
  (`inline_reimpl.rb`). Una spec che prova che `close` aspetta legge `Thread#pending_interrupt?` del thread di
  lettura prima di sbloccarlo, e gira in un processo figlio con `NcHelpers.run_child` (regola 11): una `close`
  bloccata nel processo di RSpec lascia un lettore vivo agli esempi dopo (lotto 12).
- Un `trinity:deep-reasoner` lanciato mentre la sessione è dentro un worktree può trovare Bash rifiutato per ogni
  comando: nel lotto 12 ha dato un parere dalla sola lettura. Le misure che il parere chiede vanno fatte dalla
  sessione prima di scriverle nello YARD.
- Un ciclo di attesa `while pgrep -f '<testo>'` in un comando in background trova se stesso, perché il testo è nella
  sua riga di comando, e non finisce mai: nel lotto 12 ha tenuto fermo il gate per un'ora e mezza. Aspetta un pid
  con `kill -0 <pid>`, oppure lascia che `bin/gate` rifiuti di partire e rilancialo.
- In `4_review-fix-loop` la sessione resta nel checkout principale finché i reviewer non hanno finito: un
  `EnterWorktree` nel worktree di implementazione isola anche i subagenti in corso, e la shell del reviewer rifiuta
  ogni comando (round 2 della PR #65: la review ha verificato una parte dei punti solo leggendo il codice).
- Un «caso peggiore» della regola 27 si cerca dalla struttura del codice, non fra gli input già misurati (lotto 35,
  tre giri di review sulla PR #71). Il primo numero di `Menu#check_zero_width!` veniva dall'input con più segni
  combinanti; il caso peggiore è quello con più pezzi, cioè pezzi da 1 byte dopo un solo codepoint non largo, ed è 3
  volte più lento. Il secondo numero non diceva lo stato del piano: con l'egcpool quasi pieno il costo è di un altro
  ordine. Prima di scrivere un costo chiedi: quale ciclo gira più volte, e quale stato (egcpool, scroll, bitmap)
  cambia il costo di un giro. Nomina l'input con le parole che lo riproducono alla lettera. Nel lotto 38 il caso
  peggiore di `Menu.new` era il doppio di quello scritto: un carattere largo zero all'inizio del nome attiva anche la
  divisione di `check_zero_width!`, oltre a quella di `Menu#piece_column`. Se più passate leggono lo stesso input,
  il caso peggiore è quello che le attiva tutte.
- Un commento che spiega un dato Unicode (quanti grapheme, quale larghezza) si controlla con uno script sulle tre
  versioni di Ruby prima del commit, come il codice: nel lotto 35 il commento di una spec e il messaggio del suo
  commit dicevano «un grapheme solo» di una sequenza che per Ruby sono due.
- Il gate completo esegue le due suite in parallelo: con la macchina carica (una sessione grafica, un'altra suite)
  una spec che aspetta un evento con una scadenza breve può perdere la gara. Fino al 2026-12-13 succedeva a
  `getvec` in `spec/integration/pty_spec.rb` («getvec legge più eventi»): i tasti partivano 0,3 s dopo la chiamata, e
  `getvec` si svegliava dopo il primo. Ora i tasti sono già in coda quando `getvec` parte (15 esecuzioni su 15 verdi
  mentre `bin/pspec` faceva girare la suite in 4 processi). Una spec nuova di questo tipo mette l'evento in coda
  prima della lettura che deve leggerne più di uno.
- Un `litellm-bridge:deep-reasoner` può consegnare un parere dopo un minuto, con le sole man page lette e nessuna
  sonda (lotto 35, parere sulla regola della scorciatoia). Il report lo dichiara: leggi l'elenco «controllato
  direttamente» prima di usare la raccomandazione, e controlla sul C i punti che il parere lascia aperti.
- Ogni metodo che lo YARD o il `CHANGELOG` di un fix nominano ha la sua spec, anche se passa dallo stesso helper
  degli altri (lotto 43, ICH-681): la voce elencava `Visual.blit_rgb_packed` fra i metodi che sollevano
  `PlaneError`, con le spec solo su `blit` e `blit_rgba`; da un callback quel metodo sollevava `VisualError`, perché
  chiudeva il visual temporaneo con `Visual#close` (ICH-736, corretta nel lotto 45). L'ha trovato la review.
- Un crash trovato da un reviewer si ripete nella sessione principale prima di aprire la issue, con il suo script
  per intero (lotto 43): il SIGSEGV del Fiber abbandonato in rotazione (ICH-737) non si ripeteva con
  `output: '/dev/null'`, perché serve un pty come terminale. Dopo la rimozione del worktree di review lo script si
  chiede al reviewer con `SendMessage`: il suo contesto lo conserva.
- Un fix che corregge dopo la chiamata C la posizione o la geometria scelta dal C deve contare quello che i callback
  di resize dei figli fanno dentro quella chiamata (move, resize), e in ogni percorso che chiama lo stesso C (lotto
  44, ICH-636): due giri di review hanno trovato lo stesso move del callback, prima nel blit e poi in ogni frame
  dello stream. Il riferimento è la posizione letta prima della chiamata C (`Visual::Internal.moved_since`), non
  quella dopo. Lo stesso lotto: la promessa «come `child: true`» dello YARD era falsa al bordo sixel, dove il C
  arrotonda il bitmap del figlio a bande di 6 pixel; un confronto con un altro percorso C si prova ai bordi della
  sua geometria, non solo nel caso medio.
- Nel lotto 51 (PR #87, ICH-750 e ICH-751) tre giri di review hanno dato 3, 3 e 2 finding MEDIUM dello stesso tipo:
  una frase del messaggio d'errore, dello YARD o del `CHANGELOG` dava come generale una misura o una riuscita provata
  in un solo caso («con `pxoffx: 0` entra», «fino a 2 righe», «al tetto sixel il blit riesce»). Ogni giro trovava un
  controesempio più stretto: `:scale` 1x84, coordinate negative, genitore più basso di `-y`, `:stretch` con
  `pxoffy: 13`. Per un comportamento del C che dipende da molte opzioni (scaling, celle, protocollo, posizione) il
  testo non promette la riuscita e non dà misure generali: dice da cosa dipende, dà un esempio con tutte le
  condizioni e rimanda alla misura effettiva (`Visual#geometry`). Così si chiude la classe al primo giro.
- Un controllo di tipo duck-typed corretto un finding alla volta apre a ogni giro un caso nuovo: nella PR #93 (lotto
  57) tre dei quattro giri di review hanno trovato in `Util.float!` un proxy ostile nuovo (`BasicObject`, `Delegator`,
  `method_missing`, `respond_to_missing?` che mente), e ogni fix ne rompeva un altro. Prima di correggere un controllo
  di tipo, scrivi la tabella degli input (valori del core, sottoclasse, duck, `Delegator`, `BasicObject`,
  `method_missing`, introspezione che mente, errore nato dentro il metodo) con l'esito voluto per ciascuno, e provala
  tutta nelle spec dello stesso commit.
