# Handoff — prossima sessione

Aggiornato il 2026-12-13. Questo file dice solo cosa fare nella prossima sessione. Le regole di lavoro sono in
[CLAUDE.md](CLAUDE.md), la memoria del progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #77 (lotto 41, gruppo AK, ICH-682), merge `d7c2d9d`: ogni metodo d'istanza di `Visual`
  che usa il puntatore occupa il visual (`visual_guard`, strada «PIN completo»), e la coda di `Guard` è un Hash per
  identità. ICH-682 è a Done.
- Chiusura del lotto 41 fatta: memoria (`770e61c`), commento con l'esito di verify e review sulla PR #77, commenti
  «Decisioni del piano» e «Decisioni dopo la review» su ICH-682, retain in Hindsight (operazione
  `afb3ebd3-9203-4ae9-91e8-f6d52ffa09f1`), record delle metriche della PR #77 (`9b6c2a1`).
- Nessun lotto in corso: nessun worktree di lotto, nessun branch di lotto, nessuna PR aperta in questo repository.
- Ultima suite: CI di `master` su `d7c2d9d` verde (run `49152562302`); la CI dell'ultimo commit della PR, `dc50d0f`,
  con lo stesso albero, è verde su tutta la matrice (run `49152123767`). I commit dopo sono solo memoria, metriche e
  questo file, con `[skip ci]`.
- Il lotto 41 ha aperto, con la conferma dell'utente, ICH-725 (Bug Medium, gruppo AU: `Plane#close` da un Fiber o da
  un Thread nuovo nel gestore `trap` distrugge subito il piano) e ICH-726 (Bug Low, gruppo AV: `Context#drop_planes`
  chiude anche i `Visual`). Tutte e due sono in Backlog, senza un posto nell'ordine di
  [memory/piano.md](memory/piano.md).
- Ordine dei lavori in [memory/piano.md](memory/piano.md): le issue Low per file toccato, a partire da `visual.rb`:
  AJ (ICH-681), poi V (ICH-636). Le strade già scelte dall'utente sono nei commenti delle issue su Linear e nelle
  righe dei gruppi.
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
  Al 2026-12-13 la PR era aperta, senza commenti né review, con la CI a monte verde (3 check su 3).
- Sulla VPS Kitty 0.51.1 parte su un display virtuale (`xvfb-run`): la ricetta è nella skill `verify`, sezione
  «Kitty su Xvfb». L'app Ghostty non è installata: per Ghostty vale `ncvt` con il modo 2027.
- Le mutation di Linear passano dalla sessione principale con il comando che inizia esattamente con
  `python3 /home/ichelema/.claude/skills/trinity/skills/linear/scripts/linear.py mutation`, senza variabili prima e
  fuori da un ciclo; le variabili vanno in un file JSON (`--variables @<file>`) scritto con il tool Write
  ([memory/ambiente.md](memory/ambiente.md), «Linear»).
- `3_independent-review` vuole `model=` e `verify=` (per esempio `model=fable-high verify=deepseek`, l'ex `soft`); la
  tabella dei comandi di [CLAUDE.md](CLAUDE.md) lo descrive. Nel lotto 41 l'utente ha usato
  `model=gpt-sol-xhigh verify=sonnet-high` per tutti e due i giri.

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–5 di «Come riprendere il lavoro» in [CLAUDE.md](CLAUDE.md).
2. Controlla la PR a monte #2958, senza cambiarla:

   ```sh
   gh pr view 2958 -R dankamongmen/notcurses --json state,mergedAt,comments,reviews
   gh pr checks 2958 -R dankamongmen/notcurses
   ```

   Riporta all'utente lo stato in una riga. Se la CI è rossa, o il maintainer ha chiesto modifiche, riapri ICH-634
   e proponi all'utente il lavoro nel fork (scelta del 2026-12-13, nota «ICH-542 in Blocked» di
   [memory/fase-backlog.md](memory/fase-backlog.md)). Se la PR è nel ramo principale, aggiorna la
   nota «ICH-542 in Blocked» di [memory/fase-backlog.md](memory/fase-backlog.md) e la riga di
   [memory/bug-notcurses.md](memory/bug-notcurses.md), tabella «Piani».
3. Chiedi all'utente il posto di ICH-725 e ICH-726 nell'ordine (sezione sotto), poi aggiorna
   [memory/piano.md](memory/piano.md).
4. Esegui il passo 0 del lotto 42, con il primo gruppo dell'ordine scelto. Con l'ordine di oggi è AJ (ICH-681,
   `visual.rb`): strada scelta dall'utente il 2026-12-13 (commento su Linear), rifiutare in
   `Internal.keeping_glyphs_whole` se il piano è in rotazione. Poi proponi:

   ```text
   /trinity:workflow:1_create-worktree master ICH-681
   ```

   Se l'utente mette prima ICH-725 (Medium), il passo 0 è su ICH-725, e la strada si sceglie dentro `2_work-issue`
   (regola 14; il commento «Dato in più» su Linear aggiunge il caso di `Visual#blit(plane: p)`).

## Decisioni che servono all'utente

- Il posto nell'ordine di [memory/piano.md](memory/piano.md) di ICH-725 (Bug Medium, `plane.rb`, gruppo AU) e di
  ICH-726 (Bug Low, `context.rb`, gruppo AV), aperte nel lotto 41. Finora l'ordine mette i bug Medium prima delle
  issue Low (scelte dell'utente del 2026-12-08 e del 2026-12-13).
