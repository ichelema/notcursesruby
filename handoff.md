# Handoff — prossima sessione

Aggiornato il 2026-12-05. Questo file dice solo cosa fare nella prossima sessione. Le regole di lavoro sono in
[CLAUDE.md](CLAUDE.md), la memoria del progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #60 (lotto 12, ICH-227), merge `a239f4d`. La issue è a Done. Il lotto ha aperto
  ICH-647 (Improvement Low), in Backlog: gruppo AC di [memory/piano.md](memory/piano.md).
- Chiusura del lotto 12 fatta: memoria (`529f87e`), metriche (`cadc815`), commenti su Linear (tre commenti con le
  decisioni su ICH-227) e sulla PR, retain in Hindsight (operazione `80964fbf-860a-4896-9876-d9e3e4d779ee`).
- Nessun lotto in corso: nessun worktree di lotto, nessun branch di lotto, nessuna PR aperta in questo repository.
- Ultima suite: la CI dell'ultimo commit della PR #60, `f91cce8` (run `47542157329`), è verde su tutti i 10 job. Il
  merge `a239f4d` ha lo stesso albero, quindi la run su `master` non è servita. I commit dopo il merge sono solo
  documentazione, con `[skip ci]`.
- La PR #60 è entrata dopo 2 giri di review (5 e 5 finding, tutti corretti) e un verify PASS sull'ultimo commit.
  Nessun reviewer ha letto i fix del secondo giro (`0e4ae9d`, `f7b73cc`, `94c4758`, `f91cce8`): l'utente ha fatto
  il merge con gate, CI e verify verdi.
- Al 2026-12-05 GPT (`litellm-bridge:reviewer`) ha risposto: i due giri di review del lotto 12 sono girati su GPT,
  con il verify su Sonnet.
- ICH-542 è in Blocked: aspetta una versione di notcurses con il fix di `ncplane_qrcode`. Il fix è nella PR a monte
  [#2958](https://github.com/dankamongmen/notcurses/pull/2958) di `dankamongmen/notcurses` (ICH-634, Done), dal fork
  `/mnt/data/Sviluppo/Progetti/Fork/20261118_notcurses` (branch `fix/qrcode-cursor-overflow`, commit `5de55293e`).
  Al 2026-12-05 la PR era aperta, senza commenti né review, con i 3 controlli della CI verdi.
- `.claude/settings.local.json` ha una regola che permette le mutation di Linear con
  `python3 /home/ichelema/.claude/skills/trinity/skills/linear/scripts/linear.py mutation`: il comando deve iniziare
  esattamente così, senza variabili prima.
- Le build di notcurses con libqrcodegen (con e senza il fix), `doctest` e il programma di prova `qrprobe.c` stavano
  nello scratchpad di una sessione del 2026-12-02: se mancano, ricostruiscile con le ricette di
  [memory/ambiente.md](memory/ambiente.md). Il sorgente di `qrprobe.c` è nel corpo della PR #2958.

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–5 di «Come riprendere il lavoro» in [CLAUDE.md](CLAUDE.md).
2. Controlla la PR a monte #2958, senza cambiarla:

   ```sh
   gh pr view 2958 -R dankamongmen/notcurses --json state,mergedAt,comments,reviews
   gh pr checks 2958 -R dankamongmen/notcurses
   ```

   Riporta all'utente lo stato in una riga. Se la CI è rossa, o il maintainer ha chiesto modifiche, fermati e fai
   all'utente la seconda domanda di «Decisioni che servono all'utente». Se la PR è nel ramo principale, aggiorna la
   nota «ICH-542 in Blocked» di [memory/fase-backlog.md](memory/fase-backlog.md) e la riga di
   [memory/bug-notcurses.md](memory/bug-notcurses.md), tabella «Piani».
3. Lotto 13 di [memory/piano.md](memory/piano.md): ICH-231 (limite opzionale alla coda e `post` non bloccante di
   `EventLoop`) e ICH-457 (cattura del puntatore durante il trascinamento del mouse). Sono funzionalità nuove:
   prima del piano servono le scelte dell'utente (regola 14). ICH-231 viene da un gruppo senza formato controllato:
   se manca `Acceptance criteria`, proponi il testo all'utente e scrivilo su Linear dopo la conferma
   ([memory/fase-backlog.md](memory/fase-backlog.md), «Note delle issue senza lotto»). Esegui il passo 0, poi
   proponi:

   ```text
   /trinity:workflow:1_create-worktree master ICH-231 ICH-457
   ```

4. Dopo il lotto 13 l'ordine di [memory/piano.md](memory/piano.md) prosegue con il lotto 14 (ICH-483, layer FFI:
   serve l'approvazione dell'utente prima del fix, regola 1).

## Decisioni che servono all'utente

- Lotto 13: se ICH-231 e ICH-457 entrano davvero (sono funzionalità nuove) e con quale API.
- PR a monte #2958: se la CI a monte fallisce o il maintainer chiede modifiche, il lavoro riapre nel fork. ICH-634 è
  Done: l'utente sceglie se riaprirla, creare una issue nuova o lavorare senza issue. Restano non corretti, per
  scelta dell'utente, 3 finding LOW e 5 NIT della review (commento di chiusura di ICH-634 su Linear).
- ICH-647 (lotto 12): confermare la strada prima del fix. Rinviare a fine scrittura i callback di resize
  dell'utente cambia un comportamento approvato; nel lotto 28 l'utente ha scartato la soppressione dei callback. La
  proposta viene da un parere fatto con la sola lettura: non c'è un prototipo.
- Prima del fix di ICH-640, la strada (regola 14): per esempio rifiutare prima della chiamata C le sezioni che
  `write_header` non riesce a scrivere, oppure ammettere una sola sezione dopo `:right`.
- Prima del fix di ICH-643, la strada: cambiare la frase dello YARD di `Menu#offer_input`, oppure ridisegnare anche
  al clic sulla voce già selezionata.
- ICH-638: confermare la scrittura del campo privato `x` del cursore dopo i due resize di `straighten_rows!` (il
  codice su `master` la fa), oppure cercare una strada senza quella scrittura.
- Il posto nell'ordine dei lavori di ICH-647 (lotto 12), di ICH-646 (lotto 11: `App#close` salta la radice se la
  chiusura di un dialogo solleva), di ICH-640, ICH-642 e ICH-643 (lotto 10), di ICH-637, ICH-638 e ICH-639 (lotto
  28), di ICH-635 e ICH-636 (Bug Low del lotto 27: frame `:pixel` alto dalla riga 1 con il cursore sulla riga 2;
  blit `:pixel` con `y: :top` che sposta il piano), di ICH-630 (Bug Medium del lotto 24: `mute_stdout!`/
  `unmute_stdout!` interrompono con `IOError` le scritture degli altri thread durante `Direct#close`), di ICH-603,
  ICH-614, ICH-619, ICH-620 e dei gruppi P (ICH-621, ICH-624) e Q (ICH-622).
- Prima del fix di ICH-637, la strada: per esempio rifiutare con un errore chiaro il resize dello stesso piano fatto
  da un callback durante la rotazione (regola 14).
- La regola 3 di [memory/regole.md](memory/regole.md) non nomina le scritture lunghe di `Direct` né
  `Direct.new(release_gvl: false)` (lotto 25): resta vera, ma l'utente può volere una frase in più.
- Prima del fix di ICH-619, la scelta del canale di consegna su Ruby 3.x
  ([memory/studio-ractor.md](memory/studio-ractor.md), punto 5).
- Prima del fix di ICH-614, la politica dei render di `EventLoop` (riapre la scelta di ICH-606).
- ICH-603: serve una prova su Ghostty e Kitty con un display.
- ICH-610: il ripiego su macOS non è provato; serve una prova a mano sul Mac.
