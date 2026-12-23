---
name: chiusura-lotto
description: Procedura di notcursesruby dopo il merge della PR di un lotto («Chiusura dopo il merge») e regole per riscrivere handoff.md. Usala in /trinity:workflow:5_remove-worktree, quando l'utente chiede di chiudere un lotto o di controllarne la chiusura, e quando l'utente chiude la sessione.
---

# Chiusura di un lotto e handoff.md

I percorsi sono dalla radice del repository. Le regole citate per numero sono in
`memory/workflow/regole.md`.

## Chiusura dopo il merge

`5_remove-worktree` esegue questa procedura dopo il merge, per intero e in ordine, senza aspettare
che l'utente la chieda. La chiusura si può eseguire anche da sola, senza `5_remove-worktree`, da una
sessione nel checkout principale: in questo caso porta prima `master` in pari con
`git pull --ff-only origin master`. Prima dei controlli e prima di scrivere, controlla che il
checkout principale sia su `master`, allineato a `origin/master`, e che `git status` sia vuoto: così
i controlli provano il codice di `origin/master`. Se una condizione manca, non scrivere e non
committare: segnala all'utente che la chiusura resta da fare.

1. Esegui su `master` i «Controlli finali» di `memory/workflow/fase-backlog.md`, compresa la CI
   della PR e di `master`: con lo stesso albero fra il merge e l'ultimo commit della PR basta la CI
   della PR, e la run su `master` non si aspetta. Controlla in Linear che le issue del lotto siano a
   Done, oppure nello stato scelto con l'utente (per esempio Blocked). Nella stessa richiesta chiedi
   tutte le issue aperte del progetto, con stato e label: servono ai passi 4 e 6.
2. In `memory/conoscenza/bug-notcurses.md` i bug di notcurses nuovi del lotto, nella tabella della
   loro area (regola 11).
3. Le decisioni dell'utente del lotto in un commento sulla issue Linear. L'esito di review e verify
   in un commento sulla PR. Le lezioni durevoli nel file del tema in `memory/`. Correggi o rimuovi i
   fatti di `memory/` che il lotto smentisce. Se il lotto aggiunge o cambia una regola di
   `memory/workflow/regole.md`, fai i controlli scritti in testa a quel file.
4. In `memory/workflow/piano.md` togli il gruppo del lotto dall'«Ordine dei lavori» e da «Gruppi»,
   senza lasciare una voce «fatto», e aggiorna il numero del prossimo lotto. Poi confronta il file
   con le issue aperte del passo 1. Una issue aperta che manca, nata dal lotto o aperta fuori dai
   lotti, va in «Gruppi» e al suo posto nell'ordine, oppure fra le issue fuori dall'ordine: il posto
   lo sceglie l'utente. Una issue chiusa fuori dai lotti esce dall'ordine e da «Gruppi».
5. Committa i file di `memory/` dei passi 2–4 con `docs(memory): lotto <n> ... [skip ci]`.
6. Fai il retain in Hindsight, con il formato di `.claude/skills/hindsight-notcursesruby/SKILL.md`,
   compreso il paragrafo «Stato del lavoro». Se fallisce con `credit_balance_exhausted`, non
   riprovare: salva il testo in `~/.claude/tmp/retain-notcursesruby/lotto-<n>.md` e scrivi in
   `handoff.md`, sotto «Decisioni che servono all'utente» e non nel «Prossimo passo», che il retain
   si rifà con quel testo solo dopo che l'utente ha confermato la ricarica dei crediti OpenAI.
7. Riscrivi `handoff.md` (sezione «Come scrivere handoff.md» qui sotto).
8. Se il lotto chiude una fase di `memory/workflow/piano.md`, proponi all'utente il rilascio in una
   riga (`CLAUDE.md`, «Rilascio»). Non avviarlo: parte solo quando l'utente lo chiede.

## Come scrivere handoff.md

`handoff.md` dice solo cosa fare nella prossima sessione. Riscrivilo per intero quando l'utente
chiude la sessione e alla fine di «Chiusura dopo il merge». Scrivilo nel checkout principale, su
`master`: la sessione nuova legge quel file. Committalo da solo con
`docs(handoff): <stato in breve> [skip ci]` e fai il push. Se la sessione è in un worktree e non può
scrivere nel checkout principale, mostra all'utente il testo nuovo e chiedigli di salvarlo da una
sessione nel checkout principale. Tre sezioni:

- **Stato**: data, ultimo merge su `master` (PR e commit), lotto, branch, worktree e PR in corso,
  ultima suite: la CI di `master` sull'ultimo merge (run e esito), o quella dell'ultimo commit della
  PR quando il merge ha lo stesso albero, o l'ultimo gate se un lotto è in corso. Una riga dice
  l'ultima versione rilasciata (l'ultimo tag `vX.Y.Z`) e se `[Unreleased]` di `CHANGELOG.md` ha voci
  non ancora rilasciate.
- **Prossimo passo**: passi numerati, con il comando da proporre all'utente. Il primo passo rimanda
  ai passi 1–5 di «Come riprendere il lavoro» in `CLAUDE.md` e comincia con «Se non li hai già
  fatti»: i passi 1–5 sono la preparazione, il passo 6 rimanda a questa lista.
- **Decisioni che servono all'utente**: le domande aperte, oppure «Nessuna».

Non scrivere in `handoff.md` la storia del lavoro (è in git, in Linear e nelle PR) né i fatti
durevoli (vanno in `memory/`).
