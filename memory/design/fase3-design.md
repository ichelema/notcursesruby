# Fase 3 — design: ciclo degli eventi, focus, resize e widget composti

- Data: 2026-10-26.
- Stato: **approvato** e implementato (commit `6c55106`…`692c455`). Il testo descrive il framework di oggi, con le
  aggiunte dei lotti successivi (scheduler, `queue_limit:`, drag). Le scelte D1–D7 sono nella sezione 9; le altre
  decisioni prese durante l'implementazione sono nel codice e in [lezioni.md](../conoscenza/lezioni.md).

## Principi

1. Le classi nuove usano l'API pubblica della Fase 2 e non chiamano funzioni C: da `Notcurses::FFI` usano solo
   costanti (`NCKEY_MOD_*`, `ISIG`).
2. Un solo thread chiama notcurses: quello che esegue `run`, più il thread di input del
   contesto, che durante `run` legge i tasti (sezione 1). Gli altri thread e i `trap` passano dal ciclo con `post`.
3. I widget composti sono Ruby puro sopra `Plane`, come `Reel`. A ogni layout ridisegnano tutto dal proprio stato:
   non dipendono dal contenuto di un piano dopo un resize (bug `logrow`) e non copiano celle fra piani, come fa
   `ncreader_redraw` ([bug-notcurses.md](../conoscenza/bug-notcurses.md), tabella «Widget A»).
4. Le opzioni con un default sono keyword (regola 7). `spec/notcurses/api_spec.rb` controlla per riflessione anche il
   modulo nuovo.

## 0. File e namespace

Tutto sta in `Notcurses::UI` (D1): il modulo separa il framework Ruby dai wrapper degli oggetti C della Fase 2.

| File | Contenuto |
| --- | --- |
| `lib/notcurses/ui.rb` | modulo `Notcurses::UI`, `require` dei file sotto |
| `lib/notcurses/ui/event_loop.rb` | `EventLoop`, `Timer` |
| `lib/notcurses/ui/scheduler.rb`, `task.rb`, `job.rb` | `Scheduler` (Fiber scheduler di `run`), `Task` (`EventLoop#async`), `Job` (`EventLoop#background`): sezione 5 |
| `lib/notcurses/ui/app.rb` | `App` |
| `lib/notcurses/ui/component.rb` | modulo `Component`, costanti `FOCUSED_CHANNELS` e `FIELD_CHANNELS`, helper privato `Text` (controllo, taglio e a capo del testo) |
| `lib/notcurses/ui/container.rb` | `Container` |
| `lib/notcurses/ui/label.rb`, `button.rb`, `text_input.rb`, `list_view.rb`, `log_view.rb`, `dialog.rb` | i widget |
| `examples/demo/app.rb` | prova manuale su un terminale vero (D4) |

`lib/notcurses.rb` richiede `notcurses/ui` dopo gli altri file.

## 1. Ciclo degli eventi: `EventLoop`

`EventLoop` possiede il ciclo: attende l'input, i blocchi degli altri thread e i timer, consegna gli eventi e rende
lo schermo al massimo una volta per giro. Si usa da solo (applicazioni senza widget) oppure attraverso `App`, che ne è
una sottoclasse.

```ruby
Notcurses::Context.open do |nc|
  ev = Notcurses::UI::EventLoop.new(nc)
  ev.on_key('q') { ev.stop }
  ev.on_resize { |rows, cols| relayout(rows, cols) }
  ev.every(1) { |timer| clock.redraw }
  Thread.new { data = fetch; ev.post { show(data) } }
  reason = ev.run # :stop, :eof o :interrupt
end
```

| Metodo | Thread | Effetto |
| --- | --- | --- |
| `new(context, queue_limit: nil)` | ciclo | nessuna risorsa: il pipe di risveglio nasce in `run`; `queue_limit:` limita la coda di `post` (ICH-231) |
| `run(no_flow_control: false, no_linesigs: false, max_fps: 60)` → Symbol | ciclo | esegue il ciclo fino a `stop`, `Key::EOF` o `Interrupt`; le keyword (IXON, ISIG, render al secondo con un task pronto) sono nello YARD di `EventLoop#run` |
| `stop` → self | qualsiasi, anche un `trap` | `run` esce alla fine del giro, senza leggere altri eventi |
| `post(&block)` → self | qualsiasi, anche un `trap` | il blocco gira nel thread del ciclo, nell'ordine di arrivo |
| `try_post(&block)` → Boolean | qualsiasi, anche un `trap` | come `post`, ma con `queue_limit` e la coda piena non accoda e restituisce false (ICH-231) |
| `async(&block)` → Task | ciclo | un Fiber dello scheduler di `run`: attende I/O, `sleep`, Queue senza fermare il ciclo (sezione 5) |
| `background(job, *args, on_error: nil, &block)` → Job | ciclo | `job.call(*args)` in un Ractor; il blocco riceve il risultato nel thread del ciclo (sezione 5) |
| `after(seconds, &block)` → Timer | ciclo | blocco una volta, dopo `seconds` |
| `every(seconds, &block)` → Timer | ciclo | blocco ogni `seconds` |
| `on_key(key, ctrl: false, alt: false, shift: false, &block)` → self | ciclo | tasto globale (D5); il blocco riceve l'`Input` |
| `on_input(&block)` → self | ciclo | input non consumato da nessun altro passo |
| `on_resize(&block)` → self | ciclo | nuove dimensioni del terminale `(rows, cols)` |
| `dispatch(input)` → Boolean | ciclo | consegna un `Input` come se arrivasse dal terminale (eventi sintetici, test) |
| `running?` → Boolean | ciclo | true durante `run` |
| `Timer#cancel` → self, `#active?`, `#interval` | ciclo | ferma il timer; `interval` è nil per `after` |

Gli handler sono blocchi che ricevono i valori già esistenti: `Input`, `(rows, cols)`, `Timer` (D2).

Il ciclo non aspetta direttamente `Context#inputready_fd`: `run` avvia `Context#input_reader_start` e attende il pipe
del lettore Ruby, che legge dal C e filtra i tasti di segnale anche quando un handler è impegnato. Il lettore non parte
con `drain_input`. Lo studio ICH-600 tiene questo percorso: lo scheduler dei Fiber non lo cambia.

### Un giro del ciclo

```text
run
  ├─ prepara: IXON e ISIG secondo no_flow_control e no_linesigs, pipe di risveglio (IO.pipe), trap('WINCH') e
  │           trap('CONT') se il contesto non ha il gestore di notcurses, thread di input
  │           (Context#input_reader_start, salvo drain_input), render iniziale, Scheduler come Fiber scheduler
  │           (se non c'è già quello di un run esterno)
  └─ cycle, finché non c'è uno stop (il primo giro non attende):
       1. IO.select([input, risveglio] + gli IO dei task, timeout = select_timeout: 0 con un resize da
          applicare, blocchi in coda o un task pronto, altrimenti la scadenza del prossimo timer)
       2. svuota il pipe di risveglio
       3. step: resize segnalato dal trap → handle_resize → Context#refresh → handler di resize
       4. read_input: Context#get(timeout: 0) fino a nil
            Key::EOF → stop (:eof);  Key::RESIZE → passo 3;  altro → dispatch
       5. run_posted: blocchi di post presenti all'inizio del passo
       6. run_timers: timer scaduti, per scadenza
       7. Scheduler#resume_ready: riprende i task la cui attesa è finita
       8. render_frame, se c'è stato lavoro dall'ultimo render (resize, eventi, blocchi, timer o task) e, con un
          task ancora pronto, se è passato 1/max_fps dall'ultimo render
  ensure: toglie lo scheduler, cancella i job, ferma il thread di input, ripristina i trap, chiude i pipe,
          rimette IXON e ISIG
```

Fatti del C che il ciclo rispetta (verificati in `notcurses/src/lib/in.c` e con esperimenti):

- Ogni `notcurses_get` svuota tutto il pipe di prontezza, anche se in coda restano altri eventi (`in.c:2751-2757`). Il
  passo 4 legge quindi fino al primo `nil`: altrimenti gli eventi rimasti aspetterebbero l'input successivo.
- A fine stdin il thread di input scrive un byte sul pipe e `get` restituisce `Key::EOF` senza svuotarlo
  (`in.c:2610-2616`, `2700-2707`): dopo l'EOF il fd resta leggibile per sempre, quindi il ciclo si ferma.
- Con `drain_input: true` il fd diventa leggibile a fine stdin, ma `get` solleva sempre `InputError` (provato su
  `/dev/null`). Il ciclo non ascolta l'input di un contesto che scarta l'input: lo sa da `Context#drain_input?` (D6).
- `render` e `refresh` leggono le nuove dimensioni del terminale e ridimensionano lo stdplane
  (`notcurses_resize_internal`, `render.c:62-117`).

Uscita e errori:

- `run` restituisce `:stop`, `:eof` oppure `:interrupt` (D7). `Interrupt` arriva solo se `run` gira nel thread
  principale: con il default `no_quit_sighandlers: true`, Ctrl-C diventa `Interrupt` nel thread principale.
- Un'eccezione in un blocco esce da `run` dopo la pulizia (pipe chiuso, trap ripristinato); il contesto lo chiude
  `Context.open` come sempre.
- `run` dentro `run` dello stesso ciclo solleva `Notcurses::Error` (un `run` di un altro `EventLoop` in un handler è
  permesso e usa lo scheduler del run esterno: [studio-fiber.md](studio-fiber.md), D7); `run` con il contesto chiuso
  solleva `ClosedError`. Se un blocco chiude il contesto, il ciclo esce alla fine del giro senza render.

Timer: orologio `CLOCK_MONOTONIC`. Per `every` la scadenza successiva è la precedente più l'intervallo; se il ciclo è
in ritardo di più di un intervallo, i giri persi saltano (nessuna raffica). A pari scadenza vale l'ordine di creazione.

`post`: `Queue#push` più un byte sul pipe con `write_nonblock(exception: false)`. Dentro un `trap` `Queue#push` e
`write_nonblock` funzionano, `Mutex` no (provato su Ruby 4.0.7 e 3.1.7): il ciclo non usa lock. Il passo 5 esegue solo
i blocchi presenti all'inizio del passo, quindi un blocco che si ripubblica non ferma il ciclo. Un `post` fatto quando
`run` non gira resta in coda e parte al `run` successivo. Con `queue_limit:` (ICH-231) la coda è una
`SizedQueue`: la scelta e i suoi limiti sono in [lezioni.md](../conoscenza/lezioni.md), «Scelte di design chiuse».

## 2. Focus e consegna degli eventi: `App`

`App < EventLoop` aggiunge i componenti, il focus e le finestre modali.

```ruby
text = Notcurses::Context.open do |nc|
  app = Notcurses::UI::App.new(nc)
  form = Notcurses::UI::Container.new(app.root, border: true, title: 'Accesso')
  Notcurses::UI::Label.new(form, text: 'Nome:', size: 1)
  name = Notcurses::UI::TextInput.new(form, size: 1)
  Notcurses::UI::Button.new(form, 'Entra', size: 3) { app.stop }
  app.on_key('x', ctrl: true) { app.stop } # Ctrl+Q non arriva: il terminale lo usa per il controllo di flusso
  app.run
  name.text
end
puts text # dopo il blocco: la chiusura esce dallo schermo alternativo
```

| Metodo | Effetto |
| --- | --- |
| `new(context, queue_limit: nil)` | crea `root`: un `Container` verticale grande quanto lo stdplane; `queue_limit:` come in `EventLoop.new` |
| `closed?` → Boolean | true dopo `close`, o se il contesto è chiuso |
| `root` → Container | radice dei componenti |
| `focused` → Component, nil | componente con il focus |
| `focus(component)` → self | dà il focus (nil = nessuno); `ArgumentError` se il componente non è focusabile, non è visibile o sta fuori dalla finestra modale aperta |
| `focus_next`, `focus_prev` → Component, nil | ordine di Tab e Shift+Tab, circolare |
| `component_at(y, x)` → Component, nil | componente sotto il punto (coordinate dell'area di rendering) |
| `dispatch(input)` → Boolean | consegna con il focus (sotto) |
| `close` → nil | chiude finestre modali e `root`; idempotente |

**Chi ha il focus.** Un solo componente alla volta, o nessuno. Il primo componente focusabile e visibile che nasce
nella radice attiva prende il focus, se nessuno lo ha. Quando il componente con il focus si chiude o diventa
invisibile (spazio esaurito, sezione 4), il focus passa al successivo. Se nessun candidato è visibile, il focus resta a
nessuno e `App` lo ridà dopo un resize o una chiusura al componente che lo aveva perso (se è aperto, visibile e nella
radice attiva), altrimenti al primo candidato visibile. Un `App#focus(nil)` esplicito resta dopo layout e resize
finché un componente non prende il focus (`App#restore_focus`). Dentro un `Dialog` aperto non vale: `App` lo salva
all'apertura e lo rimette alla chiusura.

**Ordine di Tab e Shift+Tab.** L'ordine dell'albero dei componenti, in profondità (pre-order), dalla radice attiva:
la finestra modale in cima, se c'è, altrimenti `root`. Dentro un contenitore conta l'ordine di creazione. Contano
solo i componenti focusabili e visibili.

**Componenti non focusabili.** `Container` (anche `Dialog`), `Label` e `LogView`. `Button`, `TextInput` e `ListView`
sono focusabili.

**Consegna di un evento** (`dispatch`):

```text
mouse   → component_at(y, x) nella radice attiva
            pressione di BUTTON1..3 su un componente focusabile → focus
            offer_input al componente, poi ai contenitori sopra di lui
drag    → (pressione o rilascio di un tasto già premuto) componente della prima pressione
            movimento: offer_drag, rilascio: offer_input, poi ai contenitori sopra di lui; focus invariato
tastiera → offer_input al componente con il focus (alla radice attiva se nessuno lo ha), poi ai contenitori sopra;
            un rilascio non arriva ai componenti
non consumato → on_key (il primo che corrisponde) → Tab / Shift+Tab → on_input
```

La risalita si ferma alla radice attiva: da una finestra modale un evento non arriva ai componenti sotto.
`dispatch` restituisce true se un componente, un tasto `on_key` o Tab lo ha consumato.

**Mouse.** `component_at` scende la pila dello stdplane dall'alto (`Context#top`, `Plane#below`) e prende il primo
piano che contiene il punto (`Plane#translate_abs`) e che appartiene, da sé o con l'antenato più vicino, a un
componente visibile della radice attiva. I piani che non sono di un componente non fermano la ricerca. Gli eventi del
mouse arrivano solo dopo `Context#mice_enable`, che serve un tty e l'applicazione chiama da sé; gli eventi sintetici
(`Input.synthesize(Key::BUTTON1, y:, x:)`) funzionano anche su `/dev/null`.

**Drag del mouse** (cattura del puntatore, ICH-457). notcurses 3.0.18 perde il bit del movimento (`in.c:610-620`):
il movimento con un tasto premuto arriva come una nuova pressione dello stesso tasto.

- `App` tiene in `@held` i tasti BUTTON1..3 premuti, ognuno con il componente della sua prima pressione (ICH-283).
  Una pressione con il tasto già premuto va a `Component#offer_drag` di quel componente e dei suoi contenitori
  (default false), il rilascio a `offer_input`; gli altri componenti non li vedono e il focus non cambia. Un
  movimento che nessuno consuma arriva a `on_input`.
- Se il componente si chiude, si nasconde o esce dalla radice attiva (un `Dialog` aperto), o se la pressione non cade
  su un componente, il resto del drag, rilascio compreso, va solo a `on_input`, anche se il componente torna visibile
  prima del movimento dopo. `App#release_capture` fa cadere la cattura subito: lo chiamano `Component#layout(0, 0)`,
  prima del resize del piano (che può sollevare), e `release_focus` (componente chiuso); l'apertura di un `Dialog` fa
  lo stesso.
- `App` ricontrolla il componente (`visible?` e `in_tree?`) prima di ogni passo della risalita: il movimento e il
  rilascio si fermano se un callback fa cadere la cattura, anche se poi la ripristina. Il rilascio tiene la sua
  cattura in un elenco dei rilasci in consegna, dove `release_capture` e l'apertura di un `Dialog` la trovano
  (ICH-659).
- Ogni pressione ha una cattura sua (`App::Capture`, ICH-658). La cattura nasce prima del cambio di focus della
  pressione ed è pronta solo alla fine: se il ridisegno solleva, il tasto resta premuto senza cattura. L'apertura di
  un `Dialog` e `release_capture` la fanno cadere anche durante il ridisegno; un rilascio e una pressione mandati dal
  ridisegno creano un'altra cattura, che resta. Il movimento sale solo finché il tasto ha la stessa cattura.
- Se alla fine del cambio di focus il componente non è più visibile o nella radice attiva, la pressione e il resto del
  drag vanno solo a `on_input`: la cattura cade anche se il componente torna visibile.
- Il rilascio libera il tasto prima dei callback: una pressione che mandano è un clic nuovo. Un rilascio perso costa
  un clic. Sulla console Linux (gpm, senza rilasci) il drag non si riconosce.
- Scartati: un predicato sull'evento dentro `offer_input` (ogni widget deve ignorarlo; `ListView` accetterebbe un
  indice negativo) e l'evtype `:repeat` (vuol dire autorepeat della tastiera).

**Cursore del terminale.** Prima del render `App` chiede `focused.cursor` (posizione nel piano del componente, o nil)
e chiama `Context#cursor_enable` o `#cursor_disable` solo quando la posizione cambia. Senza un tty
`cursor_disable` solleva `ContextError` (provato): `App` lo ignora.

**Finestre modali.** Un `Dialog` aperto diventa la radice attiva: focus, Tab e mouse restano dentro il dialogo. I
tasti `on_key` restano attivi. Alla chiusura il focus torna al componente che lo aveva prima.

## 3. Resize

Modalità A, default (`no_winch_sighandler: true` del `Context`): durante `run` il ciclo installa `trap('WINCH')`. Il
gestore imposta un flag e scrive sul pipe di risveglio; il ciclo chiama `Context#refresh`, poi il layout. Alla fine di
`run` il ciclo ripristina il gestore precedente.

Modalità B (`no_winch_sighandler: false`): il ciclo non tocca SIGWINCH (un `trap` sostituirebbe il gestore C di
notcurses) e reagisce a `Key::RESIZE`. Limite del C: notcurses mette `Key::RESIZE` in coda solo quando il suo thread
di input elabora altro input (`in.c:2439-2445`); il resize arriva quindi con il tasto successivo. Il ciclo sceglie la
modalità da `Context#no_winch_sighandler?` (D6).

In entrambe le modalità il ciclo chiama gli handler solo se `refresh` restituisce dimensioni diverse dalle
precedenti. `App` esegue prima `root.layout(rows, cols)` e il layout delle finestre modali (che si ricentrano), poi
gli handler `on_resize`.

Ctrl+Z e fg: nella modalità A `run` installa anche `trap('CONT')`, con le stesse regole di WINCH (notcurses senza il
proprio gestore non ridisegna dopo la ripresa): il ciclo chiama `Context#refresh` e gli handler di resize partono solo
se le dimensioni sono cambiate. Nella modalità B arriva `Key::SIGNAL` a `on_input`. notcurses 3.0.18 non gestisce
SIGTSTP (YARD di `EventLoop`, «Ctrl+Z e fg»).

Limiti del C, nello stato di oggi:

- un `Reader` ridimensionato solleva `WidgetError`: dentro un'applicazione va ricreato in `on_resize`. L'intestazione di
  `Tabbed` segue il resize dopo `Tabbed#redraw` (ICH-220). I widget composti non usano i widget C;
- dopo uno scroll `Plane#resize` e `Plane#duplicate` tengono l'ordine delle righe (`logrow`, ICH-214); i casi che
  restano, per esempio il resize dello stdplane o di un figlio `resize: :maximize`, sono in
  [bug-notcurses.md](../conoscenza/bug-notcurses.md), «Bug noti non aggirati». I componenti ridisegnano comunque tutto a
  ogni layout e non fanno mai scorrere i propri piani, e `LogView` tiene il testo in Ruby.

## 4. Widget composti

### Protocollo: modulo `Component`

Ogni widget composto include `Component` (che include `Resource`). Un componente ha un piano proprio, figlio del piano
del contenitore (o dello stdplane per `root` e `Dialog`), creato con `Plane#create_child` e distrutto con
`Plane#close`.

| Metodo | Scopo |
| --- | --- |
| `app`, `parent`, `context` | applicazione, contenitore (nil per `root` e `Dialog`), contesto |
| `plane` | piano del componente; `ClosedError` se il componente è chiuso |
| `offer_input(input)` → Boolean | gestisce l'evento; true se lo consuma. Default false |
| `offer_drag(input)` → Boolean | gestisce un movimento del drag partito sul componente (cattura del puntatore, sezione 2); true se lo consuma. Default false |
| `focusable?` | default false |
| `focused?`, `focus` | true se ha il focus; `focus` lo chiede ad `App#focus` |
| `visible?` | false se il contenitore non gli ha dato spazio (o se non lo è un antenato) |
| `layout(rows, cols)` → self | ridimensiona il piano e ridisegna; con 0 righe o colonne nasconde il componente |
| `redraw` → self | cancella il piano e ridisegna dallo stato; `App` lo chiama quando cambia il focus |
| `cursor` → [y, x], nil | posizione del cursore del terminale quando il componente ha il focus. Default nil |
| `close` → nil | idempotente: chiude i figli, toglie il componente dal contenitore (che rifà il layout) e da `App`, chiude il piano |

Niente metodi di notifica `focus`/`blur`: `App` chiama `redraw` sul componente che perde e su quello che prende il
focus, e ogni componente disegna lo stato di focus da `focused?`. `focus` chiede il focus, come `Element#focus` del
DOM.

Costruzione: `Classe.new(parent, ..., size: nil, weight: nil)`. `parent` è un `Container`, o l'`App` per `root`;
`Dialog.new(app, text:, ...)` non ha `size:` né `weight:`, perché si centra da sé. `size:` è la dimensione fissa lungo
l'asse del contenitore (righe in uno verticale, colonne in uno orizzontale); `weight:` è la quota dello spazio
restante (default 1). Il componente nasce già disposto: il contenitore rifà subito il layout. I lettori interni si
chiamano `layout_size` e `layout_weight` (`@api private`), perché `size` nei widget navigabili (`Tree`, `Tabbed`,
`Reel`) è il numero di elementi, non lo spazio assegnato dal contenitore. I rilasci dei tasti non arrivano ai
componenti, quelli del mouse sì; i widget ignorano i rilasci anche quando li ricevono da `offer_input`.

Un componente nascosto (0 righe o colonne) ha il piano 1×1 spostato fuori dallo schermo: niente disegni sovrapposti
quando il terminale è troppo piccolo; Tab e mouse lo saltano.

Ciclo di vita: `App` si registra nel contesto con il meccanismo dei figli adottati (`Context#adopt`, `@api private`),
quindi `Context#close` chiama `App#close` prima di `notcurses_stop`. `App#close` chiude dall'alto: finestre modali, poi
`root`; ogni contenitore chiude i figli prima del proprio piano, senza rifare il layout. Dopo `App#close` tutti i
componenti risultano chiusi.

Componenti dell'utente: una classe che include `Component`, chiama `attach_component!(parent, size:, weight:)` alla
fine di `initialize` e implementa il disegno privato `draw`. Lo YARD di `Component` ha un esempio.

### Widget (D3)

| Widget | Descrizione | Base |
| --- | --- | --- |
| `Container` | figli in righe (`direction: :vertical`) o colonne (`:horizontal`), con `size:` o `weight:`; bordo e titolo facoltativi (`border:`, `title:`) | piani figli |
| `Label` | testo statico, una riga per `"\n"`, tagliato alla larghezza; `align:`, `styles:`, `channels:`; non focusabile | `putstr` |
| `Button` | etichetta su una riga colorata, con 3 spazi per lato (meno in un piano stretto), senza bordo: crema su grigio, su rosa e sottolineata con il focus (stile dei pulsanti di Lip Gloss); Invio, Spazio o clic chiamano il blocco | `putstr` |
| `TextInput` | campo di testo a una riga: inserimento, Backspace, Canc, frecce, Home, Fine, scorrimento orizzontale, glifi larghi; Invio chiama il blocco | Ruby (non `Reader`) |
| `ListView` | elenco con selezione e scorrimento: frecce, PgUp, PgDn, Home, Fine, rotella, clic; Invio chiama il blocco | Ruby (non `Selector`) |
| `LogView` | ultime righe di un testo che cresce (`append`), tenute in Ruby (`max_lines:`, default 1000; `max_line_bytes:`, default 65 536, con «\r» che sostituisce la riga) e tagliate alla larghezza; accetta byte grezzi; durante `run` ridisegna una volta per render; non focusabile | Ruby |
| `Dialog` | finestra modale centrata: titolo, testo (a capo sulle parole), pulsanti; Esc chiude con nil | `Container` + `Button` |

`LogView` è la destinazione dei dati di `FdPlane` e `Subprocess` dentro un layout (D3). `append` accetta anche i byte
grezzi del thread di lettura: tiene da parte la riga non finita (anche un carattere UTF-8 spezzato fra due blocchi) e
ripulisce il testo solo al disegno, e solo per le righe visibili (UTF-8 non valido e caratteri di controllo diventano
`?`, TAB diventa spazi). Le righe stanno in Ruby: il piano non scorre mai, quindi un resize non incontra il bug
`logrow`.

Perché `TextInput` e `ListView` in Ruby (D3): `Reader` non scorre in orizzontale (con `HORSCROLL` due glifi larghi
terminano il processo) e solleva `WidgetError` dopo un resize;
`Selector` decide da sé le dimensioni del proprio piano, non cancella voci (`ncselector_delitem` va in segfault) e con
un genitore troppo piccolo distrugge il piano. Dentro un layout che si ridimensiona i due widget C andrebbero ricreati
a ogni resize.

Colori: ogni widget ha `channels:` (colori normali) e i focusabili anche `focused_channels:`, con default leggibili su
sfondo chiaro e scuro (`ListView` usa `focused_channels:` per la voce selezionata).

Testo: `Label`, `Button`, `TextInput`, `ListView`, `Dialog` e il titolo di `Container` controllano il testo alla
creazione e, dove ci sono, nei setter. `Text.check!` applica le regole di `Plane#putstr` (niente TAB, caratteri di
controllo, U+2028/U+2029, caratteri di larghezza zero o indicatori regionali isolati) e per il testo non ASCII usa
`Plane#check_text!`: così un errore esce subito e non durante un layout successivo. `LogView` riceve byte qualsiasi e
al disegno scrive `"?"` per un grapheme che notcurses divide diversamente da Ruby.

## 5. Thread

- Solo il thread che esegue `run` chiama notcurses, tranne il thread di input del contesto, che durante `run` legge i
  tasti con `notcurses_getvec` e alza i segnali di Ctrl+C, Ctrl+Z e Ctrl+\ anche con un handler impegnato (D1 di
  [studio-fiber.md](studio-fiber.md)). `App`, i componenti, `on_*`, `after` ed `every` si usano dal thread del ciclo (o
  prima di `run`). Il ciclo non aggiunge lock e il wrapper non serializza i metodi (regola 3): lo dice il YARD di
  `EventLoop`.
- `post`, `try_post` e `stop` sono gli unici metodi per gli altri thread e per i `trap`.
- Un timer è una scadenza controllata a ogni giro: il timeout di `IO.select` è il tempo che manca al primo timer.
- `trap('WINCH')` e `trap('CONT')` impostano un flag e scrivono sul pipe; non chiamano notcurses.
- Task e job: durante `run` il ciclo è anche il Fiber scheduler del thread. `EventLoop#async` crea un `Task` (un Fiber
  che attende I/O, `sleep`, Queue senza fermare il ciclo) e `EventLoop#background` esegue un calcolo in un Ractor
  (`Job`) e consegna il risultato con la coda di `post`. Il design e le misure sono in
  [studio-fiber.md](studio-fiber.md) e [studio-ractor.md](studio-ractor.md); i limiti e gli esempi nello YARD di
  `EventLoop`. Il render rilascia il GVL mentre scrive il frame, e i task restano fermi fino alla fine del render:
  [studio-gvl.md](studio-gvl.md).
- `FdPlane` e `Subprocess` restano come nella Fase 2; il loro blocco gira nel thread di lettura e passa i dati al
  ciclo con `post`, di solito verso un `LogView`:

  ```text
  thread di lettura ── post { log.append(bytes) } ──► Queue + 1 byte sul pipe ──► IO.select ──► passo 5
  ```

  ```ruby
  log = Notcurses::UI::LogView.new(app.root, weight: 1)
  Notcurses::Subprocess.new(log.plane, 'ping', '-c', '3', 'localhost') do |_s, bytes|
    app.post { log.append(bytes) unless log.closed? }
  end
  ```

  `FdPlane` e `Subprocess` attivano lo scrolling del piano ricevuto e non ci scrivono: `LogView` scrive ogni riga in
  una posizione esplicita, quindi il piano non scorre. Un blocco già in coda dopo `LogView#close` trova `closed?`. Senza
  `queue_limit:` la `Queue` non ha limite: un produttore più veloce del ciclo la fa crescere (documentato); con il
  limite il thread di lettura attende quando la coda è piena.

## 6. Test

| Spec | Contenuto |
| --- | --- |
| `spec/notcurses/ui/event_loop_spec.rb` | contesto di test su `/dev/null` (input scartato: il ciclo non ascolta l'input): `post` da un altro thread sveglia il ciclo, `stop` da un thread e da un `trap`, `after`/`every`/`cancel` e il loro ordine, un render per giro (`Context#stats.renders`), eccezioni dei blocchi, `run` annidato, `on_key` (Ctrl con le maiuscole di notcurses, Shift+Tab, rilasci ignorati), `trap('WINCH')` installato e ripristinato |
| `spec/notcurses/ui/app_spec.rb` | `dispatch` con `Input.synthesize`: focus iniziale, Tab e Shift+Tab, risalita ai contenitori, precedenza di `on_key`, mouse (`component_at` con piani sovrapposti), finestra modale, chiusura del componente con il focus, cursore |
| `spec/notcurses/ui/scheduler_spec.rb`, `task_spec.rb`, `background_spec.rb` | lo scheduler dei Fiber di `run`, `EventLoop#async` e `Task`, `EventLoop#background` e `Job` |
| `spec/notcurses/ui/container_spec.rb`, `label_spec.rb`, `button_spec.rb`, `text_input_spec.rb`, `list_view_spec.rb`, `log_view_spec.rb`, `dialog_spec.rb` | layout (dimensioni e posizioni dei piani), disegno (`Plane#contents`, `Plane#at`), input, ciclo di vita, glifi larghi, byte grezzi e UTF-8 spezzato (`LogView`) |
| `spec/integration/ui_pty_spec.rb` | ciclo completo in un processo figlio con un pty, come `pty_spec.rb`: tasti veri (testo, Tab, Invio), clic e drag SGR, resize con `winsize` e SIGWINCH, dati di un `FdPlane` e di un `Subprocess` passati con `post`, Ctrl-C (`:interrupt`), EOF (`:eof`), `no_flow_control` e `no_linesigs`, protocollo kitty (testo con Shift, Ctrl+C come segnale), resize con il gestore SIGWINCH di notcurses |

## 7. Cambi all'API della Fase 2

| Cambio | Perché |
| --- | --- |
| `Context#drain_input?` (nuovo) | il ciclo non deve leggere l'input di un contesto che lo scarta (`get` solleva `InputError`) |
| `Context#no_winch_sighandler?` (nuovo) | il ciclo installa `trap('WINCH')` solo se notcurses non ha il proprio gestore |

Decisione D6: predicati in `Context`. L'alternativa scartata erano due keyword di `EventLoop.new`
(`input:`, `trap_winch:`) da tenere coerenti a mano con le opzioni del contesto.

La regione condivisa vale per `Visual.from_plane` e `Plane#as_rgba` (`y:`, `x:`, `rows:`, `cols:`). `Visual#blit`,
`#geometry` e `#create_plane` tengono `begy:`, `begx:`, `leny:`, `lenx:` in pixel (`0` = fino al bordo), perché la
scelta riguardava le regioni lette da un piano.

## 8. Limiti e cose escluse

- `run` gira nel thread principale per ricevere `Interrupt`; in un altro thread Ctrl-C arriva al thread principale.
- Con `no_winch_sighandler: false` il resize arriva con il tasto successivo (limite del C, sezione 3).
- Esclusi: i widget C della Fase 2 come componenti (si ospitano in un componente dell'utente), `TextArea` a più righe,
  temi globali, scorciatoie per contenitore, incolla con bracketed paste.
- `post` senza limite di coda, salvo `queue_limit:` (sezione 5).

## 9. Decisioni

| Id | Scelta | Decisione | Alternativa scartata |
| --- | --- | --- | --- |
| D1 | Namespace | `Notcurses::UI` | tutto in `Notcurses` |
| D2 | Handler | blocchi con i valori esistenti (`Input`, `rows, cols`, `Timer`) | classi evento dedicate (`KeyEvent`, `MouseEvent`, `ResizeEvent`) |
| D3 | Widget | i 6 della sezione 4 in Ruby, più `LogView` | sopra `Reader` (più righe) e `Selector`; un sottoinsieme |
| D4 | Esempio per la prova manuale | `examples/demo/app.rb` | nessun esempio |
| D5 | Notazione dei tasti | keyword: `on_key('c', ctrl: true)`, `on_key(Key::TAB, shift: true)` | stringhe: `on_key('Ctrl+C')`, `'Shift+Tab'`, `'F5'` |
| D6 | Stato del contesto | `Context#drain_input?` e `#no_winch_sighandler?` (cambio della Fase 2) | keyword `input:` e `trap_winch:` di `EventLoop.new` |
| D7 | Ctrl-C | `run` restituisce `:interrupt` | `run` rilancia `Interrupt` dopo la pulizia |

Regole di `on_key` (D5): il blocco scatta per le pressioni e le ripetizioni, non per i rilasci. `key` è un carattere
(String di un codepoint) o un Integer (codepoint o costante `Key`). Con `ctrl: true` una lettera ASCII corrisponde
anche in maiuscolo, perché notcurses consegna Ctrl+c come `'C'` con Ctrl (`in.c:490-498`, `load_ncinput`). Shift
conta solo per i codici non stampabili (Tab e Shift+Tab sono diversi: notcurses consegna Shift+Tab, `kcbt`, come
`'\t'` con Shift, `in.c:190`); per un carattere stampabile è già nel carattere (`'Q'`). CapsLock e NumLock non
contano; Meta, Super e Hyper devono mancare.
