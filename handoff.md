# Handoff — prossima sessione

Aggiornato il 2026-12-14. Questo file dice solo cosa fare nella prossima sessione. Le regole di lavoro sono in
[CLAUDE.md](CLAUDE.md), la memoria del progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #81 (lotto 45, gruppo AZ, ICH-736), merge `adea621`: `Visual.blit_rgb_packed` passa
  da `Visual.blit_buffer` come gli altri `blit_*`, e da un callback di notcurses disegna e restituisce il piano.
  ICH-736 è a Done.
- Chiusura del lotto 45 fatta: memoria (`f443bd9`), commento con l'esito di verify e review sulla PR #81, commenti
  «Decisioni del piano» e «Decisioni dopo la review» su ICH-736, retain in Hindsight (operazione
  `e9c283a0-4aca-4a54-8d29-e58a1fbc29e9`).
- Il lotto ha aperto ICH-745 (Bug Low, Backlog): `Plane#half_at` e `#stale_right_half?` chiamano `nccell_release`
  con una cella nil dopo un'eccezione asincrona. Per scelta dell'utente del 2026-12-14 è nel gruppo AG, insieme a
  ICH-669 (commento «Posto nell'ordine» su ICH-745).
- Nessun lotto in corso: nessun worktree di lotto, nessun branch di lotto, nessuna PR aperta in questo repository.
- Ultima suite: la CI dell'ultimo commit della PR #81, `2673e74`, è verde su tutta la matrice (run `49374426509`);
  il merge `adea621` ha lo stesso albero. I commit dopo sono memoria, metriche e handoff con `[skip ci]`.
- Ultima versione rilasciata: `v0.2.0` del 2026-12-14. `[Unreleased]` di `CHANGELOG.md` ha voci non rilasciate: tre
  in `Fixed` (ICH-681, ICH-636, ICH-736), una in `Changed` (ICH-636) e una in `Known limitations` (ICH-734 e
  ICH-735).
- Ordine dei lavori in [memory/piano.md](memory/piano.md): le issue Low per file toccato. Il blocco `visual.rb` è
  finito; ora `context.rb`: AV (ICH-726), BA (ICH-737); poi `plane.rb`: AG (ICH-669, ICH-745), Y, AL, AS, AX. Le
  strade già scelte dall'utente sono nei commenti delle issue su Linear e nelle righe dei gruppi. Il prossimo lotto è
  il 46.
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
- `3_independent-review` vuole `model=` e `verify=`. Nel lotto 45 l'utente ha usato `model=fable-xhigh
  verify=gpt-sol-high`, e il reviewer Fable ha funzionato.
- Nella shell degli strumenti le spec «input da stdin chiuso» di `spec/notcurses/context_spec.rb` falliscono senza
  `< /dev/null`: lancia rspec come dicono i comandi di [memory/comandi.md](memory/comandi.md).
- Nei worktree il submodule `notcurses` non c'è: i sorgenti C si leggono dal checkout principale
  (`notcurses/src/`), in sola lettura.

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–5 di «Come riprendere il lavoro» in [CLAUDE.md](CLAUDE.md).
2. Esegui il passo 0 del lotto 46, gruppo AV (ICH-726, `context.rb`): `Context#drop_planes` chiude anche i `Visual`
   (e `Notcurses::UI::App`), perché `close_children` gira senza filtro, mentre il suo YARD parla solo dei widget. La
   strada è da scegliere (regola 14): chiudere solo i figli con un piano, o dire nello YARD che chiude anche i
   `Visual`. Poi proponi:

   ```text
   /trinity:workflow:1_create-worktree master ICH-726
   ```

## Decisioni che servono all'utente

- Il posto di ICH-737 nell'ordine: oggi è nel blocco `context.rb` (gruppo BA), ma la causa non è provata e il file
  toccato non è certo. Confermare il posto, o spostarla.
- I due difetti fuori perimetro del lotto 44, in [memory/punti-aperti.md](memory/punti-aperti.md) («Blit `:pixel`
  con scaling su un piano esistente»): aprire una issue Bug Low in Backlog per ciascuno, oppure lasciarli lì.
