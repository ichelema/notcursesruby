# Handoff — prossima sessione

Aggiornato il 2026-12-14. Questo file dice solo cosa fare nella prossima sessione. Le regole di lavoro sono in
[CLAUDE.md](CLAUDE.md), la memoria del progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #80 (lotto 44, gruppo V, ICH-636), merge `e254d40`: un blit `:pixel` su un piano
  esistente con `y:`/`x:` simbolici allinea il bitmap dentro l'area che il piano aveva prima del blit, senza perdere
  righe (`Visual::Internal.unalign!`, `align_in!`, `moved_since`; `Visual#stream` dopo ogni frame). ICH-636 è a
  Done.
- Chiusura del lotto 44 fatta: memoria (`32df94a`), commento con l'esito di verify e review sulla PR #80, commenti
  «Decisioni del piano», «Decisioni dopo la review» e «Decisioni dopo la seconda review» su ICH-636, retain in
  Hindsight (operazione `62835891-fa50-4a58-90e3-be62f026bc52`).
- Nessun lotto in corso: nessun worktree di lotto, nessun branch di lotto, nessuna PR aperta in questo repository.
- Ultima suite: la CI dell'ultimo commit della PR #80, `03d6472`, è verde su tutta la matrice (run `49242709304`);
  il merge `e254d40` ha lo stesso albero. I commit dopo sono memoria, metriche e handoff con `[skip ci]`.
- Il verify della PR #80 (PASS, 22 prove) è sul primo commit `67cfa3d`: dopo i fix delle due review non è stato
  ripetuto, e l'utente ha fatto il merge con la CI verde.
- Ultima versione rilasciata: `v0.2.0` del 2026-12-14. `[Unreleased]` di `CHANGELOG.md` ha voci non rilasciate: due
  in `Fixed` (ICH-681, ICH-636), una in `Changed` (ICH-636) e due in `Known limitations` (ICH-734 e ICH-735;
  ICH-736).
- Ordine dei lavori in [memory/piano.md](memory/piano.md): le issue Low per file toccato. `visual.rb`: AZ (ICH-736);
  poi `context.rb`: AV (ICH-726), BA (ICH-737). Le strade già scelte dall'utente sono nei commenti delle issue su
  Linear e nelle righe dei gruppi. Il prossimo lotto è il 45.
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
  prova sul terminale finto a pixel delle spec (`pixel_terminal_script` in `spec/integration/pty_spec.rb`); la
  posizione del bitmap si legge dai byte ricevuti (CUP, anche seguito da HPA `\e[<col>G`, prima della sequenza sixel
  o Kitty).
- Le mutation di Linear passano dalla sessione principale con il comando che inizia esattamente con
  `python3 /home/ichelema/.claude/skills/trinity/skills/linear/scripts/linear.py mutation`, senza variabili prima e
  fuori da un ciclo; le variabili vanno in un file JSON (`--variables @<file>`) scritto con il tool Write
  ([memory/ambiente.md](memory/ambiente.md), «Linear»).
- `3_independent-review` vuole `model=` e `verify=`. Nel lotto 44 l'utente ha usato `model=gpt-sol-xhigh
  verify=sonnet-high`, poi `model=fable-high verify=sonnet-high`; il reviewer Fable ha esaurito il limite di uso
  (si azzera il 18 dicembre alle 14:00) e la review è stata rifatta con `model=opus-high verify=sonnet-high`.
- Nella shell degli strumenti le spec «input da stdin chiuso» di `spec/notcurses/context_spec.rb` falliscono senza
  `< /dev/null`: lancia rspec come dicono i comandi di [memory/comandi.md](memory/comandi.md).
- Nei worktree il submodule `notcurses` non c'è: i sorgenti C si leggono dal checkout principale
  (`notcurses/src/`), in sola lettura.

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–5 di «Come riprendere il lavoro» in [CLAUDE.md](CLAUDE.md).
2. Esegui il passo 0 del lotto 45, gruppo AZ (ICH-736, `visual.rb`): `Visual.blit_rgb_packed` chiude il suo visual
  temporaneo con `Visual#close`, che dentro un callback di notcurses solleva `VisualError`; la strada possibile è
  `ncvisual_destroy` in un `ensure`, come `Visual.blit_buffer`. Poi proponi:

   ```text
   /trinity:workflow:1_create-worktree master ICH-736
   ```

## Decisioni che servono all'utente

- Il posto di ICH-737 nell'ordine: oggi è nel blocco `context.rb` (gruppo BA), ma la causa non è provata e il file
  toccato non è certo. Confermare il posto, o spostarla.
- I due difetti fuori perimetro del lotto 44, in [memory/punti-aperti.md](memory/punti-aperti.md) («Blit `:pixel`
  con scaling su un piano esistente»): aprire una issue Bug Low in Backlog per ciascuno, oppure lasciarli lì.
