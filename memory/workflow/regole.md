# Regole vincolanti

Le regole valgono per ogni lotto e per ogni modifica al codice: leggile per intero prima di `2_work-issue`. Sono
vincolanti, non un consiglio come il resto della memoria, e valgono anche per le review.

Questo file è l'unico posto in cui una regola è scritta. Gli altri file, le spec, gli script e i log citano una
regola per numero («regola 11») e non ne riscrivono il testo: non rinumerare le regole. Una regola nuova prende il
numero successivo. Nessun altro file scrive quante regole ci sono.

Quando aggiungi o cambi una regola, prima del commit controlla quattro cose:

- la numerazione va da 1 all'ultima regola, senza salti e senza doppioni;
- ogni citazione per numero punta a una regola che esiste e che dice ancora quello che la citazione si aspetta.
  Trova le citazioni con
  `grep -rniE 'regol[ae] [0-9]+' CLAUDE.md handoff.md memory .claude/skills bin spec benchmark`;
- ogni percorso che la regola nomina esiste;
- ogni helper o metodo che la regola nomina è definito nel codice.

1. Non cambiare la Fase 1 (`lib/notcurses/ffi/`, `lib/notcurses/ffi.rb`) senza l'approvazione dell'utente. Se un
   fix lo richiede, fermati e chiedi.
2. Ogni puntatore opaco ha un distruttore (`close` o `destroy`). Il pattern `owned:` copre i puntatori non posseduti.
3. notcurses non è thread-safe e il wrapper non serializza i metodi: un contesto e i suoi oggetti si usano da un
   thread alla volta, e le sequenze (scrittura più render) le sincronizza chi usa più thread. Il wrapper garantisce
   solo che il rilascio del GVL non faccia sovrapporre due chiamate C: una chiamata che aspetta il terminale rilascia
   il GVL solo da `Guard.exclusive`, cioè se nessun altro thread è dentro un'operazione del wrapper e se la chiamata
   non può chiamare un callback Ruby dell'utente (veto), e intanto le operazioni degli altri thread aspettano
   all'ingresso di `Guard.run`. Le scritture brevi tengono il GVL: aspettano
   il terminale solo con il buffer del pty già pieno. L'a capo di una riga che fa scorrere lo stdplane rilascia il
   GVL solo se vale anche una terza condizione: nessun altro thread di `Thread.list` ha lo stato `"run"`
   (`Plane.computing_elsewhere?`, ICH-611). Ogni funzione nuova con `blocking: true` che tocca lo stato del
   contesto passa da `Guard.exclusive`. `Context.new(release_gvl: false)` spegne il rilascio (ICH-609). Le
   scritture lunghe di `Direct` (`putstr` e `print_aligned` oltre `Direct::LONG_WRITE` byte) rilasciano il GVL con le
   stesse condizioni, e `Direct.new(release_gvl: false)` lo spegne (ICH-612, lotto 25).
4. I metodi restituiscono `self` dove il chaining ha senso.
5. Nomi Ruby: `snake_case`, suffisso `?` per i predicati, nessun prefisso `nc` o `notcurses_`.
6. Ogni ritorno C che indica un errore (-1 o NULL) diventa un'eccezione con un messaggio chiaro.
7. Le opzioni con un default sono keyword arguments. `spec/notcurses/api_spec.rb` controlla le regole 5 e 7.
8. `define_method` e `method_missing` sono vietati, anche in `spec/`: nelle spec
   i metodi generati si scrivono come testo con `module_eval`, come in `spec/integration/gvl_spec.rb`.
9. Ogni metodo pubblico ha un commento YARD con `@param`, `@return` e `@raise`.
10. Dipendenze runtime: solo la gem `ffi`. Ruby >= 3.1.
11. Ogni fix parte da una spec che fallisce sul codice attuale: prima la spec, poi il fix, poi la suite completa.
    Per i fix di un round di review la suite completa è quella della CI sul push del round (`CLAUDE.md`, «Dopo un
    round di fix della review»).
    Una spec di un crash (SIGSEGV, abort, double free) o di un blocco esegue il caso in un processo figlio con un
    timeout e controlla lo stato di uscita, così la suite sopravvive anche prima del fix. Un bug di notcurses nuovo
    va in [bug-notcurses.md](../conoscenza/bug-notcurses.md), nella tabella della sua area. Ogni fix ha una voce in
    `Fixed` di `[Unreleased]` in `CHANGELOG.md`.
12. Una dipendenza di sviluppo nuova richiede l'approvazione dell'utente e va in un gruppo del `Gemfile`. Elenca ogni
    cambio a `Gemfile` e `Gemfile.lock` nel corpo della PR. Dopo un cambio del lockfile controlla il job Ruby 3.2.11
    della CI (`parallel < 2`).
13. Le azioni esterne o difficili da annullare richiedono la conferma esplicita dell'utente: merge di una PR, tag,
    release, impostazioni del repository, secret, GitHub Pages. Il push dei branch dei lotti, l'apertura delle PR e
    il push su `origin/master` dei commit di sola documentazione sono autorizzati.
14. Una scelta con due letture valide spetta all'utente: chiedi con AskUserQuestion. Se hai dubbi, fermati e
    chiarisci con l'utente.
15. Lingua: commit, titolo e corpo delle PR, voci di `CHANGELOG.md` e note delle GitHub Release in inglese
    (label di progetto `git:en`, per esempio `fix(plane): ...`); issue e commenti su Linear in italiano (label
    `lang:it`). `handoff.md`, `CLAUDE.md` e `memory/` restano in italiano.
    Ogni lotto scrive le sue voci in `[Unreleased]` di `CHANGELOG.md`, sotto `Added`, `Changed`, `Removed`,
    `Fixed` o `Known limitations`. Nelle voci le citazioni (messaggi d'errore del wrapper, anche in italiano, e di
    altre librerie) restano alla lettera tra virgolette ASCII `"…"`, e i decimali hanno il punto.
16. Un lotto tocca solo il codice delle sue issue. Se un fix richiede un cambio che appartiene a un altro lotto o a
    un'altra issue, fermati e chiedi all'utente. Un difetto nuovo trovato in review diventa una issue nuova in
    Backlog, con la conferma dell'utente.
17. Prima del merge di ogni PR: CI verde su tutta la matrice e soglie di coverage invariate.
18. RuboCop: `bundle exec rubocop` esce con 0 prima di ogni PR. Un file nuovo passa da ogni cop di Standard (stringhe
    con le virgolette doppie); `.rubocop_todo.yml` non va rigenerato per far passare codice nuovo: dal lotto 15 (ICH-469)
    elenca solo cop che RuboCop non corregge in sicurezza.
19. Ogni file Ruby nuovo in `lib/`, `spec/` ed `examples/` ha l'intestazione di due righe
    (`# Generated from notcurses 3.0.18` e `# Source: ...`).
20. Un controllo prima della chiamata C, o un workaround, che prevede il comportamento del C si scrive dopo aver letto
    per intero la funzione C che **scrive** (non solo quella che carica o legge), compreso il percorso d'errore e
    quello che cambia nel framebuffer prima del fallimento. Il commento del wrapper cita quelle righe (`file.c:riga`).
    Aggiungi al piano di `2_work-issue` una riga «Percorso C letto» con le funzioni e le righe. Le spec di «piano
    invariato» usano gli helper di `spec/support/nc_helpers.rb`: `NcHelpers.occupy_row` (celle di arrivo occupate,
    glifo largo, colori non di default), `NcHelpers.fill_egcpool` e `NcHelpers.big_egc` (egcpool pieno) e il
    confronto di `NcHelpers.plane_snapshot` prima e dopo (lotto 8b: la scrittura su una riga vuota nascondeva il
    difetto).
21. La segmentazione di Ruby cambia con la versione di Unicode: Ruby 3.1 usa la 13.0, Ruby 3.2-3.4 la 15.0, Ruby 4.0
    la 17.0 (per esempio, prima della 15.1 Ruby divide il coniugato "क्ष"). Se il diff tocca grapheme o Unicode
    (`grapheme_clusters`, `each_grapheme_cluster`, `\X`, `\p{...}`, `unicode_normalize`, `Notcurses.strwidth`,
    codepoint `\u` nelle spec), prima della PR esegui le spec cambiate anche con `bin/spec31` (Ruby 3.1.7).
    Una spec il cui risultato dipende dalla versione ricava l'atteso da Ruby al momento (per esempio
    `str.grapheme_clusters.size == 1`) e controlla tutti e due i rami. Ruby 3.2-3.4 li prova solo la CI (lotto 8b: la
    CI è fallita su Ruby 3.1-3.4 dopo i fix della review).
22. Un testo che dice all'utente che cosa fare (messaggio d'errore, YARD, `CHANGELOG`, per esempio «usa Plane#putstr»)
    è un'affermazione: prima del commit la provi sulla superficie, cioè sullo schermo con
    `.claude/skills/verify/screen` quando riguarda quello che si vede, con uno script sull'API pubblica negli altri
    casi. Se un acceptance criterion chiede un consiglio, provalo prima di scrivere la spec; se non regge, proponi
    all'utente il testo nuovo del criterio e, dopo la conferma, aggiorna la issue su Linear.
    `screen` usa `ncvt` (Ghostty): un terminale diverso, per esempio Kitty, si prova solo con un display (lotto 8b: il
    consiglio di `putstr` per le bandiere lasciava residui sullo schermo, trovato solo nel verify dopo la PR).
23. Una review prova l'egcpool pieno (EGC da 6 MB), i piani con bitmap su un pty finto (sixel e Kitty:
    `bitmap_plane_script` in `spec/integration/pty_spec.rb`), i piani che hanno fatto scroll, le metà sinistre
    orfane, i callback di resize che cambiano il piano e i gestori `trap`. Non rincorre ogni finestra dei gestori
    `trap`: i workaround che leggono i campi privati restringono le finestre, e lo YARD lo dice.
24. Un reviewer esegue rspec con `mise -C "<rev-path>" x -- bundle exec rspec ...`, senza `cd`, scrive i file di
    appoggio solo in `<rev-path>/.review-tmp/` e non usa `rm`. Non esegue la suite completa: esegue le spec dei file
    del diff e quelle del codice che li usa, anche con Ruby 3.1.7 e 3.4.12 quando il diff tocca Fiber, thread o
    Unicode. La suite completa l'hanno già eseguita il gate e la CI. Prima di
    rimuovere un worktree di review in cui sono girati script su terminali muti, chi lo rimuove controlla con
    `pgrep` i processi orfani fermi nell'init.
25. Dopo una prova su un terminale vero, per esempio Kitty, il terminale torna pulito: modo del tty, schermo normale,
    cursore visibile, immagini kitty cancellate (regola 16 della Fase 5).
26. Una modifica di `2_work-simplify` che cambia come il wrapper legge o scrive memoria C (campi privati,
    `get_bytes`, `put_bytes`, `read_bytes`, framebuffer, egcpool, buffer di un `ncvisual`) confronta prima e dopo:
    quante letture dello stato C, quale codice Ruby sta fra una lettura e l'uso del dato (lì gira un gestore
    `trap`), e se offset e misure vengono dalle dimensioni lette nella stessa espressione della copia. Se il
    confronto apre una finestra nuova, una spec la prova prima del commit (regola 11), oppure la modifica non si fa.
    Con una spec nuova il gate di fine simplify è quello completo (lotto 30: `60e5565` ha diviso in righe la copia
    del framebuffer di `Plane#wide_cells`, e un `trap` che rimpiccioliva il piano fra due righe dava SIGSEGV).
27. Un costo scritto nello YARD, nel `CHANGELOG` o nel corpo della PR (tempo, letture di celle, allocazioni) dice la
    condizione della misura e riporta anche il caso peggiore misurato: l'input che il fix non accelera (per esempio
    glifi larghi, piano con un bitmap, piano che ha fatto scroll). Il benchmark del piano di `2_work-issue` misura
    tutti e due i casi, sul branch e su `master` (lotto 30: «circa 1 ms» per un blit `:braille` 60x200 valeva solo
    senza glifi larghi; con il piano pieno di CJK il costo restava 40 ms, come su `master`).
28. Una correzione che dipende da una guardia, un limite, un intervallo o un ordine si prova con un mutante: una
    modifica realistica e piccola che la toglie o la sposta, e almeno una spec deve diventare rossa. Vale per i fix
    con un confine, non per ogni fix; i mutanti di un fix sono al massimo tre e li esegue chi implementa prima della
    PR, non i reviewer. Il piano di `2_work-issue` elenca i mutanti e la PR riporta quelli fermati sul totale; i
    comandi e il formato della lista sono in [comandi.md](comandi.md), «Mutanti». `bin/mutate` ripete gli esempi
    falliti con lo stesso seme e dà `KILLED` solo se falliscono di nuovo sul mutante e almeno uno passa sul codice
    originale; negli altri casi l'esito è `ERROR` (una spec rossa anche senza il mutante, o un falso rosso per carico,
    non ferma il mutante).
