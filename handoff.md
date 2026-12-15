# Handoff — prossima sessione

Aggiornato il 2026-12-15. Questo file dice solo cosa fare nella prossima sessione. Le regole di lavoro sono in
[CLAUDE.md](CLAUDE.md), la memoria del progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #82 (lotto 46, gruppo AV, ICH-726), merge `844127b`: `Context#drop_planes` lascia
  aperti i `Visual` e chiude ancora widget e `UI::App`; `Context#close` distrugge i visual prima di
  `notcurses_stop`. ICH-726 è a Done.
- Chiusura del lotto 46 fatta: memoria (`fd53ee9`, `cca028f`), commento con l'esito di verify e review sulla PR #82,
  commenti «Decisioni del piano» e «Decisioni dopo la review» su ICH-726, retain in Hindsight (operazioni
  `5ebbfa6f-aa07-4e2f-acff-e12dc0e03b9d` e `8ca7f36b-110e-49db-83fc-ecb6b84e9934`).
- Il lotto ha aperto ICH-748 (Bug Low, Backlog, gruppo BB): `Visual#blit` dopo un `decode` che restituisce `false`
  fa abortire il processo in libswscale, anche su `master`. Strada «solo YARD» esclusa dall'utente.
- Decisioni dell'utente del 2026-12-15 (commenti «Posto nell'ordine» su Linear): ICH-748 è il lotto 47; ICH-737
  resta nel blocco `context.rb`, dopo ICH-748. I due punti aperti del lotto 44 sono diventati ICH-750 (gruppo BC) e
  ICH-751 (gruppo BD), Bug Low in Backlog senza un posto nell'ordine.
- Nessun lotto in corso: nessun worktree di lotto, nessun branch di lotto, nessuna PR aperta in questo repository.
- Ultima suite: la CI dell'ultimo commit della PR #82, `ccb4c01`, è verde su tutta la matrice (run `49449872590`); il
  merge `844127b` ha lo stesso albero, e anche la run di `master` (`49450249226`) è verde. I commit dopo sono
  memoria e handoff con `[skip ci]`.
- Ultima versione rilasciata: `v0.2.0` del 2026-12-14. `[Unreleased]` di `CHANGELOG.md` ha voci non rilasciate:
  quattro in `Fixed` (ICH-681, ICH-636, ICH-736, ICH-726), una in `Changed` (ICH-636) e una in `Known limitations`
  (ICH-734 e ICH-735).
- Ordine dei lavori in [memory/piano.md](memory/piano.md): le issue Low per file toccato. Ora BB (ICH-748,
  `visual.rb`), poi `context.rb`: BA (ICH-737); poi `plane.rb`: AG (ICH-669, ICH-745), Y, AL, AS, AX. Le strade già scelte dall'utente sono nei
  commenti delle issue su Linear e nelle righe dei gruppi. Il prossimo lotto è il 47.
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
- `3_independent-review` vuole `model=` e `verify=`. Nel lotto 46 l'utente ha usato `model=gpt-sol-high
  verify=sonnet-high`.
- Nella finestra di AskUserQuestion l'utente non vede il testo della risposta sopra: una domanda che rimanda a una
  tabella va fatta in chat, con la tabella nello stesso messaggio (lotto 46).
- Nella shell degli strumenti le spec «input da stdin chiuso» di `spec/notcurses/context_spec.rb` falliscono senza
  `< /dev/null`: lancia rspec come dicono i comandi di [memory/comandi.md](memory/comandi.md).
- Nei worktree il submodule `notcurses` non c'è: i sorgenti C si leggono dal checkout principale
  (`notcurses/src/`), in sola lettura.

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–5 di «Come riprendere il lavoro» in [CLAUDE.md](CLAUDE.md).
2. Esegui il passo 0 del lotto 47, gruppo BB (ICH-748, `visual.rb`): `Visual#blit` su un visual da file dopo la
   fine del media fa abortire il processo in libswscale (`ffmpeg.c:595`). Il primo passo è riprodurre e leggere la
   causa nel C; la strada è da scegliere (regola 14) fra un errore prima della chiamata C e il disegno dell'ultimo
   frame valido. Attenzione: una prova che porta un visual alla fine e poi fa un blit abortisce tutto il processo,
   quindi va in un processo figlio. Poi proponi:

   ```text
   /trinity:workflow:1_create-worktree master ICH-748
   ```

## Decisioni che servono all'utente

- Il posto di ICH-750 (gruppo BC) e di ICH-751 (gruppo BD) nell'ordine: tutte e due toccano `visual.rb`, il cui
  blocco è finito; si può decidere anche dopo il lotto 47.
