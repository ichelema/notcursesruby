# Handoff — prossima sessione

Aggiornato il 2026-12-14. Questo file dice solo cosa fare nella prossima sessione. Le regole di lavoro sono in
[CLAUDE.md](CLAUDE.md), la memoria del progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #78 (lotto 42, gruppo AU, ICH-725), merge `8f8e90b`: `Plane#close`,
  `Plane#family_destroy` e `Widget#close` aspettano che nessuna operazione sia in corso, se un'operazione in corso
  non è del chiamante (`Guard.deferral`, `Guard::IdleJob`). ICH-725 è a Done.
- Chiusura del lotto 42 fatta: memoria (`87ce963`), commento con l'esito di verify e review sulla PR #78, commenti
  «Decisioni del piano» e «Decisioni dopo la review» su ICH-725, retain in Hindsight (operazione
  `bac109de-ba30-41e2-81c9-587d21473c5b`), record delle metriche della PR #78 (`4502176`).
- Nessun lotto in corso: nessun worktree di lotto, nessun branch di lotto, nessuna PR aperta in questo repository.
- Ultima suite: la CI dell'ultimo commit della PR, `b45e4dc`, con lo stesso albero del merge, è verde su tutta la
  matrice (run `49183268169`). Anche la run di `master` su `8f8e90b` è verde (`49185537565`). I commit dopo sono
  documenti, memoria e metriche con `[skip ci]`, più il commit di bump della voce sotto.
- Prima release: `v0.2.0` del 2026-12-14. Commit di bump `685480d` (`chore(release): 0.2.0`), tag `v0.2.0` e
  GitHub Release pubblicati con le due conferme dell'utente (regola 13). CI di `master` su `685480d` verde su tutta
  la matrice (run `49187216903`). `[Unreleased]` di `CHANGELOG.md` è vuoto: la prossima voce la scrive il lotto 43.
  I titoli del changelog ora sono in inglese (`Added`, `Changed`, `Removed`, `Fixed`, `Known limitations`: regola
  11). La procedura di rilascio è nella sezione «Rilascio» di [CLAUDE.md](CLAUDE.md).
- L'ultimo commit di fix della PR #78 (`b45e4dc`, terzo giro di review) non ha avuto una review propria: l'utente
  ha scelto il merge dopo il verify `PASS` e la CI verde.
- Il lotto 42 ha aperto, con la conferma dell'utente, ICH-733 (Bug Low, gruppo AW: la pulizia di `Widget#close_now`
  dopo il distruttore C può fermarsi a metà). È in Backlog, nel blocco dei widget dell'ordine di
  [memory/piano.md](memory/piano.md).
- Ordine dei lavori in [memory/piano.md](memory/piano.md): le issue Low per file toccato, a partire da `visual.rb`:
  AJ (ICH-681), poi V (ICH-636); poi `context.rb`: AV (ICH-726). Le strade già scelte dall'utente sono nei commenti
  delle issue su Linear e nelle righe dei gruppi.
- File di Claude nel repository pubblico, scelta dell'utente del 2026-12-12: il repository resta pubblico; quando lo
  strumento `wt` sarà operativo, i 33 file di Claude diventeranno solo locali. La riscrittura della storia pubblica
  è solo pianificata, nel piano `/home/ichelema/.claude/tmp/notcursesruby-file-claude/piano-riscrittura.md`, fuori
  dal repository, e nella issue ICH-719 (Backlog, senza posto nell'ordine): nessuna esecuzione senza una conferma
  esplicita dell'utente (regola 13).
- Le pagine «Decisions» e «Conventions» del bank Hindsight possono dire ancora la regola del lotto 35 sulle
  scorciatoie di sezione (somma dei `wcwidth` uguale a `ncstrwidth`): oggi è falsa. Vale la voce «Sezioni di
  `Menu.new`» di [memory/lezioni.md](memory/lezioni.md), «Scelte di design chiuse».
- ICH-542 è in Blocked: aspetta una versione di notcurses con il fix di `ncplane_qrcode`, nella PR a monte
  [#2958](https://github.com/dankamongmen/notcurses/pull/2958) di `dankamongmen/notcurses` (ICH-634, Done), dal fork
  `/mnt/data/Sviluppo/Progetti/Fork/20261118_notcurses` (branch `fix/qrcode-cursor-overflow`, commit `5de55293e`).
  Al 2026-12-14 la PR era aperta e non unita.
- Sulla VPS Kitty 0.51.1 parte su un display virtuale (`xvfb-run`): la ricetta è nella skill `verify`, sezione
  «Kitty su Xvfb». L'app Ghostty non è installata: per Ghostty vale `ncvt` con il modo 2027.
- Le mutation di Linear passano dalla sessione principale con il comando che inizia esattamente con
  `python3 /home/ichelema/.claude/skills/trinity/skills/linear/scripts/linear.py mutation`, senza variabili prima e
  fuori da un ciclo; le variabili vanno in un file JSON (`--variables @<file>`) scritto con il tool Write
  ([memory/ambiente.md](memory/ambiente.md), «Linear»).
- `3_independent-review` vuole `model=` e `verify=` (per esempio `model=fable-high verify=deepseek`, l'ex `soft`); la
  tabella dei comandi di [CLAUDE.md](CLAUDE.md) lo descrive. Nel lotto 42 l'utente ha usato
  `model=gpt-sol-high verify=sonnet-xhigh` per tutti e tre i giri.
- Nella shell degli strumenti le spec «input da stdin chiuso» di `spec/notcurses/context_spec.rb` falliscono senza
  `< /dev/null`: lancia rspec come dicono i comandi di [memory/comandi.md](memory/comandi.md).

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–5 di «Come riprendere il lavoro» in [CLAUDE.md](CLAUDE.md).
2. Fai il retain in Hindsight della prima release, con il formato di
   `.claude/skills/hindsight-notcursesruby/SKILL.md`: la sessione che l'ha fatta lavorava dal repository di Trinity
   e scriveva in un altro bank. Fatti da salvare: le scelte dell'utente del 2026-12-13 (le voci si scrivono nella
   PR e non si generano dai commit; titoli del changelog in inglese; il tag nasce solo al rilascio; numero e
   pubblicazione chiedono due conferme) e la release `v0.2.0` del 2026-12-14. Fonte: sezione «Rilascio» di
   [CLAUDE.md](CLAUDE.md).
3. Controlla la PR a monte #2958, senza cambiarla:

   ```sh
   gh pr view 2958 -R dankamongmen/notcurses --json state,mergedAt,comments,reviews
   gh pr checks 2958 -R dankamongmen/notcurses
   ```

   Riporta all'utente lo stato in una riga. Se la CI è rossa, o il maintainer ha chiesto modifiche, riapri ICH-634
   e proponi all'utente il lavoro nel fork (scelta del 2026-12-13, nota «ICH-542 in Blocked» di
   [memory/fase-backlog.md](memory/fase-backlog.md)). Se la PR è nel ramo principale, aggiorna la
   nota «ICH-542 in Blocked» di [memory/fase-backlog.md](memory/fase-backlog.md) e la riga di
   [memory/bug-notcurses.md](memory/bug-notcurses.md), tabella «Piani».
4. Esegui il passo 0 del lotto 43, gruppo AJ (ICH-681, `visual.rb`): strada scelta dall'utente il 2026-12-13
   (commento su Linear), rifiutare in `Internal.keeping_glyphs_whole` se il piano è in rotazione. Poi proponi:

   ```text
   /trinity:workflow:1_create-worktree master ICH-681
   ```

## Decisioni che servono all'utente

Nessuna.
