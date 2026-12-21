# Fase «Issue in Backlog» — obiettivo, criteri e controlli

Si legge quando componi un gruppo o chiudi la fase. La coda dei lavori è in [piano.md](piano.md); lo stato di ogni
issue è in Linear, progetto `notcursesruby`.

## Obiettivo

Correggi le issue aperte in Backlog del progetto, nell'ordine di [piano.md](piano.md). Ogni lotto è un worktree, un
branch e una PR, con i comandi del workflow di Trinity ([CLAUDE.md](../CLAUDE.md), «Workflow di un lotto»). La fase
cambia il comportamento della libreria solo per correggere i difetti descritti nelle issue.

Fuori scope, salvo una richiesta esplicita dell'utente: nuove funzionalità o widget non descritti da una issue, la
causa del blocco raro su macOS ([punti-aperti.md](punti-aperti.md)), la pubblicazione della gem, job macOS in CI,
Windows.

## Avanzamento

- Fasi 1–5 complete: Fase 1 layer FFI, Fase 2 wrapper idiomatico, Fase 3 `Notcurses::UI`, Fase 4 pacchetto e CI,
  Fase 5 blitter su Kitty e Ghostty e porting su macOS (PR #20 e #21). Correzioni della revisione del 2026-11-06: 17
  lotti e ICH-465 fuori dai lotti, PR #2…#19.
- Fase «Issue in Backlog», dal 2026-11-15, base `ad0315b`: lotti 1–9c fatti (PR #22…#37), studio ICH-600 (PR #38,
  merge `e90c5d3`), lotto 16 (ICH-604, PR #39, merge `185cb82`), lotto 17 (ICH-606, PR #40, merge `e524c00`) e
  lotto 18 (ICH-607, PR #41, merge `84e4cd6`): il gruppo H è chiuso. Fuori dai lotti, la PR #42 (merge `a37e000`) ha
  messo in cache i database di pacman della CI, e la PR #43 (merge `d7db438`) ha aggiunto lo script `gate` (oggi `bin/gate`), lo
  stop delle spec senza `notcurses/data`, la regola 24 sulla suite dei reviewer e i «Controlli finali» sulla CI di
  `master` (scelte dell'utente del 2026-11-28); la PR #44 (merge `0ac533d`) ha diviso le due suite della CI in job
  paralleli. Studio ICH-601 (PR #45, merge `5be7b06`), studio ICH-602 (PR #47, merge `0d8754a`), lotto 19 (gruppo I,
  ICH-605, PR #48, merge `41a9e16`), lotto 20 (gruppo J, ICH-608, PR #49, merge `4519af5`), lotto 21 (gruppo K,
  ICH-609, PR #50, merge `4951f27`), lotto 22 (gruppo K, ICH-611, PR #51, merge `ad3432f`), lotto 23 (gruppo L, ICH-610, PR #52, merge `3a41bcd`), lotto 24 (gruppo R, ICH-628, PR #53, merge `edad2bb`), lotto 25 (gruppo K, ICH-612, PR #54, merge `d2dc550`): il
  gruppo K è chiuso. Lotto 26 (gruppo A, ICH-542, PR #55, merge `0fb457f`): il wrapper rifiuta `Plane#qrcode` con
  il cursore fuori da (0, 0), e la issue resta in Blocked (sotto). Fuori dai lotti, ICH-634 (gruppo T, scelta
  dell'utente del 2026-12-02: nessun worktree e nessuna PR in questo repository): fix di `ncplane_qrcode` nel fork e
  PR a monte [#2958](https://github.com/dankamongmen/notcurses/pull/2958). Lotto 27 (gruppo B, ICH-560, ICH-567 e
  ICH-561, PR #56, merge `1b15abd`): il gruppo B è chiuso; il lotto ha aperto ICH-635 e ICH-636 (gruppi U e V di
  [piano.md](piano.md)). Lotto 28 (gruppo C, ICH-214, PR #57, merge `b534d8e`): il gruppo C è chiuso; il wrapper
  tiene l'ordine delle righe dopo uno scroll ([bug-notcurses.md](bug-notcurses.md), tabella «Piani»), e il lotto ha
  aperto ICH-637, ICH-638 e ICH-639 (gruppi W, X e Y di [piano.md](piano.md)). Lotto 10 (ICH-220, ICH-221 e ICH-219,
  PR #58, merge `8173c7a`): il wrapper aggira i difetti di `Tabbed`, `Tree` e `Menu`
  ([bug-notcurses.md](bug-notcurses.md), tabelle «Widget A» e «Reel, Tree, Tabbed»), e il lotto ha aperto ICH-640,
  ICH-642 e ICH-643 (gruppi Z e AA di [piano.md](piano.md)). Lotto 11 (ICH-459, ICH-460, ICH-461 e ICH-473, PR #59,
  merge `be19cea`): chiusura e focus di `Notcurses::UI` anche nei percorsi d'errore ([lezioni.md](lezioni.md),
  «Scelte di design chiuse»), dopo 5 giri di review mirata; il lotto ha aperto ICH-646 (gruppo AB di
  [piano.md](piano.md)). Lotto 12 (ICH-227, PR #60, merge `a239f4d`): `Plane#puttext` fa tutti i controlli del testo
  prima della prima scrittura, e una `close` di `FdPlane` non lascia più `putstr` e `puttext` a metà testo, con due
  limiti documentati ([lezioni.md](lezioni.md), «Scelte di design chiuse»), dopo 2 giri di review; il lotto ha
  aperto ICH-647 (gruppo AC di [piano.md](piano.md)). Lotto 13 (ICH-231, PR #61, merge `6f29fc3`; il lotto 13
  originale è diviso: ICH-457 è il lotto 13b): `EventLoop.new` e `App.new` accettano `queue_limit:`, e
  `EventLoop#try_post` non attende mai ([lezioni.md](lezioni.md), «Scelte di design chiuse»), dopo 2 giri di
  review, senza `2_work-verify`; il lotto ha aperto ICH-651 (gruppo AD di [piano.md](piano.md)). Lotto 13b (ICH-457,
  PR #62, merge `4f20dd1`): cattura del puntatore durante il drag del mouse con `Component#offer_drag`
  ([lezioni.md](lezioni.md), «Scelte di design chiuse»), dopo 3 giri di `4_review-fix-loop`, con un `2_work-verify`
  PASS prima della review e il merge senza un secondo verify; il lotto ha aperto ICH-658 e ICH-659 (gruppo AE di
  [piano.md](piano.md)). Lotto 14 (ICH-483, PR #63, merge `427e7ee`): `FFI.free` è `ncpalette_free` e libera con
  l'allocatore del processo anche con `LD_PRELOAD` (cambio della Fase 1 approvato; [lezioni.md](lezioni.md),
  «Scelte di design chiuse»), dopo 1 giro di `3_independent-review` soft con un finding LOW corretto, senza
  `2_work-verify`; nessuna issue nuova. Lotto 29 (gruppo D, ICH-591 e ICH-592, PR #64, merge `0f4eac8`): una scrittura
  fallita di un EGC lungo lascia il glifo di arrivo anche con il pool quasi pieno, e `Plane#base` legge una base lunga
  con il pool pieno ([bug-notcurses.md](bug-notcurses.md), tabella «Piani»), dopo 1 giro di `3_independent-review`
  soft con un finding HIGH e tre LOW corretti, senza review mirata e senza `2_work-verify`; nessuna issue nuova. Lotto 30 (gruppo E, ICH-554, ICH-556 e ICH-562,
  PR #65, merge `88f152d`): `Visual#rotate` legge e scrive i pixel in blocco dai campi privati di `struct ncvisual`,
  con una guardia contro i gestori `trap` ([lezioni.md](lezioni.md), «Gestori trap»), il controllo `:braille` legge
  solo le celle larghe, e `blit_rgba` crea un solo `ncvisual`, dopo 3 round di `4_review-fix-loop` e un
  `2_work-verify` PASS; il lotto ha aperto ICH-668 e ICH-669 (gruppi AF e AG di [piano.md](piano.md)). Lotto 31 (gruppo
  F, ICH-540 e ICH-541, PR #66, merge `33eee57`): una chiusura da un gestore `trap` che ha interrotto un'operazione
  del wrapper gira alla fine dell'operazione, e il blocco di `Direct#stream` e di `Visual.from_plane` gira fuori dalle
  operazioni ([lezioni.md](lezioni.md), «Scelte di design chiuse»), dopo 2 giri di `3_independent-review` soft (9
  finding corretti, fra cui un HIGH; il secondo giro mirato sui fix) e un `2_work-verify` PASS prima della review,
  non ripetuto dopo i fix; il lotto ha aperto ICH-671 (gruppo AH di [piano.md](piano.md)). Lotto 32 (gruppo G,
  ICH-590 e ICH-596, PR #67, merge `b5c0287`): `Notcurses.break_conjuncts` mette U+200C dopo i virama, solo per
  Kitty, senza riscrivere il testo da solo; `LogView` limita in byte ogni riga con `max_line_bytes:` (al posto di
  `max_partial_bytes:`) e le righe tenute hanno byte propri ([lezioni.md](lezioni.md), «Test e coverage»), dopo un
  `2_work-verify` FAIL (il metodo peggiorava Ghostty: documentato solo per Kitty), un secondo verify PASS e un giro di
  `3_independent-review` hard (6 finding corretti, nessun BLOCKER o HIGH). Le prove su Kitty sono su Xvfb
  ([ambiente.md](ambiente.md)). Il lotto ha aperto ICH-673, ICH-674 e ICH-675 (gruppo AI di [piano.md](piano.md)).
  Lotto 15 (ICH-469 e ICH-470, PR #68, merge `51bbf3d`): virgolette doppie e tutte le correzioni sicure di RuboCop,
  `.rubocop_todo.yml` con i soli cop non correggibili in sicurezza, `.git-blame-ignore-revs`; la Fase 1 cambia solo
  nella forma, con l'approvazione dell'utente. Una correzione «sicura» sbagliata è stata trovata confrontando il
  bytecode ([lezioni.md](lezioni.md), «Test e coverage»). Un giro di `3_independent-review` soft (2 finding LOW
  corretti), senza verify: il comportamento non cambia. Con il lotto 15 l'ordine di [piano.md](piano.md) è finito.
  Lotto 33 (gruppo W, ICH-637, PR #69, merge `d422a89`): la rotazione di un piano rifiuta con `PlaneError` il resize
  del piano da un callback, anche nativo `:maximize`, e il rientro di `rotate_cw`/`rotate_ccw` sullo stesso piano
  ([bug-notcurses.md](bug-notcurses.md), tabella «Piani»; [lezioni.md](lezioni.md), «Scelte di design chiuse»), dopo
  un giro di `3_independent-review` hard con 3 finding (un HIGH e due LOW), tutti corretti; il verify del reviewer è
  stato fatto inline perché il ponte LiteLLM non ha consegnato il report; senza `2_work-verify`. Il lotto ha aperto
  ICH-681 (gruppo AJ di [piano.md](piano.md)). Lotto 34 (gruppo AF, ICH-668, PR #70, merge `6dadad6`): l'uscita
  di `visual_guard` rinvia la distruzione di un visual chiuso quando il thread è dentro un'altra operazione del
  wrapper, senza contare la `Guard.run` di `stream` (`Guard.running_here?(own:)`; [lezioni.md](lezioni.md),
  «Scelte di design chiuse»), dopo i pareri di design di Fable e GPT, un `2_work-verify` PASS e un giro di
  `3_independent-review` soft con 3 finding LOW, tutti corretti. Il lotto ha aperto ICH-682 (gruppo AK di
  [piano.md](piano.md)). Lotto 35 (gruppo Z, ICH-640, PR #71, merge `fe0c8d5`): `Menu.new` solleva `ArgumentError`
  prima della chiamata C per le sezioni che fanno fallire `write_header` dentro `ncmenu_create` (una sola sezione
  dopo `:right`, nessun pezzo di larghezza zero nel nome, scorciatoia solo con colonne per codepoint uguali a
  `ncstrwidth`, nomi fino a 1 MiB in tutto; [bug-notcurses.md](bug-notcurses.md), tabella «Widget A»;
  [lezioni.md](lezioni.md), «Scelte di design chiuse»), dopo un parere di design GPT, un `2_work-verify` PASS prima
  della review, non ripetuto dopo i fix, e 3 giri di `3_independent-review` soft (7 finding corretti: un HIGH, due
  MEDIUM e quattro LOW; il secondo e il terzo giro mirati sui fix). Il lotto ha aperto ICH-683 e ICH-684 (gruppi AL
  e Z di [piano.md](piano.md)). Lotto 36 (gruppo N, ICH-619, PR #72, merge `c532d4f`): il thread di consegna di
  `EventLoop#background` non attende più messaggi di Ractor: ogni job scrive il suo id in un pipe per processo, e il
  thread prende il valore finale del Ractor, senza copia (`take` su Ruby 3.x a Ractor finito, `value` su 4.0); un
  avvio interrotto annulla il job e non libera più il byte della cancellazione ([studio-ractor.md](studio-ractor.md),
  D5, D7 e D9; [lezioni.md](lezioni.md), «Scelte di design chiuse»). Due giri di `3_independent-review` hard (11
  finding corretti: due MEDIUM e nove LOW; il secondo giro mirato sui fix), senza `2_work-verify`. Il lotto non ha
  aperto issue; dal rischio residuo della seconda review l'utente ha aperto ICH-685 il 2026-12-10. Lotto 37 (gruppo
  S, ICH-630, PR #73, merge `5ec6364`): `Direct#close` sposta il fd 1 con `dup2` della libc al posto di `IO#reopen`, e
  su Ruby 3.1–3.4 non interrompe più con `IOError` le scritture degli altri thread su `$stdout`; cambio della Fase 1
  approvato (`attach_function :dup2`); se il ripristino del fd 1 solleva, il registro si libera lo stesso
  ([lezioni.md](lezioni.md), «Scelte di design chiuse»; [bug-notcurses.md](bug-notcurses.md), tabella di
  `ncdirect_stop`). Un `2_work-verify` PASS prima della review, non ripetuto dopo i fix (solo spec e percorso
  d'errore), e due giri di `3_independent-review` soft (4 finding LOW corretti; il secondo giro mirato sui fix). Il
  lotto ha aperto ICH-688 (gruppo AN di [piano.md](piano.md)). Lotto 38 (gruppo Z, ICH-684, PR #74, merge
  `4662ea3`): `Menu.new` rifiuta una scorciatoia di sezione solo se notcurses la sottolineerebbe nella cella
  sbagliata; cambio della Fase 1 approvato (`attach_function :towlower`) ([lezioni.md](lezioni.md), «Scelte di
  design chiuse»; [bug-notcurses.md](bug-notcurses.md), tabella «Widget A»). Un parere GPT sul piano, un
  `3_independent-review` hard (5 finding corretti: due MEDIUM e tre LOW) e uno soft mirato sui fix (4 LOW corretti),
  senza `2_work-verify`. Il lotto ha aperto ICH-689 e ICH-690 (gruppi AO e AP di [piano.md](piano.md)). Lotto 39
  (gruppo AQ, ICH-694, PR #75, merge `8b65807`): `bin/mutate` e la regola 28 sui mutanti; `bin/` non è più esclusa
  da RuboCop ([comandi.md](comandi.md), «Mutanti»). Due `2_work-verify` (il primo FAIL, 5 problemi corretti; il
  secondo PASS) e due giri di `3_independent-review` soft (12 finding corretti, poi 4 sul giro mirato). Il lotto ha
  aperto ICH-711 (gruppo AR di [piano.md](piano.md)). Lotto 40 (gruppo AE, ICH-658 e ICH-659, PR #76, merge
  `9659acc`): un oggetto di cattura per ogni pressione del mouse (`App::Capture`) e, per scelta dell'utente del
  2026-12-13, la pressione solo a `on_input` se dopo il cambio di focus il componente non è più visibile o nella
  radice attiva ([lezioni.md](lezioni.md), «Scelte di design chiuse»). Primo lotto con la regola 28 (6 mutanti
  fermati su 6, poi 5 su 5 nei fix della review); un `2_work-verify` PASS e tre giri di `3_independent-review` con
  GPT (3 finding, poi 1, poi 1, tutti corretti). Il lotto non ha aperto issue. Lotto 41 (gruppo AK, ICH-682, PR #77,
  merge `d7c2d9d`): ogni metodo d'istanza di `Visual` che usa il puntatore occupa il visual con `visual_guard`
  (strada «PIN completo», scelta dell'utente del 2026-12-13 dopo i pareri di Fable e GPT), un solo pin per chiamata,
  e la distruzione dopo un pin va nella coda di `Guard` (opzione A); la coda di `Guard` è un Hash per identità
  ([lezioni.md](lezioni.md), «Scelte di design chiuse»). 3 mutanti fermati su 3; un `2_work-verify` PASS (36 prove
  con segnali mandati da fuori) e due giri di `3_independent-review` con GPT xhigh e verify Sonnet (2 finding LOW,
  poi 2 LOW di documentazione, tutti corretti). Il lotto ha aperto ICH-725 e ICH-726 (gruppi AU e AV di
  [piano.md](piano.md)). Lotto 42 (gruppo AU, ICH-725, PR #78, merge `8f8e90b`): `Plane#close`,
  `Plane#family_destroy` e `Widget#close` aspettano che nessuna operazione sia in corso se un'operazione in corso non
  è del chiamante (strada «Rinvio, due code», scelta dell'utente del 2026-12-13 dopo i pareri di Fable e GPT;
  `Guard.deferral`, `Guard::IdleJob`), e `Context#drop_planes` solleva solo nel thread principale dentro un trap
  ([lezioni.md](lezioni.md), «Scelte di design chiuse»). 3 mutanti fermati su 3, poi 3 su 3, 3 su 3 e 1 su 1 nei
  fix delle review; tre giri di `3_independent-review` con GPT high e verify Sonnet xhigh (5 finding, poi 4, poi 3,
  tutti corretti; l'ultimo commit di fix non ha avuto una review propria) e un `2_work-verify` PASS (9 prove con
  segnali mandati da fuori; con la lib di `master` 3 SIGSEGV e un blocco). Il lotto ha aperto ICH-733 (gruppo AW di
  [piano.md](piano.md)). Lotto 43 (gruppo AJ, ICH-681, PR #79, merge `edb571c`): un blit o uno stream `:pixel` sul
  piano in rotazione solleva `PlaneError` prima del C (`Visual::Internal.keeping_glyphs_whole`, `Visual#stream`
  all'ingresso e dopo ogni frame che continua); su `master` SIGSEGV 5 volte su 5 e «double free or corruption».
  `Visual#stream` è entrato nel lotto per scelta dell'utente del 2026-12-14. 3 mutanti fermati su 3, poi 1 su 1 nel
  fix della review; un `2_work-verify` PASS (16 prove sul terminale finto a pixel) e un giro di
  `3_independent-review` con Fable high e verify DeepSeek Flash (3 finding LOW, tutti corretti; il commit di fix
  non ha avuto una review propria). Il lotto ha aperto ICH-734, ICH-735, ICH-736 e ICH-737 (gruppi AX, AY, AZ e BA
  di [piano.md](piano.md)). Lotto 44 (gruppo V, ICH-636, PR #80, merge `e254d40`): un blit `:pixel` su un piano
  esistente con `y:`/`x:` simbolici allinea il bitmap dentro l'area che il piano aveva prima del blit, come i
  blitter di celle e `child: true`, senza perdere righe (`Visual::Internal.unalign!`, `align_in!`, `moved_since`;
  `Visual#stream` dopo ogni frame); prima il C usava l'enum di `:top`/`:left` come spostamento e applicava
  `:center`/`:bottom`/`:right` del genitore dalla posizione del piano. Perimetro «dentro il piano» scelto
  dall'utente il 2026-12-14 dopo le misure ([bug-notcurses.md](bug-notcurses.md), tabella «Visual»). 3 mutanti
  fermati su 3, poi 2 su 2 e 3 su 3 nei fix delle review; un `2_work-verify` PASS (22 prove sul terminale finto a
  pixel, sul primo commit) e due giri di `3_independent-review`: GPT-6.2 Sol xhigh con verify Sonnet high (4
  finding, tutti corretti) e Opus high con verify Sonnet high (1 finding, corretto; Fable aveva esaurito il limite).
  Il verify non è stato ripetuto dopo i fix delle review: l'utente ha fatto il merge con la CI verde. Nessuna issue
  nuova. Lotto 45 (gruppo AZ, ICH-736, PR #81, merge `adea621`): `Visual.blit_rgb_packed` passa da
  `Visual.blit_buffer` come gli altri `blit_*` (temporaneo creato con `ncvisual_from_rgb_packed` dentro
  `handle_interrupt` e distrutto nel C, senza `Visual#close`): da un callback disegna e restituisce il piano, e
  l'errore del blit arriva senza `cause`. L'`ensure` di `blit_buffer` non chiama più metodi prima di
  `ncvisual_destroy`. 3 mutanti fermati su 3, poi 2 su 2 nel fix della review; un `2_work-verify` PASS (10 prove su
  ncvt e sul terminale finto a pixel) e un giro di `3_independent-review` con Fable xhigh e verify GPT-6.2 Sol high
  (3 finding LOW, tutti corretti). Il lotto ha aperto ICH-745, nel gruppo AG di [piano.md](piano.md). Lotto 46
  (gruppo AV, ICH-726, PR #82, merge `844127b`): `Context#drop_planes` lascia aperti i `Visual`
  (`close_children(except: Visual)`), chiude ancora widget e `UI::App`, e `Context#close` distrugge i visual prima di
  `notcurses_stop`; strada scelta dall'utente il 2026-12-15 ([lezioni.md](lezioni.md), «Scelte di design chiuse»).
  3 mutanti fermati su 3, poi 1 su 1 nel fix della review; un `2_work-verify` PASS (9 prove su ncvt) e un giro di
  `3_independent-review` con GPT-6.2 Sol high e verify Sonnet high (2 finding LOW, tutti corretti). Il verify non è
  stato ripetuto dopo i fix della review, e il merge è avvenuto con la CI della PR ancora in corso (poi verde). Il
  lotto ha aperto ICH-748, nel gruppo BB di [piano.md](piano.md). Lotto 47 (gruppo BD, ICH-755, PR #83, merge
  `017b34e`): il progetto passa a notcurses 3.0.18, la sola versione supportata (scelta dell'utente del 2026-12-15);
  i tre controlli dei layout privati chiamano `Util.private_layouts?`, la CI usa lo snapshot `2026/12/14`, il
  submodule è a `v3.0.18` e le citazioni di riga C lo seguono ([bug-notcurses.md](bug-notcurses.md), mappa delle
  righe). ICH-463 è chiusa con le spec del carattere spezzato, rosse con la 3.0.17 vera e verdi con la 3.0.18. 3
  mutanti fermati su 3 (rieseguiti dopo il simplify); un `2_work-verify` PASS (5 prove su ncvt e su una pipe) e un
  giro di `3_independent-review` con Fable high e verify DeepSeek Flash (5 finding LOW, 4 corretti, 1 chiuso dalla
  conferma dell'utente). Lotto 48 (gruppo BE, ICH-756, PR #84, merge `b25e886`): `MultiSelector#selected` legge
  dal C tutte le voci, e il workaround della voce 0 è tolto (scelta dell'utente del 2026-12-15; con la 3.0.17 la voce 0
  risulta sempre `false`). Nessun mutante (nessun confine); un `2_work-verify` PASS (9 prove su ncvt) e un giro di
  `3_independent-review` con DeepSeek Flash e verify Sonnet high (nessun finding). Lotto 49 (gruppo BF, ICH-757 e ICH-758, PR #85, merge `5918ceb`): i piani con `margins:` passano `NCPLANE_OPTION_MARGINALIZED` al C, e `Plane#resize_marginalized` resta in Ruby (scelte dell'utente del 2026-12-15, la seconda dopo i pareri di `trinity:deep-reasoner` e GPT). 5 mutanti fermati su 5; un `2_work-verify` PASS (26 prove su ncvt e sull'API) e due giri di `3_independent-review`: GPT-6.2 Sol high con verify DeepSeek Flash (4 finding, uno HIGH, tutti corretti) e DeepSeek Flash con verify Sonnet high (1 finding LOW, corretto). Il lotto ha aperto ICH-759, ICH-760 e ICH-762 (difetti presenti anche prima). Lotto 50 (gruppo BB, ICH-748, PR #86, merge `af22166`): dopo la fine del media di un visual da file `blit`, `create_plane`, `resize` e `stream` disegnano l'ultimo frame, che `Visual#refresh_frame!` rimette valido con una copia dei pixel, guidato da un segno per chiamata (strada scelta dall'utente il 2026-12-15, [lezioni.md](lezioni.md), «Scelte di design chiuse»). 3 mutanti fermati su 3 prima della PR, poi 3 su 3 in ogni giro di fix; due `2_work-verify` PASS (8 e 15 prove su ncvt) e tre giri di `3_independent-review`: GPT-6.2 Sol high con verify Sonnet high due volte (4 finding, uno HIGH; poi 2 finding, uno HIGH, sui callback di resize di uno stream `:pixel`) e Fable medium con verify Sonnet high (5 finding, uno MEDIUM), tutti corretti. Il lotto ha aperto ICH-763 (difetto presente anche prima). Lotto 51 (gruppo BC, ICH-750 e ICH-751, PR #87, merge `695f620`): un blit `:pixel` su un piano esistente che il C non può disegnare (con lo scaling e `pxoffx` il bitmap occupa una colonna in più del piano, o la geometria è degenere e il `close` del piano faceva abortire il processo) solleva `VisualError` prima del C (`Visual::Internal.check_pixel_fit!`), anche da `Visual#geometry`, `Visual.blit_*` e dal primo frame di `Visual#stream(plane:)`; il figlio di `child: true` che esce dal genitore è un limite nello YARD (scelte dell'utente del 2026-12-16). 3 mutanti fermati su 3 prima della PR; nessun `2_work-verify`; tre giri di `3_independent-review` con GPT-6.2 Sol high e verify DeepSeek Flash (3, 3 e 2 finding MEDIUM, tutti corretti; [lezioni.md](lezioni.md), «Review»). Il lotto ha aperto ICH-764. Lotto 52 (gruppo BI, ICH-762, PR #88, merge `ac562ef`): `Visual#create_plane(parent:)` rilegge il genitore dentro il blocco di `with_region`, prima di `refresh_frame!`, e un genitore chiuso durante `Plane.build_options` o il ritaglio dà `ClosedError` senza `ncvisualplane_create`; resta il limite del Fiber ripreso in un gestore `trap`, come per `create_child` (scelte dell'utente del 2026-12-17, commento su ICH-762). 2 mutanti fermati su 2; nessun `2_work-verify`; un giro di `3_independent-review` con GPT-6.2 Sol high e verify DeepSeek Flash (1 finding LOW sulla voce del `CHANGELOG`, corretto). Il lotto ha aperto ICH-765. Lotto 53 (gruppo BJ, ICH-763, PR #89, merge `a0256e1`): con i file che ffmpeg dà già in RGBA (rawvideo rgba) `Visual#own_pixels!` copia i pixel del decoder prima di ogni `decode` e `decode_loop` e dopo ogni frame di `stream` che continua, e `at` e `blit` dopo la fine leggono l'ultimo frame (strada scelta dall'utente il 2026-12-17, [lezioni.md](lezioni.md), «Scelte di design chiuse»). 3 mutanti fermati su 3; nessun `2_work-verify`; un giro di `3_independent-review` con DeepSeek Flash high e verify GPT-6.2 Sol high (1 finding LOW, una finestra `trap` documentata nello YARD per la regola 23). Nessuna issue nuova. Lotto 54 (gruppo BK, ICH-764, PR #90, merge `592d0cd`): `Visual#create_plane` esegue in Ruby i passi di `ncvisualplane_create` e chiama `Visual::Internal.check_pixel_fit!` fra la creazione del piano e il blit, senza cambiare la Fase 1 (scelta chiusa della pagina «Decisions», [lezioni.md](lezioni.md), «Scelte di design chiuse»). 4 mutanti fermati su 4; nessun `2_work-verify`; un giro di `3_independent-review` con GPT-6.2 Sol high e verify DeepSeek Flash high (2 finding, uno MEDIUM e uno LOW, corretti; il giro con Fable high si era fermato per il limite d'uso). Il lotto ha aperto ICH-769. Lotto 55 (gruppo BL, ICH-765, PR #91, merge `63a09b7`): `Visual#blit(plane:)`, `#geometry(plane:)`, `#stream(plane:)` e i quattro `Visual.blit_*` rileggono il piano (`vopts[:n] = plane.to_ptr`) prima della geometria e prima del disegno, dopo `ncvisual_geom` le chiamate `ncplane_*` usano `plane.to_ptr`, e `blit_bgrx` e `blit_rgb_loose` passano al C Integer veri (strada A con due punti di rilettura, scelta dell'utente del 2026-12-18 dopo il parere di GPT; i `Visual.blit_*` aggiunti al perimetro su scelta dell'utente, commento su ICH-765). 3 mutanti fermati su 3 prima della PR e 3 su 3 sui fix della review completa; nessun `2_work-verify`; tre giri di `3_independent-review`: Opus xhigh con verify DeepSeek Flash (1 finding MEDIUM, corretto), lo stesso in review mirata (1 LOW, corretto) e Fable xhigh con verify Sonnet high su tutta la PR (1 MEDIUM e 4 LOW, corretti). Il lotto ha aperto ICH-773. Lotto 56 (gruppo BM, ICH-769, PR #92, merge `befea18`): con la geometria rifiutata `Visual#blit(plane:)` senza `child:` e i quattro `Visual.blit_*` sollevano il `VisualError` di `create_plane` senza chiamare il disegno C, che ripeteva il calcolo e la riga di log; lo YARD promette l'errore di ICH-750 sulla larghezza solo con lo scaling (scelte dell'utente del 2026-12-18, commento su ICH-769). 2 mutanti fermati su 2; due `2_work-verify` PASS (32 e 44 prove sull'API, su `/dev/null` e sul terminale finto sixel e Kitty) e un giro di `3_independent-review` con Sonnet high e verify DeepSeek Flash high (2 finding LOW, corretti). Il lotto ha aperto ICH-775. Lotto 57 (gruppo BN, ICH-773, PR #93, merge `ac4a688`): i controlli degli interi (`Util.integer!` e derivati, `Plane#coord!`, il rifiuto di `x:` in `Plane#write_text!`, `Cell.egc_with_graphemes!`, `Tabbed#rotate`) e `Util.enum_value` rifiutano con `Integer ===` un oggetto che ridefinisce `is_a?`, `Util.float!` restituisce sempre un `Float` vero e decide dall'esito delle chiamate, e i messaggi d'errore di questi controlli non chiamano metodi dell'argomento (scelte dell'utente del 2026-12-18, commento su ICH-773; [lezioni.md](lezioni.md), «Scelte di design chiuse»). 3 mutanti fermati su 3 prima della PR e 3 su 3 in ognuno dei quattro giri di fix; due `2_work-verify` PASS (11 e 20 prove sull'API, su ncvt) e quattro giri di `3_independent-review` con GPT-6.2 Sol high e verify DeepSeek Flash high, gli ultimi tre mirati sui fix (3, 5, 4 e 3 finding, uno HIGH nel primo giro, tutti corretti; [lezioni.md](lezioni.md), «Review»). Il lotto ha aperto ICH-780. Lotto 58 (gruppo BQ, ICH-784, PR #94, merge `9793dce`): `CHANGELOG.md` tradotto in inglese per intero (161 voci, stesse sezioni, span, ID e numeri; citazioni alla lettera tra virgolette ASCII), regola delle voci e delle note in inglese in `CLAUDE.md` («Voci») e nella regola 15, note delle GitHub Release v0.2.0 e v0.2.1 sostituite prima del merge con `releaseNotes()` del blob `65a85e3` (scelte dell'utente del 2026-12-19, commento su ICH-784). Traduzione in 4 pezzi con `litellm-bridge:implementer`, controllata voce per voce da uno script fuori dal repository; nessun `2_work-simplify` né `2_work-verify`; un giro di `3_independent-review` con DeepSeek Flash high e verify Sonnet high (nessun finding). Nessuna issue nuova. Lotto 59 (gruppo BO, ICH-775, PR #95, merge `6b2b4f6`): `Visual#stream` senza `plane:` solleva prima del C, come con `plane:`, quando la geometria del wrapper fallisce, con lo stesso messaggio di `stream(plane:)` (scelta dell'utente del 2026-12-19, commento su ICH-775): il log di notcurses ha una riga invece di tre più «error streaming media», e con `no_degrade: true` e un blitter che il terminale non ha il C non disegna più con un blitter non inizializzato ([bug-notcurses.md](bug-notcurses.md), riga di `ncvisual_stream`). 1 mutante fermato su 1; un `2_work-verify` PASS (7 prove sull'API, su ncvt) e un giro di `3_independent-review` con Sonnet high e verify DeepSeek Flash high (nessun finding). Nessuna issue nuova. Lotto 60 (gruppo BP, ICH-780, PR #96, merge `0d38cf5`): i controlli condivisi degli argomenti non chiamano metodi dell'argomento (`NilClass ===`, `String ===`, `Cell ===`, `Plane ===`, `Util.string!` con una copia `String.new`, `value` di `Channels`, `Channel` e `Pixel` letto con il reader del core), `Plot` chiama `to_f` prima di `to_ptr`, e `Util` non ha più costanti `UnboundMethod` (Ractor); perimetro scelto dall'utente il 2026-12-19 (helper condivisi e casi provati, il resto dell'audit in ICH-789). 4 mutanti fermati su 4; `2_work-simplify` e `2_work-verify` saltati per scelta dell'utente; un giro di `3_independent-review` con Opus xhigh e verify DeepSeek Flash high (3 finding, tutti corretti) e due review mirate (3 finding corretti; la seconda fermata dall'utente prima del report per il merge, i 4 candidati del suo verify controllati dopo il merge: 2 in ICH-789, 2 scartati). Il lotto ha aperto ICH-789. Lotto 61 (gruppo BA, ICH-737, PR #97, merge `0021760`): al `require` `context.rb` riapre le librerie di `Notcurses::FFI` con `RTLD_NOW | RTLD_NOLOAD | RTLD_NODELETE`, fuori da Apple e solo con un backend ffi che ha le due costanti, così un Fiber sospeso in un callback chiamato dal C non fa più cadere il processo all'uscita (il thread di input di notcurses, vivo per lo stop rinviato, si svegliava dopo il `dlclose` della pulizia finale); il terminale resta non ripristinato, come dice lo YARD (scelte dell'utente del 2026-12-19, commento su ICH-737; [lezioni.md](lezioni.md), «Scelte di design chiuse»). Il file del backtrace C è `context.rb`, come nell'ordine. 2 mutanti fermati su 2 prima della PR, poi 2 su 2 e 1 su 1 nei fix della review; un `2_work-verify` PASS (9 prove su un pty posseduto dallo script e su ncvt) e tre giri di `3_independent-review`: GPT-6.2 Sol high con verify DeepSeek Flash high (2 MEDIUM: macOS e JRuby), DeepSeek Flash high con verify Sonnet high mirato (1 MEDIUM) e lo stesso su tutta la PR (1 LOW), tutti corretti. Nessuna issue nuova. Lotto 62 (gruppo BR, ICH-789, PR #98, merge `aec4dda`): un oggetto del wrapper ricevuto come argomento, o salvato da un argomento, si legge senza i suoi metodi (`Util.ptr_of`, `Util.context_of`, FFI diretta per misure e operazioni sui piani ricevuti, `Cell.own!`, `Util.array!`, `Util.hash!`), e i messaggi mostrano i byte originali con `Util.shown`; gli altri metodi ridefiniti sono un limite nello YARD di `Resource` (perimetro «tutto nel lotto» e confine scelti dall'utente il 2026-12-19 e cambiato il 2026-12-20 dopo la prima review, commenti su ICH-789; [lezioni.md](lezioni.md), «Scelte di design chiuse»). 9 mutanti fermati su 9 prima della PR e 3 su 3 nel round di fix; due `2_work-verify` PASS (prima della review e 20 prove su ncvt e sull'API sull'ultimo commit) e due giri di `3_independent-review` con DeepSeek Flash max e verify Sonnet high (2 HIGH e 5 LOW, tutti corretti; poi la review mirata senza finding, con la CI rossa solo per la coverage, corretta togliendo tre metodi rimasti senza chiamanti). Nessuna issue nuova. Lotto 63 (gruppo AG, ICH-669 e ICH-745, PR #99, merge `dc2bde1`): su un piano con un bitmap `Plane#keep_glyphs_whole` legge le metà dei glifi larghi dal framebuffer privato (`Plane#fb_half`), e i blitter di celle, `erase_region`, `gradient`, `gradient2x1`, `polyfill` e `qrcode` lasciano interi i glifi; `half_at` resta com'è, perché `kept_glyph` conta sul suo nil (scelte dell'utente del 2026-12-20, commento su ICH-669; [lezioni.md](lezioni.md), «Glifi larghi»). `half_at`, `stale_right_half?` e `Reader#wide_right_cell?` rilasciano la cella solo se esiste. 3 mutanti fermati su 3; un `2_work-verify` PASS (11 prove sull'API, sul terminale finto sixel e Kitty, con uno stress di `Thread#raise` che va in SIGSEGV su `master`) e un giro di `3_independent-review` con DeepSeek Flash max e verify Sonnet high (1 finding LOW sulla voce del `CHANGELOG`, corretto). Il merge ha chiesto lo stato `trinity/review` del ruleset `master-auto-merge`, pubblicato a mano dall'utente. Nessuna issue nuova. Lotto 64 (gruppo Y, ICH-639, PR #101, merge `c395d03`): prima di ogni chiamata C di resize che conserva celle e può perderne, `Plane#resize`, `#resize_region`, `#resize_maximize` e il trampolino `:maximize` leggono dal framebuffer gli EGC nel pool, e al ritorno `Plane#release_unused!` rilascia quelli che nessuna cella e non la base usano più (strategia B e perimetro largo, scelte dell'utente del 2026-12-20, commento su ICH-639; [bug-notcurses.md](bug-notcurses.md), tabella «Piani»). 4 mutanti fermati su 4; un `2_work-verify` PASS (6 prove sull'API pubblica, 5 rosse su `master`) e un giro di `3_independent-review` con Fable xhigh e verify GPT-6.2 Sol high (1 finding MEDIUM e 4 LOW, tutti corretti in un round). Il lotto ha aperto ICH-792 e, per il falso «ncplane_resize fallita» di `straighten_rows!` trovato dalla review, ICH-793 (gruppi BS e BT di [piano.md](piano.md), posti confermati dall'utente il 2026-12-21). Lotto 65 (gruppo AL, ICH-683, PR #102, merge `0d25b40`): `Plane#putstr`, `puttext`, `putegc` e `check_text!` scelgono i caratteri da misurare con `wcwidth` e fanno misurare a notcurses i segmenti che la scrittura gli passa (strada B, scelta dell'utente del 2026-12-21, con il cambio della Fase 1 `nccell_load_ptr`, alias con un parametro `:pointer`); `nc_pieces` diventa lineare e mostra al C al più 16 MiB - 1 byte per volta, con una sonda che distingue la fine naturale di un pezzo dal taglio ([bug-notcurses.md](bug-notcurses.md), tabella «Piani»). 3 mutanti fermati su 3 nella PR e 8 su 8 nei fix della review; due `2_work-verify` PASS (14 e 23 prove su ncvt), un `3_independent-review` con GPT-6.2 Sol high e verify DeepSeek Flash (1 finding MEDIUM e 2 LOW) e quattro review mirate (1 HIGH, 1 MEDIUM e 9 LOW), tutti corretti; una CI rossa per la coverage al 97,95 %, corretta con una spec nello stesso processo. Il lotto ha aperto ICH-794, ICH-795, ICH-796 e ICH-797 (gruppi BU, BV, BW e BX di [piano.md](piano.md), posti confermati dall'utente il 2026-12-21). La storia dei lotti sta in git, nelle PR e in Linear. Fino alla PR #58 il nome del branch porta il modello usato
  (`-opus` fino al lotto 25, `-fable` dal lotto 26); dalla PR #59 il nome non ha più il suffisso.
- Al 2026-12-21, dopo il lotto 65 (ICH-683 a Done), restano 34 issue aperte: nessuna in un lotto, 33 in
  Backlog (31 con un posto nell'ordine di [piano.md](piano.md), con ICH-794 per prima; fuori dall'ordine ICH-603 e
  ICH-719), ICH-542 in Blocked.

## Criteri dei lotti

Proposta del 2026-11-15, approvata dall'utente con 4 cambi:

1. prima la priorità di Linear (High, poi Medium, poi Low);
2. le issue che toccano lo stesso codice stanno nello stesso lotto;
3. un lotto contiene solo issue dello stesso tipo: `/trinity:workflow:1_create-worktree` ricava un solo prefisso di
   branch, `bug` per un bug e `improvments` per un miglioramento. Il comando guarda prima il tipo della issue, poi la
   label (`Bug`, `Improvement`), e chiede se nessuno dei due è chiaro;
4. il lotto di RuboCop (ICH-469, ICH-470, lotto 15) chiude la lista: cambia le virgolette in quasi tutti i file e
   andrebbe in conflitto con ogni altro lotto.

Una issue nata da un lotto entra in un lotto con la scelta dell'utente. Un lotto diviso prende una lettera (8, 8b,
8c, 8d) e non una rinumerazione: i numeri dei lotti dopo restano quelli citati nei log in git.

## Note delle issue senza lotto

| Issue | Priorità | Label | Problema | Note |
| --- | --- | --- | --- | --- |
| ICH-603 | Low | Bug | Su uno stdplane che scorre, un "\n" che lo fa scorrere lascia sullo schermo una riga vuota prima dell'ultima; il piano è giusto e `Context#refresh` riallinea lo schermo | Lotto 9c. Anche su `master` e con la FFI diretta. Visto solo su `ncvt`: prima del fix serve una prova su Ghostty e Kitty con un display (utente) |
| ICH-614 | Low | Performance | Con i thread (`FdPlane` più `post`) `EventLoop` fa un render dopo ogni giro con lavoro, e ogni render porta un disegno di `LogView`: 90 ms di CPU per MB contro 9,0 con i task ([prestazioni.md](prestazioni.md)) | Lotto 19. Estende il limite di `max_fps` ai giri senza un task pronto: riapre la scelta di ICH-606. Politica scelta dall'utente il 2026-12-13: ogni render rispetta `max_fps`. Il render rimandato deve partire anche senza eventi nuovi |
| ICH-719 | Low | Improvement | Togliere i file di Claude dalla storia pubblica del repository quando lo strumento `wt` è operativo | Scelta dell'utente del 2026-12-12: il repository resta pubblico; con `wt` operativo i 33 file di Claude diventano solo locali. La riscrittura della storia è solo pianificata, in `/home/ichelema/.claude/tmp/notcursesruby-file-claude/piano-riscrittura.md`, fuori dal repository: nessuna esecuzione senza una conferma esplicita dell'utente (regola 13). Fuori dall'ordine |

## Studi di design

Creati il 2026-11-24 su richiesta dell'utente, dopo l'analisi delle prestazioni e della concorrenza
([prestazioni.md](prestazioni.md)). ICH-600, ICH-601 e ICH-602 sono fatti. Ogni studio produce un design approvato dall'utente, un prototipo misurato e le issue di implementazione.
Lo studio ICH-600 è il modello: design e misure in [studio-fiber.md](studio-fiber.md).

- ICH-601, fatto (PR #45): calcolo parallelo in Ractor; design, fatti e scelte D1–D9 in
  [studio-ractor.md](studio-ractor.md). Issue di implementazione: ICH-608 (fatta nel lotto 20, PR #49), che ha aperto
  ICH-619 (fatta nel lotto 36, PR #72). Lezione
  della review: ogni fatto dello studio ha una prova in `benchmark/ractor/facts.rb` ([lezioni.md](lezioni.md)).
- ICH-602, fatto (PR #47): rilascio del GVL nelle scritture sul terminale; inventario, fatti, porta esclusiva in
  `Guard` e scelte D1–D5 in [studio-gvl.md](studio-gvl.md). Issue di implementazione: ICH-609, ICH-611 e ICH-612
  (gruppo K, fatte nei lotti 21, 22 e 25) e il difetto ICH-610 (gruppo L, fatto nel lotto 23). Lezione della review: i costi di una scelta si
  misurano nella configurazione del design, e i fatti anche nel caso sfavorevole ([lezioni.md](lezioni.md)).

## ICH-542 in Blocked

- Scelta dell'utente del 2026-12-02 (lotto 26, PR #55, merge `0fb457f`): il difetto è del C di notcurses, quindi il
  wrapper rifiuta soltanto la chiamata (`ArgumentError` prima del C con il cursore fuori da (0, 0)) e la issue aspetta
  il fix a monte. Scartati: disegnare al cursore con un piano temporaneo, e costruire i pixel in Ruby (serve il
  binding di libqrcodegen nella Fase 1).
- Il fix del C (`fill.c:612-618`: indici del buffer da 0; `y` e `x` del blit dal cursore) è ICH-634 (Done per
  scelta dell'utente, all'apertura della PR): PR [#2958](https://github.com/dankamongmen/notcurses/pull/2958) verso
  `dankamongmen/notcurses`, dal fork `/mnt/data/Sviluppo/Progetti/Fork/20261118_notcurses` (branch
  `fix/qrcode-cursor-overflow`, commit `5de55293e`, con il subcase `QRCodeAtCursor` in `src/tests/fills.cpp`). Al
  2026-12-02 la PR è aperta e il difetto è ancora nel ramo principale di notcurses: lo stato si legge con
  `gh pr view 2958 -R dankamongmen/notcurses`. La review ha lasciato aperti solo finding LOW e NIT sul test e sul
  testo, non corretti per scelta dell'utente.
- Se la CI a monte della PR #2958 fallisce o il maintainer chiede modifiche, il lavoro riapre ICH-634 e prosegue nel
  fork (scelta dell'utente del 2026-12-13).
- Riprendi ICH-542 quando una versione di notcurses con il fix è usabile dalla gem: l'utente sceglie se togliere il
  controllo e disegnare al cursore; poi aggiorna YARD, `CHANGELOG` e [bug-notcurses.md](bug-notcurses.md) e chiudi la
  issue.
- Dopo il merge con `Refs` l'automazione di Linear ha lasciato la issue a In Progress (ICH-463 era andata a Done per
  la frase «close ICH-463» nel corpo della PR #27): lo stato Blocked l'ha messo la sessione.

## Consegne della fase

1. Una PR per lotto, con la CI verde e il merge confermato dall'utente.
2. Ogni issue della fase a Done, oppure chiusa o lasciata in Backlog con un motivo scritto nella issue.
3. I bug di notcurses nuovi in [bug-notcurses.md](bug-notcurses.md) e una voce del `CHANGELOG.md` per ogni fix
   (regola 11).
4. La coda aggiornata in [piano.md](piano.md), le decisioni in un commento sulla issue e l'esito di review e verify in
   un commento sulla PR.
5. Hindsight, bank `notcursesruby`, se il server risponde: decisioni e cause radice.
6. Alla fine della fase proponi il passo successivo e chiedi all'utente quale fase viene dopo. Candidate: la
   pubblicazione della gem, la causa del blocco raro su macOS.

## Controlli finali

Valgono alla chiusura di ogni lotto e alla fine della fase. I comandi sono in [comandi.md](comandi.md).

- CI verde su tutta la matrice sull'ultimo commit di `master` che ha una CI, di solito il merge del lotto: i commit
  `[skip ci]` dopo di lui cambiano solo documenti o commenti. Basta la CI verde dell'ultimo commit della PR, senza
  aspettare la run su `master`, se il merge ha lo stesso albero di quel commit
  (`git rev-parse <merge>^{tree} <ultimo commit della PR>^{tree}` dà due valori uguali): la CI della PR prova già
  quel contenuto. Con alberi diversi, per esempio se `master` è avanzato durante il lotto, aspetta la run su `master`
  (scelta dell'utente del 2026-12-01). La CI sostituisce i controlli in locale (scelta
  dell'utente del 2026-11-28): per ogni versione di Ruby un job esegue la suite in ordine normale e un altro quella
  in ordine casuale con un seme nuovo, e tutti e due `ruby -w`; nel job «4.0.9, ordine normale» la suite è quella con
  la coverage (soglie: 98 % totale, 90 % per file, con `spec/coverage_spec.rb` e `spec/notcurses/api_spec.rb`), e lo
  stesso job esegue `gem build`, `yard doc --fail-on-warning` con il 100 % documentato e `rubocop`. Un job saltato o
  rosso per l'infrastruttura va rilanciato prima della chiusura.
- Fase 1 (regola 1): il diff del lotto su `lib/notcurses/ffi` e `lib/notcurses/ffi.rb` è vuoto, salvo un cambio
  approvato dall'utente (comando in [comandi.md](comandi.md), «RuboCop, YARD e gem»). Dalla base della fase `ad0315b`
  il diff non è più vuoto: contiene i cambi approvati nei lotti.
- Se un lotto cambia codice usato solo su macOS (per esempio `Context#stop_notcurses`), scrivilo nella PR: la CI gira
  solo su Linux.
