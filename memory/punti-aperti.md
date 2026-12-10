# Punti aperti

Difetti sospetti e spec instabili che non sono issue. Quando un punto diventa una issue o si chiude, rimuovi la sua
voce.

- **Blocco raro in `Context#close` su macOS, causa ignota.** Una volta in 62 suite con `--order rand:2026` rspec si è
  fermato fino al timeout di 600 s. Lo stack mostra `notcurses_stop → free_terminfo_cache → stop_inputlayer →
  pthread_join`, con il thread di input di notcurses in `poll` anche dopo il `pthread_cancel` e nessun altro thread
  Ruby attivo. Non si è riprodotto in 61 ripetizioni né in 2.000 aperture e chiusure: non è provato che dipenda dal
  GVL o da una gara di Darwin. Due ipotesi, nessuna provata: su macOS `block_on_input` chiama `poll` senza la maschera
  dei segnali (`in.c:2556-2558`, «FIXME smask?»), e alcune spec mandano USR1, USR2, TERM, WINCH e CONT al processo
  (`lifecycle_spec.rb`, `event_loop_spec.rb`, `dialog_spec.rb`); oppure una gara su Darwin fra `pthread_cancel` e
  l'entrata del thread di input in `poll`. Alla prossima occorrenza traccia inizio e fine di ogni esempio e prendi
  `sample <pid> 2` durante il blocco. L'utente ha scelto il 2026-11-15 di non aprire una issue: resta fuori dalla fase
  «Issue in Backlog».
- **`Job.@warning_lock` resta preso per tutta la copia degli argomenti di `Ractor.new`** (`lib/notcurses/ui/job.rb`,
  `Job.spawn`): un `background` di un altro ciclo, in un altro thread, aspetta la fine della copia prima del suo
  `Ractor.new`. Trovato dalla seconda review della PR #72 (2026-12-10) come rischio residuo, presente anche su
  `master` prima del lotto 36: con 1 500 000 String la copia dura 570–800 ms. Solo latenza fra cicli, con un input
  grande non frozen che lo YARD sconsiglia. Senza issue: la scelta è dell'utente (regola 16).
- **`ncdirect_render_frame` non libera `ncv`** quando `rgba_blitter_low` restituisce NULL (`direct.c:750-752`). Letto
  nel C dalla revisione del 2026-11-06, mai riprodotto e senza issue.
- **Lo sprixel di un blit `:pixel` fallito resta nella lista della pila** (`visual.c:1094`, «FIXME need to pull off
  the ncpile's sprixellist if anything below fails!»): se `ncvisual_blit_internal` o i passi dopo falliscono, il C
  esce senza togliere lo sprixel appena creato. Letto nel C nel lotto 27 (ICH-561), mai riprodotto e senza issue.
- **`ncplane_qrcode` restituisce successo anche se il blit fallisce** (`fill.c:622-646`): `ret = square` precede
  `ncvisual_blit`, quindi il controllo del risultato del blit non cambia niente. Senza `NCBLIT_2x1` (terminale senza
  mezzi blocchi, con `NCVISUAL_OPTION_NODEGRADE`) `ncvisual_geom` esce prima di scrivere `scaley` e `scalex`, e il C
  divide per `yscale` e `xscale` non impostati. Letto nel C dalla review di ICH-634 (2026-12-02), mai riprodotto:
  `ncvt` ha sempre i mezzi blocchi. Senza issue (scelta dell'utente del 2026-12-02).
- **Esempio instabile di `getvec` in `spec/integration/pty_spec.rb`**: «get attende senza GVL, getvec legge più
  eventi, il timeout scade con nil e un Interrupt esce da get» (riga 417 al 2026-12-09, prima 433 e 173). La causa è
  una gara di tempi: `getvec` si sveglia dopo il primo di 4 tasti (nell'output c'è `getvec x` al posto di
  `getvec x,y,z,UP`). Se fallisce, ripeti la suite con lo stesso seme prima di cercare una regressione. Nel lotto 35
  è fallito due volte di seguito nella suite con la coverage del gate completo, con la macchina carica, ed è passato
  da solo e con `.claude/scripts/gate --light` ([lezioni.md](lezioni.md), «Review»).
- **Esempio instabile in `spec/notcurses/context_spec.rb:94`** («un errore nel rollback del thread di init lascia al
  chiamante il suo RuntimeError…»). Nella CI della PR #59 (2026-12-04, commit `a7d7f09`, job «Ruby 3.4.12, ordine
  casuale», seme 55347) l'interruzione di `NcHelpers.raise_at_c_return(:pop, …)` non è arrivata: `open_context` ha
  restituito un `Context` aperto, lo stesso di `Notcurses.active_context`, e la spec non lo chiude. Da lì 998 esempi
  sono falliti con `InitError` («un Notcurses::Context è già attivo»). In locale lo stesso seme e lo stesso ordine
  (albero esportato senza `+`, vedi [lezioni.md](lezioni.md), «Test e coverage») con Ruby 3.4.12 danno 1653/0, e la
  spec da sola passa 40 volte su 40. Causa non trovata; il rilancio del job (`gh run rerun <id> --failed`) è verde.
- **Blocco non riprodotto in `spec/notcurses/ui/event_loop_spec.rb:716`** (lotto 3, `Thread#kill` durante la pulizia
  di `run`). Alla chiusura del lotto 7 la prima suite su `master` si è fermata lì una volta, con un `F` iniziale in
  `spec/ci_workflow_spec.rb:8` senza messaggio (rspec fermato prima del riepilogo). L'esempio passa da solo 5 volte su
  5 e la suite in ordine definito passa. Lo script di verifica ora ha un timeout per suite.
- **Blocco non spiegato della suite locale del 2026-11-23** (`--order rand:4242`, Ruby 4.0.7, 886 esempi finiti).
  Il lotto 9 lo attribuiva a `spec/integration/pty_spec.rb:744`. Il lotto 9b non ha ritrovato quella mappa: sugli
  alberi dei 4 commit della PR #35 il 887° esempio è `./spec/inline_reimpl_spec.rb[3:5:6]`
  (`ncplane_rounded_box_sized`), che chiama notcurses nel processo di rspec, e `:744` è in posizione 1044–1045.
  Non si è riprodotto in 200 corse di `:744` con la CPU occupata, né in due suite con `rand:4242` sotto carico (sul
  branch del lotto e su `2831f61`). Dettagli nel commento di ICH-593 su Linear. `NcHelpers.run_child` ora ferma i
  blocchi nei processi figli; un blocco nel processo di rspec non ha un timeout per esempio e ferma la suite fino al
  `timeout -k 5 -s KILL 600`.
