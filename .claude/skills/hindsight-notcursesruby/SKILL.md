---
name: hindsight-notcursesruby
description: Formato del retain e regole del reflect in Hindsight per notcursesruby (bank notcursesruby, tag repo:notcursesruby). Usala prima di mcp__hindsight__retain, al passo 6 della chiusura di un lotto o alla fine di un task significativo, e prima di mcp__hindsight__reflect, negli studi di design o quando l'utente chiede un approfondimento esaustivo sulla memoria. Usala anche dopo una modifica di hindsight.config.json, per applicarla al bank.
---

# Retain e reflect in Hindsight per notcursesruby

Bank, recall e pagine del bank sono nella sezione «Hindsight» di `CLAUDE.md`. Per il formato
generale carica la skill `trinity:hindsight`.

## Retain

**Retain** (`mcp__hindsight__retain`) al passo 6 della chiusura e alla fine di ogni task
significativo fuori dai lotti: cause radice, correzioni (file e metodo), decisioni dell'utente con
la motivazione, approcci scartati e trappole delle spec. Il retain è asincrono: restituisce un
`operation_id`, e i fatti diventano cercabili quando l'estrazione finisce.

- `context`: una sola riga, che inizia con `Claude Code riferisce il proprio lavoro:` e nomina il
  dominio, per esempio
  `Claude Code riferisce il proprio lavoro: notcursesruby, lotto 8c delle issue in Backlog (init con un terminale muto)`.
- `content`: testo ricco e concreto, in italiano, in forma attiva, con soggetto `Claude Code`.
  Comandi, path, nomi di metodi e di funzioni C, hash e numeri di issue restano alla lettera.
- `tags`: `["claude-code", "repo:notcursesruby"]`. Aggiungi `branch:<nome>` solo per un fatto valido
  su un solo branch; per un fatto valido in tutti i progetti usa solo `claude-code`. Nessun altro
  tag.

Quando una scelta sostituisce una scelta precedente, scrivilo nel `content` con una frase intera:
«Questa scelta sostituisce la scelta del <AAAA-MM-GG> (<issue>): <testo della scelta vecchia>».
Senza questa frase la pagina «Decisions» può elencare la scelta vecchia come valida (controllo del
2026-12-18).

Non salvare segreti, stato della sessione, output grezzo dei tool, fatti già nel codice o nella
storia git, o regole già scritte in `CLAUDE.md` o in `memory/workflow/regole.md`. Lo stato del
lavoro va solo nel paragrafo della sezione «Stato del lavoro».

### Stato del lavoro

Al passo 6 della chiusura chiudi il `content` con un paragrafo datato sullo stato del lavoro. Le
pagine del bank scrivono solo i fatti dei retain: senza questo paragrafo «Feature Work» resta ferma
al «prossimo passo» di un retain vecchio e non conosce il lavoro pianificato (controllo del
2026-12-18). Scrivi queste righe, in quest'ordine, con ogni issue per esteso:

```text
Stato del lavoro di notcursesruby al <AAAA-MM-GG>, dopo il lotto <n>.
Chiuso: lotto <n>, <issue>, PR #<n>, issue a <stato>.
Prossimo lotto: <n+1>, <issue> (<tipo>, <file>). Poi <issue>.
Enhancement pianificati, in Backlog: <issue> (<tema>), <issue> (<tema>).
Decisioni aperte sugli enhancement: <decisione>, oppure «nessuna».
Ultima versione: v<X.Y.Z> del <AAAA-MM-GG>. [Unreleased] ha voci non rilasciate, oppure è vuota.
```

- Gli enhancement pianificati sono le issue aperte del progetto con la label `Improvement` o
  `Performance`: l'elenco viene da Linear, dalla richiesta del passo 1 della chiusura.
- Il prossimo lotto e le decisioni aperte vengono da `memory/workflow/piano.md`; versione e
  `[Unreleased]` da `lib/notcurses/version.rb` e da `CHANGELOG.md`.
- Scrivi il paragrafo anche nel retain di un rilascio e di una issue chiusa fuori dai lotti: anche
  questi eventi cambiano le righe.

### Struttura e fatti superati

Le pagine del bank scelgono a ogni riscrittura 20–30 fatti fra centinaia: un fatto vecchio può
tornare in una pagina anche quando un fatto nuovo lo smentisce (controllo del 2026-12-18).

- **Struttura**: la pagina «Components» poggia su un fatto datato, «Mappa dei componenti di
  notcursesruby al <AAAA-MM-GG>», con file, classi e collegamenti. È un'eccezione al divieto di
  salvare fatti già nel codice: senza la mappa la pagina indovina la struttura dalle correzioni dei
  bug. Quando un lotto aggiunge, sposta, rinomina o rimuove un file di `lib/`, una classe pubblica o
  uno script di `bin/`, scrivi nel `content` una riga datata:
  «Struttura al <AAAA-MM-GG>: <nome nuovo e path> sostituisce <nome vecchio e path>».
- **Fatto superato**: quando una pagina riporta un fatto superato, correggi il fatto alla fonte con
  `mcp__hindsight__update_memory`. Lascia la frase vecchia al passato e aggiungi l'esito con la data
  e la issue, per esempio «Esito: il lotto 49 (ICH-757) ha tolto il workaround». Scrivi solo un
  esito controllato sul codice o in git.

## Reflect

**Reflect** (`mcp__hindsight__reflect`) quando serve una sintesi o un giudizio su molte memorie, non
un fatto singolo:

- negli studi di design (per esempio ICH-601 e ICH-602), prima del passo 0, per mettere insieme
  misure, decisioni e approcci scartati;
- quando l'utente chiede un approfondimento più esaustivo («cosa sai di…», «ricostruisci tutto
  su…»), dopo le ricerche larghe e mirate di `references/consultare-memoria.md` della skill
  `trinity:hindsight`.

```json
{
  "query": "<domanda>",
  "context": "<perché serve>",
  "budget": "mid",
  "max_tokens": 2000,
  "tags": ["claude-code", "repo:notcursesruby"],
  "tags_match": "any"
}
```

Fai sempre prima il recall: reflect costa più chiamate LLM. Confronta la risposta con i fatti dei
recall: reflect mette ordine, non aggiunge fatti. Controlla sul codice ogni fatto mutabile. Per un
fatto singolo bastano recall e pagine.

## Configurazione del bank

`hindsight.config.json` non arriva da solo nel bank. Dopo ogni modifica del file applica al bank la
parte cambiata, nello stesso lavoro. Nel lotto 47 il file è passato a notcurses 3.0.18, e le
mission del bank sono rimaste a 3.0.17 per 3 giorni. Lo script e le chiamate qui sotto sono
un'eccezione al divieto dei comandi shell di `CLAUDE.md`.

- **Mission** (`retain_mission`, `reflect_mission`, `observations_mission`): dalla radice del
  progetto lancia lo script di Trinity, che scrive le tre mission del file sul bank del progetto:

  ```bash
  bash ~/.claude/skills/trinity/hooks/hindsight/ops/hindsight-set-mission.sh
  ```

  Le mission nuove valgono per i retain, i consolidamenti e i reflect successivi.

- **Pagine** (`knowledge_pages`): `seed-kp` crea solo le pagine che mancano e non cambia una pagina
  esistente. Per una pagina esistente manda al bank i campi cambiati (`source_query`, `tags`), con
  il `page_id` della tabella di `CLAUDE.md`. Il cambio della `source_query` avvia da solo la
  riscrittura della pagina:

  ```bash
  curl -fsS -X PATCH http://127.0.0.1:8888/v1/default/banks/notcursesruby/pages/nodes/<page_id> \
    -H 'Content-Type: application/json' --data-binary @<corpo.json>
  ```

- **Mental model** `recurring-learnings` (`mental_models`): `seed` crea solo un mental model che
  manca. Per quello esistente manda i campi cambiati con `PATCH /mental-models/recurring-learnings`:
  `source_query`, e `max_tokens` con il valore di `mental_model_max_tokens` del file. Qui il `PATCH`
  non avvia la riscrittura (prova del 2026-12-18): avviala tu.

  ```bash
  curl -fsS -X POST \
    http://127.0.0.1:8888/v1/default/banks/notcursesruby/mental-models/recurring-learnings/refresh \
    -H 'Content-Type: application/json' -d '{"mode": "full"}'
  ```

  Tieni `mental_model_max_tokens` sopra la misura del testo: oltre il limite il refresh `delta`
  toglie blocchi per liberare spazio, anche lezioni ancora valide. Con 1024 il refresh del
  2026-12-18 ha tolto 19 paragrafi su 35.

- **Modalità** (`trigger.mode`): le 5 pagine e il mental model sono elenchi e stanno in modalità
  `full`, che riscrive la pagina da zero a ogni refresh. La modalità non sta in
  `hindsight.config.json`, e `seed` e `seed-kp` creano in `delta`: dopo un `seed` porta a `full`
  ogni pagina creata. Gli id `mm-...` si leggono con una richiesta GET a `/mental-models`.

  ```bash
  curl -fsS -X PATCH http://127.0.0.1:8888/v1/default/banks/notcursesruby/mental-models/<mm_id> \
    -H 'Content-Type: application/json' -d '{"trigger": {"mode": "full"}}'
  ```

  Con `delta` il refresh lavora per blocchi, e un elenco intero è un blocco solo: per cambiare una
  voce il refresh sostituisce o toglie tutto l'elenco. L'11 dicembre 2026 «Components» è scesa così
  da 9576 a 2127 caratteri (controllo del 2026-12-18).

- **Controllo**: rileggi dal bank il valore cambiato e confrontalo con il file. Le mission si
  leggono con `curl -fsS http://127.0.0.1:8888/v1/default/banks/notcursesruby/config`, una pagina
  con `mcp__hindsight__get_page`, il mental model con una richiesta GET a
  `/mental-models/recurring-learnings`.
