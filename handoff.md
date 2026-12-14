# Handoff — prossima sessione

Aggiornato il 2026-12-14. Questo file dice solo cosa fare nella prossima sessione. Le regole di lavoro sono in
[CLAUDE.md](CLAUDE.md), la memoria del progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #79 (lotto 43, gruppo AJ, ICH-681), merge `edb571c`: un blit o uno stream `:pixel`
  sul piano in rotazione solleva `PlaneError` prima della chiamata C (`Visual::Internal.keeping_glyphs_whole`,
  `Visual#stream`). ICH-681 è a Done.
- Chiusura del lotto 43 fatta: memoria (`bff0332`), commento con l'esito di verify e review sulla PR #79, commenti
  «Decisioni del piano» e «Decisioni dopo la review» su ICH-681, retain in Hindsight (operazione
  `35e2c6a9-afa2-4a62-aeaa-f87d306192d5`). Il retain della release `v0.2.0` è fatto (operazione
  `ffa34a2a-6556-4258-9bde-5986f255760f`).
- Nessun lotto in corso: nessun worktree di lotto, nessun branch di lotto, nessuna PR aperta in questo repository.
- Ultima suite: la CI di `master` sul merge `edb571c` è verde su tutta la matrice (run `49208214334`); anche quella
  dell'ultimo commit della PR, `2eb1102`, con lo stesso albero (run `49207133381`). I commit dopo sono memoria,
  metriche e handoff con `[skip ci]`.
- Ultima versione rilasciata: `v0.2.0` del 2026-12-14. `[Unreleased]` di `CHANGELOG.md` ha voci non rilasciate: una
  in `Fixed` (ICH-681) e due in `Known limitations` (ICH-734 e ICH-735; ICH-736).
- Il commit di fix della review della PR #79 (`2eb1102`) non ha avuto una review propria: l'utente ha fatto il merge
  dopo i fix, con la CI verde.
- Il lotto 43 ha aperto, con la conferma dell'utente, quattro issue Bug Low in Backlog, messe nell'ordine di
  [memory/piano.md](memory/piano.md) con la regola «issue Low per file toccato»: ICH-734 (gruppo AX, `plane.rb`: il
  piano temporaneo della rotazione è fuori dalla guardia), ICH-735 (gruppo AY, widget: `Tabbed#redraw` sul piano in
  rotazione), ICH-736 (gruppo AZ, `visual.rb`: `Visual.blit_rgb_packed` nei callback), ICH-737 (gruppo BA,
  `context.rb`: Fiber abbandonato nel callback di resize di una rotazione, SIGSEGV all'uscita con un pty).
- Ordine dei lavori in [memory/piano.md](memory/piano.md): le issue Low per file toccato. `visual.rb`: V (ICH-636),
  poi AZ (ICH-736); poi `context.rb`: AV (ICH-726), BA (ICH-737). Le strade già scelte dall'utente sono nei commenti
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
  Al 2026-12-14 la PR era aperta e non unita, con la CI verde, senza commenti e senza review.
- Sulla VPS Kitty 0.51.1 parte su un display virtuale (`xvfb-run`): la ricetta è nella skill `verify`, sezione
  «Kitty su Xvfb». L'app Ghostty non è installata: per Ghostty vale `ncvt` con il modo 2027. Un blit `:pixel` si
  prova sul terminale finto a pixel delle spec (`pixel_terminal_script` in `spec/integration/pty_spec.rb`).
- Le mutation di Linear passano dalla sessione principale con il comando che inizia esattamente con
  `python3 /home/ichelema/.claude/skills/trinity/skills/linear/scripts/linear.py mutation`, senza variabili prima e
  fuori da un ciclo; le variabili vanno in un file JSON (`--variables @<file>`) scritto con il tool Write
  ([memory/ambiente.md](memory/ambiente.md), «Linear»).
- `3_independent-review` vuole `model=` e `verify=` (per esempio `model=fable-high verify=deepseek`, l'ex `soft`); la
  tabella dei comandi di [CLAUDE.md](CLAUDE.md) lo descrive. Nel lotto 43 l'utente ha usato
  `model=fable-high verify=deepseek`.
- Nella shell degli strumenti le spec «input da stdin chiuso» di `spec/notcurses/context_spec.rb` falliscono senza
  `< /dev/null`: lancia rspec come dicono i comandi di [memory/comandi.md](memory/comandi.md).
- Nei worktree il submodule `notcurses` non c'è: i sorgenti C si leggono dal checkout principale
  (`notcurses/src/`), in sola lettura.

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
3. Esegui il passo 0 del lotto 44, gruppo V (ICH-636, `visual.rb`): `Visual#blit(plane:, blitter: :pixel, y: :top)`
   su un piano esistente sposta il piano di una riga e ne perde la prima; `x: :left` è da misurare. Poi proponi:

   ```text
   /trinity:workflow:1_create-worktree master ICH-636
   ```

## Decisioni che servono all'utente

- Il posto di ICH-737 nell'ordine: oggi è nel blocco `context.rb` (gruppo BA), ma la causa non è provata e il file
  toccato non è certo. Confermare il posto, o spostarla.
