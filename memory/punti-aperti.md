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
- **Una scrittura con autogrow sul piano in rotazione lascia dimensioni sbagliate**: dal callback di resize di un
  figlio, durante `rotate_cw` di un piano 10x40, una scrittura che allarga il piano (`notcurses.c:1893`) non passa
  da `Context#check_not_rotating!`. Misurato nel lotto 43 (ICH-681): nessuna corruzione con `MALLOC_CHECK_=3`, ma il
  piano resta 20x24 al posto di 20x20. `Plane#autogrow=` su un piano che ha fatto scroll fa due resize dal C: solo
  dedotto. Senza issue.
- **`ncplane_qrcode` restituisce successo anche se il blit fallisce** (`fill.c:622-646`): `ret = square` precede
  `ncvisual_blit`, quindi il controllo del risultato del blit non cambia niente. Senza `NCBLIT_2x1` (terminale senza
  mezzi blocchi, con `NCVISUAL_OPTION_NODEGRADE`) `ncvisual_geom` esce prima di scrivere `scaley` e `scalex`, e il C
  divide per `yscale` e `xscale` non impostati. Letto nel C dalla review di ICH-634 (2026-12-02), mai riprodotto:
  `ncvt` ha sempre i mezzi blocchi. Senza issue (scelta dell'utente del 2026-12-02).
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
- **Blit `:pixel` con scaling su un piano esistente** (parere di `trinity:deep-reasoner` sul piano di ICH-636, lotto
  44, misurato solo dal parere sul terminale finto): con `scale: :stretch` o `:scale` e `pxoffx > 0` il blit
  fallisce sempre («can't keep 11@0 cols from 10»), mentre `Visual#geometry` con le stesse opzioni riesce; con sixel
  e scaling `child: true` crea un figlio più alto del genitore (con `scale: :none` il caso del bordo sixel è nella
  riga di ICH-636 di [bug-notcurses.md](bug-notcurses.md), tabella «Visual»). Senza issue: decisione dell'utente da
  prendere.
