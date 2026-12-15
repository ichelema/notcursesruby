# Studio ICH-601 — calcolo parallelo in Ractor per le applicazioni di `Notcurses::UI`

- Data: 2026-11-28. Base: `master` `223d451`. Branch: `improvments/ICH-601-opus`.
- Stato: scelte D1–D5 **approvate dall'utente il 2026-11-28** (sezione 6). Implementato da ICH-608 (lotto 20, PR #49,
  merge `4519af5`) in `lib/notcurses/ui/job.rb` e `EventLoop#background`, con due cambi del 2026-11-29: la
  cancellazione usa un byte di memoria nativa (punto 4) e il risultato passa per copia, non con `move: true` (punto 5).
  ICH-619 (lotto 36, PR #72, merge `c532d4f`) ha cambiato il canale e il risultato: pipe e valore finale del Ractor,
  senza copia; cambiano anche la lettura per versione (punto 2) e gli errori (punto 3), oltre a punto 5, D5, D7 e D9.
- Misure: `benchmark/ractor/` (`jobs.rb`, `compute.rb`, `app.rb`, `run.rb`, `facts.rb`; uso nell'intestazione di ogni
  file), che dopo ICH-608 usano il codice finale. Il prototipo `background.rb` è uscito dal repository con la PR #49:
  i fatti 14–17 sul «corpo di `RUNNER`» descrivono il suo secondo thread, e `facts.rb` li prova senza il prototipo.
- Macchina a 4 core, ffi 1.17.4, Ruby 3.1.7, 3.4.12 e 4.0.7 (come eseguirli: [comandi.md](comandi.md)).

## 1. Risposta breve

- Un helper `app.background(Job, *args) { |risultato| ... }` si può fare per Ruby 3.1–4.0, senza dipendenze: il
  prototipo (`background.rb`) è circa 220 righe con i commenti. Il wrapper e notcurses restano nel Ractor principale
  (regola 3).
- **Il guadagno sicuro è la reattività**: con 4 job da 140–210 ms ciascuno la latenza mediana dei tasti scende da 188–442 ms
  (calcolo nell'handler o in `Thread`) a 0,1–8,4 ms, su tutte e tre le versioni. I `Thread` non aiutano. Fa
  eccezione la latenza massima con i job che creano Array molto grandi: fino a 129 ms, perché quel calcolo ferma
  anche il thread principale (sezione 2).
- Il guadagno di tempo dipende dalla versione: su Ruby 4.0.7 i tre carichi vanno da 1,75x a 3,09x più veloci della
  serie; su 3.1.7 e 3.4.12 un carico con molti oggetti può essere più lento della serie (fino a 0,70x).
- L'helper deve evitare cinque trappole che un'applicazione non vede: il warning «experimental» e il testo delle
  eccezioni sullo schermo, l'attesa del Ractor che ferma il ciclo, il blocco di due attese insieme su Ruby 3.x, la
  lambda che non passa al Ractor, la copia degli argomenti che ferma il ciclo.
- Le immagini: un Ractor produce pixel RGBA in Ruby per `Visual.from_rgba` o `Visual.blit_rgba`. La decodifica con
  notcurses in un Ractor funziona quando il contesto è aperto, ma la regola 3 la esclude (fatto 12).
- Il meccanismo di cancellazione del prototipo (un thread nel Ractor del job) aveva tre costi: l'`exit` del processo
  con un job al lavoro dura circa 1 s, ogni Ractor resta vivo circa 1 s dopo la consegna, e su Ruby 3.x un job non
  può attendere un suo Ractor annidato (fatti 14–17). ICH-608 li ha tolti con un byte di memoria nativa (punto 4).

## 2. Misure

### Calcolo senza UI (`compute.rb`)

4 job uguali, 5 ripetizioni, mediana, due sessioni (2026-11-28, prima e dopo la review): la tabella dà l'intervallo
fra le due. Un job dura circa 140–210 ms su un core. Il rapporto è il tempo in serie diviso il tempo in 4 Ractor:
sopra 1 il Ractor è più veloce. L'ultima colonna è la pausa più lunga di un thread del Ractor principale che dorme
1 ms alla volta mentre lavorano i 4 Ractor (mediana, seconda sessione), cioè quanto il calcolo ferma il ciclo della UI.

| Carico | Ruby 3.1.7 | Ruby 3.4.12 | Ruby 4.0.7 | Pausa del thread principale, 3.1.7 / 3.4.12 / 4.0.7 |
| --- | --- | --- | --- | --- |
| Segment: grapheme di un testo (pochi oggetti) | 1,95–2,74x | 1,63–2,59x | 2,89–3,09x | 3,4 / 5,7 / 2,6 ms |
| PlotData: CSV di 900 000 numeri, media mobile (molti oggetti) | 0,79–0,83x | 0,81–0,97x | 2,58–2,94x | 6,1 / 3,1 / 4,0 ms |
| Pixels: RGBA 1280x960 in grigio e a metà (Array grandi) | 2,99–3,08x | 0,70–0,79x | 1,75–1,96x | **31 / 100 / 128 ms** |

- 4 `Thread` costano come la serie o di più (da 0,97x a 1,07x del tempo in serie), su tutte le versioni.
- Il numero di GC è quasi uguale in serie e in Ractor (per esempio PlotData 108 / 111 su 3.1.7): il GC non spiega
  i rapporti sotto 1. La causa non è provata (sezione 5).
- Il minimo e il massimo dei 4 Ractor cambiano molto fra le ripetizioni con PlotData e Pixels (per esempio PlotData su
  3.1.7: 694–1136 ms), poco con Segment (264–290 ms). Anche il rapporto cambia fra le sessioni (Segment su 3.4.12:
  2,59x, poi 1,63x): i numeri valgono come ordine di grandezza.
- **Un job che crea Array molto grandi ferma il thread principale anche in un Ractor**: con Pixels (`unpack` e `pack`
  di 4,9 milioni di byte) la pausa è 18–47 ms su 3.1.7, 29–234 ms su 3.4.12 e 42–236 ms su 4.0.7 (minimo e massimo
  di 5 ripetizioni). La causa non è provata: una pausa globale della VM (GC o barriera fra Ractor) è un'ipotesi
  (sezione 5).
- Un job in un Ractor costa come lo stesso job nel thread (fra −5% e +10%): creare un Ractor costa 0,03–0,2 ms.

### Trasporto dei dati (`compute.rb`)

Latenza di un passaggio, dall'ora presa da chi manda all'ora presa da chi riceve, mediana di 5, intervallo fra le
tre versioni e le due sessioni. Il `Port` esiste solo su Ruby 4.0.7.

| Dati | Argomento copiato | Argomento condiviso | `send(move: true)` | Valore finale del blocco | `Ractor.main.send(move: true)` | `Ractor.main.send` con copia | `Port#send(move: true)` |
| --- | --- | --- | --- | --- | --- | --- | --- |
| String di 16 MB | 6,8–7,8 ms | 0,01–0,04 ms | 0,01–0,03 ms | 0,01–0,03 ms | 0,01–0,03 ms | 0,7–7,6 ms | 0,02 ms |
| Array di 200 000 String | 35–40 ms | 0,01–0,07 ms | 17–28 ms | 0,02–0,04 ms | 19–32 ms | 28–42 ms | 16 ms |
| Array di 1 000 000 Float | 6,7–8,2 ms | 0,01–0,05 ms | 3,4–4,4 ms | 0,02–0,05 ms | 3,6–4,3 ms | 4,0–7,0 ms | 4,1 ms |

Pausa più lunga del thread principale durante il passaggio (seconda tabella di `compute.rb`, mediana di 5, intervallo
fra le tre versioni):

| Dati | Argomento copiato da `Ractor.new` | `Ractor.main.send(move: true)` ricevuto da un thread | `Port#send(move: true)` ricevuto da un thread (4.0.7) |
| --- | --- | --- | --- |
| String di 16 MB | 7,9–13 ms | 1,3–6,9 ms | 1,1 ms |
| Array di 200 000 String | 35–43 ms | 5,7–17 ms | 5,9 ms |
| Array di 1 000 000 Float | 7,9–8,3 ms | 1,1–2,5 ms | 1,1 ms |

- **Un argomento non condiviso si copia nel thread che chiama `Ractor.new`**, cioè nel ciclo della UI: con 200 000
  String il thread principale si ferma 35–43 ms. Un input grande va passato frozen (`Ractor.make_shareable` costa
  quanto creare i dati).
- Il costo di `send(move: true)` lo paga quasi tutto il Ractor che manda: con 200 000 String la pausa più lunga del
  thread principale è 5,7–17 ms (la misura comprende anche la creazione dei dati nel Ractor, che gira in parallelo).
- Il valore finale del blocco passa senza costo, ma per riceverlo serve `take` o `value` (sezione 3, fatti 3 e 4).
- Un `Ractor::Port` di Ruby 4.0.7 costa come `Ractor.main.send`: 16 ms per 200 000 String con `move: true`, e la
  stessa pausa del thread principale.

### UI su un pty finto (`run.rb`)

4 job, 3 ripetizioni, un tasto ogni 10 ms durante il calcolo. `inline`: i job girano nell'handler, come oggi;
`thread`: un `Thread` per job e `post`; `ractor`: il prototipo, con il canale scelto il 2026-11-28 (D5 di allora:
`Port` su 4.0.7). La tabella è di prima di ICH-619, che ha cambiato il canale. Latenza: dal byte del tasto sul pty
all'handler.

| Ruby | Carico | Tempo fino all'ultimo risultato, inline / thread / ractor ms | Latenza mediana, inline / thread / ractor ms | Latenza max ractor ms | Render nel calcolo, ractor |
| --- | --- | --- | --- | --- | --- |
| 3.1.7 | Segment | 802 / 798 / 454 | 404 / 269 / 0,40 | 35 | 44 |
| 3.1.7 | PlotData | 780 / 834 / 763 | 391 / 219 / 0,24 | 33 | 75 |
| 3.1.7 | Pixels | 685 / 731 / 255 | 347 / 188 / 8,4 | 129 | 14 |
| 3.4.12 | Segment | 768 / 831 / 290 | 388 / 408 / 0,54 | 24 | 30 |
| 3.4.12 | PlotData | 758 / 785 / 920 | 385 / 394 / 0,24 | 25 | 92 |
| 3.4.12 | Pixels | 645 / 620 / 783 | 322 / 307 / 0,13 | 89 | 66 |
| 4.0.7 | Segment | 857 / 880 / 306 | 442 / 426 / 0,25 | 18 | 33 |
| 4.0.7 | PlotData | 765 / 800 / 366 | 384 / 396 / 0,21 | 22 | 39 |
| 4.0.7 | Pixels | 644 / 643 / 219 | 327 / 322 / 3,90 | 108 | 15 |

- Con `inline` e `thread` il ciclo non fa quasi nessun render durante il calcolo (0–4); con `ractor` ne fa uno ogni
  10 ms circa.
- La latenza massima più alta di Pixels (89–129 ms) viene dal calcolo dei 4 Ractor, non dalla consegna: senza
  UI la pausa del thread principale con Pixels è 31–128 ms (tabella del calcolo), mentre un `Visual.blit_rgba` del
  risultato costa 1,8–4 ms (review della PR #45; `benchmark/ractor/app.rb` con Pixels disegna ancora il risultato
  con `Visual.blit_rgba`).
- Nessun modello ha scritto byte su stderr: il prototipo spegne il warning e tiene le eccezioni fuori da stderr.
- I `Thread` fermano la UI quasi come `inline`: i 4 thread di calcolo prendono il GVL, e il thread di input e il
  ciclo aspettano il loro turno.

## 3. Fatti trovati (`facts.rb`)

Uguali su Ruby 3.1.7, 3.4.12 e 4.0.7, salvo dove è scritto.

1. API: Ruby 3.1–3.4 hanno `Ractor#take`; Ruby 4.0 ha `Ractor#value`, `Ractor::Port` e `Ractor.shareable_proc`, e
   non `Ractor#take`. Tutte le versioni hanno `Ractor.select`, `Ractor#send` con `move: true` e `Ractor.make_shareable`.
2. Il primo `Ractor.new` del processo scrive su stderr «Ractor is experimental...» (3.x) o «Ractor API is experimental
   and may change in future versions of Ruby.» (4.0): in un'applicazione a schermo intero il testo va sullo schermo.
   Ruby lo scrive una sola volta per processo, al primo `Ractor.new` riuscito: un secondo `Ractor.new` non lo scrive,
   anche dopo la fine del primo (`Ractor.count` di nuovo 1). Se il primo `Ractor.new` riuscito gira con
   `Warning[:experimental] = false`, Ruby non lo scrive più, neanche con la categoria riaccesa dopo. Un primo
   `Ractor.new` che fallisce (per esempio con un argomento che non si copia) non conta: il successivo, con la
   categoria accesa, lo scrive.
3. `take`, `value` e `Ractor::Port#receive` in un task di un Fiber scheduler fermano tutto il ciclo: 0 tick in 200 ms
   (`ProtoScheduler` di `benchmark/fiber/`). Un thread che attende il Ractor e passa il risultato con una `Queue`
   lascia girare il ciclo: 39–40 tick su 40.
4. **Su Ruby 3.1.7 e 3.4.12 due thread dello stesso Ractor che attendono insieme un'operazione di Ractor si bloccano**:
   due `take` su due Ractor diversi, oppure un `Ractor.receive` e un `take`. Su 3.1.7 l'attesa non torna; su 3.4.12
   può tornare, ma poi il processo non esce più. Su 4.0.7 funziona. Un solo thread che attende (`take` in sequenza,
   `Ractor.select`, `Ractor.receive`) funziona su tutte le versioni. Con il prototipo, dopo il primo job consegnato
   il thread di consegna resta in `Ractor.receive`: un `take`, un `value` o un `Ractor.select` dell'applicazione nel
   Ractor principale non torna su 3.1.7, e su 3.4.12 torna ma il processo non esce.
5. Un thread di consegna fermo in `Ractor.receive`, con i Ractor che mandano a `Ractor.main` con `move: true`, riceve
   4 risultati da 16 MB in 220–231 ms. `Ractor.new` e `Ractor#send` dal thread del ciclo, mentre il thread di
   consegna attende, funzionano anche su 3.x. Su 4.0.7 lo stesso vale con un `Ractor::Port` dedicato, e
   l'applicazione può usare intanto la coda di `Ractor.main`.
6. `Ractor.select` si sveglia con un messaggio: con `Ractor.current` fra gli argomenti su 3.x, con un `Ractor::Port`
   su 4.0.
7. Un'eccezione non gestita nel Ractor arriva come `Ractor::RemoteError` (con `cause`) e scrive 147 byte su stderr
   («terminated with exception»). Con un `rescue` nel corpo del Ractor stderr resta vuoto.
8. **Un'eccezione mandata dal Ractor arriva con classe e messaggio, ma con il backtrace vuoto**. `NoMethodError` e
   `NameError` non si copiano su 3.1.7 e 3.4.12 (`TypeError: allocator undefined for RubyVM::InstructionSequence`);
   su 4.0.7 sì. `move: true` non aiuta (`can not move Thread::Backtrace object`). Il prototipo manda il backtrace
   come array di String e lo ripristina con `set_backtrace`.
9. Il blocco di `Ractor.new` non può usare variabili esterne (`ArgumentError: can not isolate a Proc`). Una lambda del
   programma non passa come argomento (`TypeError: allocator undefined for Proc`), e `Ractor.make_shareable` la
   rifiuta perché il suo `self` (main) non è condivisibile. Passano un modulo con `self.call` e una lambda resa
   condivisibile dentro il corpo di un modulo (`self` = il modulo).
10. `require` in un Ractor non principale fallisce su 3.1.7 (`Ractor::IsolationError` su
    `Kernel::RUBYGEMS_ACTIVATION_MONITOR`); funziona su 3.4.12 e 4.0.7. Una libreria caricata prima nel Ractor
    principale funziona in tutte le versioni. Una costante non frozen letta da un Ractor solleva
    `Ractor::IsolationError`.
11. `Notcurses::FFI.ncstrwidth` e `Notcurses.strwidth` funzionano in un Ractor non principale. Vale anche per
    `Notcurses.break_conjuncts`, a una condizione: le costanti che le funzioni di formattazione leggono sono frozen
    (`CONJUNCT_LINKER_BYTES` in `lib/notcurses/util.rb` ha `.freeze`, perché `Regexp.union` non lo è). Una costante
    nuova non frozen le rompe in un job (fatto 10); lo prova `spec/notcurses/format_spec.rb` (`break_conjuncts` in un
    job di `EventLoop#background`, review della PR #67).
12. `ncvisual_from_file` restituisce NULL senza contesto, anche nel Ractor principale: il motore delle immagini lo
    installa `notcurses_init` (`src/media/shim.c:12`). Con un `Context` aperto nel Ractor principale,
    `Notcurses::FFI.ncvisual_from_file` in un altro Ractor restituisce un ncvisual. La decodifica con notcurses in un
    Ractor quindi funziona, ma la regola 3 vuole notcurses in un solo thread alla volta: il design non la usa, e lo
    studio non prova se sia sicura.
13. Ruby non ha `Ractor#kill`. Una cancellazione cooperativa funziona: un thread nel Ractor riceve un messaggio e
    alza un flag nella memoria locale del Ractor (`Ractor.current[:chiave]`). Con un calcolo che tiene il GVL del
    Ractor il thread gira solo al cambio di quanto: con il messaggio mandato dopo 0, 20, 50 e 80 ms il flag si alza
    dopo circa 100, 80, 50 e 20 ms, cioè entro un quanto (100 ms).
14. `exit` del processo con un Ractor in un calcolo senza fine termina in 2–3 ms dall'`exit`, con stato 0. Con un
    secondo thread fermo in `Ractor.receive` nello stesso Ractor (il corpo di `RUNNER` del prototipo) termina in
    1002–1003 ms.
15. Un Ractor con un secondo thread fermo in `Ractor.receive` resta vivo dopo la fine del suo blocco: 50 ms dopo la
    fine di 20 Ractor così, sono vivi tutti e 20. Con il prototipo ogni job consegnato lascia il suo Ractor vivo per
    circa 1 s.
16. `kill` e `join` del secondo thread, alla fine del blocco, chiudono il Ractor subito su 3.1.7 e 4.0.7 (l'`exit`
    torna a 2–5 ms anche con un job al lavoro), ma su 3.4.12 `join` non torna: su 100 Ractor almeno uno resta fermo.
    Anche un messaggio che il Ractor manda a sé stesso per svegliare il thread non basta su 3.4.12. Un `kill` senza
    `join` non si blocca, ma il Ractor resta vivo come nel fatto 15.
17. Un job che crea un Ractor annidato e ne attende il valore, con il corpo di `RUNNER`: su 4.0.7 consegna il valore;
    su 3.1.7 non consegna niente, oppure consegna `Ractor::ClosedError` («The outgoing-port is already closed»); su
    3.4.12 non consegna niente e il processo non esce. È il fatto 4 dentro il Ractor del job: il thread di
    cancellazione è fermo in `Ractor.receive` mentre il job attende.

## 4. Proposta di design

```text
thread principale (Ractor principale)
  ciclo di EventLoop
    ├─ handler: app.background(Job, *args, on_error:) { |r| ... } → Ractor.new (argomenti frozen)
    └─ blocchi di post: il blocco del risultato o on_error, nel thread del ciclo
  thread di consegna (uno per processo) ◄── pipe con l'id ◄── Ractor dei job (valore finale: take 3.x / value 4.0)
thread di input (InputReader, invariato)
```

1. **API (D1).** `EventLoop#background(job, *args, on_error: nil, &block)` restituisce un `Job` con `cancel` e
   `cancelled?`. `job` è un oggetto condivisibile che risponde a `call`, di solito un modulo con `self.call`; un
   altro valore solleva `ArgumentError` subito. Il blocco riceve il valore di `job.call(*args)` nel thread del ciclo,
   tramite `post`. Gli argomenti non condivisibili si copiano nel thread del chiamante: lo YARD dice di passare frozen
   un input grande. Un argomento che non si copia solleva subito.
2. **Versioni (D2).** Un solo codice per Ruby 3.1–4.0. La differenza sta nella lettura del valore finale
   (`Job.ready?` e `Job.final_value`: `take` su 3.x, `value` su 4.0, scelti con `respond_to?(:value)`). Lo YARD dice
   che su Ruby 3.x il tempo totale può peggiorare con i carichi che creano molti oggetti (sezione 2), mentre la reattività migliora su tutte le versioni.
3. **Errori (D3).** Il corpo del Ractor (`Job::RUNNER`) fa `rescue Exception` e restituisce `[:error, eccezione]` come
   valore finale. L'eccezione arriva intera, con la sua classe e il suo backtrace, anche su 3.x (D7): `Job#deliver`
   decide se è uno `StandardError` sull'eccezione originale. Uno `StandardError` va a `on_error:`, se c'è; senza
   `on_error:`, e per le altre eccezioni, esce da `run`, come quella di un handler (D3 di ICH-600). Un'eccezione
   dentro il blocco del risultato o dentro `on_error:` esce da `run`. `on_error:` che non risponde a `call` solleva
   `TypeError`, come `on_done:` di `Subprocess` (`FdPlane#callbacks!`).
4. **Cancellazione e chiusura (D4).** `Job#cancel` manda un messaggio al Ractor, che alza un flag; il job lo controlla
   con un metodo di classe (nome da scegliere nella issue, per esempio `Notcurses::UI::Job.cancelled?`). Dopo
   `cancel` non arrivano né il blocco né `on_error:`. Il controllo sta nel blocco di `post`, non nel thread di
   consegna: un `cancel` fra l'arrivo del messaggio e il giro del ciclo deve valere, e la coda di `post` sopravvive a
   `run` (`@queue` di `EventLoop`, creata da `EventLoop#initialize`). All'uscita di `run` ogni job non ancora
   consegnato riceve `cancel`, anche se il suo risultato è già nella coda di `post`; `run` non attende i Ractor. Nel prototipo il messaggio di cancellazione lo
   riceveva un secondo thread nel Ractor del job, e quel thread costa (fatti 13–17): il flag si alza entro un quanto
   (fino a 100 ms), l'`exit` del processo con un job al lavoro dura circa 1 s, ogni Ractor resta vivo circa 1 s dopo
   la consegna, e su Ruby 3.x il job non può attendere un suo Ractor annidato; `kill` e `join` del thread si bloccano
   su 3.4.12 (fatto 16). **Scelta di ICH-608 (utente, 2026-11-29):** un byte di memoria nativa, senza secondo thread.
   `Job#cancel` scrive in un `FFI::MemoryPointer` di 1 byte nel Ractor principale; il job legge lo stesso byte con
   `Ractor.make_shareable(FFI::Pointer.new(address))`, in sola lettura (una scrittura solleva `invalid memory
   write`). Il registro dei job tiene vivo il byte fino al messaggio finale del job. Misure (ffi 1.17.4 su 3.1.7,
   3.4.12, 4.0.7; ffi 1.16.3 su 3.4.12): il job vede `cancel` in 0,003–0,12 ms, il Ractor finisce subito dopo la
   consegna, l'`exit` con un job al lavoro non ha ritardo, e un Ractor annidato funziona anche su 3.x.
5. **Canale (D5, cambiato da ICH-619 il 2026-12-09).** Un solo thread di consegna per processo (fatto 4), avviato
   al primo job, che non attende messaggi di Ractor. Il job scrive il suo id (8 byte, una sola `write(2)`, atomica
   sotto `PIPE_BUF`) in un pipe per processo, e restituisce `[:ok, risultato]` o `[:error, eccezione]` come valore
   finale del Ractor. Il thread legge l'id e prende il valore con `take` su Ruby 3.x, solo quando `inspect` dice
   `terminated` (con il Ractor vivo due attese nello stesso Ractor si bloccano, fatto 4), e con `value` su 4.0, senza
   `Ractor::Port`. Un job non pronto aspetta in una tabella senza fermare gli altri; dopo 1 s (un thread lasciato
   vivo dal job) il thread prende il valore comunque. Nel figlio di `fork` il primo job crea pipe e thread nuovi.
   **Il risultato non si copia (D7, 2026-12-09):** il valore finale passa al Ractor principale senza copia, le
   eccezioni arrivano intere (anche `NoMethodError` su 3.x) e un Proc arriva; Thread, IO, Mutex e oggetti con memoria
   nativa non sono supportati. Prima (review della PR #49, 2026-11-29) passava per copia, perché con `move: true` Ruby
   3.4.12 va in segmentation fault nel GC già con 2 job concorrenti che restituiscono String non frozen (5/5).
   **Misure di ICH-619** (8 job × 20 ondate × 300 String): il canale con `Ractor.receive` si bloccava 12/50 su 3.3.13
   e 16/50 su 3.4.12 (Ruby puro), quello nuovo 0/50 su 3.1.7–4.0.7, e con l'API vera 0/50 su 3.3.13 e 3.4.12 (master
   2/20). Un pipe con `Marshal` non attende Ractor ma `Marshal.load` ferma il thread del ciclo 31–49 ms (200 000
   String) e 300–609 ms (1 000 000 di Float); `take` subito dopo l'id si blocca 22/30 su 3.1.7 con un'attesa
   dell'applicazione (0/30 con il controllo di `terminated`). **Limite che resta:** su Ruby 3.3 e 3.4 un'attesa di
   Ractor dell'applicazione con molti job al lavoro può bloccare il processo, con qualsiasi canale (3/30 su 3.3.13,
   1/30 su 3.4.12; nella review 9/180 su 3.4.12): è un difetto di Ruby, scritto nello YARD.
   **Avvio interrotto (D9, 2026-12-10):** il job entra nel registro e nel ciclo prima di `Ractor.new`, che copia gli
   argomenti fuori dal lock. Un'eccezione dell'avvio non dice se il Ractor è partito: un `ensure` annulla il job, lo
   toglie dai due registri e non libera più il byte della cancellazione (`Job#abandon`); un job senza Ractor nel
   registro aspetta la fine di `start`.
6. **Warning.** Ogni `Ractor.new` dell'helper gira con `Warning[:experimental] = false` (fatto 2): basta il primo
   riuscito, ma un primo `Ractor.new` che fallisce non consuma il warning, quindi spegnerlo solo alla prima chiamata
   non basta. La categoria è globale: per un istante un altro thread non vede un warning sperimentale suo. Lo stesso
   schema consuma il warning di `IO::Buffer` (D6 di ICH-600).
7. **Immagini.** Un job produce pixel RGBA in Ruby; il blocco del risultato li disegna con `Visual.from_rgba` o
   `Visual.blit_rgba`. La decodifica con notcurses in un Ractor funziona con il contesto aperto, ma resta esclusa
   dalla regola 3 (fatto 12). Lo YARD lo dice con un esempio.
8. **Alternativa scartata per il canale.** Il valore finale del blocco passa senza costo (sezione 2), ma per riceverlo
   il thread di consegna deve usare `Ractor.select` sui Ractor aperti, con un risveglio diverso per 3.x
   (`Ractor.current`) e 4.0 (`Port`) per i job nuovi (fatto 6). Il guadagno è nella latenza del risultato, non nella
   reattività: il costo di `move: true` lo paga il Ractor che manda. ICH-619 usa il valore finale con il pipe come
   risveglio, senza `Ractor.select` (punto 5).

## 5. Non provato

- La causa dei rapporti sotto 1 su Ruby 3.x (sezione 2): il numero di GC non cambia; resta da misurare
  l'allocazione e il lock della VM.
- La causa della pausa del thread principale con i job che creano Array molto grandi (Pixels, sezione 2).
- Macchine con più di 4 core, più job dei core, la memoria usata dai Ractor.
- Le misure girano su un pty finto, non su Kitty o Ghostty.
- `fork` con Ractor vivi.
- Se un job che chiama notcurses tramite `Notcurses::FFI` (per esempio `ncvisual_from_file`, fatto 12) è sicuro
  mentre il Ractor principale usa il contesto: la regola 3 lo vieta, e lo studio non lo prova.
- Il flag nativo della cancellazione con ffi 1.16.0 e su architetture diverse da x86_64.
- La causa nella VM del blocco di ICH-619 (senza `ptrace` non c'è lo stack dei processi fermi).

## 6. Decisioni dell'utente (2026-11-28)

| Id | Scelta | Decisione | Alternativa scartata |
| --- | --- | --- | --- |
| D1 | Forma | helper `app.background(Job, *args) { \|r\| ... }` con `Job#cancel` | helper con anche `Job#wait` per i task; solo un esempio nello YARD |
| D2 | Versioni | Ruby 3.1–4.0 con un solo codice; lo YARD scrive le differenze di tempo su 3.x | solo Ruby 4.0, con un errore su 3.x |
| D3 | Errori del job | `on_error:` facoltativo, solo `StandardError`, nel thread del ciclo; senza `on_error:` esce da `run`; dopo `cancel` si scarta. Consigliata da `trinity:deep-reasoner` e `gpt-bridge:deep-reasoner` in modo indipendente | esce sempre da `run`; il blocco riceve `\|risultato, errore\|` |
| D4 | Chiusura | all'uscita di `run` i job ricevono `cancel` e il risultato si scarta; `run` non li attende | `run` attende i job |
| D5 (2026-12-09, ICH-619) | Canale | id in un pipe per processo e valore finale del Ractor: `take` su 3.x a Ractor finito, `value` su 4.0 | `Ractor::Port` su 4.0 e coda di `Ractor.main` su 3.x (scelta del 2026-11-28); pipe con `Marshal`; `take` subito dopo l'id |
| D6 (2026-11-29) | Cancellazione | byte di memoria nativa letto dal job con `Notcurses::UI::Job.cancelled?` | secondo thread del prototipo con i limiti nello YARD; nessun controllo nel job |
| D7 (2026-12-09, ICH-619) | Risultato | valore finale senza copia; Thread, IO, Mutex e memoria nativa non supportati | per copia su tutte le versioni (scelta del 2026-11-29); `move` su 4.0 |
| D8 (2026-11-29) | Blocco su 3.3/3.4 | limite in YARD e `CHANGELOG`, canale nuovo in ICH-619 (fatto nel lotto 36) | canale con pipe nella PR #49 |
| D9 (2026-12-10, ICH-619) | Avvio interrotto | ogni eccezione dell'avvio annulla il job, lo toglie dai due registri e non libera più il byte della cancellazione | maschera `handle_interrupt` (su 3.1–3.3 non rinvia l'Interrupt di un segnale); «uno `StandardError` lo toglie, un'interruzione lo annulla»; solo il byte nel registro fino all'id |

## 7. Issue di implementazione

Creata in Linear il 2026-11-28 con la conferma dell'utente, in Backlog, priorità Low, collegata a ICH-601:

| Issue | Label | Contenuto |
| --- | --- | --- |
| ICH-608 | Improvement | `EventLoop#background` e `Notcurses::UI::Job` (punti 1–7; D1–D5), con spec su Ruby 3.1, 3.4 e 4.0, YARD, `CHANGELOG`, un esempio in `examples/demo.rb` e `benchmark/ractor/` adattato al codice finale. Fatta: lotto 20, PR #49, merge `4519af5` |
| ICH-619 | Bug | Creata il 2026-11-29 dalla review della PR #49: canale di consegna su Ruby 3.x senza `Ractor.receive`, per togliere il blocco del punto 5. Fatta: lotto 36, PR #72, merge `c532d4f` (D5, D7 e D9) |
