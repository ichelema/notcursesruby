# Punti aperti

Difetti sospetti e spec instabili che non sono issue. Quando un punto diventa una issue o si chiude, rimuovi la sua
voce.

- **`spec/notcurses/subprocess_spec.rb:176` di nuovo rosso nella CI del rilascio 0.2.3** (2026-12-19, commit
  `dbfe141`, job «Ruby 3.2.11, ordine normale», run 50439317703): `Timeout::Error` in `pop` da 5 s; il rilancio del
  job (`gh run rerun 50439317703 --failed`) è verde. Stesso sintomo del punto sugli esempi instabili della PR #84.
  Di nuovo nella CI della PR #101 (2026-12-20, commit `5b3049e`, stesso job, run 50588648259), con l'esempio alla
  riga 227 dopo le spec di ICH-789: «close dal blocco restituisce lo stato senza aspettare se stesso».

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
  figlio, durante `rotate_cw` di un piano 10x40, una scrittura che allarga il piano (`notcurses.c:1896`) non passa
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
- **Esempio instabile in `spec/integration/ui_pty_spec.rb:712`** («no_flow_control e no_linesigs: Ctrl+Q, Ctrl+S e
  Ctrl+C arrivano a on_key…», 2026-12-21, PR #102, run 50706188851, job «Ruby 3.1.7, ordine casuale», seme 40631):
  il processo figlio va in timeout perché i tasti non arrivano a `on_key` («attesa scaduta: tasti», «attesa scaduta:
  z»). Il lotto 65 non tocca il controllo di flusso né i segnali del terminale; la spec da sola è verde 5 volte su
  5 con Ruby 3.1.7, e il rilancio del job (`gh run rerun <id> --failed`) è verde. Causa non trovata; precedenti di
  spec pty instabili sotto il carico della suite in parallelo: ICH-536, ICH-595.
- **Tre esempi instabili nella CI della PR #84** (2026-12-15, commit `ea29d28`, run 49593925535, tentativo 1), in file
  che il lotto 48 non tocca. Job «Ruby 3.1.7, ordine normale»: `spec/notcurses/subprocess_spec.rb:176` («close dal
  blocco restituisce lo stato senza aspettare se stesso», `Timeout::Error` nell'helper `pop` da 5 s) e `:259`
  («Context#close uccide e raccoglie un figlio vivo prima di notcurses_stop», `open_fds` 6 al posto di 7). Job «Ruby
  4.0.9, ordine casuale», seme 1004: `spec/notcurses/ui/background_spec.rb:95` («controlla gli argomenti prima di
  avviare un Ractor», `Ractor.count` 2 al posto di 1). In locale `subprocess_spec.rb` con `bin/spec31` e
  `background_spec.rb` con `--order rand:1004` passano; il rilancio dei job falliti è verde. Causa non trovata;
  ipotesi non provate: il carico della CI (timeout di 5 s), un fd chiuso dal GC durante la spec, un Ractor di una spec
  precedente ancora vivo. `background_spec.rb:95` è fallito di nuovo, con lo stesso sintomo, nella suite in ordine
  casuale del `bin/gate` del lotto 53 (2026-12-17, seme 7853, Ruby 4.0.7, in locale); `bin/gate --rand 7853` con lo
  stesso seme è verde (2066 esempi, 0 fallimenti). Terza volta nella CI della PR #91 (lotto 55, 2026-12-18, job «Ruby
  4.0.9, ordine casuale», seme 15811, commit `0558855`): in locale `background_spec.rb` con `--order rand:15811` è
  verde (39 esempi), e la CI del commit successivo è verde su tutta la matrice. Quarta volta nella CI della PR #93
  (lotto 57, 2026-12-18, job «Ruby 4.0.9, ordine casuale», seme 43998, commit `e4fe370`, `Ractor.count` 2 al posto di
  1): in locale `background_spec.rb` con `--order rand:43998` è verde (39 esempi), e il rilancio del job è verde.
- **Esempio instabile in `spec/integration/run_child_spec.rb:80`** («se il figlio esce e un nipote tiene aperto
  l'output, dopo grace secondi ferma anche il nipote orfano»). Nel primo `bin/gate` del lotto 50 (2026-12-15, suite
  con la coverage in 2 processi) `gone?` ha visto il nipote ancora vivo: `expected true, got false`. La spec da sola
  passa 5 volte su 5, e il secondo gate completo è verde. Causa non trovata; ipotesi non provata: `gone?` legge `ps`
  subito dopo il `SIGKILL` di `pipe_holders`, prima che il kernel abbia chiuso il processo, sotto il carico del gate.
  Seconda volta nel primo `bin/gate` del lotto 60 (2026-12-19, suite con la coverage, stesso `expected true, got
  false`): da sola passa 5 volte su 5, e il gate ripetuto è verde. Lo stesso `gone?` ha fallito anche l'esempio `run_child_spec.rb:59` («al timeout ferma anche
  il nipote…») nella suite in 4 processi del lotto 63 (2026-12-20): da solo passa 5 volte su 5.
- **Blocco non riprodotto in `spec/notcurses/ui/event_loop_spec.rb`**, nell'esempio «un Thread#kill del thread di run
  mentre la pulizia aspetta il thread di input arriva a pulizia finita» (lotto 3). Alla chiusura del lotto 7 la prima
  suite su `master` si è fermata lì una volta, con un `F` iniziale in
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
