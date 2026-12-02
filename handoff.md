# Handoff — prossima sessione

Aggiornato il 2026-12-02. Questo file dice solo cosa fare nella prossima sessione. Le regole di lavoro sono in
[CLAUDE.md](CLAUDE.md), la memoria del progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #56 (lotto 27, gruppo B, ICH-560, ICH-567 e ICH-561), merge `1b15abd`. Le tre issue
  sono a Done. Il lotto ha aperto ICH-635 e ICH-636 (Bug Low, in Backlog: gruppi U e V di
  [memory/piano.md](memory/piano.md)).
- Chiusura del lotto 27 fatta: memoria (`32c0450`), metriche (`cfc732e`), commenti su Linear e sulla PR, retain in
  Hindsight (operazione `1d495448-019f-434b-a35b-1e378218da8d`).
- Nessun lotto in corso: nessun worktree di lotto, nessun branch di lotto, nessuna PR aperta in questo repository.
- Ultima suite: la CI di `master` sul merge `1b15abd` (run `46971386649`) è verde. I commit dopo il merge sono solo
  documentazione, con `[skip ci]`.
- ICH-542 è in Blocked: aspetta una versione di notcurses con il fix di `ncplane_qrcode`. Il fix è nella PR a monte
  [#2958](https://github.com/dankamongmen/notcurses/pull/2958) di `dankamongmen/notcurses` (ICH-634, Done), dal fork
  `/mnt/data/Sviluppo/Progetti/Fork/20261118_notcurses` (branch `fix/qrcode-cursor-overflow`, commit `5de55293e`).
  Alla chiusura della sessione la PR era aperta, senza commenti né review, con la CI verde su Linux, Windows e macOS.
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
3. Gruppo C di [memory/piano.md](memory/piano.md) (ICH-214, Bug Medium: riordino delle righe dopo lo scroll, bug
   `logrow` di notcurses), lotto 28. La issue va riprogettata prima del fix: leggi la nota su ICH-214 in
   [memory/fase-backlog.md](memory/fase-backlog.md), «Note delle issue senza lotto». Esegui il passo 0 e porta
   all'utente la scelta del design (seconda voce di «Decisioni che servono all'utente»). Dopo la scelta proponi:

   ```text
   /trinity:workflow:1_create-worktree master ICH-214 fable
   ```

4. Dopo il gruppo C l'ordine di [memory/piano.md](memory/piano.md) prosegue con i lotti 10–14.

## Decisioni che servono all'utente

- PR a monte #2958: se la CI a monte fallisce o il maintainer chiede modifiche, il lavoro riapre nel fork. ICH-634 è
  Done: l'utente sceglie se riaprirla, creare una issue nuova o lavorare senza issue. Restano non corretti, per
  scelta dell'utente, 3 finding LOW e 5 NIT della review (commento di chiusura di ICH-634 su Linear).
- ICH-214, prima del fix: quale strada. La rotazione del framebuffer da Ruby è scartata dal lotto 2. La issue ammette
  un `PlaneError` chiaro dopo uno scroll in `resize`, `duplicate`, `rotate_cw`, `rotate_ccw` e `merge_down`, con
  `FadeContext` che segue l'ordine visibile delle righe. Un helper nel layer FFI chiede un cambio del criterio della
  issue e l'approvazione della regola 1.
- Il posto nell'ordine dei lavori di ICH-635 e ICH-636 (Bug Low del lotto 27: frame `:pixel` alto dalla riga 1 con il
  cursore sulla riga 2; blit `:pixel` con `y: :top` che sposta il piano), di ICH-630 (Bug Medium del lotto 24:
  `mute_stdout!`/`unmute_stdout!` interrompono con `IOError` le scritture degli altri thread durante
  `Direct#close`), di ICH-603, ICH-614, ICH-619, ICH-620 e dei gruppi P (ICH-621, ICH-624) e Q (ICH-622).
- La regola 3 di [memory/regole.md](memory/regole.md) non nomina le scritture lunghe di `Direct` né
  `Direct.new(release_gvl: false)` (lotto 25): resta vera, ma l'utente può volere una frase in più.
- Prima del fix di ICH-619, la scelta del canale di consegna su Ruby 3.x
  ([memory/studio-ractor.md](memory/studio-ractor.md), punto 5).
- Prima del fix di ICH-614, la politica dei render di `EventLoop` (riapre la scelta di ICH-606).
- ICH-603: serve una prova su Ghostty e Kitty con un display.
- ICH-610: il ripiego su macOS non è provato; serve una prova a mano sul Mac.
