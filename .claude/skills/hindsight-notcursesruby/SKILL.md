---
name: hindsight-notcursesruby
description: Formato del retain e regole del reflect in Hindsight per notcursesruby (bank notcursesruby, tag repo:notcursesruby). Usala prima di mcp__hindsight__retain, al passo 6 della chiusura di un lotto o alla fine di un task significativo, e prima di mcp__hindsight__reflect, negli studi di design o quando l'utente chiede un approfondimento esaustivo sulla memoria.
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

Non salvare segreti, stato della sessione, output grezzo dei tool, fatti già nel codice o nella
storia git, o regole già scritte in `CLAUDE.md` o in `memory/regole.md`. Lo stato del lavoro va
solo nel paragrafo della sezione «Stato del lavoro».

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
- Il prossimo lotto e le decisioni aperte vengono da `memory/piano.md`; versione e `[Unreleased]`
  da `lib/notcurses/version.rb` e da `CHANGELOG.md`.
- Scrivi il paragrafo anche nel retain di un rilascio e di una issue chiusa fuori dai lotti: anche
  questi eventi cambiano le righe.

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
