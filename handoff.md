# Handoff — prossima sessione

Aggiornato il 2026-12-13. Questo file dice solo cosa fare nella prossima sessione. Le regole di lavoro sono in
[CLAUDE.md](CLAUDE.md), la memoria del progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #76 (lotto 40, gruppo AE, ICH-658 e ICH-659), merge `9659acc`: un oggetto di cattura
  per ogni pressione del mouse in `Notcurses::UI::App` (`App::Capture`). ICH-658 e ICH-659 sono a Done.
- Chiusura del lotto 40 fatta: memoria (`954bbcd`), commento con l'esito di verify e review sulla PR #76, commenti
  «Decisioni del piano» (ICH-658 e ICH-659) e «Decisioni dopo la review» (ICH-658), retain in Hindsight (operazione
  `2733282b-27d0-49d2-89ed-01437af1228d`). Il record delle metriche della PR #76 lo scrive `5_remove-worktree` dopo
  questo file.
- Nessun lotto in corso: nessun worktree di lotto, nessun branch di lotto, nessuna PR aperta in questo repository.
- Ultima suite: CI di `master` su `136be47` verde (run `49069648660`), dopo `d96a886` (`bin/pspec` nella CI, verde,
  run `49068653372`). I commit dopo sono solo documenti, memoria e la skill `verify`, con `[skip ci]`.
- Decisioni aperte di questo file chiuse tutte il 2026-12-13, con l'utente: le strade scelte sono nei commenti
  delle issue su Linear e nelle righe dei gruppi di [memory/piano.md](memory/piano.md). Ordine dei lavori nuovo:
  prima ICH-682 (gruppo AK, unico Medium), poi le Low per file toccato. ICH-711 e ICH-638 a Done, ICH-647 a Canceled;
  aperte ICH-717 (costo di `Plane#putstr` su testi enormi), ICH-719 (storia pubblica) e ICH-720 (sospetto Latin-1
  di `Menu`). Prima review dei lotti con una macchina a stati: `4_review-fix-loop` ([CLAUDE.md](CLAUDE.md)).
  `ncvt` ha le opzioni `-i FILE` e `-p LxA` per tasti e mouse (skill `verify`).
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
- `3_independent-review` dal 2026-12-13 vuole `model=` e `verify=` (per esempio `model=fable-high verify=deepseek`,
  l'ex `soft`); la tabella dei comandi di [CLAUDE.md](CLAUDE.md) lo descrive.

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
3. Esegui il passo 0 del lotto 41: ICH-682 (gruppo AK, Medium), scelta dell'utente del 2026-12-13. La strada non
   è ancora scelta: dentro `2_work-issue`, prima del piano, un parere di `trinity:deep-reasoner` cerca un'altra
   strada oltre a «PIN» e al limite nello YARD, poi l'utente sceglie (regola 14; commento del 2026-12-13 su
   Linear). Poi proponi:

   ```text
   /trinity:workflow:1_create-worktree master ICH-682
   ```

## Decisioni che servono all'utente

Nessuna al 2026-12-13. La strada di ICH-682 si sceglie dopo il parere, dentro `2_work-issue` (passo 3 sopra).
