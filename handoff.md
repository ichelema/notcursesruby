# Handoff — prossima sessione

Aggiornato il 2026-12-02. Questo file dice solo cosa fare nella prossima sessione. Le regole di lavoro sono in
[CLAUDE.md](CLAUDE.md), la memoria del progetto in [memory/indice.md](memory/indice.md).

## Stato

- Ultimo merge su `master`: PR #55 (lotto 26, gruppo A, ICH-542: `Plane#qrcode` solleva `ArgumentError` prima della
  chiamata C se il cursore non è in (0, 0)), merge `0fb457f`. ICH-542 è in Blocked per scelta dell'utente: aspetta
  il fix del C di notcurses, che è ICH-634 (Backlog). La «Chiusura dopo il merge» del lotto 26 è completa.
- Nessun lotto in corso: nessun worktree di lotto, nessun branch di lotto, nessuna PR aperta.
- Ultima suite: la CI dell'ultimo commit della PR #55 (`dc5a0bf`, run `46888824181`) è verde, e il merge `0fb457f`
  ha lo stesso albero. La run di `master` su `0fb457f` (`46891624157`) era in corso alla chiusura: controllala.
- `.claude/settings.local.json` ha una regola che permette le mutation di Linear con
  `python3 /home/ichelema/.claude/skills/trinity/skills/linear/scripts/linear.py mutation`: il comando deve iniziare
  esattamente così, senza variabili prima.
- La build di notcurses 3.0.17 con libqrcodegen del lotto 26 stava nello scratchpad di quella sessione: se manca,
  ricostruiscila con la ricetta di [memory/ambiente.md](memory/ambiente.md).

## Prossimo passo

1. Se non li hai già fatti, esegui i passi 1–5 di «Come riprendere il lavoro» in [CLAUDE.md](CLAUDE.md).
2. ICH-634 (gruppo T di [memory/piano.md](memory/piano.md), scelta dell'utente del 2026-12-02): fix di
   `ncplane_qrcode` nel C di notcurses e PR verso `dankamongmen/notcurses`. Il codice cambia nel fork
   `/mnt/data/Sviluppo/Progetti/Fork/20261118_notcurses` (`origin` è `ichelema/notcurses`, `upstream` è
   `dankamongmen/notcurses`), non in questo repository. Le note sono in
   [memory/fase-backlog.md](memory/fase-backlog.md) («ICH-542 in Blocked») e in
   [memory/bug-notcurses.md](memory/bug-notcurses.md), tabella «Piani». Esegui il passo 0, poi fai all'utente la
   prima domanda di «Decisioni che servono all'utente»: il comando da proporre dipende dalla risposta.
3. Se l'utente sceglie il lavoro fuori dal workflow dei lotti:
   1. porta ICH-634 a In Progress;
   2. nel fork, `git fetch upstream` e un branch `fix/qrcode-cursor-overflow` da `upstream/master`;
   3. aggiungi a `src/tests/fills.cpp` un caso con il cursore fuori da (0, 0); con una build `-DUSE_QRCODEGEN=on`
      mostra il caso rosso prima del fix e verde dopo, e il resto di `ctest` verde;
   4. mostra all'utente il diff e il testo della PR (forma della PR #2954: Summary, Evidence, Risk) e chiedi la
      conferma prima di aprire la PR a monte (regola 13);
   5. scrivi la PR e il suo stato in `memory/bug-notcurses.md` e in `memory/fase-backlog.md`, con un commit
      `docs(memory): ... [skip ci]`.
4. Se l'utente sceglie un lotto, proponi:

   ```text
   /trinity:workflow:1_create-worktree master ICH-634 fable
   ```

5. Dopo ICH-634 l'ordine di [memory/piano.md](memory/piano.md) prosegue con il gruppo B (ICH-560, ICH-567, ICH-561).

## Decisioni che servono all'utente

- ICH-634: lavoro fuori dal workflow dei lotti (nessun worktree e nessuna PR in questo repository, solo un commit
  `docs(memory)`), oppure lotto 27 con worktree e PR? Il codice cambia solo nel fork.
- ICH-634: lo stato su Linear dopo l'apertura della PR a monte (Done, oppure Blocked fino al merge a monte).
- Il posto nell'ordine dei lavori di ICH-630 (Bug Medium del lotto 24: `mute_stdout!`/`unmute_stdout!` interrompono
  con `IOError` le scritture degli altri thread durante `Direct#close`), ICH-603, ICH-614, ICH-619, ICH-620 e dei
  gruppi P (ICH-621, ICH-624) e Q (ICH-622).
- La regola 3 di [memory/regole.md](memory/regole.md) non nomina le scritture lunghe di `Direct` né
  `Direct.new(release_gvl: false)` (lotto 25): resta vera, ma l'utente può volere una frase in più.
- Prima del fix di ICH-619, la scelta del canale di consegna su Ruby 3.x
  ([memory/studio-ractor.md](memory/studio-ractor.md), punto 5).
- Prima del fix di ICH-614, la politica dei render di `EventLoop` (riapre la scelta di ICH-606).
- ICH-603: serve una prova su Ghostty e Kitty con un display.
- ICH-610: il ripiego su macOS non è provato; serve una prova a mano sul Mac.
