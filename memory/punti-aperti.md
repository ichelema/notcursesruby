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
- **`Tabbed` e `Tree`: righe permutate o perse su un piano che ha già fatto scroll** (review della PR #58, lotto 10;
  mostrati dal reviewer su `12931cc`, non ripetuti dalla sessione, senza issue). Con dei tab `nctabbed_redraw`
  ridimensiona da solo il piano del contenuto (`tabbed.c:34`): se il contenuto ha già fatto scroll, il resize ruota
  le righe (`B C D vuoto` diventa `C D vuoto B`); senza tab il wrapper usa `Plane#resize` e l'ordine è giusto. Se
  il blocco di `Tree` fa scorrere il piano della voce prima di restituire le righe usate, il taglio del piano
  (`Tree#resize_item`, `ncplane_resize_simple`) può perdere righe. È la stessa causa dei resize fatti dal C, in
  [bug-notcurses.md](bug-notcurses.md), «Bug noti non aggirati», prima voce.
- **`Menu#offer_input`: lo YARD dice «Ridisegna il piano», ma un clic sulla voce già selezionata non ridisegna**
  (review della PR #58, fuori dall'uso normale): dal lotto 10 quel clic non chiama il C. Conta solo se
  l'applicazione scrive sul piano del menu fuori dalle API del menu. La frase si può cambiare in «ridisegna se la
  selezione cambia». Senza issue.
- **Esempio instabile di `getvec` in `spec/integration/pty_spec.rb`**: «get attende senza GVL, getvec legge più
  eventi, il timeout scade con nil e un Interrupt esce da get» (riga 433 al 2026-11-23, prima riga 173). La causa è
  una gara di tempi: `getvec` si sveglia dopo il primo di 4 tasti. Se fallisce, ripeti la suite con lo stesso seme
  prima di cercare una regressione.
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
