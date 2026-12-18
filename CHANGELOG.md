<!--
Generated from notcurses 3.0.18
Source: notcurses/include/notcurses/notcurses.h
-->
# Changelog

Tutti i cambi rilevanti di notcursesruby. Formato basato su
[Keep a Changelog](https://keepachangelog.com/it/1.1.0/); le versioni seguono
[Semantic Versioning](https://semver.org/lang/it/).

## [Unreleased]

## [0.2.1] - 2026-12-19

### Fixed

- Un blit o uno stream `:pixel` sul piano in rotazione non corrompe più la memoria (ICH-681). `Visual#blit`,
  `Visual.blit_rgba`, `blit_bgrx`, `blit_rgb_loose`, `blit_rgb_packed` e `Visual#stream` con un blitter che il C
  risolve in `:pixel` riducono il piano allo sprixel dentro il C, fuori dalle guardie di ICH-637: chiamati da un
  callback di resize durante `Plane#rotate_cw` o `#rotate_ccw` dello stesso piano davano SIGSEGV, o «double free
  or corruption» con lo stream. Ora sollevano `PlaneError` prima della chiamata C; dopo la rotazione lo stesso blit
  riesce. `Visual#stream` controlla anche dopo ogni frame che continua: una rotazione cominciata a stream avviato
  e ancora in corso (un Fiber sospeso nel callback di resize) ferma lo stream con `PlaneError`; se il blocco ha
  restituito `:stop`, lo stream restituisce `false` come sempre. I blitter di celle e il blit `:pixel` con
  `child: true` restano permessi.
- Un blit `:pixel` su un piano esistente con `y: :top` o `x: :left` non sposta più il piano di una cella, e con
  `y:` simbolico il piano non perde più le prime righe (ICH-636). Il C usava il valore dell'enum come spostamento
  e il resize che riduce il piano al bitmap scartava le righe sopra: con `y: :top` la riga 0 spariva, con
  `y: :center` o `:bottom` su un piano lontano dall'origine del genitore sparivano tutte, e il piano finiva anche
  fuori dal genitore. Vale per `Visual#blit`, `Visual.blit_rgba`, `blit_bgrx`, `blit_rgb_loose`,
  `blit_rgb_packed` e `Visual#stream`.
- `Visual.blit_rgb_packed` chiamato da un callback di notcurses (per esempio un callback di resize) disegna e
  restituisce il piano (ICH-736). Prima chiudeva il suo visual temporaneo con `Visual#close`, vietato nei callback:
  sollevava sempre `VisualError`, anche dopo aver disegnato, il temporaneo restava allocato fino alla chiusura del
  contesto, e un errore del blit, come il `PlaneError` del piano in rotazione, restava in `cause`. Ora il
  temporaneo nasce e muore nel C come quello di `blit_rgba`, e l'errore del blit arriva com'è. Un `Thread#raise`
  arrivato al ritorno della creazione non lascia più allocato il temporaneo di `blit_rgb_packed` (gli altri
  `blit_*` lo creavano già al riparo, ICH-569); uno arrivato subito prima della distruzione non lo lascia più
  allocato in nessuno dei quattro. Con il contesto già chiuso `blit_rgb_packed` dà gli errori degli altri
  `blit_*`: `data`, `rows`, `cols`, `rowstride` e `alpha` non validi sollevano `ArgumentError` o `TypeError` prima
  del `ClosedError` del piano, mentre i valori delle opzioni del blit (per esempio `blitter:`) si controllano dopo.
  Se il C non crea il temporaneo il messaggio è «ncvisual_blit: ncvisual_from_rgb_packed ha restituito NULL».
- `Context#drop_planes` non chiude più i `Visual` aperti (ICH-726). Lo YARD di `drop_planes` parlava solo dei widget,
  ma il metodo chiudeva tutti i figli del contesto: dopo il drop ogni metodo del visual sollevava `ClosedError`. Un
  visual non usa piani: dopo `drop_planes` resta aperto e usabile, e lo chiude `Context#close`. Per liberarlo prima
  serve `Visual#close`. I widget e `Notcurses::UI::App` vengono ancora chiusi, perché i loro piani spariscono.
- Con notcurses 3.0.18 un carattere UTF-8 di più byte spezzato fra due letture dell'input non blocca più il thread di
  input (ICH-463): `Context#get`, `Direct#get` ed `EventLoop#run` ricevono tutti i caratteri, e `Context#close` e
  `Direct#close` ritornano. Con la 3.0.17, quando notcurses leggeva stdin senza un terminale separato, `get` si
  fermava prima del carattere spezzato e `close` non ritornava. La correzione è in notcurses
  ([PR #2954](https://github.com/dankamongmen/notcurses/pull/2954)); il limite esce dallo YARD e dal README.
- Dopo la fine del media di un visual da file, `Visual#blit`, `#create_plane`, `#resize` e `#stream` non fanno più
  abortire il processo, e disegnano l'ultimo frame (ICH-748). A fine media, dopo un `Visual#decode` che restituisce
  `false` o uno `Visual#stream` arrivato alla fine, il C svuota il frame di ffmpeg, e queste chiamate passavano il
  frame vuoto a libswscale: «Assertion desc failed at libswscale/swscale_internal.h:777». Ora il wrapper rimette
  valido il frame con una copia dei pixel subito prima della prima di queste chiamate: circa 6 ms per un frame
  1920x1080 e 25 ms per un 3840x2160 (Ruby 4.0.7). Uno `stream` dopo la fine disegna l'ultimo frame una volta,
  chiama il blocco una volta e restituisce `true`, o `false` se il blocco restituisce `:stop`. Durante `Visual#rotate` dello stesso visual, da un gestore
  `trap`, quelle chiamate dopo la fine sollevano `VisualError`. Dopo il riavvolgimento di `Visual#decode_loop` il
  primo disegno rifà la copia, e uno `stream` subito dopo mostra il primo frame senza attesa.
- Un blit `:pixel` su un piano esistente (`plane:` senza `child:`) che il C non può disegnare solleva un
  `VisualError` chiaro prima della chiamata C, e il piano resta com'era, compreso il bitmap già disegnato
  (ICH-750). Con `scale: :stretch`, `:scale` o `:scale_hires` e `pxoffx > 0` il C somma `pxoffx` alla larghezza
  del piano: il bitmap occupava una colonna in più, il blit falliva con «ncvisual_blit ha restituito NULL» e il bitmap già
  presente nel piano spariva. Ora il messaggio dice quante colonne occupa il bitmap e che con `pxoffx: 0` non
  supera la larghezza del piano. Con sixel il bitmap non la supera nemmeno su un piano largo quanto la larghezza
  massima del terminale, dove il C si ferma. Né l'uno né l'altro caso garantisce il blit: lo stesso controllo
  rifiuta anche un bitmap che lo scaling riduce a 0 pixel (per esempio un'immagine di 1x1000 pixel con
  `scale: :scale`) o con `pxoffy`/`pxoffx` più grandi del bitmap, anche con `scale: :stretch`: il blit falliva e
  il `close` del piano faceva abortire il processo. `Visual#geometry` con le stesse opzioni solleva lo stesso
  errore senza disegnare. Vale per `Visual#blit`, `Visual.blit_rgba`, `blit_bgrx`,
  `blit_rgb_loose`, `blit_rgb_packed` e per il primo frame di `Visual#stream(plane:)`, che ora solleva prima del C
  anche quando la geometria del primo frame fallisce: il C cancellava il piano prima di fallire.
- `Visual#create_plane(parent:)` con un genitore chiuso durante la creazione, per esempio dal `respond_to?`
  dell'oggetto `resize:` o durante il ritaglio della regione (`begy:`, `begx:`, `leny:`, `lenx:`), solleva
  `ClosedError` e non crea il piano (ICH-762), salvo un errore sulle opzioni sollevato prima. Prima
  `ncvisualplane_create` riceveva il genitore già distrutto, e il piano nuovo nasceva legato a memoria
  liberata.
- Con un file che ffmpeg decodifica senza copia in RGBA, per esempio un video rawvideo con pixel rgba, `Visual#at`
  e `Visual#blit` dopo la fine del media leggono l'ultimo frame (ICH-763). Prima i pixel del visual erano il
  buffer del pacchetto di ffmpeg, che `av_packet_unref` libera a fine media o dopo un errore di decodifica: le due
  chiamate leggevano memoria liberata, con SIGSEGV o pixel sbagliati, anche dopo uno `Visual#stream` arrivato alla
  fine o un `Visual#decode_loop` fallito. Ora, se i pixel non appartengono al visual, il wrapper ne fa una copia
  prima di ogni `decode` e `decode_loop` e dopo ogni frame di `stream` che continua, tenendo il GVL. La copia
  riguarda solo i formati che ffmpeg dà già in RGBA (rawvideo rgba, PNG e APNG rgba, QOI, TIFF e PAM rgba, HAP,
  DXV): 3,3 ms per un frame 1920x1080 e 12,5 ms per un 3840x2160 (Ruby 4.0.7). Il caso peggiore misurato è un
  rawvideo rgba 3840x2160, dove `decode` passa da circa 3 a 15 ms per frame (stessa macchina, prima e dopo il fix);
  un video FFV1 yuv 1920x1080 resta a 5,6 ms, come gli altri formati che non arrivano in RGBA.
  Con una versione di notcurses diversa dalla 3.0.18 il wrapper non copia, e il limite resta.
- `Visual#create_plane` con `blitter: :pixel` solleva lo stesso `VisualError` di `Visual#blit` su un piano
  esistente quando il bitmap è degenere o, con `scale: :stretch`, `:scale` o `:scale_hires`, occupa con `pxoffx`
  più colonne del piano, prima della chiamata C che disegna, e il piano nuovo viene distrutto (ICH-764). Senza
  scaling (`scale: :none` o `:none_hires`) un bitmap che non entra nel piano, contando una riga in più con
  `pxoffy` e una colonna in più con `pxoffx`, lo rifiuta già `ncvisual_geom`, con il messaggio della geometria
  fallita (sotto). Prima `create_plane` creava il piano e faceva subito il blit (`ncvisualplane_create`),
  fuori dal controllo di ICH-750: con `scale: :stretch` e `pxoffx: 1` dava il messaggio generico
  «ncvisualplane_create ha restituito NULL», e con un bitmap degenere (per esempio un'immagine di 1x1000 pixel
  con `scale: :scale` su un piano di 4x10 celle) il processo abortiva dentro la chiamata, con sixel e con Kitty.
  Vale con e senza `parent:` e con una regione (`begy:`, `begx:`, `leny:`, `lenx:`), controllata dopo il
  ritaglio. Gli altri fallimenti hanno un messaggio per causa: «il piano non è stato creato (ncplane_create ha
  restituito NULL)», o `ncpile_create` senza `parent:`, «ncvisual_geom ha restituito un errore: il visual non si
  può disegnare nel piano con queste opzioni» (senza chiamare `ncvisual_blit`, che rifarebbe lo stesso calcolo e
  ripeterebbe il log di notcurses) e «ncvisual_blit ha restituito NULL».
- `Visual#blit(plane:)`, `Visual#geometry(plane:)`, `Visual#stream(plane:)` e `Visual.blit_rgba`, `blit_bgrx`,
  `blit_rgb_loose` e `blit_rgb_packed` rileggono il piano prima della geometria e prima del disegno (ICH-765). Con
  un piano chiuso mentre il metodo è in corso, dopo il controllo del piano (durante il controllo delle altre
  opzioni, durante il ritaglio della regione `begy:`, `begx:`, `leny:`, `lenx:`, o al ritorno della geometria),
  sollevano `ClosedError`, salvo un errore sulle opzioni sollevato prima: la geometria (`ncvisual_geom`) e il
  disegno (`ncvisual_blit`, `ncblit_bgrx`, `ncblit_rgb_loose`, `ncvisual_stream`) non partono con quel piano, e
  dopo la geometria nemmeno `ncplane_dim_x`, `ncplane_valign` e `ncplane_halign`. Prima queste chiamate ricevevano
  il piano già distrutto. Il caso capita solo con una chiusura immediata: un Fiber creato fuori da un gestore
  `trap` e ripreso dentro il gestore (YARD di `Plane#close`), o un argomento dell'utente che chiude il piano nei
  controlli. Restano possibili, solo con quel Fiber, una chiusura fra l'ultima rilettura e la chiamata C, e una
  chiusura durante il controllo dei glifi larghi di un blit che copre celle del piano: lì il wrapper legge le celle
  con il puntatore letto prima (per esempio con `:braille`).
- `Visual#blit(plane:)` senza `child:` e `Visual.blit_rgba`, `blit_bgrx`, `blit_rgb_loose` e `blit_rgb_packed`,
  quando `ncvisual_geom` rifiuta le opzioni (per esempio `pxoffy`/`pxoffx` con un blitter di celle, o con
  `blitter: :pixel` e senza scaling un bitmap che non entra nel piano), sollevano `VisualError` «ncvisual_geom ha
  restituito un errore: il visual non si può disegnare nel piano con queste opzioni», come `Visual#create_plane`,
  senza chiamare il disegno C (`ncvisual_blit`, `ncblit_bgrx`, `ncblit_rgb_loose`) (ICH-769). Prima il disegno
  rifaceva lo stesso calcolo, falliva di nuovo e ripeteva la riga di log di notcurses (due righe invece di una
  con `loglevel: :error`), e il messaggio era «ncvisual_blit ha restituito NULL (...)», «ncvisual_blit fallita
  (-1)», «ncblit_bgrx fallita (-1)» o «ncblit_rgb_loose fallita (-1)». Il piano resta com'era. Il messaggio
  «ncvisual_blit ha restituito NULL (...)» di `Visual#blit`, che resta per `plane: nil` e `child: true`, non
  suggerisce più «:pixel sullo stdplane?» (quel caso dà ora l'errore della geometria) e suggerisce il bitmap
  `:pixel` senza scaling più grande del genitore con `child: true`; con `plane:` senza `child:`, quando il disegno
  C fallisce dopo una geometria riuscita (per esempio un'immagine di 1000x1 pixel con `blitter: :half` su un piano
  di 4x10 celle, che `scale: :scale` riduce a 0 colonne), il messaggio è «ncvisual_blit ha restituito NULL», senza
  consigli. Lo YARD di `Visual#blit` e `Visual#geometry` promette l'errore di ICH-750 sulla larghezza solo con lo scaling (`:stretch`, `:scale`, `:scale_hires`).
- Un argomento intero dell'utente che ridefinisce `is_a?(Integer)` solleva `TypeError` «… deve essere Integer» in ogni
  metodo che controlla gli interi (`Util.integer!`, `int!`, `uint!`, `uint8!` e gli altri), in `y:` e `x:` di
  `Plane#putstr` e affini e in `Tabbed#rotate`, senza chiamare i suoi metodi da intero (`to_int`, `coerce`): il valore
  non arriva più al C (ICH-773). Sullo stdplane che scorre `x:` è rifiutato prima del render che anticipa l'a capo.
  Come `egc` di `Plane#putegc` e `Cell.new(egc:)` lo stesso oggetto solleva `TypeError` «egc deve essere String»,
  senza che ne venga chiamato `chr`. Prima l'oggetto arrivava al C, e ruby-ffi ne chiamava `to_int` nella conversione
  degli argomenti, dopo la lettura dei puntatori: un `to_int` che chiudeva il piano faceva arrivare al C memoria
  liberata. Allo stesso modo le opzioni a simboli (`scale:`, `blitter:`, `align:`, `alpha:` e le altre) rifiutano con
  `ArgumentError` un valore che non è un `Symbol` né una costante C della tabella senza chiamarne `==`, `hash` o
  `eql?`, e i numeri reali (`timeout:`, `seconds`, `radians` e gli altri) sollevano `TypeError` se il loro `to_f` non
  restituisce un `Float`. Questi errori non chiamano più metodi dell'argomento per scrivere il messaggio: prima un
  argomento derivato da `BasicObject` dava `NoMethodError` (controlli degli interi e dei numeri reali,
  `Tabbed#rotate`, opzioni a simboli), e un `inspect` o un `to_s` dell'utente che solleva sostituiva l'`ArgumentError`
  (opzioni a simboli con una `String`, numeri reali non finiti o fuori intervallo). Un numero reale a cui manca
  `real?` o `to_f` dà `TypeError`, non `NoMethodError`; un `NoMethodError` sollevato dentro un `to_f` che c'è resta
  tale. Un oggetto che si dichiara `Numeric` e ha `real?` e un `to_f` corretto, anche gestiti con `method_missing`
  (per esempio `2.seconds` di ActiveSupport, o un `SimpleDelegator` che si dichiara `Numeric`) resta valido.

### Changed

- `Visual#geometry` con `plane:` senza `child:` e il blitter `:pixel` solleva lo stesso `VisualError` di
  `Visual#blit` quando il bitmap è più largo del piano o degenere (ICH-750). Prima restituiva una geometria più
  larga del piano, che il blit non poteva usare.

- La gem richiede notcurses 3.0.18 (ICH-755): `Notcurses::HEADER_VERSION` è `"3.0.18"`, e i workaround che leggono
  i campi privati delle struct C (`Plane`, `Visual`, `Reader`) si accendono solo con la libreria 3.0.18. Con
  un'altra versione, per esempio la 3.0.17, il wrapper funziona ma senza avviso lascia spenti quei workaround, e i
  bug che aggirano restano. `Plane#resize_marginalized` resta scritto in Ruby (ICH-758): la funzione C della 3.0.18
  non sposta più il piano fuori dal genitore, ma usa la posizione corrente come margine alto e sinistro, mentre il
  wrapper riporta il piano ai margini di creazione.
- `MultiSelector#selected` legge dal C lo stato di tutte le voci, anche della voce 0 (ICH-756). notcurses 3.0.18
  scrive la voce 0, che la 3.0.17 non restituiva: il wrapper non la ricava più in Ruby, e uno spazio passato a
  `MultiSelector#offer_input` non legge più lo stato delle voci. Con notcurses 3.0.17 la voce 0 risulta sempre
  `false`.
- `Plane#create_child`, `Context#create_pile` e `Visual#create_plane` con `margins:` passano i margini a notcurses
  con `NCPLANE_OPTION_MARGINALIZED`, che la 3.0.18 corregge (ICH-757). Dimensioni e posizione restano quelle di
  prima, ma le calcola il C con le dimensioni del genitore al momento della creazione, e il piano C ricorda i
  margini basso e destro (prima quei due campi non erano inizializzati). Con notcurses 3.0.17 un piano con
  `margins:` ha tante righe in più quanto il margine alto e tante colonne in più quanto il margine sinistro, perché
  il flag della 3.0.17 toglie dal genitore solo i margini basso e destro: il piano copre quei due margini, ed esce
  dal genitore solo se il margine alto supera il basso (di `alto - basso` righe) o il sinistro supera il destro (di
  `sinistra - destra` colonne). Con un margine basso più alto del genitore, o un margine destro più largo, la
  3.0.17 sbaglia anche il conto (una sottrazione senza segno): chiede al C un piano di circa 4 miliardi di righe o
  di colonne, e la creazione fallisce o occupa molta memoria (letto nel C della 3.0.17, non provato).

- Con un blit `:pixel` su un piano esistente (`plane:` senza `child:`), `y:` e `x:` simbolici allineano il bitmap
  dentro l'area che il piano occupava prima del blit, come i blitter di celle (ICH-636): `:top` e `:left` lasciano
  il piano dov'è, `:center`, `:bottom` e `:right` lo spostano dentro la sua area, e i figli lo seguono. Con
  `scale: :none`, se il bitmap ha le stesse dimensioni in celle, la posizione è quella del piano nuovo di
  `child: true`; con sixel il bitmap di `child: true` può essere alto una riga in più del piano e uscirne in alto,
  quello del blit sul piano no. Prima `:center`, `:bottom` e `:right`
  calcolavano la posizione nel genitore e la sommavano alla posizione del piano. Per allineare nel genitore usa
  `child: true` sul genitore. `Visual#stream` sposta il piano dopo ogni frame, relativo al frame precedente: un
  move del blocco fra due frame resta.

### Known limitations

- Durante `Plane#rotate_cw` e `#rotate_ccw` restano fuori dalle guardie, e possono corrompere la memoria: un resize
  o un blit `:pixel`, da un callback di resize, sul piano temporaneo della rotazione, che lì è il primo della pila
  (`Context#top`) (ICH-734); i widget che ridimensionano dal C il piano in rotazione, per esempio `Tabbed#redraw`
  sul piano del contenuto (ICH-735).
- `Visual#stream` controlla prima del C solo il primo frame (ICH-750). Su `plane:` un frame successivo che non
  entra nel piano fa fallire lo stream dopo che il C ha cancellato il piano, e un frame degenere lascia il piano in
  uno stato che fa abortire il processo al `close`. Senza `plane:`, con lo scaling e `pxoffx`, lo stream può
  fallire dal secondo frame, per esempio con Kitty e `scale: :stretch`.
- Con `child: true`, il blitter `:pixel` e lo scaling il piano nuovo può uscire dal genitore (ICH-751). Con `y:` e
  `x:` a 0 o simbolici: fino a 2 righe in più con sixel (1 con Kitty), per le bande di 6 pixel e per `pxoffy`, e una
  colonna in più con `pxoffx`; con `y: :bottom` o `x: :right` l'origine può essere negativa. Con `y:` e `x:`
  numerici negativi il figlio può crescere anche di più, e con un genitore più basso di `-y` righe l'altezza
  parte da quella della pila. Le misure dipendono da `scale:`, dalle celle e dal protocollo del terminale: per
  esempio, su un genitore 1x10 con `y: -2`, `x: -2`, `pxoffy: 15` e `pxoffx: 5`, su celle 8x16 e 24 righe, il
  figlio è 23x13 con sixel e 29x13 con Kitty con `scale: :stretch`, 6x13 e 5x13 con `scale: :scale`. notcurses
  non taglia il figlio ai bordi del genitore. `Visual#geometry` con le stesse opzioni dà le dimensioni del figlio.

## [0.2.0] - 2026-12-14

### Added

- Spec grafiche su un terminale vero (`spec/graphics/`), solo con `NC_GRAPHICS=1` in Kitty o Ghostty: rilevamento
  del terminale, capacità, blit con ogni blitter (anche `:pixel`), `Direct#render_image` e `Direct#stream` con
  `:pixel`, e in Kitty i tasti di controllo con `kitty @ send-key`. Senza la variabile la suite non le esegue.
- `benchmark/plane_writes.rb`: misura le scritture di `Plane` contro la FFI diretta su un piano 60x200 e stampa
  una tabella markdown (ICH-594).
- `Notcurses::UI::EventLoop#run` installa un Fiber scheduler per la sua durata (ICH-606): `Fiber.schedule` in un
  handler crea un task che attende I/O, `sleep`, Queue, Mutex e `Timeout.timeout` senza fermare il ciclo. Gli
  handler restano sul Fiber del ciclo, che è bloccante, e il thread di input resta. Con un task ancora pronto il
  ciclo rende al massimo `max_fps` volte al secondo: keyword nuova di `EventLoop#run` e `App#run`, default 60.
  `run` solleva `Error` se nel thread è attivo il Fiber scheduler di un'altra libreria (per esempio dentro
  `Async { }`); un `run` annidato in un handler resta permesso. Su Ruby 4.0 lo scheduler consuma all'avvio il
  warning «IO::Buffer is experimental», che altrimenti finirebbe sullo schermo alla prima scrittura da un task, e
  un `IO#close` da un handler di un IO su cui attende un task solleva `Error` invece di bloccare il processo.
  `benchmark/fiber/run.rb` misura il codice finale; il prototipo `benchmark/fiber/fiber_app.rb` esce dal
  repository.
- `Notcurses::UI::EventLoop#async` (quindi anche `App#async`) crea un `Notcurses::UI::Task` (ICH-607): il blocco
  gira in un Fiber dello scheduler di `run` e legge pipe e socket, o attende `sleep` e code, senza un thread. Il
  blocco parte subito, fino alla prima attesa; un `async` fuori da `run` parte all'avvio del `run` successivo.
  `Task#wait` restituisce il valore del blocco (`nil` per un task fermato o uscito con un'eccezione); da un handler,
  su un task non finito, solleva `Error`, perché l'attesa fermerebbe il ciclo: attendi da un altro task
  (`app.async { task.wait }`). `Task#stop` manda `Task::Stop`, che non deriva da `StandardError`, e l'`ensure` del
  task gira prima che `stop` ritorni, salvo da un Fiber che un handler riprende con resume (per esempio
  `Enumerator#next`), dove il task si ferma dopo la fine dell'handler; da un altro thread solleva `Error` (usa
  `post { task.stop }`). `Task#pass` cede il ciclo: serve a un task che legge un flusso sempre pronto, che
  altrimenti ferma input e render. All'uscita di `run` i task vivi, anche quelli di `Fiber.schedule`, ricevono
  `Task::Stop`; un `run` annidato usa lo scheduler del `run` esterno: i task che avvia non avanzano finché il `run`
  annidato non esce, e si fermano all'uscita del `run` esterno. `examples/demo.rb` legge il processo figlio con un task e `IO.popen`, al posto di `Subprocess` e `post`.
- `Notcurses::UI::EventLoop#background(job, *args, on_error: nil) { |risultato| ... }` (quindi anche
  `App#background`) esegue `job.call(*args)` in un Ractor e passa il risultato al blocco nel thread del ciclo,
  tramite `post` (ICH-608): un calcolo pesante non ferma più input e render. `job` è un oggetto condivisibile fra
  Ractor che risponde a `call`, di solito un modulo con `self.call`: un altro valore solleva `ArgumentError`, e un
  argomento che non si può copiare solleva nel chiamante. Gli argomenti non condivisibili si copiano nel thread del
  ciclo: un input grande va passato frozen. Il risultato invece non si copia: è il valore finale del Ractor del job
  (ICH-619), e Thread, IO, Mutex e oggetti con memoria nativa nel risultato non sono supportati. Uno
  `StandardError` del job arriva a `on_error:` com'è, con la sua classe e il backtrace del job; senza `on_error:`, e
  per le altre eccezioni, esce da `run`. `Notcurses::UI::Job#cancel` scarta il risultato,
  anche se è già in coda, e il job si ferma se controlla `Notcurses::UI::Job.cancelled?`; all'uscita di `run` i job
  non consegnati ricevono `cancel`, e `run` non li attende. Durante `run`, da un altro thread, `background` solleva
  `Error`, come `async`: usa `post { background(...) }`. La cancellazione è un byte di memoria nativa letto dal
  job, senza un thread nel suo Ractor: il Ractor finisce appena consegna e non ritarda l'uscita del processo. Lo
  schermo resta pulito: niente warning «experimental» e niente «terminated with exception» su stderr. Un thread per
  processo consegna i risultati senza attendere messaggi di Ractor, e l'applicazione può attendere i suoi Ractor.
  Limite noto di Ruby 3.3 e 3.4: con molti job al lavoro, un'attesa di Ractor dell'applicazione (`take`, `value`,
  `Ractor.select`, `Ractor.receive`) può bloccare il processo, per un difetto di Ruby (nelle prove, con 8 job per 20
  volte e un thread che attende di continuo un suo Ractor, 3 esecuzioni su 30 su Ruby 3.3.13 e 1 su 30 su 3.4.12).
  `examples/demo.rb` disegna un frattale calcolato in un Ractor; `benchmark/ractor/` usa il
  codice finale, e il prototipo `benchmark/ractor/background.rb` esce dal repository.
- `Notcurses::UI::EventLoop.new` e `App.new` accettano `queue_limit:` (ICH-231): il numero massimo di blocchi di
  `post` in coda. Il default `nil` lascia la coda senza limite, come prima. Con la coda piena `post` da un altro
  thread attende che il ciclo tolga un blocco, anche fuori da `run`; dal thread del ciclo (handler, timer, task) e in
  un gestore `trap`, in qualunque thread giri `run`, non attende e accoda oltre il limite. Anche il risultato di un
  job di `background` entra oltre il limite, un blocco per job: il thread di consegna, uno per processo, non resta
  fermo sulla coda di un ciclo. `EventLoop#try_post` non attende mai, funziona anche da un gestore `trap` e
  restituisce `false` con la coda piena. L'esempio di `LogView` usa
  `queue_limit:`: il thread di lettura di `Subprocess` attende, e il processo attende sulla pipe.
- `Notcurses::UI::Component#offer_drag(input)` (ICH-457): cattura del puntatore durante un drag del mouse. Il
  movimento con BUTTON1..3 premuto, che notcurses consegna come nuove pressioni dello stesso tasto, va a `offer_drag`
  del componente che ha ricevuto la prima pressione e dei suoi contenitori, anche fuori dal componente; il rilascio
  va a `offer_input` dello stesso componente, non a quello sotto il puntatore. Gli altri componenti non vedono il
  drag e il focus non cambia. Il default restituisce `false`: `Button`, `ListView` e `TextInput` non cambiano, e un
  movimento che nessuno consuma arriva a `App#on_input` come prima. Se il componente si chiude, si nasconde o esce
  dalla radice attiva (si apre un `Dialog`), il resto del drag, rilascio compreso, va solo a `on_input`. Sulla console
  Linux (gpm) il drag non si riconosce.
- `Notcurses.break_conjuncts(text)`: il testo con U+200C (ZWNJ) dopo ogni virama che unisce la consonante dopo in un
  coniugato ("क्ष" → "क्\u200Cष"), per i 20 virama di Unicode 17 che Kitty 0.51 unisce (devanagari, bengali,
  gujarati, oriya, telugu, malayalam, birmano, khmer e altre 12 scritture). Con quel testo Kitty conta le stesse
  colonne di notcurses per il coniugato; con i segni vocalici dopo la consonante è misurato per devanagari,
  bengali, gujarati, oriya, telugu e malayalam. Limiti nello YARD: alcuni segni vocalici di birmano e tai tham
  (`"ကာ"`), il coniugato con U+200D su Ruby 3.1-3.4, due virama recenti che `Plane#putstr` rifiuta su Ruby 3.1-3.4.
  Solo per Kitty: Ghostty 1.4 disegna larga 2 una consonante con un segno vocalico con
  spaziatura (`"रि"`), che notcurses conta larga 1, e un coniugato come `"त्रि"` lo nasconde; il metodo lo divide e su
  Ghostty il testo dopo si sposta. Il virama si vede (niente legatura) e `Plane#contents` restituisce anche lo
  U+200C. Nessun metodo di scrittura lo chiama da solo (ICH-590).

### Changed

- La scrittura del frame rilascia il GVL mentre aspetta il terminale (ICH-609): `Context#render`, `Context#refresh`,
  `Plane#render_pile`, e `Plane#scrollup` e `Plane#scrollup_child` sullo stdplane. Su un terminale lento (100 KB/s)
  un render dura circa 120 ms, e prima fermava tutti i thread Ruby per tutta la durata. La chiamata rilascia il
  GVL solo se nessun altro thread è dentro un'operazione del wrapper; intanto le chiamate degli altri thread, dei
  gestori `trap`, del blocco di `FdPlane` e `Subprocess` e del thread di input aspettano all'ingresso, così due
  chiamate C non si sovrappongono mai. Un'eccezione asincrona (`Thread#raise`, `Timeout`) arriva all'uscita della
  scrittura, con il frame scritto. Con un thread Ruby che calcola, la scrittura torna solo al turno del GVL (fino
  a circa 100 ms per thread) e i render al secondo calano: `Context.new(release_gvl: false)` tiene il GVL durante
  la scrittura, come prima. Un callback di resize dell'utente non gira mai durante la scrittura senza GVL, perché
  potrebbe aspettare un altro thread che usa il wrapper: dopo il primo callback registrato `Context#refresh` e lo
  scroll dello stdplane tengono il GVL, mentre `render` lo rilascia ancora. Un gestore `trap` che gira durante la
  scrittura e aspetta un altro thread che usa il wrapper resta fermo per sempre, con ogni versione di Ruby (con
  `release_gvl: false` no). I task di `EventLoop#async` restano fermi durante il render. Un figlio creato con
  `fork` durante una scrittura senza GVL di un altro thread non resta bloccato. Il frame di `Visual#stream` tiene
  il GVL; per `Direct` vedi ICH-612, qui sotto. `benchmark/gvl/` misura il codice finale.
- Una riga che fa scorrere lo stdplane rilascia il GVL per il render del suo a capo (ICH-611): `Plane#putstr`,
  `#printf`, `#puttext`, `#putegc`, `#putc` e `#hline` su uno stdplane con lo scrolling, dove ogni a capo, anche
  automatico, scrive un frame. Solo la chiamata C dell'EGC che va a capo rilascia il GVL, alle condizioni di
  `Context#render`, e solo se nessun altro thread Ruby sta calcolando (nessun altro thread di `Thread.list` in
  stato `"run"`): con un thread che calcola ogni chiamata senza GVL riprende al turno del GVL, e 50 righe
  passerebbero da 15 ms a 5 s. Un thread appena creato, o appena svegliato da `Queue#push`,
  `ConditionVariable#signal` o `Thread#wakeup`, conta come uno che calcola finché non ha avuto il suo turno. A 100
  KB/s, senza thread che calcolano, la pausa di un altro thread durante una riga che riscrive lo schermo scende da
  120 ms a 1,1 ms. Un'eccezione asincrona (`Thread#raise`, `Timeout`, Ctrl-C) durante il render di un a capo arriva
  appena la chiamata C torna, subito dopo l'EGC che va a capo: il frame arriva intero, il testo resta scritto fino
  a lì e la scrittura dopo riesce. Prima arrivava nello stesso punto, ma a render finito (Ctrl-C) o quando l'altro
  thread prendeva il GVL. `Thread.handle_interrupt(Object => :never) { plane.putstr(text) }` la rinvia alla fine
  del testo. `Plane#scrollup`, `#scrollup_child` e `Context#render`
  rilasciano il GVL come prima. `Plane#vline`, `#box` e le scritture con `stained: true` non fanno mai scorrere
  il piano. `benchmark/gvl/scroll.rb` misura il codice finale.
- Le scritture lunghe di `Direct` rilasciano il GVL mentre aspettano il terminale (ICH-612): `Direct#putstr` e
  `Direct#print_aligned` con un testo oltre `Direct::LONG_WRITE` (1024) byte. Su un terminale lento (100 KB/s) una
  `putstr` di 64 KB dura circa mezzo secondo, e prima fermava tutti i thread Ruby per tutta la durata; ora la pausa
  di un altro thread è di 1–2 ms. La scrittura rilascia il GVL alle condizioni delle righe di ICH-611: nessun altro
  thread dentro un'operazione del wrapper, e nessun altro thread Ruby che calcola (un thread appena creato o appena
  svegliato conta, e subito dopo `Direct.new` conta anche il thread interno dell'init). Il wrapper svuota il buffer
  dell'output e scrive il testo sul suo descrittore da Ruby, quindi il testo lungo arriva al terminale senza
  `flush`; `ncdirect_putstr` senza GVL perderebbe testo, perché Ruby sveglia il thread con un segnale e `fputs` non
  ripete la scrittura interrotta. Un `Thread#raise` o un `Timeout` arrivano dopo il testo intero; un Ctrl-C
  interrompe subito la scrittura e lascia il testo a metà, e la scrittura dopo riesce. Lo stesso fa un
  `Thread#raise` con una `SignalException` (per esempio `Interrupt`), che Ruby non distingue da un Ctrl-C. Ruby
  consegna il Ctrl-C al thread principale: una scrittura lunga in un altro thread arriva alla fine. Un gestore
  `trap` con segnali ripetuti non interrompe più la scrittura del testo lungo. Il limite resta per le scritture
  che tengono il GVL e per le chiamate C che precedono il testo lungo. Per i colori e lo svuotamento del buffer,
  su un terminale il wrapper aspetta prima che il terminale accetti dati, e resta la finestra di un terminale che
  si ferma subito dopo; su una pipe, un file o un `FILE*` del chiamante con un buffer grande un segnale può
  ancora farli fallire con `DirectError`, prima del testo. Il movimento del cursore di `print_aligned` viene prima
  di questa attesa: un segnale può farlo fallire con `DirectError` anche su un terminale. Un gestore `trap` gira
  dentro la scrittura lunga: se scrive con lo stesso `Direct`, il suo testo finisce in mezzo al testo lungo; se
  aspetta un altro thread che usa il wrapper resta fermo per sempre.
  `Direct.new(release_gvl: false)` tiene il GVL in ogni scrittura, come prima. `Direct#putegc`, le linee, i box e
  `Direct#flush` tengono il GVL. Il layer FFI espone `fileno` della libc.
- Durante `Notcurses::UI::App#run`, `Notcurses::UI::LogView#append` e `#clear` cambiano subito `#lines`, ma la vista
  si ridisegna una volta sola, prima del render successivo: prima ogni `append` ridisegnava tutte le righe visibili,
  2,8 ms su un piano 60x200 (ICH-605). Con `benchmark/fiber/run.rb pipe` (16 MB in blocchi da 8192 byte, Ruby 4.0.7)
  la CPU per MB scende da 426 a 90 ms con i thread e da 385 a 9 ms con i task. Dentro un handler il piano mostra
  ancora il testo di prima: per leggerlo aggiornato chiama `LogView#redraw`, e quello che l'handler scrive sul piano
  dopo `append` il render lo cancella. Un errore del disegno esce da `App#run`, non da `append`. Se `run` esce senza
  un render (per l'eccezione di un handler, per un task che ferma il ciclo prima del primo giro, o per un `append`
  nell'`ensure` di un task, che gira all'uscita di `run`), la vista si ridisegna al primo render del `run`
  successivo. Fuori da `run` il disegno resta immediato.
- `Notcurses::Plane#putstr`, `#printf`, `#puttext`, `#putegc`, `#putc`, `#hline` e `#vline` leggono dimensioni,
  cursore, scrolling e autogrow del piano una volta sola per chiamata, e segmentano il testo in grapheme una volta
  sola: prima `putegc` leggeva le dimensioni due volte e `putstr` fino a cinque, con tre ricerche su tutto il testo.
  Il comportamento, le firme e i messaggi d'errore non cambiano. Su un piano 60x200 (Ruby 4.0.7), rispetto alla FFI
  diretta: `putegc("x")` da 38x a 11,7x, `putc` da 29x a 14,3x, `putstr` con gli accenti da 4,5x a 1,6x, `hline` da
  4,6x a 2,7x, `vline` da 8,2x a 4,9–5,1x, `putstr` con un EGC da 6 MB da 18,5x a 4,4x (ICH-594). `putegc` ricorda
  gli EGC di al massimo 4 byte che ha già controllato, finché il contesto è aperto: `putegc("é")` e `putegc("漢")`
  ripetuti costano 8x la FFI diretta, e 19x la prima volta di ogni carattere.
- Sotto un Fiber scheduler i blocchi che notcurses chiama dentro una chiamata C (resize di un piano, `Visual#stream`,
  `Tree`, `Tabbed`) girano in un contesto bloccante: `sleep` e l'I/O nel blocco fermano il thread e non passano dallo
  scheduler (ICH-604). Prima il Fiber si poteva sospendere a metà della chiamata C, e un altro Fiber poteva rientrare
  in notcurses mentre la pila dei frame di ffi, che è per thread, era ancora aperta. Senza scheduler, e nel Fiber
  radice, non cambia niente, anche dentro un `Fiber.new`. Su Ruby 3.1, sotto uno scheduler, il blocco gira in un
  Fiber bloccante nuovo: `Fiber.current` e i valori locali al Fiber del chiamante cambiano, e un `throw` verso fuori
  dal blocco diventa `UncaughtThrowError` al posto di `LocalJumpError`.
- `Visual#rotate` legge e scrive i pixel in blocco (ICH-554): su un'immagine 1024x1024 costa circa 0,2 s invece di
  0,9 s, con lo stesso risultato pixel per pixel. Prima chiamava `ncvisual_at_yx` e `ncvisual_set_yx` una volta per
  pixel. Con notcurses 3.0.17 il wrapper legge i campi privati del visual (pixel, dimensioni, `rowstride`); con
  un'altra versione resta una chiamata C per pixel. Durante la rotazione `Visual#resize`, `#resize_noninterpolative`,
  `#rotate`, `#decode`, `#decode_loop` e `#stream` sullo stesso visual, chiamati da un gestore `trap` o da un
  callback, sollevano `VisualError`: riallocherebbero il buffer che il wrapper sta scrivendo.
- Il controllo dei glifi larghi di un blit `:braille` su un piano esistente (`Visual#blit(plane:)`, `Visual.blit_rgba`
  e gli altri `blit_*`) cerca i glifi dentro il rettangolo in una copia del framebuffer, e chiede al C solo le celle
  larghe (ICH-556): un blit di un piano 60x200 senza glifi larghi costa circa 0,9 ms invece di 23 ms. Prima leggeva
  ogni cella con `ncplane_at_yx_cell`. Ogni glifo largo nel rettangolo aggiunge le sue letture: con il piano pieno di
  glifi larghi il costo resta quello di prima. Il risultato non cambia. Lo stesso vale per `Plane#polyfill` e `Plane#qrcode`, che usano
  lo stesso controllo. Con una versione di notcurses diversa dalla 3.0.17, o su un piano con un bitmap, il controllo
  legge ancora ogni cella.
- `Visual.blit_rgba` crea un solo `ncvisual` temporaneo invece di due (ICH-562): disegna con `ncvisual_blit` quello
  che il wrapper crea per il controllo dei glifi larghi, invece di chiamare `ncblit_rgba`, che ne creava un altro
  con gli stessi pixel. I pixel si copiano una volta sola; il tempo di un blit resta quasi lo stesso. Un errore del
  blit nomina `ncvisual_blit`.

### Removed

- `Notcurses::Util.timespec` (`@api private`): non aveva chiamanti.

### Fixed

- `Plane#close`, `Plane#family_destroy` e `Widget#close` non distruggono più l'oggetto mentre un'operazione del
  wrapper lo usa, quando la chiamata arriva da un Fiber o da un thread creato da un gestore `trap`
  (`Thread.new { plane.close }.join`), da un gestore a riposo mentre un altro thread è in un'operazione, o da un
  thread non principale (ICH-725). Il rinvio di ICH-540 riconosceva solo il gestore che gira sull'operazione
  interrotta: negli altri casi il distruttore C partiva subito e l'operazione riprendeva su memoria liberata. Ora
  la distruzione aspetta che nessuna operazione sia in corso nel processo; fino ad allora l'oggetto resta aperto
  (`closed?` è false al ritorno di `close`), e un errore della distruzione diventa un avviso su stderr.
  `Context#drop_planes` solleva `ContextError` anche da un Fiber creato dal gestore. Restano come limiti, nello
  YARD: il thread principale fuori dai gestori, un Fiber creato fuori dal gestore e ripreso dentro, e
  `Thread.new { nc.drop_planes }.join` nel gestore.
- `Visual` non usa più un visual già distrutto quando un gestore `trap` lo chiude da un Fiber o da un thread
  nuovo, o lo chiude mentre un altro thread lo usa (ICH-682). Solo `decode`, `decode_loop` e `stream` occupavano
  il visual: un `close` durante gli altri metodi, o un `decode` chiamato dal gestore in un Fiber o in un thread
  nuovo, chiamava subito `ncvisual_destroy`, e `rotate`, `blit` o `at` usavano poi memoria liberata. Ora ogni
  metodo d'istanza di `Visual` occupa il visual mentre usa il puntatore, e la distruzione avviene dopo la fine del
  metodo: dopo `decode`, `decode_loop` e `stream` al loro ritorno, come prima; dopo gli altri metodi quando
  nessuna operazione del wrapper è in corso nel processo. Costo misurato (visual 64x64, un solo thread, senza
  YJIT, Ruby 4.0.7 e 3.1.7): `at`, `set` e `polyfill` costano come prima (differenze fra -0,12 e +0,05 µs),
  perché il controllo delle coordinate non chiama più `dims`; su un visual aperto il caso peggiore è `dims`,
  +0,16-0,23 µs (da 0,90-1,05 a 1,09-1,21 µs). Il caso peggiore misurato è `dims` su un visual già chiuso, che
  solleva `ClosedError`: +0,6-0,9 µs (da 5,7-6,1 a 6,4-6,8 µs).
- `Notcurses::UI::App`: il rilascio del drag non sale più ai contenitori se il callback del componente catturato fa
  cadere la cattura e la ripristina nella stessa consegna, per esempio aprendo e chiudendo un `Dialog` o nascondendo
  e rimostrando il componente (ICH-659). Il rilascio controllava solo lo stato finale del componente, e un
  contenitore che lo consumava lo riceveva al posto di `on_input`. Ora la cattura del rilascio resta visibile
  all'apertura di un `Dialog` e al componente nascosto o chiuso anche durante la consegna. Una pressione mandata da
  un callback del rilascio resta un clic nuovo.
- `Notcurses::UI::App`: il ridisegno del cambio di focus di una pressione del mouse non dà più la cattura del drag a
  un componente che non deve averla (ICH-658). La cattura si registrava dopo il cambio di focus senza guardare cosa
  era successo nel frattempo: se il `draw` del componente apriva e chiudeva un `Dialog`, o lo nascondeva e lo
  rimostrava, il componente riceveva comunque movimento e rilascio; se mandava un rilascio e un clic nuovo su un altro
  componente, la cattura del clic nuovo veniva sovrascritta. Ora ogni pressione ha una cattura sua, che l'apertura di
  un `Dialog` e il componente nascosto o chiuso fanno cadere anche durante il cambio di focus. In più, se alla fine
  del cambio di focus il componente non è più visibile o nella radice attiva (per esempio un `Dialog` aperto dal suo
  `draw` che resta aperto), la pressione e il resto del drag vanno solo a `on_input`: prima la pressione arrivava al
  componente sotto la finestra modale. Se il ridisegno del componente che perde il focus chiude quello della
  pressione, la pressione va solo a `on_input`; con Tab, `focus_next` e `focus_prev` il focus passa al componente
  successivo, e i due metodi restituiscono il componente che ha il focus: prima `App` ridisegnava il componente già
  chiuso e sollevava `ClosedError`, che dentro `run` usciva dal ciclo. Anche il movimento si ferma se il suo callback manda un rilascio e una pressione nuova sullo stesso
  componente: prima saliva ai contenitori.
- `EventLoop#background` non blocca più il processo su Ruby 3.3 e 3.4 con molti job concorrenti che restituiscono
  molte String (ICH-619). Il thread che consegnava i risultati li riceveva con `Ractor.receive`, e quell'attesa si
  bloccava per un difetto di Ruby: con l'API vera, 8 job per 20 volte e 300 String per risultato, 2 esecuzioni su
  20 su Ruby 3.3.13 e su 3.4.12 (circa una su quattro nelle prove del lotto 20). Ora ogni job scrive il suo id in
  un pipe, e il thread prende il valore finale del Ractor del job: `take` su Ruby 3.x, quando il Ractor è finito, e
  `value` su Ruby 4.0, al posto del `Ractor::Port`. Con lo stesso carico, 0 blocchi su 50 su Ruby 3.3.13 e su
  3.4.12. Il risultato non si copia più: un `NoMethodError` del job arriva com'è anche su Ruby 3.x (prima arrivava
  come `RuntimeError`), e un Proc nel risultato arriva. Dalla chiamata alla consegna, con il job che crea i dati (5
  prove per caso su Ruby 3.1.7, 3.4.12 e 4.0.7): 200 000 String passano da 57-145 ms a 24-56 ms, 16 MB di String da
  1-20 ms a 1-12 ms, mentre 1 000 000 di Float resta 37-59 ms, come prima. Dopo il primo job l'applicazione può di nuovo attendere i suoi Ractor su Ruby 3.x, e nel figlio di `fork`
  `background` consegna (prima non consegnava mai).
- `Menu.new` non termina più il processo con le sezioni che notcurses 3.0.17 non riesce a scrivere nella barra
  (ICH-640). Quando la scrittura della barra fallisce, `ncmenu_create` libera due volte il menu (`free(): invalid
  pointer` o `double free`). Ora `Menu.new` solleva `ArgumentError` prima della chiamata C in quattro casi: più di
  una sezione dopo `:right`; un nome di sezione con un carattere che notcurses scrive largo zero (per esempio
  U+200B o il riempitivo hangul U+3164) o che `Plane#putstr` rifiuta (per esempio un indicatore regionale da
  solo); una sezione con una scorciatoia che notcurses sottolineerebbe in un'altra cella, per esempio una lettera
  dopo un'emoji con ZWJ (la regola esatta è quella di ICH-684, sotto); nomi delle sezioni oltre
  `Menu::SECTION_NAMES_MAX_BYTES` (1 MiB) in tutto. Cambia un comportamento: due sezioni dopo `:right` con un
  secondo nome di 1 o 2 colonne prima creavano il menu, con i due nomi attaccati.
- `Menu.new` accetta una sezione con una scorciatoia quando il nome non contiene la lettera, o quando notcurses la
  sottolinea nella cella giusta (ICH-684). Il controllo di ICH-640 rifiutava ogni nome con colonne per codepoint
  (`wcwidth`) diverse da quelle della barra, anche un nome in hindi con Alt+F. notcurses 3.0.17 cerca la lettera con
  `towlower` di libc, anche maiuscola o minuscola, e ne conta la colonna per codepoint (`menu.c:43-61`). Ora
  `Menu.new` fa la stessa ricerca, con `towlower` nel layer FFI (`Notcurses::FFI.towlower`), e rifiuta solo se
  quella colonna non è la colonna del grapheme della lettera: per esempio una `X` dopo `रा`, dopo un'emoji con il
  tono della pelle o dentro un'emoji con ZWJ. Con una colonna negativa, dopo un codepoint che la libc non conosce
  (`wcwidth` -1), notcurses non sottolinea niente e `Menu.new` accetta il nome. Il messaggio d'errore consiglia di
  togliere la scorciatoia o di scegliere una lettera che il nome non contiene. Cambia un comportamento: una
  scorciatoia larga zero dentro un grapheme (per esempio U+0301 nel nome `"Cafe\u{301} X"`, con la `e` seguita
  dall'accento combinante) prima creava il menu con la sottolineatura nella cella dopo, ora solleva
  `ArgumentError`. Un nome lungo con la lettera in fondo costa di più: su Ruby 4.0.7, con un nome di 1 MiB di
  lettere ASCII che finisce con la lettera e `रा`, in un ordine o nell'altro, `Menu.new` impiega 5,4-6,0 s, mentre
  prima sollevava `ArgumentError` in 0,3 s; con la lettera all'inizio o assente, 0,14-0,23 s. Il caso peggiore è
  lo stesso nome con un carattere largo zero all'inizio (per esempio una `e` con U+0301), che `Menu.new` divide
  due volte: 10,6-11,2 s, mentre prima sollevava `ArgumentError` in 5,4-5,7 s.
- `Visual#rotate` e `Visual#blit` non usano più un visual già distrutto quando un gestore `trap` li interrompe,
  chiude il visual e poi chiama `decode`, `decode_loop` o `stream` (ICH-668). Il `close` rinviava la distruzione,
  ma l'uscita di `decode`, `decode_loop` e `stream`, che sollevano `ClosedError`, chiamava subito
  `ncvisual_destroy`: `rotate` scriveva poi i pixel in memoria liberata. Ora la distruzione avviene all'uscita
  dell'operazione più esterna. Fuori da un'altra operazione nello stesso thread, un `close` durante `decode`,
  `decode_loop` o `stream` distrugge il visual al loro ritorno, come prima.
- `Plane#rotate_cw` e `#rotate_ccw` non corrompono più la memoria quando un callback di resize di un figlio
  ridimensiona il piano durante la rotazione (ICH-637). Il C di 3.0.17 copia le celle con le dimensioni del piano
  temporaneo (`fill.c:448-451`): un `Plane#resize` dal callback restringeva il framebuffer e la copia scriveva
  oltre l'heap (SIGSEGV, «malloc: top chunk is corrupt»). Ora un `resize`, `resize_region` o `resize_maximize`
  sul piano in rotazione solleva `PlaneError`; il C riceve -1 e salta la copia, e l'errore esce dal metodo che ha
  iniziato la rotazione. Anche il resizecb `:maximize`, che ora passa da un trampolino Ruby, e un secondo
  `rotate_cw`/`rotate_ccw` sullo stesso piano sollevano `PlaneError`. Un
  callback che cattura l'errore lascia completare la rotazione. Un blit `:pixel` sul piano in rotazione resta fuori
  dal controllo (ICH-681).
- `Notcurses::UI::LogView`: anche le righe finite tengono al massimo `max_line_bytes:` byte (default 65 536), gli
  ultimi del testo dopo l'ultimo "\r", a partire da un inizio di carattere UTF-8 (ICH-596). Prima il limite valeva
  solo per la riga non finita: con `Subprocess` una riga finita lo superava di un blocco (300 000 byte senza "\n",
  poi "\n", davano una riga di 70 624 byte), e una riga finita in un solo `append` restava intera
  (`append("y" * 10_000_000 + "\n")` teneva 10 MB). Ogni riga tenuta ha ora i suoi byte: prima una riga accorciata
  dal limite o da "\r" poteva trattenere tutto il blocco da cui veniva (due righe da 2000 byte, tagliate da blocchi
  di 4 MB, trattenevano 12 MB). Memoria delle righe nel caso peggiore: `max_lines` righe da `max_line_bytes` byte,
  62,5 MiB con i default. La keyword si chiamava `max_partial_bytes:`, mai uscita in una release.
- Su Kitty un testo con un coniugato indiano ("क्ष", "नमस्ते") resta allineato se l'applicazione lo passa da
  `Notcurses.break_conjuncts` (ICH-590). Kitty 0.51 disegna il coniugato largo 1 colonna, anche quando la consonante
  arriva con una scrittura successiva, mentre notcurses 3.0.17 e Ghostty 1.4 lo contano largo 2: il testo dopo si
  spostava a sinistra e una scrittura successiva lasciava caratteri vecchi sullo schermo (`"क्षab|"`, poi `"X"` in
  colonna 3, mostrava `"क्षabX"`). Il wrapper non cambia il testo da solo: lo YARD di `Plane#putstr`, `Cell`,
  `Notcurses.strwidth` e `Reader#write` rimanda al metodo, e lo YARD del metodo elenca i casi che restano
  disallineati.
- `Direct#stream` e `Visual.from_plane` chiamano il blocco fuori dalle operazioni del wrapper (ICH-541). Prima un
  Fiber sospeso nel blocco, per esempio un Enumerator esterno lasciato a metà su `Direct#stream`, teneva
  un'operazione in corso per sempre: `close` e l'hook `at_exit` non fermavano notcurses, il terminale restava non
  ripristinato e un nuovo init sollevava `InitError`. Ora `close` ferma subito, e la ripresa dell'Enumerator solleva
  `ClosedError`. Cambia anche un `close` durante il blocco di `Direct#stream` (dal blocco, da un gestore `trap` o da
  un altro thread): ferma notcurses subito, non più al ritorno di `stream`. Resta il limite per un Fiber sospeso nel
  blocco di un callback chiamato dal C (`Visual#stream`, callback di resize): lo stop resta in attesa finché il
  Fiber non riprende, perché dopo il blocco il C usa ancora il contesto.
- `Plane#close`, `Plane#family_destroy` e `Widget#close` (con le sottoclassi) chiamati da un gestore `trap` che ha
  interrotto un'operazione del wrapper non distruggono più l'oggetto mentre l'operazione lo usa (ICH-540). Prima la
  funzione C interrotta girava su memoria liberata: per esempio un `Plane#close` dal gestore durante un `putstr`
  sullo stesso piano terminava il processo con SIGSEGV. Ora la distruzione avviene alla fine
  dell'operazione interrotta: fino ad allora l'oggetto resta aperto (un `render` nel gestore lo disegna ancora), e
  un errore della distruzione esce dall'operazione interrotta. `Context#drop_planes` chiamato dallo stesso gestore
  solleva `ContextError` e non distrugge niente: il gestore può segnare la richiesta, e il codice principale
  chiamare `drop_planes` dopo. Fuori dai gestori `trap` la chiusura resta immediata. Per questo ogni metodo di
  `Tabbed`, `Tree` e `Reel` che usa il widget è una sola operazione: un Fiber sospeso nel blocco di un tablet di
  `Reel` rinvia lo stop del contesto finché non riprende, come nel blocco di un callback chiamato dal C.
- `Plane#base` legge una cella base con un EGC di più di 4 byte anche quando l'egcpool del piano è pieno
  (ICH-592). `ncplane_base` copia l'EGC della base nel pool, e con il pool pieno `base` sollevava `PlaneError`
  («ncplane_base fallita (-1)») anche se la base era corretta. Ora, quando la copia non entra, il wrapper legge la
  base dai campi privati del piano, senza copia. Con una versione di notcurses diversa dalla 3.0.17 usa ancora `ncplane_base`, e il messaggio
  dell'errore nomina l'egcpool.
- `Plane#putstr`, `#putegc` e `#puttext` che falliscono perché l'egcpool non ha spazio per un EGC di più di 4 byte
  lasciano com'era il glifo di arrivo anche con il pool quasi pieno (ICH-591). Il wrapper rimetteva il glifo con
  due copie nel pool, e quando il glifo era a sua volta un EGC lungo la seconda copia poteva non entrare: per
  esempio, con un glifo da 3 MB e il pool a 15 MB, una scrittura da 6 MB sopra il glifo lo cancellava. Ora il
  ripristino usa una copia sola, che entra nel posto lasciato libero dal glifo. Con un EGC largo 2 colonne che non
  entra, il ripristino svuotava anche la cella a sinistra del glifo, cioè l'ultima della riga sopra in colonna 0; nella
  cella (0, 0) scriveva fuori dal piano e poteva terminare il processo. Il C lascia nella cella di arrivo la larghezza
  dell'EGC che non ha scritto: ora il wrapper svuota la cella prima del ripristino. Una scrittura fallita su una
  cella vuota non scrive più nella cella una copia della cella base, che non seguiva i cambi della base.
- `Notcurses::FFI.free` libera la memoria con l'allocatore del processo (ICH-483). Prima era la `free` di glibc,
  che ffi cerca con `dlsym()` nella libc: con un allocatore caricato con `LD_PRELOAD` (jemalloc, tcmalloc,
  `libc_malloc_debug`) liberava memoria di un altro allocatore e poteva terminare il processo. Succedeva in
  `FFI.ncplane_putwegc` e `FFI.ncplane_putwegc_yx`, che liberano la stringa di `ncwcsrtombs`, e a chi liberava
  con `FFI.free` la memoria ALLOC del layer FFI. Ora `FFI.free` è `ncpalette_free` di libnotcurses-core, che
  esegue solo `free(p)`. Il wrapper non usava `FFI.free` dal fix di ICH-449.
- `Plane#puttext` fa tutti i controlli del testo prima di scrivere la prima riga (ICH-227). Prima controllava ogni
  riga subito prima di scriverla, e per Ruby quei controlli sono attese: nel blocco di un `FdPlane` o di un
  `Subprocess`, `close` poteva fermare `puttext` fra una riga e l'altra e lasciare il testo a metà. Succedeva su
  ogni versione di Ruby: su Ruby 3.4 e 4.0 con righe lunghe di lettere accentate, su Ruby 3.1 con i segni
  combinanti, le bandiere e le sequenze ZWJ. Ora, come `Plane#putstr`, `puttext` scrive il testo per intero oppure
  non lo scrive. Fanno eccezione lo stdplane che scorre e un piano con l'autogrow quando il callback di resize Ruby
  di un suo figlio aspetta: quell'attesa è del blocco, e lì `close` ferma la scrittura. Un testo che `puttext`
  rifiuta per un carattere di larghezza zero a inizio riga, o per una riga che per la scrittura è più larga del
  piano, non lascia più scritte le righe precedenti. Vale la larghezza che il piano ha alla chiamata: `puttext`
  rifiuta quella riga anche se un callback di resize allargherebbe il piano durante la scrittura, mentre prima in
  quel caso la scriveva. Lo YARD di `FdPlane` non dà più il limite per la sola Ruby 3.1 e dice come scrivere il
  testo in ogni caso: `Thread.handle_interrupt(Object => :never)` attorno alla scrittura, nel blocco. Dentro quella
  maschera `close` aspetta anche un callback di resize che aspetta.
- `Container#close` chiude ogni figlio anche quando la chiusura di un figlio solleva, e `Component#close` chiude i
  figli anche quando solleva il ridisegno del componente che prende il focus (ICH-459). Prima i figli rimasti
  restavano aperti e registrati nell'App, e una loro `close` successiva sollevava `ClosedError`. Ora `close`
  rilancia la prima eccezione dopo aver chiuso tutto, anche con un `Interrupt` o un `SystemExit`.
- Su un'area stretta `Dialog` mantiene visibili tutti i pulsanti finché la riga ha una colonna per pulsante
  (ICH-460). Con i pesi delle etichette (ICH-293) il pulsante con l'etichetta più corta poteva restare a 0 colonne:
  con `%w[No Yes]` a 4 colonne `No` si nascondeva, il focus passava a `Yes` e ci restava anche dopo che l'area
  tornava larga. Ora un pulsante a 0 colonne prende una colonna dal pulsante più largo. Su un'area larga la
  divisione non cambia, e gli altri contenitori dividono lo spazio come prima.
- Quando nessuno ha il focus, l'App lo dà a un componente che diventa visibile dopo un resize o dopo la chiusura di
  un componente (ICH-461). Prima il focus restava a nessuno fino a un Tab in tre casi: un `Dialog` aperto a
  terminale piccolo dopo il resize che mostra i pulsanti (Enter non arrivava ai pulsanti), un componente creato
  nascosto, e un fratello nascosto che riceve lo spazio del componente con il focus che si chiude. Il focus va al
  componente che lo aveva perso, se è di nuovo visibile, altrimenti al primo candidato visibile: anche dopo un
  componente che prende tutto lo spazio e poi si chiude. Un `focus(nil)` esplicito resta dopo i layout e i resize.
  Nel `Dialog` che si apre non vale, e ora torna quando il dialogo si chiude, come dice lo YARD di `Dialog`; prima
  il focus andava al primo componente focusabile.
- L'esempio YARD di `Notcurses::UI::App` stampa il testo dopo il blocco di `Context.open`, come l'esempio del
  README (ICH-473). Dentro il blocco la riga finiva sullo schermo alternativo, e la chiusura la cancellava.
- In `Menu` i clic del mouse trovano le voci nelle celle in cui sono disegnate, e un clic su un separatore non
  toglie più la selezione (ICH-219). Notcurses 3.0.17 non inizializza il flag `disabled` dei separatori
  (`menu.c:172-175`) e lo legge al clic (`menu.c:722`): secondo il contenuto della memoria il separatore diventava
  la voce selezionata e `Menu#selected` restituiva `nil`. Per una sezione dopo `:right` con il nome più lungo delle
  voci, e per una sezione a sinistra spostata perché non entrava nel piano, il C cerca il clic in colonne diverse
  da quelle del riquadro disegnato (`menu.c:471-475` contro `657-664`): con un nome largo 14 e voci larghe 4 lo
  scarto era di 10 colonne, e `Menu#offer_input` selezionava la voce con un clic nel vuoto e non con un clic sulla
  voce. Ora `Menu#mouse_selected` e `Menu#offer_input` calcolano in Ruby il riquadro come lo disegna il C. Un clic
  su un separatore, su una voce disabilitata o fuori dalle voci non cambia nulla, e `offer_input` restituisce
  `false`. `offer_input` seleziona la voce con `ncmenu_nextitem`: dopo un resize che stringe il piano il C può
  cercare il clic in una colonna fuori dal piano (`menu.c:657-664`, `715-717`). Se dopo il resize la sezione aperta
  non entra più nel piano, notcurses non la disegna e i clic non trovano voci. Il wrapper non chiama più
  `ncmenu_mouse_selected`.
- In `Tree` la voce con il fuoco resta nella riga giusta anche con voci di altezze diverse (ICH-221). In notcurses
  3.0.17 `nctree_prev` toglie alla riga del fuoco l'altezza della voce che lo perde invece di quella che lo prende
  (`tree.c:349-361`): a ogni `prev` restavano righe vuote in alto e le voci scendevano. `nctree_next` ferma la riga
  all'ultima del piano (`tree.c:396-408`): una voce di più righe che prendeva il fuoco in fondo mostrava solo la
  prima riga. Ora la riga la sceglie il wrapper: la voce con il fuoco resta dov'era nell'ultimo disegno e, se lì non
  sta intera, l'albero scorre solo quanto serve; una voce che non era disegnata entra dal fondo o dall'alto; sopra
  la prima voce non restano righe vuote; in fondo non restano righe vuote se sopra ci sono voci nascoste o
  tagliate, per esempio dopo `add` o `delete`. Finché le voci entrano tutte nel piano, ogni voce sta nella riga data
  dalle altezze delle voci sopra. Il blocco di disegno riceve per la voce con il fuoco un piano alto quanto
  l'albero. Se un disegno lascia righe vuote in alto, per esempio quando la voce che perde il fuoco si accorcia,
  `Tree#redraw` disegna ancora, finché ne restano, e chiama il blocco più volte per le voci visibili.
- L'intestazione di `Tabbed` segue il resize del piano del widget (ICH-220). In notcurses 3.0.17 `nctabbed_redraw`
  chiede per l'intestazione un resize a -1 righe, che fallisce senza un errore (`tabbed.c:35`, `39`): dopo un piano
  più largo i nomi restavano tagliati alla larghezza vecchia, dopo un piano più stretto uscivano dal piano. Con
  `bottom: true` l'intestazione stava sulla penultima riga, sopra l'ultima riga del contenuto (`tabbed.c:37`,
  `191`). Ora `Tabbed#redraw` porta l'intestazione alla larghezza del piano e, con `bottom: true`, sull'ultima riga,
  anche subito dopo `Tabbed.new`; senza tab ridimensiona anche il contenuto, che il C in quel caso non tocca. Dopo
  un resize del piano basta chiamare `redraw`. `Tabbed#ensure_selected_header_visible` usa la larghezza nuova anche
  prima di `redraw`. Se il piano è stato ridotto a meno di 2 righe `redraw` solleva `WidgetError` e lascia
  intestazione e contenuto come sono.
- Un piano che ha fatto scroll tiene le righe nell'ordine che si vede quando viene duplicato, ridimensionato,
  ruotato, fuso o sfumato (ICH-214). Dopo il primo scroll notcurses 3.0.17 tiene le righe in un buffer circolare
  (`logrow`, `notcurses.c:1777`) e in quelle operazioni lo ignora o lo lascia vecchio: `Plane#duplicate` metteva in
  cima l'ultima riga, `Plane#resize` con più righe lasciava righe vuote in mezzo e con meno righe ne perdeva una,
  un resize che cambiava le colonne, `Plane#rotate_cw`, `#rotate_ccw` e `#merge_down` sul piano di destinazione
  ruotavano le righe, `FadeContext` (quindi `Plane#fadeout`, `#fadein` e `#pulse`) applicava i colori alla riga
  sbagliata, e l'autogrow acceso dopo uno scroll perdeva una riga alla prima crescita. Ora `duplicate`, `resize`,
  `resize_region`, `resize_maximize`, `resize_marginalized`, `autogrow=`, le rotazioni, `merge_down` e
  `FadeContext` sono corretti; `duplicate`, `merge_down` e `FadeContext` anche sullo stdplane. Il wrapper scrive
  solo due interi nei campi privati del piano, `logrow` e la colonna del cursore, e solo con la libreria 3.0.17.
  Prima di un resize, e quando si accende l'autogrow, raddrizza le righe con due resize del C, il primo con una
  colonna in più: su un piano che ha fatto scroll i callback di resize dei figli girano due volte in più e vedono
  quella larghezza, con le righe già dritte. Un cursore fermo a fine riga resta a fine riga. Se un callback fa
  scorrere il piano durante il secondo resize, il wrapper ripete i due resize una volta sola: con un callback che
  fa scorrere il piano a ogni resize il bug resta. Un gestore `trap` che scrive sul piano in quei passi può
  scrivere sulla riga sbagliata. Se il secondo dei due resize fallisce per mancanza di memoria, il piano resta
  con una colonna in più e il metodo solleva `PlaneError`.
  Con `FadeContext` i colori restano legati alle righe in memoria: se il piano scorre dopo la fotografia, la riga
  nuova prende i colori della riga uscita. Limiti: restano sbagliati i resize che il C fa da solo su un piano che
  ha fatto scroll (lo stdplane quando il terminale cambia dimensione, un figlio con `resize: :maximize`, un blit
  `:pixel` su un piano esistente), e un piano con un bitmap non viene raddrizzato.
- `Direct#close` (e `#stop`) con `output:` su un file o su un `FILE*` non perde più il testo che codice C ha
  lasciato nel buffer dello stdout della libc, per esempio il `printf` di un'estensione nativa con lo stdout su una
  pipe o su un file (ICH-560). Per nascondere il reset di `ncdirect_stop` il wrapper fa puntare il fd 1 a `/dev/null`
  durante lo stop (ICH-222), e lo stop svuotava quel buffer a fd già spostato (`fbuf.h:321`). Ora il wrapper chiama
  `fflush(NULL)` prima di spostare il fd 1: il testo arriva allo stdout, in ordine, e il reset continua a non
  arrivare. Vale anche per lo stop dopo un init fallito. Limiti: se lo stdout rifiuta la scrittura (un fd non
  bloccante pieno, o un segnale durante la scrittura) quel testo si perde come prima; se lo stdout o un altro stream
  della libc è fermo, per esempio una pipe piena che nessuno legge, `close` aspetta senza rilasciare il GVL.
  `fflush(NULL)` svuota anche gli stream che `Direct` non usa, per esempio un `FILE*` di un'estensione nativa: se uno
  di loro rifiuta la scrittura, la libc può scartare il testo del suo buffer (misurato con glibc). Il layer
  FFI espone `fflush` della libc.
- `Direct#stream` con `blitter: :pixel` e frame di altezze diverse ha un esito definito (ICH-567): dopo un frame alto
  quanto lo schermo ogni frame successivo parte dalla riga 0 dello schermo, anche se è più basso e se il primo frame
  era partito da un'altra riga, sia sui terminali che scorrono dopo un bitmap sull'ultima riga sia sugli altri. Il
  codice non cambia: lo YARD descrive ora l'esito e le spec lo fissano sui due tipi di terminale. Non è garantito che
  i frame bassi tornino sulle righe del primo, perché `stream` non può sapere di quanto è scorso lo schermo. Lo YARD
  segnala anche un bug di notcurses 3.0.17, non aggirato: con il cursore sulla riga 2 un frame alto quanto lo schermo
  parte dalla riga 1 (`direct.c:452-455`).
- Un blit con il blitter `:pixel` su un piano esistente (`Visual#blit(plane:)` senza `child:`, `Visual.blit_rgba` e
  gli altri `Visual.blit_*`) non lascia più la metà sinistra di un glifo largo tagliato dal nuovo bordo destro
  (ICH-561). Dopo il blit il C riduce il piano alle dimensioni del bitmap (`visual.c:1127`): con `漢字ab` su un piano
  largo 10 e un bitmap largo 3 celle, la colonna 2 teneva la metà sinistra di `字`, e tolto il bitmap restava una metà
  orfana. Ora il wrapper svuota quella cella dopo il blit, anche se il blit solleva dopo aver ridotto il piano, con
  `y:` simbolico, su un piano che ha fatto scroll, su un piano che ha già un bitmap e su un piano che diventa 1x1. Se
  il callback di resize di un piano figlio riallarga il piano durante il blit, `Plane#resize`, `#resize_region` e
  `#resize_maximize` svuotano la metà tagliata prima di allargare. I
  glifi interi sotto il bitmap restano come prima (ICH-550). Con una libreria diversa dalla 3.0.17 la metà sinistra
  resta: la correzione legge le celle dai campi privati.
- `Plane#qrcode` con il cursore fuori da (0, 0) solleva `ArgumentError` prima della chiamata C, e non corrompe più
  la heap (ICH-542). `ncplane_qrcode` di notcurses 3.0.17 usa la posizione del cursore come indice del proprio
  buffer di pixel (`fill.c:612-616`): con il cursore in (0, 3) il processo si fermava con
  `malloc(): corrupted top size`. Da ogni posizione il C disegna comunque il codice da (0, 0) del piano. Muovi il
  cursore in (0, 0) prima della chiamata; per un codice in un'altra posizione disegnalo su un piano figlio
  (`create_child` con `y:` e `x:`). Il difetto si vedeva solo con notcurses compilato con libqrcodegen: la build di
  Arch Linux ha solo lo stub.
- `Notcurses::Direct` e `Notcurses::Context` con `output: nil` non fanno più fallire con `IOError` («stream closed in
  another thread») le operazioni sul fd 1 degli altri thread, su Ruby 3.1–3.4 (ICH-628). Il wrapper chiudeva l'IO
  del fd 1 preso in prestito per ripristinare il terminale all'uscita (ICH-576): nel thread interno dell'init, dopo
  il ritorno di `new`, oppure durante `new` con lo stdout su una pipe o su un file. Su quelle versioni `IO#close`
  interrompe chi usa lo stesso numero di fd, anche se il fd resta aperto: una scrittura su `$stdout` subito dopo
  `new` falliva, sul terminale sempre con Ruby 3.4 e quasi sempre con Ruby 3.1 e `$stdout.sync = true`. Ora il
  wrapper non chiude quell'IO; gli IO che apre davvero (`output:` uguale a un percorso, `/dev/tty`) si chiudono come
  prima.
- `Notcurses::Direct#close` non fa più fallire con `IOError` («stream closed in another thread») le scritture su
  `$stdout` degli altri thread, su Ruby 3.1–3.4 (ICH-630). Quando lo stdout non è l'output (per esempio con `output:`
  su un file), durante lo stop il wrapper sposta il fd 1 su `/dev/null` e poi lo rimette (ICH-222), e lo faceva con
  `IO#reopen`: su quelle versioni `IO#reopen` interrompe chi aspetta sullo stesso numero di fd. Con lo stdout su una
  pipe piena la scrittura in attesa falliva a ogni `close`, su Ruby 3.1 e 3.4. Ora il wrapper sposta il fd 1 con
  `dup2` della libc, che Ruby non vede. Il testo scritto durante lo stop si perde, come prima. Se il ripristino del
  fd 1 fallisce, `close` solleva `SystemCallError` e libera comunque il registro: prima restava occupato, e ogni
  `Direct.open` successivo sollevava `InitError`.
- `Notcurses::Direct` con `output: nil` non perde più il testo su un terminale lento quando stdout e stdin vengono
  dallo stesso `open`, come in un terminale normale (ICH-610). notcurses mette stdin in `O_NONBLOCK`, e il flag
  valeva anche per stdout: una `putstr` di 64 KB a 100 KB/s sollevava `DirectError` con 11–30 KB arrivati. Ora il
  wrapper riapre il terminale dello stdout con un `open` suo (`/proc/self/fd/1`, solo Linux) e lo chiude in `close`;
  se non può (tty di un altro utente dopo `su`, socket, macOS) spegne `O_NONBLOCK` sul fd 1 fino a `close`, anche
  sul fd 0 che lo condivide (su macOS non provato). La scrittura lunga ora aspetta il terminale (circa 500 ms per
  64 KB a 100 KB/s) tenendo il GVL. Cambia il comportamento: con il terminale riaperto il testo di `Direct` non
  passa più dallo stdout della libc, e un `$stdout.reopen` dopo l'init non sposta più l'output di `Direct`; in quel
  caso `close` porta il fd 1 su `/dev/null` durante lo stop, come con un output su file.
- `Notcurses::UI::LogView`: la riga non finita ha un limite in byte, `max_line_bytes:` di `LogView.new` (default
  65 536, minimo 4); oltre il limite i byte più vecchi escono, a partire da un inizio di carattere UTF-8 (ICH-230).
  Prima un produttore senza "\n" faceva crescere la riga senza limite, e ogni `append` costava di più: 4,7 s per il
  primo MiB in blocchi da 4 KiB, 14 s per il secondo; ora circa 0,6 s per MiB. "\r" sostituisce la riga, anche in
  una riga finita: resta l'ultimo pezzo non vuoto, quindi "10%\r20%\r30%" mostra "30%" invece di "10%?20%?30%". I
  "\r" in coda non cancellano niente: "\r\n" vale ancora "\n".
- `Notcurses::UI`: `Label`, `Button`, `TextInput`, `ListView`, `Dialog` e il titolo di `Container` controllano il
  testo anche con le regole di notcurses: un grapheme che notcurses 3.0.17 divide con un pezzo largo 0, come il
  keycap "1️⃣", solleva `ArgumentError` alla creazione e nei setter, con un messaggio che nomina il grapheme; in
  `TextInput` il tasto che lo completerebbe non viene inserito (ICH-232). Prima il controllo passava e il disegno
  scriveva "?". `LogView`, che mostra byte grezzi, lo mostra ancora come "?", e così anche un EGC lungo senza spazio
  nell'egcpool, invece di sollevare `PlaneError`.
- `Cell`: con un grapheme che notcurses 3.0.17 divide in più caratteri (bandiere, coniugati devanagari, hangul con
  i jamo L, V e T, keycap) le scritture con una cella sollevano `CellError` con i pezzi e con che cosa usare:
  `Plane#putstr` per i coniugati e le bandiere, la forma composta (`String#unicode_normalize(:nfc)`) per gli hangul
  (ICH-217). Prima il messaggio diceva solo "notcurses non accetta ... come un solo carattere". `Plane#set_base` con
  uno di quei grapheme solleva `CellError`: prima teneva in silenzio il primo pezzo (per esempio "🇮" di "🇮🇹").
  `Cell.new` non cambia: controlla con le regole di Ruby, perché senza un piano non sa come notcurses divide il
  grapheme. Lo YARD di `Cell` elenca i casi.
- `Plane#putstr`, `#putegc` e `#puttext`: con l'egcpool del piano pieno (16 MiB) un EGC di più di 4 byte solleva
  `PlaneError` con un messaggio che nomina l'egcpool e l'EGC (ICH-533). notcurses scrive gli EGC che entrano e si
  ferma lì; il glifo dove si ferma (che il C svuota prima di fallire) e il cursore tornano com'erano, quindi un solo
  EGC che non entra lascia il piano com'era. Un EGC che sovrascrive celle con EGC lunghi entra se
  il C, che prima libera quelle celle, trova spazio. Prima un EGC con segni combinanti sollevava `ArgumentError`
  ("notcurses non accetta"), come un testo non valido, anche quando il C l'avrebbe scritto; senza segni combinanti
  `putstr` e `puttext` sollevavano `PlaneError` senza nominare il pool, e `putegc` `CellError` ("divide in più
  caratteri"). Il controllo dei caratteri di larghezza zero, che carica i pezzi con `nccell_load`, usa un piano
  temporaneo quando il pool è pieno. I messaggi d'errore mostrano solo l'inizio e i byte di un EGC lungo.
- `Plane#putc`, `#hline`, `#vline`, `#box`, `#perimeter`, `#polyfill`, `#gradient` e `#set_base`: quando l'egcpool
  del piano (16 MiB) non ha spazio per un EGC di più di 4 byte, o per le copie che il C ne fa (una per la cella
  temporanea, una per la linea, una per cella scritta), sollevano `PlaneError` con un messaggio che nomina l'egcpool,
  e il piano, la cella base e il cursore restano com'erano (ICH-582). Prima della scrittura il wrapper la prova su
  una copia del piano (`ncplane_dup`). Prima le scritture con una `Cell` sollevavano `CellError` ("notcurses non
  accetta ... come un solo carattere"), come se la cella non fosse valida, con l'EGC intero nel messaggio, e `hline`,
  `vline` e `box` spostavano il cursore; con il pool quasi pieno il C cambiava il piano prima di fallire: celle
  scritte a metà, la cella di arrivo svuotata, la base persa, e linee e box lasciavano nel pool la loro copia di
  lavoro fino a `erase`. `set_base` con una bandiera seguita da segni combinanti teneva in silenzio il primo
  indicatore: ora solleva `CellError`, come con il pool vuoto; anche U+2028 e U+2029, che il C troncava a un byte
  rotto nella base, sollevano `CellError`. Le celle che notcurses divide davvero (bandiere,
  keycap) sollevano ancora `CellError`. I messaggi d'errore mostrano solo l'inizio e i byte di un EGC lungo.
- Un indicatore regionale da solo (un grapheme cluster con un solo indicatore, U+1F1E6..U+1F1FF) solleva
  `ArgumentError` in `Cell.new`, `Plane#putstr`, `#putegc`, `#puttext`, `#printf`, `#set_base`, `#gradient` e nel
  testo dei componenti di `Notcurses::UI` (ICH-586). notcurses 3.0.17 lo conta largo 1 colonna, mentre Ghostty 1.4
  e Kitty 0.51 lo disegnano largo 2: il testo dopo si spostava e le scritture successive lasciavano caratteri vecchi
  sullo schermo. Una bandiera (due indicatori) si scrive come prima: notcurses, Ghostty e Kitty la contano larga 2.
  Il messaggio di `CellError` per una bandiera in una `Cell` non dice più che molti terminali la disegnano più
  larga: lo fa solo un terminale che non raggruppa i grapheme, come libghostty-vt senza il modo 2027.
- `Reader#offer_input`: Backspace, Ctrl+U e Ctrl+W cancellano anche il carattere della colonna 0, ASCII o glifo
  largo (ICH-218). Prima il carattere restava, perché il C cancella scrivendo `""` e in colonna 0 la scrittura
  fallisce (`notcurses.c:1883`); il carattere successivo lo sovrascriveva. Ctrl+W si ferma ancora, come nel C, su un
  separatore in colonna 0 (per esempio uno spazio). Con `cursor: false` un reader non lascia più acceso il cursore
  del terminale: dopo ogni ridisegno, che il C fa accendendo il cursore nel campo, il wrapper rimette lo stato
  dell'ultima chiamata a `Context#cursor_enable` (anche la posizione) o `#cursor_disable`. Senza un tty il C non
  spegne il cursore. Con `cursor: true` il reader mostra il cursore nel campo, come prima.
- `Reader#offer_input`: dopo Backspace, Ctrl+U e Ctrl+W le metà destre dei glifi larghi rimasti nella vista hanno
  di nuovo la larghezza del glifo, e `reader.plane.at` su quelle celle restituisce il glifo (ICH-484). Prima il
  ridisegno del C, che non confronta la larghezza delle celle (`internal.h:1510-1523`), le lasciava larghe 0, e
  `plane.at` restituiva una cella vuota. `Reader#contents` era già corretto.
- `Reader#offer_input`: Backspace dopo un glifo largo porta il cursore sulla prima colonna del glifo, nella vista, nella
  copia nascosta e, con `cursor: true`, nel terminale (ICH-581). Prima il C cancellava le due metà del glifo ma
  lasciava i cursori sulla colonna della metà destra (`reader.c:263-265`): la scrittura dopo lasciava un buco nella
  riga (`"a漢"`, Backspace, `"c"`: celle `a`, vuota, `c`) e `contents` non lo mostrava. Vale anche sulle righe sotto la
  prima.
- `Reader` con `cursor: false`: dopo un reader con `cursor: true` rimette di nuovo il cursore del terminale come l'ha
  chiesto l'ultima chiamata a `Context#cursor_enable` (con la posizione) o `#cursor_disable`, o nascosto se non ce ne
  sono state (ICH-580). Prima il reader con `cursor: true` rendeva sconosciuto lo stato del cursore, e i reader con
  `cursor: false` non facevano nulla: il cursore restava acceso nel campo anche dopo `Context#cursor_disable`. Ora
  `Context` tiene separati lo stato chiesto dall'applicazione e quello noto del cursore del C, che serve solo a
  rendere idempotente `#cursor_disable` (che tollera ancora un cursore già nascosto dalla chiusura di un reader con
  `cursor: true`). Con un reader con `cursor: true` e uno con `cursor: false` aperti insieme decide l'ultima
  operazione. I reader con `cursor: true` non cambiano.
- `Context.new` e `Direct.new`: quando il rollback dell'init solleva (per esempio un errore dello stop), il chiamante
  riceve l'eccezione per cui `new` ha rinunciato: l'`Interrupt` del Ctrl-C, l'eccezione di un `Thread#raise` o
  l'`InitError` di un init NULL (ICH-577). Prima l'errore del rollback la sostituiva, e un `rescue Interrupt` attorno a
  `new` non scattava più. L'errore del rollback viene scartato, senza scrivere su stderr; registro, `FILE*`
  dell'output e `TERM` tornano a posto come prima.
- `Context.new` e `Direct.new` con un terminale che non risponde mai alle query dell'init: SIGTERM, un Ctrl-C o due
  Ctrl-C chiudono il processo in circa 2 secondi (ICH-576). Prima il processo restava vivo, e solo SIGKILL lo
  chiudeva: il C aspetta la risposta senza timeout (`pthread_cond_wait`, `in.c:2924-2925`), `new` aspettava il thread
  dell'init, e all'uscita Ruby aspettava lo stesso thread. Ora, dopo un segnale o un `exit` (anche da un gestore
  `trap` del segnale), `new` aspetta al più 2 secondi e poi esce con l'eccezione del segnale o la `SystemExit`; se il
  processo esce con l'init ancora fermo, l'hook `at_exit` del wrapper lo
  chiude senza aspettare gli altri thread, con la morte per il segnale (o lo stato di `exit`). Prima di uscire rimette
  il terminale come l'ha trovato l'init: echo e modo canonico, `O_NONBLOCK` del fd 0, la tastiera kitty e (`Context`)
  lo schermo alternativo. Con un terminale che risponde entro i 2 secondi non cambia nulla; oltre, un solo Ctrl-C si
  comporta come prima il secondo (`new` esce, e il contesto resta registrato fino alla risposta).
- `Direct#stream` con il blitter `:pixel` ridisegna ogni frame sulle righe del primo anche in fondo allo schermo
  (ICH-458). Prima un frame più basso dello schermo poteva finire sull'ultima riga (per esempio con il cursore in
  fondo: il C sposta in alto un frame che non entra sotto il cursore, `direct.c:442-448`); il C mandava poi una CUP
  alla riga sotto lo schermo (`direct.c:607-613`), e su un terminale che non fa scorrere lo schermo dopo un bitmap
  sull'ultima riga i frame dopo il primo partivano una riga più in alto: l'ultima riga del primo frame restava
  visibile. Ora, sui terminali con la grafica a pixel, prima di ogni frame `stream` fa posto sotto il cursore: il
  cursore scende di tante righe quante ne ha il frame (lo schermo scorre se serve) e risale. Il frame parte dalla
  riga del cursore e non finisce sull'ultima riga: sotto resta una riga libera, e l'esito è lo stesso sui terminali
  che fanno scorrere lo schermo dopo un bitmap sull'ultima riga e su quelli che non lo fanno (la posizione del
  cursore non li distingue: per questo `stream` non può lasciare un frame sull'ultima riga). `Direct#render_image` e
  `Frame#raster` non cambiano: lì un frame che non entra sotto il cursore finisce ancora sull'ultima riga.
  Il costo è di pochi byte per frame (un carattere VT per riga e una CUU), senza altre query al terminale.
  Un frame alto quanto lo schermo parte dalla riga 0 come prima, e sui terminali che scorrono dopo un bitmap
  sull'ultima riga lo schermo scorre ancora di una riga a ogni frame. Con i blitter a celle, e con `:pixel` su un
  terminale senza grafica a pixel, l'output non cambia. Lo stream va avviato con il cursore a inizio riga: con
  `align: :left` il primo frame parte dalla colonna del cursore e i successivi dalla colonna 0; in fondo allo schermo
  prima il C, spostando in alto il primo frame, lo riportava alla colonna 0. Se il cursore non si sposta per fare
  posto al frame o non risale sul frame precedente, `stream` solleva `DirectError`.
- `Direct#close` (e `#stop`) con `output:` su un file o su un `FILE*` non scrive più il reset di `ncdirect_stop`
  (`\e[39;49m\e(B\e[m`) sullo stdout del processo (ICH-222, `direct.c:841`): durante lo stop il fd 1 punta a
  `/dev/null`, poi torna com'era, anche con il fd 1 chiuso all'avvio o con `FD_CLOEXEC`, e con `$stdout` di Ruby
  chiuso o senza `flush`. Un altro thread che scrive sullo stdout durante lo stop perde quell'output; un
  processo figlio creato da un altro thread durante lo stop eredita il fd 1 su `/dev/null`. Se il fd 1 non si può
  spostare (per esempio senza descrittori liberi) il reset arriva sullo stdout come prima. Un fd 1 aperto in sola
  lettura non si sposta: se il terminale ha un reset il C non riesce a scriverlo e `close` solleva `DirectError`, come
  prima.
  `Direct::Frame#close` continua a non liberare la memoria del frame: in 3.0.17 non esiste un free sicuro
  (`free_plane` non è esportato, `ncplane_destroy` va in crash su un piano di `Direct`); lo YARD ne spiega il motivo.
- `Plane#qrcode` sopra una metà di un glifo largo non lascia più l'altra metà orfana (ICH-488): il C disegna il
  codice con il blitter `:half`, che scrive ogni cella da sola, come i blit di ICH-486. Controllato su una build di
  notcurses 3.0.17 con libqrcodegen: un codice dal cursore in (0, 0) che copre la metà sinistra lasciava la metà
  destra, e una scrittura larga successiva cancellava la prima cella della riga sotto. Ora l'altra metà diventa una
  cella vuota. Sulla build senza qrcodegen (quella di Arch Linux) la spec viene saltata.
- `Visual.from_palidx` ora dà ai pixel i colori della palette e `Visual#rotate` ai multipli di π/2 non perde più pixel
  (ICH-223):
  `ncvisual_from_palidx` di 3.0.17 ignora la palette, e `ncvisual_rotate` perde la prima riga e la prima colonna
  (confronta con `>` invece di `>=`, visual.c:746, anche a 0 radianti) e, con bordi trasparenti diversi sui lati,
  anche pixel opachi (ruota il riquadro dei pixel opachi attorno al suo centro e i pixel attorno al centro
  dell'immagine, visual.c:658-705: un 4x4 con 4 pixel opachi in basso a destra diventava un 2x2 senza pixel opachi).
  `from_palidx` costruisce i pixel RGBA in Ruby (RGB del canale, alpha 0 se `:transparent` altrimenti 255, bianco
  per il colore di default) e crea il visual come `from_rgba`; un indice >= `palette.size` solleva ancora
  `VisualError`, e una voce della palette con un indice di palette (`Channel.palindex`), che non ha un colore RGB,
  solleva `ArgumentError` (ICH-551). `rotate` ripete in Ruby l'algoritmo del C con le due correzioni, senza cambiare
  il puntatore del visual: il costo è proporzionale all'area (pixel letti e scritti in blocco da ICH-554, nella
  sezione «Modificato»). Un'eccezione asincrona
  (per esempio `Thread#raise`) arriva dopo la scrittura dei pixel: il visual è tutto ruotato o com'era.
- `Visual.blit_rgba`, `.blit_bgrx`, `.blit_rgb_loose`, `.blit_rgb_packed` e `Visual#blit` su un piano esistente
  sopra una metà di un glifo largo non lasciano più l'altra metà orfana (ICH-486): il C scrive ogni cella da sola, e
  una scrittura larga successiva vicino alla metà destra orfana cancellava la prima cella della riga sotto
  (sull'ultima riga scriveva fuori dal framebuffer). Ora l'altra metà diventa una cella vuota, come nei riempimenti
  di ICH-450, con ogni blitter di celle. Il controllo legge solo i glifi a cavallo dei lati del rettangolo del blit,
  che il wrapper calcola con `ncvisual_geom` (ICH-549): il costo è proporzionale alle righe del blit, non all'area
  del piano. Con `:braille`, che non tocca le celle con soli pixel trasparenti, legge anche i glifi dentro il
  rettangolo. Con un blitter che diventa `:pixel` il C non scrive celle e il wrapper non fa il controllo (ICH-550):
  i glifi larghi sotto il bitmap restano interi.
- Un gestore `trap` che chiude il contesto o il `Direct` e poi torna al codice interrotto non fa più usare al C un
  puntatore già liberato (ICH-464). Il segnale poteva arrivare fra `to_ptr` e la chiamata C, o fra due chiamate C con
  lo stesso puntatore (per esempio `ncpile_render` e `ncpile_rasterize` dentro `Context#render`: 37 crash su 80
  corse). Ora ogni metodo del wrapper che usa un puntatore C gira dentro `Notcurses::Guard.run` (349 metodi in 16
  file): `close` segna subito il contesto chiuso e rinvia lo stop alla fine dell'operazione interrotta, e la
  chiamata successiva solleva `ClosedError`. Un `close` durante l'attesa di `Context#get`, `#getvec` o `Direct#get`
  solleva `ClosedError` invece di `Errno::EBADF`. `Context#close` dentro un callback chiamato dal C (per esempio
  da un gestore `trap` durante il blocco di `Visual#stream` o un callback di resize) non solleva più `ContextError`:
  lo stop avviene alla fine dell'operazione. Anche `Visual#close` da un gestore `trap` rinvia `ncvisual_destroy` alla
  fine dell'operazione interrotta (per esempio `Visual#dims`); le operazioni in corso in altri thread non lo
  rinviano. Un'eccezione asincrona (un secondo Ctrl+C) dentro `close` prima dello stop, anche al ritorno di un metodo
  C, non lo fa più perdere: un `close` successivo o l'hook `at_exit` lo eseguono una volta sola. Lo stesso vale per
  `ncvisual_destroy`: un `Visual#close` successivo o il close del contesto la eseguono.
  Un controllo statico e un audit nella suite (`to_ptr` fuori dalla guardia) tengono la copertura completa. Restano
  documentati due limiti: il close di un piano o di un widget da un gestore `trap` non è rinviato (ICH-540), e un
  Fiber sospeso dentro un'operazione tiene lo stop in attesa (ICH-541).
- Chiudere il contesto, il `Direct` o un `Visual` mentre un altro thread è dentro `Visual#decode`, `#decode_loop`,
  `#stream`, `Visual.from_file`, `Direct#render_frame` o `Direct#stream` non libera più la memoria che il C sta usando
  (ICH-475). Prima l'hook `at_exit` o un `close` da un altro thread durante la chiamata C senza GVL davano SIGSEGV,
  SIGABRT o un blocco (`Visual#stream` all'uscita: 30 crash su 30). Ora `close` segna subito l'oggetto chiuso (le
  chiamate nuove sollevano `ClosedError`) e rinvia la chiusura fisica alla fine dell'operazione in corso, nel suo
  thread (`Notcurses::Guard`, `@api private`). `decode`, `decode_loop` e `from_file` non usano il contesto nel C:
  il contesto si ferma subito e il visual viene distrutto al ritorno della lettura; `from_file` solleva
  `ClosedError` e distrugge il visual appena creato. `Visual#stream` e `Direct#stream` si fermano al frame successivo.
  `Visual#stream` senza blocco fa in Ruby il lavoro di `ncvisual_simple_streamer` (render e attesa fino al frame),
  per controllare la chiusura a ogni frame. `Direct#stream` rilegge il puntatore a ogni frame. Un `Visual#close` da un
  altro thread durante il blocco di `stream` non solleva più `VisualError`: il controllo dei callback per
  `Visual#close` vale solo nel thread del callback.
- Dopo un `EventLoop#run` uscito con `:interrupt` per il Ctrl+C di kitty (`\e[99;5u`) o di xterm con modifyOtherKeys
  (`\e[27;5;99~`), un `run(no_linesigs: true)` non consegna più quel Ctrl+C a `on_key` (ICH-455). notcurses alzava il
  segnale e metteva anche il tasto in coda, e `run` usciva prima di leggerlo. Ora il thread di input di `run` legge il
  tasto prima di alzare il segnale: restano solo i tasti successivi, che arrivano al `run` dopo. Anche la ripetizione
  e il rilascio di un Ctrl+C tenuto premuto restano fuori dai `run` dopo, anche di un altro `EventLoop` o `App` sullo
  stesso contesto, dopo la pressione di un altro tasto di segnale e quando l'utente lascia Ctrl prima del tasto
  (ICH-537): il contesto ricorda ogni tasto di segnale tenuto premuto fino al suo rilascio
  (`Context#held_signal_keys`, nuovo, `@api private`).
- `EventLoop#run` segue ISIG del terminale anche per i tasti di segnale di kitty dopo uno `stty` (ICH-454).
  notcurses decide se alzare il segnale da un flag suo, che `stty` non cambia: dopo `stty -isig` un
  `run(no_linesigs: true)` usciva con `:interrupt` invece di consegnare Ctrl+C a `on_key`, e dopo
  `Context#linesigs_disable` e `stty isig` Ctrl+C non faceva niente. Ora `run` spegne all'avvio il flag di notcurses,
  se è acceso, anche con ISIG già spento, e decide solo da ISIG. Il wrapper tiene lo stato del flag
  (`Context#linesigs_flag?`, nuovo, `@api private`): `run` non chiama più `linesigs_disable` con il flag già spento,
  che con `loglevel: :warning` scriveva "linedisc signals already disabled" a ogni `run` dopo il primo (ICH-538).
  Con il flag già spento `run(no_linesigs: true)` spegne solo ISIG (`Context#isig_disable`, nuovo, `@api private`).
- `EventLoop#run` alza un solo segnale per ogni pressione di Ctrl+C, Ctrl+Z e Ctrl+\ di kitty (ICH-456). notcurses lo
  alzava anche per la ripetizione e il rilascio del tasto, anche dopo la fine di `run`: un Ctrl+C interrompeva due
  volte. Ora all'avvio `run` toglie il compito a notcurses (`Context#linesigs_disable`) e rimette ISIG com'era
  (`Context#isig_enable`, nuovo, `@api private`). Durante `run` un thread di input del contesto (`InputReader`,
  `Context#input_reader_start` e `#input_reader_stop`, nuovi, `@api private`) legge i tasti appena arrivano e alza il
  segnale alla pressione, subito anche mentre un handler, un timer o un blocco di `post` occupa il ciclo, e anche per
  Ctrl+C con CapsLock o NumLock (ICH-536); la ripetizione e il rilascio non alzano niente. Il thread legge la coda di
  notcurses a blocchi (`notcurses_getvec`, che notcurses permette in parallelo al render) e la tiene vuota: una
  raffica di 10000 tasti con il ciclo occupato, con la macchina scarica, non fa più perdere il Ctrl+C che la segue.
  Durante `run` `Context#get` e `#getvec` leggono gli eventi del thread, e `Key::EOF` resta disponibile a ogni
  lettura, come in notcurses. Un secondo Ctrl+C mentre `run` fa pulizia arriva alla fine della pulizia (`run` solleva
  `Interrupt`); anche su Ruby 3.1, 3.2 e 3.3, dove l'Interrupt di un segnale non si rimanda, perché la pulizia
  ricomincia e finisce (su queste versioni resta una finestra: vedi "Limiti noti", ICH-539). Limiti: il thread ha bisogno del GVL, quindi un handler che lo tiene ritarda il segnale (con più di 8192
  tasti nel frattempo notcurses scarta anche Ctrl+C); notcurses consegna gli eventi più lentamente di quanto li mette
  in coda: nelle prove, con la macchina scarica, 10000 tasti in un colpo non perdono niente; con altri processi che
  occupano la CPU anche il Ctrl+C dopo 10000 tasti si è perso, di rado, e con 20000-50000 tasti, sotto carico, in
  circa una corsa su sei. Durante `run` per attendere un tasto serve `Context#get` con un timeout, non
  `Context#inputready_fd`; dopo `run` il descrittore non segnala gli eventi già letti dal thread, e prima di attendere
  su di esso serve `Context#get(timeout: 0)`. Dopo `run` il flag di notcurses resta spento: fuori da `run` un Ctrl+C
  di kitty non alza segnali e arriva al `run` successivo; `Context#linesigs_enable` ridà il compito a notcurses. Con
  un contesto che scarta l'input (`drain_input: true`) `run` non legge i tasti e il compito resta a notcurses. Senza
  terminale (input da una pipe) notcurses non spegne il flag, e il limite resta.
- `Plane#merge_down` non copre più il glifo che in `src` segue una metà sinistra orfana di un glifo largo (ICH-532).
  Il wrapper riscriveva la metà sinistra come un glifo intero, e il glifo dopo spariva da `dst`. Ora, durante la
  fusione, il wrapper cambia la metà orfana in uno spazio con gli stessi stili e colori (`src` torna com'era dopo):
  `dst` mostra lo spazio e il glifo di `src`, anche largo o di più di 4 byte, con i colori composti come nelle altre
  celle. Se il glifo non entra nell'egcpool di `dst`, la fusione fallisce con `PlaneError` e `dst` non cambia.
- `Plane#rotate_cw`, `#rotate_ccw` e `#resize_region` (che non conserva niente) non perdono più la cella base con
  l'egcpool pieno (ICH-531). Durante la chiamata C il wrapper rilasciava l'EGC della base dal pool, e il C poteva
  usare quello spazio: dopo la chiamata la base non trovava posto, diventava vuota e l'errore di `ncplane_set_base`
  nascondeva quello del C. Ora l'EGC resta nel pool durante la chiamata. Se il C rifiuta la rotazione, la base resta
  com'era e il metodo solleva l'errore del C. Se il C fa il resize, la base torna prima del primo callback Ruby di
  resize di un figlio: un callback che riempie il pool vede fallire le sue scritture, non la base.
- `Plane#contents` legge gli EGC di più di 4 byte anche con l'egcpool del piano pieno (ICH-490). `ncplane_at_yx_cell`
  copia l'EGC nel pool (16 MiB) e fallisce quando non c'è spazio: `contents` sollevava `PlaneError` con il contenuto
  intatto. Ora legge quelle celle con `ncplane_at_yx`, che non usa il pool, come `Plane#at`. Un piano con un bitmap
  solleva ancora `PlaneError`.
- `Plane#at` solleva `PlaneError` su un piano con un bitmap (sixel o Kitty) invece di andare in SIGSEGV (ICH-493).
  Con Kitty il C libera la sequenza dello sprixel dopo il disegno e `ncplane_at_yx` fa `strdup(NULL)`. Lo stesso
  vale per sixel, dove `at` restituiva la sequenza di escape: come `Plane#contents`, il piano con un bitmap non si
  legge cella per cella.
- `Plane#resize_region` senza regione conservata (`keep_rows: 0`), `#rotate_cw` e `#rotate_ccw` non lasciano più la
  cella base su un egcpool liberato (ICH-489). notcurses svuota il pool quando il resize non conserva niente, ma la
  cella base tiene il suo offset: con un EGC di più di 4 byte (per esempio `👍🏽`) `Plane#base` andava in SIGSEGV. Il
  wrapper rimette la stessa cella base (EGC, stili e canali) dopo il resize.
- `Plane#merge_down` non lascia più in `dst` una cella rotta dopo una metà sinistra orfana di un glifo largo in
  `src` (ICH-530). notcurses lascia la cella a destra con `gcluster` 0 e la larghezza della cella di `src`; il
  wrapper cercava solo le metà destre con larghezza 0. Ora riscrive anche questa cella (il contenuto è quello di
  ICH-532). Prima la sequenza di scritture successiva su quella
  riga corrompeva l'heap (`free(): invalid pointer` in `Plane#close`).
- `Plane#merge_down`: il ripristino di `dst` (egcpool pieno) controlla dimensione, puntatore del pool e dimensione del
  pool in una sola espressione, subito prima di scrivere il framebuffer vecchio (ICH-529). Prima il controllo era un
  lambda con un ciclo: un gestore `trap` che ridimensionava `dst` fra il controllo e la scrittura faceva scrivere 288
  byte in un blocco da 64 (heap corrotto o SIGSEGV).
- `Plane#resize`, `#resize_region`, `#resize_maximize` e il controllo dei bordi prima delle scritture svuotano la
  metà di un glifo largo tagliato dal resize anche quando notcurses non riesce a rileggere il glifo. Con l'egcpool
  del piano pieno (16 MiB) `ncplane_at_yx_cell` fallisce sugli EGC di più di 4 byte: il wrapper ora legge quelle
  celle con `ncplane_at_yx`, che non usa il pool, e ne misura la larghezza. Prima la metà sinistra tagliata restava
  nell'ultima colonna, e la scrittura successiva su quella cella cancellava la prima cella della riga sotto o,
  sull'ultima riga, corrompeva l'heap; un glifo largo illeggibile rimasto intero nelle ultime due colonne perdeva
  invece la metà destra. Anche `#erase_region`, `#gradient`, `#gradient2x1` e `#polyfill` ora leggono quelle celle,
  e non svuotano più nel dubbio le due metà. La lettura vale solo con la libreria 3.0.17, perché il wrapper deve
  riconoscere i piani con un bitmap dai campi privati del piano C (ICH-487).
- `Plane#merge_down` rimette la metà destra anche ai glifi larghi di `dst` che notcurses non riesce a rileggere
  (egcpool di `dst` pieno, EGC di più di 4 byte): li legge con `ncplane_at_yx`, che non usa il pool, e li riscrive
  con gli stili e i colori della cella; se nemmeno la riscrittura riesce, le due metà diventano celle vuote. Stili,
  colori e cursore di `dst` non cambiano. Prima quei glifi restavano con la metà destra larga 0, e alcune sequenze
  di scritture cancellavano la prima cella della riga sotto o corrompevano l'heap (ICH-485).
- `Plane#resize_region` con `keep_x > 0` conserva gli EGC di più di 4 byte della regione (emoji con ZWJ o con un
  modificatore, lettere con più segni combinanti). Prima notcurses 3.0.17 ne rilasciava una parte dall'egcpool:
  quelle celle restavano vuote, `Plane#contents` sollevava `PlaneError`, e dopo altre scritture una cella poteva
  mostrare l'EGC di un'altra. Il wrapper fa il resize in due passi (prima con qualche riga vuota in più in alto,
  poi le toglie): quando serve, cioè con `keep_x + x_off > -y_off * cols`, i callback di resize dei figli vengono
  chiamati due volte (ICH-215). Su un piano che ha già fatto scroll i due passi conservano ogni riga, nel loro
  ordine.
- `Plane#duplicate` copia anche il flag `fixed` e l'allineamento verticale del piano: la copia di un piano creato
  con `fixed: true` non scorre più con il genitore, e `resize_realign` la riallinea come l'originale. Prima
  `ncplane_dup` di notcurses 3.0.17 li azzerava (ICH-216).
- `Plane#merge_down` ripetuto su un `dst` con EGC di più di 4 byte (emoji con un modificatore, lettere con più segni
  combinanti) lascia invariato il contenuto di `dst`. Prima notcurses 3.0.17 copiava a ogni merge quegli EGC
  nell'egcpool di `dst` senza rilasciare le copie vecchie: il pool cresceva fino al limite di 16 MiB, poi le celle
  di `dst` restavano vuote senza errore (ICH-482). Se durante una fusione le copie nuove non entrano nel pool (EGC di
  `dst` per più di circa 8 MiB), `merge_down` lascia `dst` com'era e solleva `PlaneError`.
- Le stringhe e i buffer allocati da notcurses (`Plane#at`, `Plane#name`, `Plane#as_rgba`, `Context#stats`,
  `Context#at`, `detected_terminal`, `Notcurses.hostname` e gli altri) si liberano con la `free` di notcurses. Prima
  il wrapper usava la `free` di glibc anche quando `LD_PRELOAD` mette un altro allocatore (jemalloc, tcmalloc,
  `libc_malloc_debug`), e il processo terminava con `double free or corruption` (ICH-449).
- `Plane#erase_region`, `#gradient`, `#gradient2x1` e `#polyfill` su una sola metà di un glifo largo svuotano anche
  l'altra metà, anche quando la chiamata C fallisce a metà (`PlaneError`). Prima la metà orfana restava, e una
  scrittura larga vicina cancellava la prima cella della riga dopo, o sull'ultima riga scriveva fuori dal piano e
  corrompeva l'heap (ICH-450). Se notcurses non riesce a leggere una cella (egcpool pieno), il wrapper la tratta come
  una possibile metà sinistra e, nel dubbio, svuota le due metà del glifo.
- Il controllo delle metà orfane dopo i resize fatti da notcurses vale per il piano C, non per il singolo `Plane`: un
  `Plane` preso in prestito (`tracked: false`) usa lo stato del `Plane` tracciato dello stesso piano, e senza un
  `Plane` tracciato controlla i bordi a ogni scrittura. Prima un glifo largo scritto da un secondo wrapper e tagliato
  da un resize del terminale sfuggiva al controllo del primo, e la sua scrittura successiva cancellava la prima cella
  della riga sotto o, sull'ultima riga, corrompeva l'heap (ICH-448).
- `Plane#merge_down` lascia in `dst` glifi larghi con la metà destra normale: `dst.at` sulla metà destra restituisce
  il glifo, e una scrittura su una delle due metà cancella il glifo intero, come su ogni altro piano; il cursore di
  `dst` non cambia, anche quando è a fine riga. Prima la metà
  destra restava con larghezza 0 (bug di notcurses 3.0.17): `at` restituiva la cella base, e alcune sequenze di
  scritture lasciavano una metà destra orfana, cancellavano la prima cella della riga sotto o corrompevano l'heap
  (ICH-481).
- macOS: `Context#close` rilascia il GVL durante `notcurses_stop`, che con `tcsetattr(TCSAFLUSH)` aspetta che il
  terminale legga l'output in coda. Prima un terminale servito da un thread dello stesso processo (per esempio un
  pty nei test) bloccava la chiusura per sempre. Un'eccezione asincrona (`Thread#raise`, `Timeout`) per il thread
  che chiude arriva dopo lo stop, e non lascia il terminale nel modo di notcurses. Su Linux la chiamata non cambia.
- `Visual.from_file`, `Visual#decode`, `Visual#decode_loop`, `Direct#render_frame`, `Direct#load_image`,
  `Direct::Image.new` e `Direct#stream` aprono e leggono il file con ffmpeg senza il GVL: con una FIFO, un URL o un
  file system lento gli altri thread Ruby girano. Prima una FIFO riempita da un thread dello stesso processo
  bloccava la chiamata per sempre (ICH-312). Un'eccezione asincrona (`Thread#raise`, `Timeout`, il kill di
  `FdPlane#close`) sveglia la chiamata e arriva al suo ritorno: `Visual.from_file`, `Direct#load_image` e
  `Direct::Image.new` liberano prima il visual o l'immagine creati dal C, con il file aperto (ICH-474); su Ruby 3.1,
  3.2 e 3.3 un Ctrl-C può ancora lasciarli allocati, e su ogni versione resta una finestra di un'istruzione al
  ritorno del metodo, a risorsa già consegnata.
- `require 'notcurses'` funziona anche dove il `types.conf` della gem ffi non ha `wchar_t` o `uintmax_t` (FreeBSD,
  NetBSD, OpenBSD, Linux i386, ppc64, riscv64 e s390x): prima sollevava `TypeError`. Anche `Direct#box` non dipende
  più dalla mappa globale dei tipi di ffi (ICH-313).
- `Context#close`, `Direct#close` e `Context#drop_planes`: un'eccezione durante la chiamata C (per esempio un
  Ctrl-C) lascia l'oggetto chiuso, i piani distrutti invalidi e il registro libero; prima l'hook `at_exit`
  richiamava lo stop su memoria liberata (SIGSEGV) (ICH-268).
- `Context#close` e `Direct#close` in un figlio creato con `fork` non chiamano notcurses: il figlio non ripristina
  più il terminale del padre e non si blocca nello stop (ICH-269).
- `Context#close` e `Direct#close` funzionano dentro un gestore `trap` (ICH-270).
- `fork` svuota prima il buffer dell'output di un `Direct` aperto: il testo non ancora svuotato non si duplica
  all'uscita del figlio (ICH-433).
- Un resize che taglia un glifo largo non lascia più una metà orfana sul bordo del piano: la scrittura successiva
  su quella cella cancellava una cella della riga vicina o corrompeva l'heap. Vale per `Plane#resize`,
  `#resize_region` e `#resize_maximize` e per i resize fatti da notcurses (stdplane quando il terminale si
  restringe, figli con `resize: :maximize`) (ICH-271).
- `Visual.from_plane` e `Plane#as_rgba` non vanno più in SIGSEGV con i blitter dei plot `:four_by_one` e
  `:eight_by_one` sui terminali con i quadranti (Kitty, Ghostty, rxvt): sollevano `ArgumentError`. Lo stesso vale per
  `Visual#blit`, `#geometry`, `#create_plane`, `#stream` e `Visual.blit_*`, che prima tagliavano l'immagine senza
  errore. `Plot` accetta ancora i due blitter (ICH-272).
- `Reader#offer_input` e `#write` scartano un carattere di larghezza zero (U+FE0F di "❤️", ZWJ, U+200B, un segno
  combinante isolato) sull'ultima colonna: prima il cursore andava oltre la riga, il testo successivo si perdeva e
  Backspace seguito da una freccia sinistra terminava il processo (asserzione di `ncreader_redraw`). Se il cursore
  della vista non torna al suo posto, i metodi del `Reader` sollevano `WidgetError` prima della chiamata C (ICH-273).
- `Reader#write` non perde più la parte dei grapheme che notcurses divide in più EGC (il keycap "1️⃣", le bandiere, i
  congiunti devanagari): scrive i pezzi uno alla volta, ciascuno in una cella (ICH-274).
- `Reader#contents` legge la vista con `Plane#contents`: `ncreader_contents` lasciava nell'egcpool della vista una
  copia di ogni EGC lungo a ogni chiamata, e dopo qualche decina di migliaia di letture `contents` sollevava
  `WidgetError`. Ora può sollevare `PlaneError` se la lettura di una cella fallisce (ICH-275).
- `Tree.new`, `Tabbed.new` e `Reel.new` sollevano `WidgetError` dentro un callback chiamato da notcurses, come gli
  altri widget, e lasciano il piano aperto: prima il blocco di un tablet poteva creare il widget su un figlio del
  piano del tablet, il reel distruggeva quel piano nello stesso ridisegno e la chiusura liberava i piani una seconda
  volta (abort) o lasciava il `Tabbed` su piani liberati (SIGSEGV, `ClosedError` in `Context#close`) (ICH-276).
- `MultiSelector#offer_input` solleva `WidgetError` prima della chiamata C se il piano del widget ha una sola riga:
  prima il disegno di notcurses girava circa 2^32 volte tenendo il GVL e il processo si bloccava (ICH-277).
- `EventLoop#run` (e quindi `UI::App`) ridisegna lo schermo dopo Ctrl+Z e `fg`: con il default
  `no_winch_sighandler: true` installa anche `trap('CONT')` e chiama `Context#refresh`, senza `on_resize` se le
  dimensioni non cambiano; prima il testo scritto dalla shell restava sullo schermo fino al resize successivo. Il
  YARD di `Context` e di `Key::SIGNAL` ora dice che quel flag toglie anche il gestore di SIGCONT di notcurses
  (ICH-278).
- `UI::TextInput` inserisce il testo digitato (`Input#eff_text`) e `EventLoop#on_key` confronta un carattere
  stampabile con quel testo: con il protocollo tastiera kitty (Kitty, Ghostty) Shift+1 inseriva "1" invece di "!" e
  attivava `on_key('1')` invece di `on_key('!')`. Il YARD di `Input#utf8` dice che è il tasto senza Shift, e quello
  di `on_key` il limite di Alt o Ctrl con Shift e un simbolo (ICH-279).
- `EventLoop#run` (e quindi `UI::App`) esce con `:interrupt` anche per il Ctrl+C di kitty con CapsLock o NumLock
  attivi, e alza SIGSTOP e SIGQUIT per Ctrl+Z e Ctrl+\: prima notcurses consegnava il tasto e il ciclo andava
  avanti. Con ISIG attivo questi tasti di kitty, e il Ctrl+C di xterm con modifyOtherKeys, non arrivano più a
  componenti, `on_key` e `on_input`, nemmeno l'evento che notcurses mette in coda per il Ctrl+C senza blocchi; i
  byte di controllo (0x03 da una pipe o con intr rimappato) restano tasti, anche con kitty (ICH-280).
- `UI::TextInput` scorre il testo anche per il grapheme sotto il cursore: un glifo largo dopo il cursore
  nell'ultima colonna restava tagliato, e Canc cancellava un carattere non visibile (ICH-281).
- `UI::LogView#append` accetta una stringa vuota: senza una riga non finita in attesa (vista nuova, dopo `clear` o
  dopo un `"\n"`) la riga non finita diventava `nil`, e da quel momento `append`, `lines`, il ridisegno e il layout
  del contenitore sollevavano `NoMethodError` (ICH-282).
- `UI::App`: un drag con BUTTON1..3 premuto non ripete più il clic. notcurses consegna il movimento come nuove
  pressioni dello stesso tasto: un `Button` chiamava il blocco a ogni cella e il focus passava a ogni componente
  attraversato. Ora una pressione con lo stesso tasto già premuto non cambia il focus e non arriva ai componenti come
  pressione: va a `Component#offer_drag` del componente della prima pressione (vedi «Aggiunto», ICH-457), poi a
  `on_input` se nessuno la consuma. Sulla console Linux (gpm, senza rilasci) ogni pressione resta un clic (ICH-283).
- `Direct#stream` disegna ogni frame sopra il precedente: con i frame più stretti del terminale prima saliva di una
  riga in meno, ogni frame scendeva di una riga, la prima riga dei frame precedenti restava sullo schermo e in fondo
  al terminale lo schermo scorreva a ogni frame (ICH-284). Con il blitter `:pixel` e un frame più basso dello schermo
  in fondo al terminale l'esito non dipende più dal terminale: vedi la voce di ICH-458.
- `Notcurses.strwidth` misura anche il testo dopo una sequenza ZWJ (U+200D): `"👩‍🚀abc"` vale 5 colonne, non 2. Il
  workaround del bug di notcurses 3.0.17, prima solo in `Plane#putstr`, ora vale per `Direct#putegc` (scrive solo il
  primo EGC, non anche il resto del testo), `Direct#print_aligned` (colonna e valore restituito giusti; `ArgumentError`
  per un carattere di controllo dopo la sequenza), `Plane#puttext` (una parola con ZWJ più larga del piano va a capo
  invece di sollevare `PlaneError`) e la UI, che taglia e allinea il testo con `strwidth`: una `Label` con
  `"👩‍💻 sviluppatrice molto brava"` e `size: 10` non solleva più `PlaneError` (ICH-285, ICH-286).
- `Tree#redraw` adatta i piani delle voci alla larghezza corrente dell'albero: dopo un `Plane#resize` in larghezza
  il blocco di disegno riceveva piani larghi come prima, e su un albero più stretto disegnava fuori dall'albero
  (ICH-287).
- `Tab#move(before:)` del primo tab mostrato verso il suo successore non ruota più l'intestazione: con A, B e C,
  `a.move(before: b)` lascia "A B C" invece di "B C A" (ICH-289).
- YARD di `ProgBar`: documentata la regola dei colori di notcurses 3.0.17 sulle dimensioni del piano. Su un piano
  largo 1 colonna, e senza UTF-8 anche alto 1 riga, sinistra e destra devono avere gli stessi colori, altrimenti
  ogni `progress=` solleva `WidgetError`; il comportamento non cambia (ICH-288).
- YARD di `Plot`: documentato il limite di notcurses 3.0.17 delle etichette di `label_ticks:`. Da circa 1,84·10^17
  in su, con `:uint64` e con `:double`, le etichette sono sbagliate ("184.47P" o "0.00", secondo la build di
  notcurses), mentre i campioni mantengono il loro valore; il comportamento non cambia (ICH-290).
- UI: un componente il cui disegno solleva durante la creazione si chiude, esce dal contenitore e dall'App, e il
  focus resta com'era; prima restava fra i figli e ogni layout successivo (un fratello nuovo, un resize) sollevava
  di nuovo. Un `Dialog` che fallisce alla creazione si chiude e il focus resta com'era; prima restava la finestra
  modale attiva. `Component#close` e `Dialog#close` tolgono il componente dal contenitore e dall'App anche se il
  ridisegno del focus solleva. I costruttori di `Container`, `Label`, `Button`, `TextInput`, `ListView`, `LogView` e
  `Dialog` rifiutano subito `channels:` e `focused_channels:` con lo sfondo `:highcontrast` (`ArgumentError`), anche
  per un widget nascosto; prima un `Container` senza titolo li accettava (ICH-291).
- `App`: un resize che nasconde tutti i componenti focusabili e un resize successivo che li mostra ridanno il focus
  al componente che lo aveva prima del resize (o al primo candidato visibile), prima degli handler di `on_resize`,
  anche se nel frattempo un dialogo si apre o si chiude; prima il focus restava a nessuno fino a Tab. Senza focus un
  tasto va alla radice attiva, così Esc chiude un `Dialog` aperto. Un `focus(nil)` esplicito resta anche dopo un
  resize (ICH-292).
- `Dialog`: ogni pulsante ha spazio per tutta l'etichetta; prima la riga si divideva in parti uguali e
  un'etichetta più lunga della media restava tagliata. La larghezza del dialogo non cambia (ICH-293).
- `Context#get`, `Context#getvec` e `Direct#get` sollevano `ArgumentError` per un `timeout` sopra 2147483647 secondi
  (2^31 - 1, circa 68 anni); prima un valore oltre `time_t` (per esempio `1e19` o `Float::MAX`) dava un `RangeError`
  non documentato durante l'attesa. `nil` resta il modo per attendere senza limite (ICH-294).
- `Context#getvec` legge a blocchi di 8192 eventi, la dimensione della coda di input di notcurses, finché la coda è
  vuota o `count` è raggiunto: prima `getvec(2**31 - 1)` chiedeva un buffer di 104 GiB, e a fine input un `count`
  grande costava secondi e centinaia di MB per un solo evento EOF. La memoria dipende dagli eventi letti, non da
  `count` (ICH-295).
- `EventLoop#every`: un timer il cui blocco solleva resta programmato e scatta ancora nel `run` successivo, fino a
  `Timer#cancel`; prima non scattava più, mentre `Timer#active?` restava true (ICH-296).
- `EventLoop#run` consegna subito i tasti che il run precedente ha lasciato in coda (uscito con `stop` o con
  l'eccezione di un handler): il primo giro non attende. Prima arrivavano solo con il tasto, il timer o il `post`
  successivo (ICH-298).
- `EventLoop#run` non solleva più `RangeError` con un timer dal ritardo enorme (`after(1e20)`, `after(Float::MAX)`,
  `every(1e20)`): l'attesa di un giro dura al massimo un giorno, e il timer resta attivo (ICH-299).
- `Input#utf8` e `Input#eff_text` restituiscono stringhe congelate: `ev.utf8 << ...` solleva `FrozenError`. Prima
  modificava l'evento, e da lì `to_ffi`, `==` e i predicati dei modificatori sollevavano `IndexError` (ICH-300).
- `Notcurses.accountname`, `.hostname`, `.osversion` e `detected_terminal` di `Context` e `Direct` restituiscono
  sempre UTF-8 valido: i byte non validi (per esempio un `LOGNAME` Latin-1) diventano U+FFFD. Prima la String non
  era valida, e `Plane#putstr` o una regex sollevavano `ArgumentError` (ICH-301).
- `Notcurses.metric`, `.si_prefix`, `.binary_prefix` e `.byte_prefix` sollevano `ArgumentError` per le coppie
  value/decimal che mandano in overflow `ncnmetric` (bug di notcurses 3.0.17, solo con `decimal` oltre
  (2^64 - 1)/base); prima restituivano cifre e prefisso sbagliati senza errore. L'intervallo di `decimal` non
  cambia (ICH-302).
- YARD di `Context#refresh` e `#create_pile`: il valore e le opzioni si riferiscono all'area di rendering (il
  terminale meno i margini), come `#dims`, non al terminale (ICH-303).
- Il gemspec e il `Gemfile` chiedono `ffi ~> 1.16` (prima `~> 1.15`): la suite usa `FFI::Library#attached_functions`,
  che esiste da ffi 1.16.0, e ffi 1.15.0 e 1.15.1 non cercano le librerie in `/opt/homebrew/lib` (ICH-305).
- README, esempio `Notcurses::UI`: il risultato si stampa dopo il blocco di `Context.open`; prima la riga finiva
  sullo schermo alternativo e la chiusura la cancellava (ICH-304).
- `Process.daemon` con un `Context` o un `Direct` aperto solleva `ContextError` o `DirectError` prima del fork, e il
  contesto resta aperto e usabile (ICH-441): chiudilo prima di `Process.daemon`. Prima il processo che aveva creato
  il contesto usciva dentro `daemon(3)` senza lo stop (`Process.daemon` non passa da `Process._fork`), e il
  terminale restava senza echo e in modo non canonico, con `Context` anche sullo schermo alternativo e con il cursore
  nascosto. L'errore arriva anche mentre un altro thread è dentro `Context.new` o `Direct.new`, con il terminale già
  nel modo dell'init. Senza un contesto aperto, o in un processo figlio creato con `fork`, `Process.daemon` non cambia.
- `Context.new` e `Direct.new` interrotti durante l'init non lasciano più il registro occupato né il contesto C attivo
  (ICH-226). Il thread interno dell'init esegue anche il rollback, e lo finisce dopo un secondo Ctrl-C e dopo un
  `Thread#kill` del thread che chiama `new`. Prima un secondo Ctrl-C mentre il terminale non aveva ancora risposto
  faceva uscire il rollback a metà: ogni init successivo sollevava `InitError`, e all'uscita il processo poteva
  terminare con SIGSEGV. Ora il secondo Ctrl-C fa uscire subito `new`, e fino al ritorno dell'init un nuovo init
  solleva ancora `InitError`; dopo il registro è libero. Un errore della chiamata C arriva al chiamante senza scrivere
  niente su stderr (prima il thread scriveva il proprio report), e il registro resta libero (prima restava occupato).
  Un'eccezione asincrona subito dopo l'apertura di `output:` non lascia più aperto il file. Resta una finestra di
  un'istruzione al ritorno di `new`, a contesto già adottato: il contesto resta aperto e registrato, e lo chiude
  l'hook `at_exit`.

### Known limitations

- notcurses 3.0.17 si blocca quando una lettura dell'input finisce a metà di un carattere UTF-8 di più byte:
  `Context#get`, `Direct#get` ed `EventLoop#run` non ricevono più input, e `Context#close` e `Direct#close` non
  ritornano. Succede con stdin sul terminale (per esempio un incolla lungo di testo non ASCII) o rediretto senza
  `/dev/tty`. Il wrapper non lo può evitare: il limite è nello YARD e nel README, e la correzione è proposta a
  notcurses ([PR #2954](https://github.com/dankamongmen/notcurses/pull/2954)) (ICH-463).
- Su Ruby 3.1, 3.2 e 3.3 `Thread.handle_interrupt` non rimanda l'Interrupt di un segnale (lo rimanda da Ruby 3.4).
  Due segnali, il secondo consegnato in pochi passi di codice, possono saltare una parte della pulizia (ICH-539).
  In `EventLoop#run`, un secondo segnale dopo l'interruzione della pulizia, prima che ricominci, fa uscire `run` con
  i passi rimasti da fare: i trap di WINCH e CONT, i pipe di risveglio, ISIG o IXON e `running?`, che resta true (un
  nuovo `run` dello stesso ciclo solleva `Error`). In `Context#close` durante `run`, lo stesso caso nell'attesa del
  thread di input fa uscire `close` prima dello stop: il contesto resta aperto, e un `close` successivo completa lo
  stop. Nelle prove con 200 segnali a 0,2 ms di distanza la finestra non si è mai vista. Il limite è nello YARD.

## [0.1.0] - 2026-10-27

Prima versione. Binding completo di notcurses 3.0.17.

### Added

- **Layer FFI raw** (`Notcurses::FFI`): mappatura 1:1 dell'API C di `notcurses.h` e `direct.h`. 385
  `attach_function` (373 di notcurses, 12 della libc), 248 funzioni `static inline` e macro reimplementate in Ruby,
  27 struct, 6 enum, 343 costanti. Le funzioni che aspettano il terminale rilasciano il GVL (`blocking: true`).
- **Wrapper Ruby idiomatico:** `Context`, `Plane`, `Cell`, `Channel` e `Channels`, `Input` e `Key`, `Palette`,
  `Pixel`, `Stats`, `Visual`, `Direct`, `FdPlane`, `Subprocess` e i widget C (`Selector`, `MultiSelector`, `Menu`,
  `Reader`, `Reel`, `Tabbed`, `Tree`, `Plot`, `ProgBar`). Ogni puntatore C ha un distruttore (`close` o `destroy`),
  ogni errore C diventa un'eccezione della gerarchia `Notcurses::Error`, le opzioni con un default sono keyword
  arguments.
- **`Notcurses::UI`:** ciclo degli eventi (`EventLoop`: `post`, `stop`, timer, `on_key`, `on_input`, `on_resize`),
  `App` con focus, mouse e dialoghi modali, widget composti in Ruby (`Container`, `Label`, `Button`, `TextInput`,
  `ListView`, `LogView`, `Dialog`).
- `EventLoop#run` e `App#run` accettano `no_flow_control:` (Ctrl+S e Ctrl+Q arrivano come tasti) e `no_linesigs:`
  (Ctrl+C, Ctrl+Z e Ctrl+\ arrivano come tasti).
- `examples/demo.rb`: prova manuale di `Notcurses::UI` su un terminale vero.

### Known limitations

- Diversi bug di notcurses 3.0.17 sono aggirati nel wrapper; alcune funzioni C non sono offerte perché non
  funzionano in 3.0.17 (per esempio `ncpile_render_to_buffer` e `ncpile_render_to_file`).
- notcurses non è thread-safe: un contesto va usato da un solo thread alla volta.
- Provato solo su Linux x86_64. macOS non è provato; Windows non è supportato.

[Unreleased]: https://github.com/ichelema/notcursesruby/compare/v0.2.1...HEAD
[0.2.1]: https://github.com/ichelema/notcursesruby/compare/v0.2.0...v0.2.1
[0.2.0]: https://github.com/ichelema/notcursesruby/compare/v0.1.0...v0.2.0
[0.1.0]: https://github.com/ichelema/notcursesruby/commits/master
