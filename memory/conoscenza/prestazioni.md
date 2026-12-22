# Prestazioni e concorrenza

Costi misurati del wrapper, delle scritture, del render e del ciclo di `Notcurses::UI`, con il metodo di misura. Ogni
misura dice data, Ruby e commit o lotto. Le misure e le scelte degli studi di design stanno nei loro file:
[studio-fiber.md](../design/studio-fiber.md) (ICH-600, Fiber), [studio-ractor.md](../design/studio-ractor.md) (ICH-601,
Ractor) e [studio-gvl.md](../design/studio-gvl.md) (ICH-602, GVL delle scritture sul terminale).

## Metodo

- Gli script di misura stanno in `benchmark/` (tabella di [CLAUDE.md](../../CLAUDE.md)). Un confronto prima e dopo
  esegue lo stesso script sul `lib/` dei due commit, con la macchina scarica e senza suite in parallelo
  ([comandi.md](../workflow/comandi.md), «Benchmark delle scritture»).
- Per trovare il commit che cambia un tempo, esporta il `lib/` di ogni commit con `git archive` e alterna lo stesso
  micro-benchmark su tutti, per 3 giri: il benchmark completo da solo non distingueva dal rumore un costo del 17 % su
  `putstr` con gli accenti.
- Frame: `ncvt` 200x60 (skill `verify`), `Context.open(termtype: 'xterm-256color', suppress_banners: true)`, mediana
  di 15–40 ripetizioni. Il confronto è con la FFI diretta (`Notcurses::FFI.ncplane_*` su `plane.to_ptr`).
- Pause del GVL: un thread fa un tick ogni millisecondo e registra la pausa più lunga fra due tick.
- Terminale lento: un processo separato apre il pty, lo legge a velocità fissa e risponde a DA1 (`\e[c` →
  `\e[?62;22c`) e alla posizione del cursore (`\e[6n` → `\e[5;7R`). Un terminale finto nello stesso processo si ferma
  con il GVL, quindi non misura le pause del GVL. Nelle spec lo stesso principio è `SlowTerminal`
  (`spec/support/slow_terminal.rb`) con l'applicazione in un processo figlio (`spec/integration/gvl_spec.rb`).
- Latenze di pochi µs o decine di µs: confronta le mediane di più corse. La latenza tasto → handler di
  `benchmark/fiber/run.rb` cambia fino a 2 volte fra due corse uguali, e il throughput in sola lettura del modello a
  thread del banco `pipe` anche di più (55 e 160 MB/s in due corse del 2026-11-27).
- CPU a ciclo fermo: due finestre senza input di durata diversa, aperte e chiuse da timer dell'applicazione, e la
  differenza fra le due. Una finestra sola contiene un costo fisso (risveglio e render, circa 0,5 ms) che, diviso per
  la durata, sembra CPU a ciclo fermo.

## Costi base

Ruby 4.0.7, ffi 1.17.4, 4 core, misure del 2026-11-24; le prime tre righe sono ripetute il 2026-12-21 (`6bbdc7e`).

| Operazione | Costo |
| --- | --- |
| Chiamata FFI semplice (`ncstrwidth("a")`) | 0,16–0,18 µs |
| `Guard.run { }` | 0,12 µs |
| `Mutex#synchronize` senza contesa | 0,085 µs |
| `::FFI::MemoryPointer.new(:uint)` / `FFI::NcCell.new` | 0,16 / 0,25 µs |
| Cambio di Fiber, andata e ritorno | 0,09 µs |
| Passaggio fra Thread con `Queue`, andata e ritorno | 11 µs |
| Messaggio a un Ractor, andata e ritorno / creazione di un Ractor | 11 / 28 µs |
| Stringa da 1 MB a un Ractor: copia / frozen | 518 / 8,7 µs |
| Segmentazione in grapheme di un EGC da 6 MB (`each_grapheme_cluster`) | 113 ms |
| `ncstrwidth` sullo stesso EGC | 51 ms |

## Scritture

`benchmark/plane_writes.rb` del 2026-12-21 (`6bbdc7e`, Ruby 4.0.7, due corse): rapporto fra wrapper e FFI diretta su
un piano 60x200 con l'output su `/dev/null`, con l'obiettivo di ICH-594.

| Scrittura | Rapporto | Obiettivo |
| --- | --- | --- |
| `putegc("x")` | 11,1–11,7x | ≤ 15x |
| `putegc("é")` / `putegc("漢")`, ripetuti | 11,5x / 10,8x | ≤ 15x |
| `putc` con una `Cell` | 17,6–19,0x (20,6–21,5x il 2026-12-22, `435cae6`) | ≤ 15x |
| `putstr` ASCII / CJK | 1,0x / 1,5x | ≤ 2x |
| `putstr` con un accento combinante su ogni lettera | 2,7–3,0x | ≤ 3x |
| `hline` / `vline` | 2,8x / 5,1x | ≤ 3x / ≤ 5,5x |
| `putstr` di un EGC da 6 MB | 4,4x (228 ms contro 51 ms) | ≤ 5x |

- Dal lotto 62 (ICH-789) `putc` supera l'obiettivo: la `Cell` si copia prima della lettura del puntatore (14,5x prima
  del merge `aec4dda`, 18,7x dopo). Dal lotto 65 (ICH-683) gli accenti costano di più per il controllo dei pezzi
  larghi 0 (1,8x prima del merge `0d25b40`). Tutti e due i costi sono nel `CHANGELOG`.
- `Context#checked_egcs` ricorda gli EGC di al massimo 4 byte che hanno passato i controlli: un EGC ripetuto costa
  come `"x"`. Un EGC di 5 byte, che la cache non tiene, costa circa 44x (lotto 60).
- Caso peggiore di `putstr` (lotto 65, `CHANGELOG`): una riga lunga con un carattere largo 0 alla fine, che notcurses
  divide fino a quel carattere, costa 0,84 s per 1 MiB di ASCII con un U+3164 finale.
- Un EGC da 6 MB resta a 4,4x (ICH-717, chiusa senza codice): 125 ms sono la divisione in grapheme di Ruby, 56 la
  misura del pezzo nel C, 54 la scrittura. Scartati: la divisione chiesta al C (2,5x, ma cambia il risultato:
  [lezioni.md](lezioni.md), «Glifi larghi, egcpool e celle») e il salto per i soli U+0300–036F dopo un ASCII (2,8–2,9x,
  stesso risultato, solo per un testo sintetico). Un testo lungo con molti accenti su un piano che scorre costa
  1,1–1,3x il C.
- Un testo non ASCII oltre 16 MiB si divide nel C un pezzo per volta, finché ne restano 16 MiB (`Plane#long_pieces!`,
  lotto 66): `check_text!` di un `é` e 32 MiB di lettere ASCII su una riga costa 15 s contro 1,3 s prima del merge
  `c919b31`, 32 MiB di `é` 9,9 s contro 2,1 s. Sotto 16 MiB si aggiunge solo un confronto.
- `vline` ha un costo fisso di circa 6,4 µs per chiamata contro 1,65 µs del C per una linea di 60 celle (lotto 9c):
  costruire la cella, caricarla nel C, leggere le dimensioni e controllare gli argomenti.
- `Plane#rehearse!` (la prova su una copia del piano con `ncplane_dup`, per gli EGC di più di 4 byte) costa circa
  0,6 ms con un egcpool da 16 MiB (lotto 8d).

## Render e blit

- Il render di uno schermo 200x60 cambiato costa circa 0,3–0,6 ms con un terminale veloce (2026-11-24).
- Dal lotto 21 (ICH-609) il render scrive sul terminale senza il GVL (`release_gvl: true` di default): a 100 KB/s gli
  altri thread si fermano 1,1–1,2 ms invece di circa 120 ms. I casi che tengono ancora il GVL e le misure sono in
  [studio-gvl.md](../design/studio-gvl.md), sezione 8 e fatto 11.
- Blit con l'output su `/dev/null`: `blit_rgba` 1x1 costa 0,017–0,019 ms su piani da 24x80 a 100x300, perché il
  controllo dei glifi larghi guarda solo il rettangolo; `:half` a piano intero su 60x200 costa 0,11–0,17 ms (lotto 6).
  Un blit `:braille` 60x200 costa circa 1 ms senza glifi larghi e circa 40 ms con il piano pieno di glifi larghi
  (lotto 30, ICH-556).

## Ciclo di `Notcurses::UI`

`benchmark/fiber/run.rb pipe` del 2026-12-21 (`6bbdc7e`, Ruby 4.0.7, una corsa): 16 MB su un pipe, letti in blocchi da
8192 byte (2049 blocchi), con `LogView#append` di ogni blocco o con la sola lettura.

| Modello | Handler | MB/s | CPU ms per MB | Render nel flusso |
| --- | --- | --- | --- | --- |
| thread (`FdPlane` e `post`) | `LogView#append` | 25,1 | 40,4 | 130 |
| task del Fiber scheduler | `LogView#append` | 89,3 | 11,1 | 9 |
| task con `sleep(0)` dopo ogni blocco | `LogView#append` | 76,4 | 13,0 | 12 |
| thread | sola lettura | 267 | 4,3 | 72 |
| task | sola lettura | 844 | 1,1 | 1 |
| task con `sleep(0)` dopo ogni blocco | sola lettura | 362 | 2,7 | 3 |

- Senza un task pronto il ciclo fa un render a ogni giro, senza il limite di `max_fps`: i 130 render del modello a
  thread con `append` cadono in circa 0,64 s, cioè circa 200 al secondo (ICH-614). Con un task pronto `max_fps` (60)
  limita i render: 3 render in circa 0,04 s con `sleep(0)` e la sola lettura.
- Un disegno delle 60 righe visibili di `LogView` su un piano 60x200 costa circa 2,8 ms, di cui 2,1 ms nel C, e
  `append` senza il disegno circa 10 ms per MB (2026-11-28, ICH-605). Durante `App#run` la vista si ridisegna una
  volta per render: con un render per blocco (128 per MB) il costo tornerebbe verso 400 ms per MB.
