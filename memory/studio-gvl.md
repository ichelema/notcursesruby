# Studio ICH-602 — rilascio del GVL nelle scritture sul terminale

- Data: 2026-11-28. Base: `master` `386b237`. Branch: `improvments/ICH-602-opus`.
- Stato: implementato da ICH-609 (lotto 21, PR #50), ICH-611 (lotto 22, PR #51), ICH-610 (lotto 23, PR #52) e
  ICH-612 (lotto 25, PR #54). Le sezioni 1–7 sono lo studio e il design di partenza; il codice finale è descritto nelle
  sezioni 8–10, che prevalgono dove si contraddicono.
- Perimetro (scelta dell'utente del 2026-11-28): tutte le scritture sul terminale, anche quelle di `Direct`.
- Prototipo e misure: `benchmark/gvl/` (`term.rb`, `run.rb`, `app.rb`, `facts.rb`, `facts_app.rb`, `scroll.rb`,
  `scroll_app.rb`; uso nell'intestazione di ogni file). `gate.rb` ha solo i contatori della porta di
  `lib/notcurses/guard.rb` (sezione 8). Nello studio nessun cambio in `lib/`: il modo `blocking` ridichiara le funzioni
  C con `blocking: true` solo nel processo figlio del prototipo.
- Macchina a 4 core, ffi 1.17.4, Ruby 3.1.7, 3.4.12 e 4.0.7 (come eseguirli: [comandi.md](comandi.md)). Terminale
  finto in un processo separato, schermo 200x60, che legge a velocità fissa dopo l'init
  ([prestazioni.md](prestazioni.md), «Metodo»).

## 1. Risposta breve

- Su un terminale lento il problema è più grande di quanto misurato il 2026-11-24. Un render a 100 KB/s dura circa
  120 ms e ferma tutti i thread Ruby. Con render continui un thread di I/O resta fermo fino a 1,4–1,5 s su Ruby 3.4.12
  e 4.0.7, dove fa solo 2 giri in 20 render: fra due render quasi non prende il GVL (fatto 11).
- **Aspettano il terminale solo le scritture di un frame intero** (render, refresh, e una riga che fa scorrere lo
  stdplane) **e le scritture lunghe di `Direct`**. Le escape brevi (cursore, mouse) aspettano solo con il buffer del
  pty già pieno (fatto 15); lo stop non aspetta (sezione 2).
- `blocking: true` porta la pausa degli altri thread a 1,1 ms, ma da solo lascia scrivere un altro thread sulla pila
  durante il render, contro la man page e contro la promessa dello YARD di `FdPlane` (fatto 1).
- La proposta è una **porta esclusiva in `Guard`**: una chiamata rilascia il GVL solo se nessun altro thread è dentro il
  wrapper, e intanto gli altri aspettano all'ingresso di `Guard.run`. Il prototipo regge sul wrapper vero, con
  `trap`, `Thread#raise`, callback e `close`, e costa circa 0,1 µs su `Plane#move_cursor` (fatto 14). Un `Monitor` non va bene:
  è di un Fiber e non si prende in un `trap` (fatti 5, 12).
- Il costo del rilascio: con un thread Ruby che calcola, la chiamata torna solo al turno del GVL. In `EventLoop` con la
  porta i render al secondo calano del 17–54%, e un ciclo di render stretto passa da 7–8 a 100 ms per frame (fatto 11).
  I task di `app.async` restano fermi durante il render (fatto 2).
- Lo studio ha trovato un difetto a parte: `Direct` con stdout che condivide il file aperto di stdin perde i dati su un
  terminale lento (fatto 8).

## 2. Misure (`run.rb`)

Mediane di 30 ripetizioni (più 3 scartate), intervallo fra le tre versioni di Ruby. «Pausa» è la pausa più lunga di
un altro thread che fa `sleep 0.001` in un ciclo: 1,1 ms è il passo del ticker, cioè nessuna pausa. Il modo
`blocking` ridichiara con `blocking: true` la funzione FFI della riga.

| Operazione | Percorso | Byte | Durata a 100 KB/s | Pausa oggi | Pausa con `blocking: true` |
| --- | --- | --- | --- | --- | --- |
| `Context#render`, schermo tutto cambiato (`ncpile_rasterize`) | A1 | 12415 | 118–122 ms | 119–122 ms | 1,1–1,6 ms |
| `Context#refresh` (`notcurses_refresh`) | A1 | 12416 | 119–121 ms | 119–122 ms | 1,1–1,5 ms |
| `Plane#putstr` di una riga con `"\n"` sullo stdplane che scorre (`ncplane_putegc_yx`) | A3 | 12221 | 119–121 ms | 119–121 ms | 1,1 ms |
| `Direct#putstr` di 64 KB (`ncdirect_putstr`) | D | 65863 | 497–579 ms | 497–579 ms | 1,1–1,7 ms |
| `Direct#putstr` di 12 KB | D | 12060 | 0,2 ms | 1,1 ms | 1,1 ms |
| `Context#cursor_enable` subito dopo un frame | B | — | 0,0–0,1 ms | 1,1 ms | 1,1 ms |
| `Context#mice_enable` subito dopo un frame | C | — | 0,0 ms | 1,1 ms | 1,1 ms |

- A 1 MB/s le stesse operazioni durano un decimo: render, refresh e la riga che scorre 8–12 ms di pausa oggi, 64 KB di
  `Direct` 50 ms; con `blocking: true` la pausa è 1,1 ms in tutti i casi. Senza limite il render dura 0,6 ms.
- **La durata non cambia con `blocking: true`, cambia solo chi aspetta**: oggi aspettano tutti i thread Ruby, con
  `blocking: true` solo il thread che scrive.
- La durata a 100 KB/s è di solito 120–124 ms; alcune ripetizioni durano circa 78–80 ms (1–5 su 24 nella review), nei
  due modi. La causa probabile è il buffer del pty del kernel, che accetta i byte a blocchi (sezione 3, fatto 3), ma
  nessuno script la prova. Le tabelle danno la mediana.
- `cursor_enable` e `mice_enable` subito dopo un frame non aspettano perché il buffer del pty ha ancora spazio per
  qualche escape. Con il buffer pieno aspettano come il frame (fatto 15).
- `Direct#putstr` di 12 KB non aspetta; 64 KB aspettano dentro `putstr`, non nel `flush` (0,0 ms). Perché il kernel
  accetti più byte da `Direct` che da `Context` non è provato (sezione 5).
- La misura del 2026-11-24 in [prestazioni.md](prestazioni.md) (131,7 ms, massimo 201 ms) veniva da uno script non
  committato; queste la sostituiscono.

### Percorsi di scrittura (inventario dal C)

| Percorso | Scrittura C | Funzioni FFI senza `blocking: true` (esempi) | Aspetta il terminale |
| --- | --- | --- | --- |
| A1 frame intero | buffer `nc->rstate.f`, poi una `blocking_write` (`render.c:1361`, `fbuf.h:271-297`: `write` più `poll` senza timeout, ripete su `EINTR` e `EAGAIN`) | `ncpile_rasterize`, `notcurses_refresh`, `ncpile_render_to_file` | sì |
| A2 frame dal C | `notcurses_render` chiamata dal C (`notcurses.c:1807-1808`, `fade.c:142-148`) | `ncplane_scrollup` sullo stdplane, le fade senza fader | sì (non misurato nello studio; misurato nella PR #50) |
| A3 frame dentro una scrittura | ogni a capo sullo stdplane che scorre chiama `notcurses_render` dentro `ncplane_put` (`notcurses.c:1978-1981`) | le 14 `ncplane_put*` e le 36 inline di `inline_reimpl.rb` | sì |
| B escape breve | `fbuf_finalize`/`fbuf_flush` (`fbuf.h:302-329`) | `notcurses_cursor_enable`, `ncdirect_set_fg_rgb`, `ncdirect_set_styles` | solo con il buffer del pty pieno (fatto 15) |
| C escape breve | `tty_emit` (`internal.h:1087-1096`) | `notcurses_cursor_disable`, `notcurses_mice_enable`, schermo alternativo | solo con il buffer del pty pieno (fatto 15) |
| D stdio di `Direct` | `fputs` sul `ttyfp`, buffer 1024 byte a righe (`termdesc.h:258-275`) | `ncdirect_putstr`, `ncdirect_putegc`, box e linee | sì, oltre il buffer del kernel |
| E `fflush` | `fflush(ttyfp)` | `ncdirect_flush`, `ncdirect_clear`, cursore di `Direct` | al più 1024 byte |
| F stop | `tcsetattr(TCSAFLUSH)` (`notcurses.c:147`) | `notcurses_stop` (con `blocking` solo su macOS), `ncdirect_stop` | no su Linux (fatto 9) |

Le funzioni che hanno già `blocking: true` e scrivono sono gli init, `ncvisual_stream`, i cursori, `readline`,
`render_image` e `raster_frame` di `Direct`. Stato che `ncpile_rasterize` legge o scrive per tutta la chiamata, non solo
nella `write`: `nc->rstate.f` (può spostarsi con `mremap`), `nc->lastframe` e `nc->pool` (li tocca anche
`ncpile_render` di un'altra pila: `render.c:1572`, `1579`), `pile->crender`, gli egcpool dei piani della pila
(`postpaint` legge l'EGC dal piano sorgente: `render.c:453`), gli sprixel. Man page: «It is not safe to render a pile
while concurrently modifying that pile» (`notcurses(3)`); `notcurses_get` può girare in parallelo al render
(`notcurses_input(3)`); `notcurses_direct(3)` non dice niente sui thread.

## 3. Fatti trovati (`facts.rb`)

Uguali su Ruby 3.1.7, 3.4.12 e 4.0.7, salvo dove è scritto. Velocità 100 KB/s, salvo i fatti 5–7, 10, 12 e 13. Gli
intervalli sono quelli osservati nelle corse dello studio e della review, non limiti.

1. **Con `blocking: true` il blocco di un `FdPlane` scrive sulla pila mentre il render è nel C**: 1995–2147 `putstr`
   del blocco iniziano dentro 20 render (con 2 ms di margine dalla chiamata C), su 2062–2221; oggi 0. Nessun crash
   in queste prove, ma la man page lo vieta, e lo YARD di `FdPlane` promette oggi che il blocco
   e le chiamate C del thread principale non si sovrappongono.
2. **I task di `app.async` restano fermi per tutto il render anche con `blocking: true`; i thread no**: con un ciclo
   che fa un render a ogni giro, la pausa massima di un task è 147–150 ms con `blocking: true`, quella di un thread
   10,7–11,7 ms (p95 1,1 ms). Oggi tutti e due si fermano: task 148–224 ms; il thread su Ruby 4.0.7 fino a 793 ms,
   con 5 giri in 3 s (su 3.1.7 e 3.4.12 25–27 giri, come il task).
3. **Un'eccezione asincrona durante il render non taglia il frame.** Un `Thread#raise` 20 ms dopo l'inizio:
   - con `blocking: true` e con la porta (modo `gate`, sezione esclusiva in `handle_interrupt(Object => :never)`) il
     `rescue` arriva a 20,4–20,6 ms, il render non torna normalmente (torna in 0–1 ripetizioni su 10), il frame arriva
     intero al terminale (12415 byte) e il render dopo riesce (10 su 10). Il meccanismo, con `strace` nel modo
     `blocking`: il SIGVTALRM con cui Ruby sveglia il thread interrompe la `write` quando il kernel ha già preso 12288
     byte su 12411; `blocking_write` scrive i 123 che mancano nello spazio libero e torna; il resto è nel buffer del
     pty. Nel modo `gate` la chiamata torna allo stesso istante, quindi `:never` rinvia l'eccezione ma non la sveglia
     del thread;
   - oggi il thread che fa `raise` gira solo dopo il render: il `raise` parte a 100–141 ms e il render è già finito.
4. **Un render fermo non si interrompe, oggi né con `blocking: true` né con la porta.** Con il terminale che smette di
   leggere per 1 s il render dura 1,0–1,1 s. Con `blocking: true` e con la porta un `raise` a 100 ms arriva 901–908 ms
   dopo, alla ripresa del terminale, e intanto gli altri thread girano (pausa 1,1–1,8 ms); oggi tutto il processo è
   fermo 1,1 s.
5. Un `Mutex#synchronize` o un `Monitor#synchronize` in un gestore `trap` solleva `ThreadError` («can't be called from
   trap context»).
6. **I callback C rientrano in `Guard.run`**: in un callback di resize una chiamata del wrapper porta `Guard.busy` a
   2. Un `Mutex` preso due volte dallo stesso thread solleva `ThreadError` («deadlock; recursive locking»); un
   `Monitor` no. Anche `Plane#move_cursor` annida tre `Guard.run` (`move_cursor`, `cursor`, `dims`).
7. Il costo di un lock in `Guard.run` (200 000 chiamate, mediana di 5 corse): `Guard.run {}` da 0,11–0,12 µs a
   0,21–0,24 µs con un `Monitor` o un `Mutex`; `Plane#cursor_y` da 0,56–0,69 µs a 0,75–0,91 µs (`Monitor`);
   `Plane#move_cursor` da 2,8–3,4 µs a 3,4–4,1 µs (`Monitor`, +19–22%), con un `Mutex` `ThreadError` (fatto 6).
8. **`Direct` con stdout che condivide il file aperto di stdin perde i dati su un terminale lento.** È il caso normale
   di un terminale, dove i fd 0, 1 e 2 vengono dallo stesso `open`. notcurses mette stdin in `O_NONBLOCK`
   (`in.c:1973`), quindi anche stdout: una `putstr` di 64 KB solleva `DirectError` (`ncdirect_putstr` fallita, -1) in
   0,4–0,6 ms, e al terminale arrivano 17692–29953 byte. Le scritture brevi dopo di solito riescono (nel lotto 23 una
   è fallita in 2 corse su 3). Con `output:` uguale al percorso del tty (un `open` nuovo) la stessa `putstr` aspetta
   330–531 ms e arrivano tutti i byte. notcurses scrive il limite di stdio in `termdesc.h:276-284` e usa
   `blocking_write` solo per `Context`. **Corretto nel lotto 23 (ICH-610, PR #52):** con `output: nil` il wrapper
   riapre il tty dello stdout, o spegne `O_NONBLOCK` sul fd 1 ([bug-notcurses.md](bug-notcurses.md), tabella
   «Direct»). Da allora `benchmark/gvl/facts.rb 8` misura il difetto solo con la lib di prima.
9. `Context#close` subito dopo un frame dura 0,5–1,1 ms anche con 8182 byte ancora da leggere: su Linux
   `tcsetattr(TCSAFLUSH)` non aspetta che il terminale legga.
10. Il costo di `blocking: true` su una scrittura breve: `Plane#putegc` (200 000 chiamate) passa da 2,7–3,0 µs a
    +0,07–0,25 µs; con 4 thread Ruby che dormono 1 ms alla volta +0,32–0,95 µs, perché il GVL passa a un altro thread.
11. **Con thread Ruby che calcolano, una chiamata senza GVL torna solo al turno del GVL (100 ms per thread).** Modi
    today, `blocking` e `gate`; `blocking` e `gate` danno gli stessi numeri, salvo dove è scritto.
    - Terminale senza limite, fill più render: oggi 6,6–8,3 ms (massimo 108–110 ms con 1 thread che calcola, 408–410 ms
      con 4); senza GVL 100,1–100,7 ms con 1 thread e 400–403 ms con 4. Il solo render passa da 0,5–0,6 ms a 91–94 ms
      (1 thread) e a 392–396 ms (4 thread).
    - A 100 KB/s senza thread che calcolano, un thread che dorme 1 ms resta fermo oggi fino a 287 ms su 3.1.7 e fino a
      1,4–1,5 s su 3.4.12 e 4.0.7, dove fa solo 2 giri in 20 render: fra un render e il successivo quasi non prende il
      GVL. Senza GVL la pausa p95 è 1,1 ms (massimo 9,7–11,2 ms).
    - In `EventLoop` (render a ogni giro, 3 s; pochi render per corsa, quindi numeri variabili): con 1 thread che
      calcola i render al secondo passano da 3,0–10,2 (oggi) a 2,2–4,7 con la porta (−27/−54%; `blocking` 2,3–7,8) su
      un terminale senza limite, e da 2,3–6,8 a 1,9–4,7 (−17/−32%) a 100 KB/s. A 100 KB/s senza thread che calcolano i
      render al secondo restano 8,3–8,8, e la pausa dell'altro thread (p95, oppure il massimo dove oggi fa pochi giri)
      passa da 146–784 ms a 1,1 ms; con 1 thread
      che calcola passa da 232–1208 ms a 111–200 ms.
12. Il proprietario di `Mutex` e `Monitor` è il Fiber: un Fiber dello stesso thread che prova a prendere il lock tenuto
    da un altro Fiber riceve `ThreadError` («deadlock; lock already owned by another fiber belonging to the same
    thread»); `try_lock` e `try_enter` danno `false`. Vale anche fra il Fiber radice e un Fiber nuovo con
    `blocking: true`, come quello di `Util.blocking` su Ruby 3.1.
13. In un gestore `trap` funzionano `Mutex#try_lock`, `owned?`, `locked?`, `unlock`, `Monitor#enter` di un monitor già
    posseduto, `Monitor#try_enter`, `sleep`, `Thread.pass` e `Queue#push`. Solleva solo `Mutex#lock` (e
    `synchronize`, fatto 5).
14. **La porta esclusiva (sezione 4, nel prototipo `gate.rb` di allora) regge sul wrapper vero**, sulle tre versioni:
    - nessuna chiamata `ncplane_*`, `ncpile_*`, `nccell_*` o `notcurses_*` di un altro thread inizia durante un
      rasterize senza GVL (la sonda, `WATCHED` in `facts_app.rb`, osserva solo questi prefissi; le altre funzioni passano da
      `Guard.run` come queste, ma non sono osservate), nello scenario del fatto 1 e in una
      prova di sforzo di 5 s (render continui a 100 KB/s, un `FdPlane`, un secondo thread che chiama il wrapper, un
      `trap` ogni 5 ms che chiama il wrapper, un `Thread#raise` ogni 10 ms sul thread del render); senza la porta, nel
      modo `blocking`, 29 148–31 309 e 56 240–66 427. Nessun thread bloccato, nessuna eccezione inattesa;
    - quanti rasterize partono senza GVL: 20 su 20 su 3.4.12 e 4.0.7, 14 su 20 su 3.1.7 con il blocco di `FdPlane` che
      scrive (nella prova di sforzo 50, 50 e 46 su 50). Gli altri tengono il GVL come oggi. La pausa p95 di un thread
      che non usa il wrapper è 1,1–1,2 ms (oggi 240–1002 ms, su pochi giri); chi entra nel wrapper aspetta alla porta la fine del
      render: 124–254 ms nelle prove, cioè il resto del render più l'arretrato del pty, non un limite;
    - costo: `Guard.run {}` +0,00–0,02 µs, `Plane#move_cursor` +0,09–0,11 µs su 2,9–3,4 µs;
    - `Context#close` da un altro thread 20 ms dentro un render senza GVL torna in 0,04–0,05 ms (rinviato da `Guard`), lo
      stop avviene all'uscita del render e il render dopo solleva `ClosedError`;
    - un callback di resize chiamato dal C dentro un `refresh` senza GVL gira nel thread del render e passa la porta,
      anche da un task di `EventLoop` su Ruby 3.1.7;
    - un `trap` che chiama il wrapper mentre un altro thread fa il render aspetta alla porta (114–239 ms) e riesce;
    - il thread di input aspetta alla porta come oggi aspetta il GVL: una lettura per render. `InputReader#pump`
      passa da `Context#getvec_into`, che apre una `Guard.run`.
15. **Con il buffer del pty pieno anche le escape brevi aspettano il terminale, e tengono il GVL.** Con il lettore fermo
    per 1,5 s, `cursor_enable` e `cursor_disable` alternate tornano subito per 2193 chiamate, circa 19,7 KB nel buffer
    del kernel. La 2194ª resta ferma 1671–1678 ms, finché il lettore riprende e libera spazio. Con `mice_enable` e
    `mice_disable` resta ferma la 1093ª, 1690–1691 ms. Un altro thread resta fermo per tutta l'attesa (1694–1698 ms).

## 4. Proposta di design

```text
Context#render, Plane#render_pile(rasterize: true), Context#refresh
  Guard.run
    Guard.exclusive { |free|                       handle_interrupt(Object => :never), Util.blocking
      ncpile_render (con il GVL: piani e callback di resize)
      free ? ncpile_rasterize_nogvl : ncpile_rasterize
      raise_callback_errors! }
altri thread e gestori trap: Guard.run → aspettano all'ingresso (sleep a passi di 0,2 ms) finché la porta è di un altro thread
```

Nel codice finale `ncpile_render` gira fuori da `Guard.exclusive` (sezione 8), e `Context#render` e
`Plane#render_pile` chiamano `raise_callback_errors!` dopo la sezione esclusiva; `Context#refresh` e lo scroll dello
stdplane lo chiamano dentro.

Il prototipo era `benchmark/gvl/gate.rb`; dal lotto 21 il protocollo e gli invarianti sono nel commento di
`lib/notcurses/guard.rb`, e `gate.rb` ha solo i contatori. Fatti in parentesi.

1. **Porta esclusiva in `Guard`.** Accanto a `@ops` e `@pending`, tre campi: `@gate` (un `Mutex` preso solo con
   `try_lock`), `@exclusive` (il thread dentro la chiamata senza GVL) e `@waiting` (chi aspetta all'ingresso).
   - Chi entra in `Guard.run` scrive la sua operazione e poi legge `@exclusive`.
   - Chi vuole l'esclusiva è già dentro una `Guard.run`: prende `@gate`, scrive `@exclusive`, poi conta le
     operazioni. Con la sola sua rilascia il GVL; altrimenti libera la porta e tiene il GVL come oggi.
   - Almeno uno dei due vede l'altro, come nel protocollo di chiusura di `Guard`.
   - Il proprietario è il thread, non il Fiber: i callback dentro la chiamata passano la porta anche su Ruby 3.1
     (fatti 12, 14).
   - L'attesa usa `sleep`, che funziona in un `trap` (fatto 13); un `Mutex` o un `Monitor` no (fatto 5).
   - Alla fine della chiamata, se qualcuno ha aspettato, il thread cede il GVL al più 2 ms, senza che la sua operazione
     conti per l'esclusiva (resta in `@ops`, ma `Guard.exclusive` sottrae `@handing`: sezione 9). Senza la cessione, in
     un ciclo di render stretto chi aspetta non entra mai. Se la cessione contasse, il render del blocco di `FdPlane`
     terrebbe sempre il GVL.
   - Il prototipo sostituisce `Guard.run` con una copia più l'attesa. La issue scrive le stesse righe in `guard.rb`.
2. **Le chiamate che passano dalla porta (D4):** `Context#render` (le due metà chiamate dal wrapper e non più da
   `FFI.notcurses_render`), `Plane#render_pile` (quindi anche fade, pulse ed `EventLoop`), `Context#refresh` e
   `Plane#scrollup` sullo stdplane (una chiamata C con un render dentro: `notcurses.c:1795-1811`). Funzioni gemelle
   nella Fase 1, con lo stesso simbolo C: `attach_function :ncpile_rasterize_nogvl, :ncpile_rasterize, ...,
   blocking: true`, `notcurses_refresh_nogvl` e `ncplane_scrollup_nogvl` (regola 1). `FFI.notcurses_render` di
   `inline_reimpl.rb` resta com'è. Il prototipo faceva passare dalla porta solo `Context#render` e `Context#refresh`.
   Nel codice finale le gemelle `_nogvl` sono sette: le tre sopra, `ncplane_scrollup_child_nogvl` (PR #50) e, dal
   lotto 22, `ncplane_putc_yx_nogvl`, `ncplane_putegc_yx_nogvl` e `ncplane_hline_interp_nogvl` (sezione 9).
3. **Eccezioni asincrone:** la sezione esclusiva gira in `Thread.handle_interrupt(Object => :never)`, compreso
   `raise_callback_errors!` (nel codice finale solo in `Context#refresh` e nello scroll dello stdplane, non in
   `Context#render` e `Plane#render_pile`). Un `Thread#raise`, un `Timeout` o un `Interrupt` arrivano all'uscita della
   sezione, dopo il valore di ritorno (per costruzione: il fatto 3 misura i tempi e il frame); senza, arrivano dentro
   ruby-ffi al ritorno del C e il valore di ritorno si perde. Il SIGVTALRM con cui Ruby sveglia il
   thread fa tornare prima la `write`: la chiamata esce quando il kernel ha preso il frame, che arriva intero al
   terminale dal buffer del pty (fatto 3, anche nel modo `gate`). Su Ruby 3.1–3.3 l'`Interrupt`
   di un segnale non si rinvia (ICH-539): resta il comportamento del fatto 3, che non tocca lo stato C. Nessuna
   eccezione ferma un render su un terminale fermo (fatto 4).
4. **Fiber:** la sezione esclusiva gira in `Util.blocking`, come i callback. I task di `app.async` restano fermi
   durante il render (fatto 2): lo YARD di `EventLoop` lo scrive.
5. **Thread di input:** aspetta alla porta come oggi aspetta il GVL (fatto 14). notcurses permetterebbe la lettura
   durante il render (`notcurses_input(3)`), ma il vantaggio è piccolo: una lettura per render, oggi come domani.
6. **Regola 3**: il testo nuovo è nella regola 3 di [regole.md](regole.md), che oggi ha in più il veto dei callback di
   resize, la condizione «nessun altro thread in `"run"`» e le scritture lunghe di `Direct`. La scelta chiusa della
   Fase 2 in [lezioni.md](lezioni.md) («le scritture brevi e il render non rilasciano il GVL») cambia allo stesso modo.
7. **Documentazione:** il commento «Thread safety» di `lib/notcurses.rb`, lo YARD di `FdPlane` (la promessa resta
   vera, con la porta) e di `Subprocess`, il commento di classe di `InputReader`, lo YARD di `UI::EventLoop`,
   `CHANGELOG.md`.
8. **Fuori dalla prima issue (D4):** il frame di `Visual#stream` (annidato, tiene il GVL), le scritture che fanno
   scorrere lo stdplane (A3: servirebbe
   `blocking: true` su `ncplane_putegc_yx`, cioè un rilascio per ogni EGC; con un thread che calcola una chiamata senza
   GVL può tornare solo al turno del GVL, fino a 100 ms (fatto 11), ma il costo per EGC non è misurato: lo misura
   ICH-611), le scritture di `Direct` (prima il fatto 8).

Opzioni scartate:

| Opzione | Perché no |
| --- | --- |
| Solo `blocking: true`, con una regola scritta (P3) | Il blocco di `FdPlane` e `Subprocess` scrive sulla pila durante il render (fatto 1): l'esempio dello YARD di `FdPlane` diventa una corsa nel C |
| Opzione del contesto con la regola: con l'opzione accesa `FdPlane` e `Subprocess` passano i dati con `post` (parere di `gpt-bridge:deep-reasoner`) | Sicura solo se l'applicazione cambia il suo codice; la porta dà la stessa sicurezza senza cambi |
| Un `Monitor` per contesto in ogni `Guard.run` (P1) | È di un Fiber: un callback su Ruby 3.1 o un task sospeso dentro un'operazione riceve `ThreadError` (fatto 12); non si prende in un `trap` (fatto 5); costa +19–22% su `move_cursor` (fatto 7) |
| Un `Monitor` attorno al render e al blocco di `FdPlane` (P2) | Gli stessi limiti del Fiber e del `trap`; il render aspetta tutto il blocco dell'utente; i thread dell'applicazione restano scoperti |
| `ncpile_render_to_buffer` più la scrittura da Ruby | In 3.0.17 salta `postpaint`, il cursore, gli aggiornamenti sincronizzati e gli sprixel (`render.c:1597-1615`) |
| Un worker pool con l'hook dei Fiber | L'hook non vede le chiamate FFI ([studio-fiber.md](studio-fiber.md), punto 9) |

## 5. Non provato

- Ctrl-C (SIGINT) durante un render con `blocking: true`: SIGINT è bloccato nel thread durante la `write`
  (`unixsig.c:273-275`) e Ruby sveglia il thread con SIGVTALRM come per `Thread#raise`, quindi il comportamento
  dovrebbe essere quello del fatto 3. È un'inferenza dal codice.
- I frame più grandi: colori RGB diversi in ogni cella (circa 40 byte per cella, circa 480 KB a 200x60, stima dal
  codice) e sprixel.
- Un crash o un frame sbagliato causati dalla sovrapposizione del fatto 1: lo studio non li cerca, la man page basta.
- Perché `Direct#putstr` di 12 KB non aspetta mentre il frame di 12 KB di `Context` sì (sezione 2). Una sonda fuori
  dal prototipo indica il modo cooked del tty di `Direct`: una `write` di 12 KB torna in 0,1 ms con il tty in modo
  cooked e in 125 ms in modo raw.
- Perché su Ruby 4.0.7 il thread del fatto 2 fa solo 5 giri in 3 s.
- Perché su Ruby 3.1.7 6 render su 20 tengono il GVL quando il blocco di `FdPlane` scrive (fatto 14): l'altro thread è
  quasi sempre all'inizio di un'operazione (`Widget#plane`). Un'attesa di 2 ms della fine dell'operazione in corso non
  cambia il risultato (14–19 su 20) ed è tolta dal prototipo.
- Il ramo `settle` dell'attesa all'ingresso di `Guard.run` (toglie la propria operazione e chiude gli oggetti in
  coda prima di aspettare): lo studio non lo fa scattare.
- Un `Interrupt` di un segnale su Ruby 3.1–3.3 dentro la sezione esclusiva o durante la cessione del GVL: la pulizia
  della porta guarda lo stato (`@gate.owned?`). `hand_off` è provato con eccezioni sollevate dagli spec
  (`spec/notcurses/guard_spec.rb`, «un'eccezione che interrompe hand_off non perde le chiusure...»), non con
  l'`Interrupt` vero di un segnale.

Provati dopo lo studio: `Plane#render_pile` con la porta (`spec/notcurses/release_gvl_spec.rb`, «render_pile scrive con
ncpile_rasterize_nogvl...»), `Plane#scrollup` sullo stdplane (`spec/integration/gvl_spec.rb`, «Plane#scrollup sullo
stdplane che scorre lascia girare un altro thread Ruby...») e il `fork` da un altro thread durante una chiamata
esclusiva (`gvl_spec.rb`, «un fork mentre un altro thread scrive il frame senza GVL lascia usare il wrapper nel
figlio»; `Guard.reset_gate_after_fork`).
- Kitty, Ghostty, ssh e macOS: le misure girano su un pty finto su Linux.

## 6. Decisioni dell'utente (2026-11-28)

| Id | Scelta | Decisione | Alternativa scartata |
| --- | --- | --- | --- |
| D1 | Protezione | porta esclusiva in `Guard` (sezione 4), consigliata da `trinity:deep-reasoner`; regola 3 nuova | nessun lock, con la regola che con il rilascio acceso `FdPlane` e `Subprocess` passano i dati con `post` (consigliata da `gpt-bridge:deep-reasoner`); un `Monitor` per contesto |
| D2 | Default | rilascio attivo di default, con una keyword del contesto per spegnerlo (nome da scegliere prima del fix, per esempio `release_gvl:`). La prima scelta si basava su −9/−36% di render al secondo con un thread che calcola (modo `blocking`). L'utente l'ha confermata dopo la review della PR #47, con i numeri del modo `gate`: −17/−54% (fatto 11, finding 3) | spento di default, si accende con la keyword; sempre attivo, senza keyword |
| D3 | Thread di input | aspetta alla porta come oggi aspetta il GVL (proposta di Claude Code, accettata) | esentato: legge durante il render, come permette `notcurses_input(3)` |
| D4 | Scritture | prima issue: il frame intero (`Context#render`, `Plane#render_pile`, `Context#refresh`) e `Plane#scrollup` sullo stdplane; seconda issue: le righe che fanno scorrere lo stdplane, con un breve studio del rilascio solo per il carattere che fa scorrere; `Direct` dopo la correzione del fatto 8; il frame di `Visual#stream` resta com'è | tutto in una issue; il rilascio per ogni EGC nelle righe che scorrono (fatti 10, 11); anche il frame di `Visual#stream` |
| D5 | Difetto di `Direct` (fatto 8) | issue nuova, Bug Medium | Bug Low; solo nel registro dei bug |

## 7. Issue di implementazione

Create in Linear il 2026-11-28 con la conferma dell'utente, in Backlog, collegate a ICH-602:

| Issue | Label | Priorità | Contenuto | Relazioni |
| --- | --- | --- | --- | --- |
| ICH-609 | Improvement, Performance | Low | Porta esclusiva in `Guard` e rilascio del GVL in `Context#render`, `Plane#render_pile`, `Context#refresh` e `Plane#scrollup` sullo stdplane (sezione 4, punti 1–7; D1–D4), con le funzioni gemelle della Fase 1 (regola 1), la keyword attiva di default, la regola 3 nuova e `benchmark/gvl/` adattato al codice finale | blocca ICH-611 e ICH-612 |
| ICH-610 | Bug | Medium | `Direct` con stdout che condivide il file aperto di stdin perde i dati su un terminale lento (fatto 8; D5) | blocca ICH-612 |
| ICH-611 | Performance | Low | Rilascio del GVL quando una riga fa scorrere lo stdplane, con un breve studio del rilascio solo per l'EGC che fa scorrere (sezione 4, punto 8; D4) | bloccata da ICH-609 |
| ICH-612 | Performance | Low | Rilascio del GVL nelle scritture lunghe di `Direct` (sezione 2; D4) | bloccata da ICH-609 e ICH-610 |

## 8. Esito dell'implementazione (ICH-609, lotto 21, PR #50, merge `4951f27`)

- D4 cambia dopo la review della PR #50 (finding 1): `ncpile_render` gira fuori dalla porta, che si chiude solo attorno a C che non può chiamare un callback di resize dell'utente. `Guard.exclusive(enabled, veto:)`: `refresh` e lo scroll dello stdplane tengono il GVL dopo il primo callback dell'utente (`Context#user_resize!`), il rasterize anche con il gestore di SIGWINCH di notcurses (`render.c:1538-1541`).
- Il `fork` è risolto: la porta si azzera nel figlio di `Process._fork`.
- `benchmark/gvl/gate.rb` ora contiene solo i contatori; la porta è in `lib/notcurses/guard.rb`. A 100 KB/s la pausa degli altri thread è 1,1-1,2 ms (prima circa 120 ms).
- Limite aperto: ICH-620, il gestore `trap` che aspetta un altro thread durante la scrittura si blocca su ogni versione di Ruby.

## 9. Esito di ICH-611 (lotto 22, PR #51, merge `ad3432f`)

- Lo studio è in `benchmark/gvl/scroll.rb` e `scroll_app.rb`: modi `today`, `gate` (la libreria), `egc` (la libreria
  con `Plane.computing_elsewhere?` sempre falso) ed `every` (rilascio per ogni EGC, solo prototipo); forme `frame`,
  `short` e `short_calls`; variabili `BUSY`, `LINES`, `RATES`.
- Senza thread che calcolano, a 100 KB/s la pausa di un altro thread durante una riga che scorre scende da circa
  120 ms a 1,1 ms. Il rilascio per ogni EGC non dà altro vantaggio.
- Con un thread che calcola, il rilascio fa tornare ogni a capo solo al turno del GVL: circa 5 s per 50 righe. Per
  questo l'a capo rilascia solo se nessun altro thread ha lo stato `"run"` (D3, opzione (b); regola 3).
- `Thread#status` è `"run"` anche per un thread appena creato o svegliato da `Queue#push`,
  `ConditionVariable#signal` o `Thread#wakeup`: in una prova circa il 20% delle letture, contro il parere di
  `trinity:deep-reasoner` che dava sempre `"sleep"`. È ICH-624.
- Issue nate dal lotto: ICH-621 (la stessa condizione anche per render, refresh e `scrollup`), ICH-622 (il
  `ncpile_render` in più di `puttext` e `putstr(stained:)` sullo stdplane che scorre), ICH-624.
- La review della PR #51 ha cambiato `Guard.hand_off` in tre giri: chi cede la porta resta in `@ops` e `exclusive`
  sottrae `@handing` ([lezioni.md](lezioni.md), «Gestori trap, segnali e thread»).

## 10. Esito di ICH-612 (lotto 25, PR #54, merge `d2dc550`)

- Misure su un pty lento a 100 KB/s, `putstr` di 64 KB, Ruby 3.1.7, 3.4.12 e 4.0.7:

  | Modo | Pausa dell'altro thread | `Thread#raise` a 20 ms: testo intero | `trap` e segnale ogni 20 ms: testo intero |
  | --- | --- | --- | --- |
  | Prima (GVL tenuto) | 500–626 ms | 5 su 5 | fallisce per le scritture che aspettano (limite noto) |
  | Gemella `_nogvl` di `ncdirect_putstr` | 1,1–9,8 ms | 21 su 30 | 0 su 30, `DirectError` |
  | Finale: `ncdirect_flush`, poi `IO#write` sul fd | 1,1–4,2 ms | 30 su 30 | 30 su 30 |

- La gemella `_nogvl` di `ncdirect_putstr` è scartata: Ruby sveglia il thread senza GVL con un segnale, la `write`
  torna con EINTR e `fputs` non la ripete. Il percorso finale è quello che notcurses usa per le immagini
  (`fbuf_finalize`: `fflush`, poi `blocking_write` su `fileno(fp)`, `fbuf.h:317-329`). `Direct#write_text` lo usa per
  `putstr` e `print_aligned` oltre `Direct::LONG_WRITE` (1024 byte, il buffer di stdio di un tty con glibc), dentro
  `Guard.exclusive` e alla condizione della sezione 9. Costo su un output veloce: 2–4 µs in più per scrittura.
- Scartati dopo il parere di `trinity:deep-reasoner`, con le sue sonde: un open separato dell'output senza `fileno`
  (su un file regolare sovrascrive il testo lungo), `pthread_sigmask` attorno alla gemella (più funzioni della Fase 1,
  non portabile), i pezzi con `wait_writable` (pausa ancora 165–330 ms), `setvbuf`, un thread dedicato.
- Prima dei colori e del flush il wrapper aspetta con `IO#wait_writable`, solo su un terminale. I limiti che restano
  sono in [bug-notcurses.md](bug-notcurses.md), «Bug noti non aggirati», e nello YARD di `release_gvl:`.
- La condizione «nessun altro thread in `"run"`» (ICH-624) pesa anche qui: subito dopo `Direct.new` il thread
  interno dell'init conta, e un `Timeout.timeout` diretto attorno alla scrittura fa tenere il GVL.
- Verify sull'ultimo commit di codice (`a9f0c82`): con la lib di `master` l'altro thread fa 0–1 giri in 500–660 ms;
  con la lib nuova 462–620 giri, pausa massima 1,3–4,3 ms; schermo su `ncvt` e byte su file uguali a `master`.
  `benchmark/gvl/run.rb` con `OPS=direct_putstr_64k`: pausa mediana 497,6 ms nel modo `today`, 1,1 ms nel modo `gate`.
- Nessuna issue nuova dal lotto.
