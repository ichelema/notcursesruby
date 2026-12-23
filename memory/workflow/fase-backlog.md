# Fase «Issue in Backlog» — obiettivo, criteri e controlli

Si legge quando componi un gruppo o chiudi la fase. La coda dei lavori è in [piano.md](piano.md); lo stato di ogni
issue è in Linear, progetto `notcursesruby`.

## Obiettivo

Correggi le issue aperte in Backlog del progetto, nell'ordine di [piano.md](piano.md). Ogni lotto è un worktree, un
branch e una PR, con i comandi del workflow di Trinity ([CLAUDE.md](../../CLAUDE.md), «Workflow di un lotto»). La fase
cambia il comportamento della libreria solo per correggere i difetti descritti nelle issue.

Fuori scope, salvo una richiesta esplicita dell'utente: nuove funzionalità o widget non descritti da una issue, la
causa del blocco raro su macOS ([punti-aperti.md](../conoscenza/punti-aperti.md)), la pubblicazione della gem, job macOS
in CI, Windows.

## Avanzamento

- Fasi 1–5 complete. Dal 2026-11-15 la fase è «Issue in Backlog».

## Criteri dei lotti

1. prima la priorità di Linear (High, poi Medium, poi Low);
2. le issue che toccano lo stesso codice stanno nello stesso lotto;
3. un lotto contiene solo issue dello stesso tipo: `/trinity:workflow:1_create-worktree` ricava un solo prefisso di
   branch, `bug` per un bug e `improvments` per un miglioramento. Il comando guarda prima il tipo della issue, poi la
   label (`Bug`, `Improvement`), e chiede se nessuno dei due è chiaro.

Una issue nuova, nata da un lotto o aperta fuori dai lotti, entra nell'ordine di [piano.md](piano.md) con la scelta
dell'utente. Un lotto diviso prende una lettera (8, 8b, 8c, 8d) e non una rinumerazione: i numeri dei lotti dopo
restano quelli citati nei log in git.

## Note delle issue senza lotto

Solo le issue fuori dall'ordine di [piano.md](piano.md): una issue nell'ordine ha la sua riga in «Gruppi».

| Issue | Priorità | Label | Problema | Note |
| --- | --- | --- | --- | --- |
| ICH-603 | Low | Bug | Su uno stdplane che scorre, un "\n" che lo fa scorrere lascia sullo schermo una riga vuota prima dell'ultima; il piano è giusto e `Context#refresh` riallinea lo schermo | Lotto 9c. Anche su `master` e con la FFI diretta. Visto su `ncvt` e su Kitty 0.51.1 in Xvfb (lotto 71): prima del fix serve una prova su Ghostty con un display (utente) |
| ICH-719 | Low | Improvement | Togliere i file di Claude dalla storia pubblica del repository quando lo strumento `wt` è operativo | Il repository resta pubblico; con `wt` operativo i 33 file di Claude diventano solo locali. La riscrittura della storia è solo pianificata, in `/home/ichelema/.claude/tmp/notcursesruby-file-claude/piano-riscrittura.md`, fuori dal repository: nessuna esecuzione senza una conferma esplicita dell'utente (regola 13). Fuori dall'ordine |
| ICH-832 | Low | Bug | Dopo l'init una sequenza spezzata fra due letture diventa una serie di tasti, e la successiva può far fallire l'`assert` di `in.c:2229` | Nata dal lotto 72. La correzione è nel C: si prova nel fork di notcurses, poi si propone con un commento sulla PR #2930, con la conferma dell'utente (regola 13). Nessuna PR in questo repository |

## Studi di design

Creati il 2026-11-24, dopo l'analisi delle prestazioni e della concorrenza
([prestazioni.md](../conoscenza/prestazioni.md)). ICH-600, ICH-601 e ICH-602 sono fatti. Ogni studio produce un design approvato dall'utente, un prototipo misurato e le issue di implementazione.
Lo studio ICH-600 è il modello: design e misure in [studio-fiber.md](../design/studio-fiber.md).

- ICH-601, fatto (PR #45): calcolo parallelo in Ractor; design, fatti e scelte D1–D9 in
  [studio-ractor.md](../design/studio-ractor.md). Issue di implementazione: ICH-608 (fatta nel lotto 20, PR #49), che ha
  aperto ICH-619 (fatta nel lotto 36, PR #72). Lezione
  della review: ogni fatto dello studio ha una prova in `benchmark/ractor/facts.rb`
  ([lezioni.md](../conoscenza/lezioni.md)).
- ICH-602, fatto (PR #47): rilascio del GVL nelle scritture sul terminale; inventario, fatti, porta esclusiva in
  `Guard` e scelte D1–D5 in [studio-gvl.md](../design/studio-gvl.md). Issue di implementazione: ICH-609, ICH-611 e
  ICH-612 (gruppo K, fatte nei lotti 21, 22 e 25) e il difetto ICH-610 (gruppo L, fatto nel lotto 23). Lezione della
  review: i costi di una scelta si misurano nella configurazione del design, e i fatti anche nel caso sfavorevole
  ([lezioni.md](../conoscenza/lezioni.md)).

## ICH-542 in Blocked

- Lotto 26 (PR #55, merge `0fb457f`): il difetto è del C di notcurses, quindi il
  wrapper rifiuta soltanto la chiamata (`ArgumentError` prima del C con il cursore fuori da (0, 0)) e la issue aspetta
  il fix a monte. Scartati: disegnare al cursore con un piano temporaneo, e costruire i pixel in Ruby (serve il
  binding di libqrcodegen nella Fase 1).
- Il fix del C (`fill.c:612-618`: indici del buffer da 0; `y` e `x` del blit dal cursore) è ICH-634 (Done all'apertura
  della PR): PR [#2958](https://github.com/dankamongmen/notcurses/pull/2958) verso
  `dankamongmen/notcurses`, dal fork `/mnt/data/Sviluppo/Progetti/Fork/20261118_notcurses` (branch
  `fix/qrcode-cursor-overflow`, commit `5de55293e`, con il subcase `QRCodeAtCursor` in `src/tests/fills.cpp`). Al
  2026-12-02 la PR è aperta e il difetto è ancora nel ramo principale di notcurses: lo stato si legge con
  `gh pr view 2958 -R dankamongmen/notcurses`. La review ha lasciato aperti solo finding LOW e NIT sul test e sul
  testo, non corretti.
- Se la CI a monte della PR #2958 fallisce o il maintainer chiede modifiche, il lavoro riapre ICH-634 e prosegue nel
  fork. Per i test C del fork `ctest` vuole doctest, che si installa senza root in un prefisso privato: clone di
  `doctest/doctest` al tag `v2.4.12` e `cmake --install` con `-DCMAKE_INSTALL_PREFIX=<prefisso>`; per notcurses
  `-DCMAKE_PREFIX_PATH=<prefisso>` e l'header come in [comandi.md](comandi.md). Tester e `ctest` girano su `ncvt`,
  almeno 50x24 (`ncvt -c 80 -r 30 -t <secondi> -- ...`); un solo subcase si lancia con
  `notcurses-tester -p <fork>/data -tc=Fills -sc=<nome> --out=<file>`. Dopo un abort della heap il tester resta
  fermo, perché notcurses intercetta `SIGABRT` (`unixsig.c`): sul codice senza fix usa un timeout con SIGKILL. Un
  programma C collegato alla build si prova contro due build con `LD_LIBRARY_PATH`, perché le librerie della build
  hanno `RUNPATH`, non `RPATH`.
- Riprendi ICH-542 quando una versione di notcurses con il fix è usabile dalla gem: l'utente sceglie se togliere il
  controllo e disegnare al cursore; poi aggiorna YARD, `CHANGELOG` e [bug-notcurses.md](../conoscenza/bug-notcurses.md)
  e chiudi la issue.
- Dopo il merge con `Refs` l'automazione di Linear ha lasciato la issue a In Progress (ICH-463 era andata a Done per
  la frase «close ICH-463» nel corpo della PR #27): lo stato Blocked l'ha messo la sessione.

## Consegne della fase

1. Una PR per lotto, con la CI verde e il merge confermato dall'utente.
2. Ogni issue della fase a Done, oppure chiusa o lasciata in Backlog con un motivo scritto nella issue.
3. I bug di notcurses nuovi in [bug-notcurses.md](../conoscenza/bug-notcurses.md) e una voce del `CHANGELOG.md` per ogni
   fix (regola 11).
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
  quel contenuto. Con alberi diversi, per esempio se `master` è avanzato durante il lotto, aspetta la run su `master`.
  La CI sostituisce i controlli in locale:
  per ogni versione di Ruby un job esegue la suite in ordine normale e un altro quella
  in ordine casuale con un seme nuovo, e tutti e due `ruby -w`; nel job «4.0.9, ordine normale» la suite è quella con
  la coverage (soglie: 98 % totale, 90 % per file, con `spec/coverage_spec.rb` e `spec/notcurses/api_spec.rb`), e lo
  stesso job esegue `gem build`, `yard doc --fail-on-warning` con il 100 % documentato e `rubocop`. Un job saltato o
  rosso per l'infrastruttura va rilanciato prima della chiusura.
- Fase 1 (regola 1): il diff del lotto su `lib/notcurses/ffi` e `lib/notcurses/ffi.rb` è vuoto, salvo un cambio
  approvato dall'utente (comando in [comandi.md](comandi.md), «RuboCop, YARD e gem»). Dalla base della fase `ad0315b`
  il diff non è più vuoto: contiene i cambi approvati nei lotti.
- Se un lotto cambia codice usato solo su macOS (per esempio `Context#stop_notcurses`), scrivilo nella PR: la CI gira
  solo su Linux.
