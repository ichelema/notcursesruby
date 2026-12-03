# Handoff — prossima sessione

Aggiornato il 2026-12-03. Questo file dice solo cosa fare nella prossima sessione. Le regole di lavoro sono in
[CLAUDE.md](CLAUDE.md), la memoria del progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #57 (lotto 28, gruppo C, ICH-214), merge `b534d8e`. ICH-214 è a Done. Il lotto ha
  aperto ICH-637 (Bug Medium) e ICH-638 (Improvement Low), in Backlog: gruppi W e X di
  [memory/piano.md](memory/piano.md).
- Chiusura del lotto 28 fatta: memoria (`5d0b2e5`), metriche (`082b9a0`), commenti su Linear e sulla PR, retain in
  Hindsight (operazione `6b8292fa-dd77-4157-aec4-a112aedf06b3`).
- Nessun lotto in corso: nessun worktree di lotto, nessun branch di lotto, nessuna PR aperta in questo repository.
- Ultima suite: la CI dell'ultimo commit della PR #57 (`1ccf1ba`, run `47002109466`) è verde, e il merge `b534d8e`
  ha lo stesso albero. I commit dopo il merge sono solo documentazione, con `[skip ci]`.
- La PR #57 è entrata dopo i fix dei 7 finding della review, con gate e CI verdi, per scelta dell'utente: il verify
  non è stato rifatto sui commit di fix, e la review mirata non è stata fatta.
- ICH-542 è in Blocked: aspetta una versione di notcurses con il fix di `ncplane_qrcode`. Il fix è nella PR a monte
  [#2958](https://github.com/dankamongmen/notcurses/pull/2958) di `dankamongmen/notcurses` (ICH-634, Done), dal fork
  `/mnt/data/Sviluppo/Progetti/Fork/20261118_notcurses` (branch `fix/qrcode-cursor-overflow`, commit `5de55293e`).
  Al 2026-12-03 la PR è aperta, senza commenti né review, con i 3 controlli della CI verdi.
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
   all'utente la prima domanda di «Decisioni che servono all'utente». Se la PR è nel ramo principale, aggiorna la
   nota «ICH-542 in Blocked» di [memory/fase-backlog.md](memory/fase-backlog.md) e la riga di
   [memory/bug-notcurses.md](memory/bug-notcurses.md), tabella «Piani».
3. Lotto 10 di [memory/piano.md](memory/piano.md): ICH-220, ICH-221 e ICH-219 (Bug dei widget `Tabbed`, `Tree` e
   `Menu`). Le tre issue vengono dal gruppo ICH-214…ICH-232, che non ha un formato controllato
   ([memory/fase-backlog.md](memory/fase-backlog.md), «Note delle issue senza lotto»): se una issue non ha
   `Acceptance criteria`, proponi il testo all'utente e, dopo la conferma, scrivilo nella issue su Linear prima del
   fix. Esegui il passo 0, poi proponi:

   ```text
   /trinity:workflow:1_create-worktree master ICH-220 ICH-221 ICH-219 fable
   ```

4. Dopo il lotto 10 l'ordine di [memory/piano.md](memory/piano.md) prosegue con i lotti 11–14.

## Decisioni che servono all'utente

- PR a monte #2958: se la CI a monte fallisce o il maintainer chiede modifiche, il lavoro riapre nel fork. ICH-634 è
  Done: l'utente sceglie se riaprirla, creare una issue nuova o lavorare senza issue. Restano non corretti, per
  scelta dell'utente, 3 finding LOW e 5 NIT della review (commento di chiusura di ICH-634 su Linear).
- ICH-638: confermare la scrittura del campo privato `x` del cursore dopo i due resize di `straighten_rows!` (il
  codice su `master` la fa), oppure cercare una strada senza quella scrittura.
- Un `resize` che toglie colonne lascia nell'egcpool gli EGC lunghi delle celle tagliate nelle righe dopo la 0
  ([memory/punti-aperti.md](memory/punti-aperti.md), misurato il 2026-12-03): aprire una issue o lasciarlo come
  punto aperto.
- Il posto nell'ordine dei lavori di ICH-637 e ICH-638 (lotto 28), di ICH-635 e ICH-636 (Bug Low del lotto 27: frame
  `:pixel` alto dalla riga 1 con il cursore sulla riga 2; blit `:pixel` con `y: :top` che sposta il piano), di
  ICH-630 (Bug Medium del lotto 24: `mute_stdout!`/`unmute_stdout!` interrompono con `IOError` le scritture degli
  altri thread durante `Direct#close`), di ICH-603, ICH-614, ICH-619, ICH-620 e dei gruppi P (ICH-621, ICH-624) e Q
  (ICH-622).
- Prima del fix di ICH-637, la strada: per esempio rifiutare con un errore chiaro il resize dello stesso piano fatto
  da un callback durante la rotazione (regola 14).
- La regola 3 di [memory/regole.md](memory/regole.md) non nomina le scritture lunghe di `Direct` né
  `Direct.new(release_gvl: false)` (lotto 25): resta vera, ma l'utente può volere una frase in più.
- Prima del fix di ICH-619, la scelta del canale di consegna su Ruby 3.x
  ([memory/studio-ractor.md](memory/studio-ractor.md), punto 5).
- Prima del fix di ICH-614, la politica dei render di `EventLoop` (riapre la scelta di ICH-606).
- ICH-603: serve una prova su Ghostty e Kitty con un display.
- ICH-610: il ripiego su macOS non è provato; serve una prova a mano sul Mac.
