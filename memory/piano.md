# Coda dei lavori — fase «Issue in Backlog»

Lo stato di ogni issue è in Linear, progetto `notcursesruby`. L'obiettivo della fase, i criteri dei lotti, le note
delle issue senza lotto e i controlli finali sono in [fase-backlog.md](fase-backlog.md), che si legge quando componi un
gruppo o chiudi la fase. Il prossimo passo è in [handoff.md](../handoff.md).

## Ordine dei lavori

Scelto dall'utente il 2026-11-24: gruppo H, una issue per lotto (fatto: ICH-604 nel lotto 16, PR #39; ICH-606 nel
lotto 17, PR #40; ICH-607 nel lotto 18, PR #41), poi studio ICH-601 (fatto: PR #45),
studio ICH-602 (fatto: PR #47). Poi, scelta dell'utente del 2026-11-28: gruppo I (fatto: ICH-605 nel lotto 19, PR #48),
gruppo J (fatto: ICH-608 nel lotto 20, PR #49), gruppo K (fatto: ICH-609 nel lotto 21, PR #50; ICH-611 nel lotto 22,
PR #51; ICH-612 nel lotto 25, PR #54), gruppo L (fatto: ICH-610 nel lotto 23, PR #52), gruppo R (fatto: ICH-628 nel
lotto 24, PR #53; scelta dell'utente del 2026-12-01, prima di ICH-612), gruppo A (fatto: ICH-542 nel lotto 26, PR #55; la issue resta in
Blocked), gruppo T (fatto fuori dai lotti: ICH-634, PR a monte #2958 di `dankamongmen/notcurses`), gruppo B (fatto: ICH-560,
ICH-567 e ICH-561 nel lotto 27, PR #56), gruppo C (fatto: ICH-214 nel lotto 28, PR #57), lotto 10 (fatto: ICH-220,
ICH-221 e ICH-219, PR #58), lotto 11 (fatto: ICH-459, ICH-460, ICH-461 e ICH-473, PR #59), lotto 12 (fatto:
ICH-227, PR #60), lotto 13 (fatto: ICH-231, PR #61), poi lotti 13b e 14 (scelta dell'utente del 2026-12-05:
ICH-231 e ICH-457 in due lotti separati, in due sessioni), gruppi D, E, F, G, lotto 15. Il gruppo H e gli
studi con le loro issue vengono prima dei bug High e Medium. I gruppi prendono i numeri di lotto 16 e seguenti quando
partono; i numeri 10–15 restano quelli della storia in git. ICH-603, nata nel lotto 9c, ICH-614, nata nel lotto 19, e
ICH-619, nata nel lotto 20, ICH-620, nata nel lotto 21, e ICH-621, ICH-622 e ICH-624, nate nel lotto 22, e ICH-630, nata nel lotto 24, e ICH-635 e ICH-636, nate nel lotto 27, e ICH-637, ICH-638 e ICH-639, nate nel lotto 28, e ICH-640, ICH-642 e ICH-643, nate nel lotto 10, e ICH-646, nata nel lotto 11, e ICH-647, nata nel lotto 12, e ICH-651, nata nel lotto 13, non hanno un posto nell'ordine: lo sceglie l'utente. ICH-463 e ICH-542 sono in Blocked ([fase-backlog.md](fase-backlog.md)).

## Lotti

| Lotto | Prefisso | Issue | Titolo |
| --- | --- | --- | --- |
| 13b | `improvments` | ICH-457 | Consegna il movimento del trascinamento del mouse al componente da cui è iniziato il trascinamento (cattura del puntatore) (funzionalità nuova: scelta dell'utente) |
| 14 | `bug` | ICH-483 | Liberare le stringhe di ncplane_putwegc con l'allocatore usato da notcurses (layer FFI) (Fase 1: approvazione dell'utente prima del fix, regola 1) |
| 15 | `improvments` | ICH-469 | Applica le autocorrezioni sicure di RuboCop e passa alle virgolette doppie |
| 15 | `improvments` | ICH-470 | Rimuovere il commento rubocop:disable ridondante in ui/component.rb |

## Gruppi

| Gruppo | Issue | Nota |
| --- | --- | --- |
| D | ICH-591, ICH-592 | Bug Low: `plane.rb` e `with_glyph_kept`, cambiati dal lotto 9c |
| E | ICH-554, ICH-556, ICH-562 | Performance Low: `Visual` e blit; ICH-554 può chiedere un cambio della Fase 1 |
| F | ICH-540, ICH-541 | Bug Low: dopo il gruppo H (ICH-541 è collegata a ICH-600) |
| G | ICH-590, ICH-596 | Bug Low: ognuna chiede una scelta dell'utente prima del fix |
| M | ICH-614 | Performance Low del lotto 19: limite di `max_fps` anche nei giri di `EventLoop` senza un task pronto. Da sola; solo la label `Performance`, quindi il prefisso è `improvments`. Prima del fix l'utente sceglie la politica dei render, che riapre la scelta di ICH-606. Il posto nell'ordine lo sceglie l'utente |
| N | ICH-619 | Bug Medium del lotto 20: su Ruby 3.3 e 3.4 il thread di consegna di `EventLoop#background` (`Ractor.receive`) può bloccare il processo con molti job concorrenti che restituiscono molte String. Da sola. Cambia la scelta D5 dello studio ICH-601 (canale senza `Ractor.receive` su 3.x, per esempio un pipe con Marshal; punto 5 di [studio-ractor.md](studio-ractor.md)). Il posto nell'ordine lo sceglie l'utente |
| O | ICH-620 | Bug Low del lotto 21: un gestore `trap` che gira durante la scrittura senza GVL e aspetta un altro thread che usa il wrapper si blocca, su ogni versione di Ruby. Documentato nello YARD di `release_gvl:`; i rimedi non sono studiati. Dal lotto 25 vale anche per le scritture lunghe di `Direct` (verify della PR #54). Il posto nell'ordine lo sceglie l'utente |
| P | ICH-621, ICH-624 | Performance Low del lotto 22, sulla condizione «nessun altro thread in `"run"`» (`Plane.computing_elsewhere?`, sezione 9 di [studio-gvl.md](studio-gvl.md)): ICH-621 la valuta anche per render, refresh e `scrollup`; ICH-624 rilascia il GVL nelle righe anche con un thread appena svegliato. Dal lotto 25 la stessa condizione vale per le scritture lunghe di `Direct`: subito dopo `Direct.new` conta il thread interno dell'init, e un `Timeout.timeout` diretto attorno alla scrittura fa tenere il GVL (sezione 10 dello studio). Il posto nell'ordine lo sceglie l'utente |
| Q | ICH-622 | Performance Low del lotto 22: il `ncpile_render` in più di `puttext` e `putstr(stained:)` sullo stdplane che scorre. Da sola. Il posto nell'ordine lo sceglie l'utente |
| S | ICH-630 | Bug Medium del lotto 24: su Ruby 3.1–3.4 `Direct#close` con `output:` su file interrompe con `IOError` le scritture su `$stdout` degli altri thread, perché `mute_stdout!`/`unmute_stdout!` (ICH-222) fanno `IO#reopen` sul fd 1: lo stesso meccanismo di ICH-628 ([lezioni.md](lezioni.md), «Test e coverage»). Il rimedio va studiato (`dup2` chiederebbe la regola 1, oppure lo YARD). Da sola. Il posto nell'ordine lo sceglie l'utente |
| U | ICH-635 | Bug Low del lotto 27: con il cursore sulla riga 2, un frame `:pixel` alto quanto lo schermo di `Direct#stream` parte dalla riga 1, perché `emit_scrolls` del C usa un a capo per una sola riga di scorrimento ([bug-notcurses.md](bug-notcurses.md), «Bug noti non aggirati»). Oggi è nello YARD e una spec lo fissa. Un workaround deve sapere prima del raster riga del cursore e altezza del frame; la issue ammette la chiusura senza fix, per scelta dell'utente. Da sola. Il posto nell'ordine lo sceglie l'utente |
| V | ICH-636 | Bug Low del lotto 27: `Visual#blit(plane:, blitter: :pixel, y: :top)` su un piano esistente sposta il piano di una riga e ne perde la prima; `x: :left` è da misurare ([bug-notcurses.md](bug-notcurses.md), «Bug noti non aggirati»). Il caso `top` di `pixel_cut_glyphs_script` fissa oggi le celle spostate. Da sola; tocca `visual.rb` come il gruppo E. Il posto nell'ordine lo sceglie l'utente |
| W | ICH-637 | Bug Medium del lotto 28: `Plane#rotate_cw` e `#rotate_ccw` corrompono la memoria quando il callback di resize di un figlio ridimensiona il piano durante la rotazione (`fill.c:446-451`; [bug-notcurses.md](bug-notcurses.md), «Bug noti non aggirati»). Presente anche prima del lotto 28. Prima del fix l'utente sceglie la strada (regola 14): per esempio rifiutare con un errore chiaro il resize dello stesso piano fatto da un callback durante la rotazione. Da sola; tocca `plane.rb`. Il posto nell'ordine lo sceglie l'utente |
| X | ICH-638 | Improvement Low del lotto 28: dopo i due resize di `straighten_rows!` il wrapper rimette il cursore a fine riga scrivendo il campo privato `x`, oltre a `logrow` (finding 1 della review della PR #57). La issue chiede una strada senza quella scrittura, oppure la conferma dell'utente ([lezioni.md](lezioni.md), «Scelte di design chiuse»). Già scartati: `ncplane_cursor_move_yx` e `_rel`, riscrivere l'ultima cella, un'altra coppia di resize. Da sola; tocca `plane.rb`. Il posto nell'ordine lo sceglie l'utente |
| Y | ICH-639 | Bug Low del lotto 28 (chiusura): `Plane#resize` e `#resize_region` che tolgono colonne lasciano nell'egcpool gli EGC lunghi delle celle tagliate nelle righe dopo la 0 (`notcurses.c:995-997`; [bug-notcurses.md](bug-notcurses.md), tabella «Piani»). Misurato il 2026-12-03 su `b534d8e`: piano 4x7 con due EGC da 6 MB in colonna 6 delle righe 1 e 2, `resize(4, 5)`, poi una scrittura da 6 MB fallisce per pool pieno; con gli stessi EGC nella riga 0 riesce. Strada possibile: svuotare le colonne tagliate con `ncplane_erase_region` prima del resize, come fa `straighten_rows!` per la sua colonna in più; da controllare glifi larghi a cavallo del taglio, bitmap e resize rifiutato dal C. Da sola; tocca `plane.rb` come i gruppi D, W e X. Il posto nell'ordine lo sceglie l'utente |
| Z | ICH-640 | Bug Medium del lotto 10: `Menu.new` con due sezioni dopo il divisore `:right` può terminare il processo con SIGABRT (`free(): invalid pointer` in `ncmenu_create`; [bug-notcurses.md](bug-notcurses.md), «Bug noti non aggirati»). Misurato il 2026-12-03 su `12931cc`; la causa è letta nel C e non provata con un debugger. Prima del fix l'utente sceglie la strada (regola 14): per esempio rifiutare prima della chiamata C le sezioni che `write_header` non riesce a scrivere, oppure ammettere una sola sezione dopo `:right`. Tocca `widgets/menu.rb`, come ICH-643. Il posto nell'ordine lo sceglie l'utente |
| Z | ICH-643 | Bug Low del lotto 10 (seconda review della PR #58): lo YARD di `Menu#offer_input` dice «Ridisegna il piano», ma il clic sulla voce già selezionata non chiama il C e non ridisegna. Prima del fix l'utente sceglie fra cambiare la frase e ridisegnare anche in quel caso. La issue chiede anche due spec: clic sulla voce già selezionata, e clic con la voce selezionata disabilitata. Stesso file di ICH-640 |
| AA | ICH-642 | Bug Low del lotto 10 (review della PR #58), presente anche prima: con dei tab `nctabbed_redraw` ridimensiona da solo il piano del contenuto di `Tabbed`, e `Tree#resize_item` chiama `ncplane_resize_simple` direttamente; su un piano che ha già fatto scroll il resize permuta o perde righe ([bug-notcurses.md](bug-notcurses.md), «Bug noti non aggirati»). Strada possibile: raddrizzare le righe come fa `Plane#resize` dal lotto 28 (`straighten_rows!`); da controllare i callback di resize dei figli e i piani con un bitmap. Da sola; tocca `widgets/tabbed.rb` e `widgets/tree.rb`. Il posto nell'ordine lo sceglie l'utente |
| AB | ICH-646 | Bug Low del lotto 11 (quarta review della PR #59), presente anche prima: `App#close` salta `@root.close` se la chiusura di un dialogo solleva un'eccezione o esce con `throw`, e la radice e i suoi figli restano aperti con i loro piani. Strada possibile: `Util.run_steps`, come `Component#close`, `Dialog#close` e `Container#close_parts` dal lotto 11 ([lezioni.md](lezioni.md), «Scelte di design chiuse»). Da sola; tocca `ui/app.rb`. Il posto nell'ordine lo sceglie l'utente |
| AC | ICH-647 | Improvement Low del lotto 12 (review della PR #60), presente anche prima: su un piano con l'autogrow il C chiama i callback di resize dei figli dentro la scrittura, e un callback Ruby che aspetta fa arrivare lì il `kill` di `FdPlane#close`, che lascia `putstr` e `puttext` a metà testo. ICH-227 lo ha chiuso come limite documentato ([lezioni.md](lezioni.md), «Scelte di design chiuse»). La issue propone di rinviare a fine scrittura i callback di resize dell'utente: cambia un comportamento approvato (nel lotto 28 l'utente ha scartato la soppressione dei callback), quindi prima del fix l'utente conferma la strada. La proposta viene da un parere fatto con la sola lettura: non c'è un prototipo. Da sola; tocca `plane.rb` e `context.rb`. Il posto nell'ordine lo sceglie l'utente |
| AD | ICH-651 | Bug Low del lotto 13 (parere di `trinity:deep-reasoner` nella review della PR #61), presente anche prima: all'uscita di `run` i job di `background` non consegnati ricevono `cancel`, ma `Job#cancel` non li toglie dal registro del thread di consegna, e `Job#deliver` accoda comunque un blocco vuoto che tiene il risultato nella coda fino al `run` successivo. Causa letta nel codice, non provata con uno script. Un `return if cancelled?` in `deliver` non basta: i job cancellati durante `run` resterebbero nel registro `@jobs` del ciclo. Da sola; tocca `ui/job.rb` e `ui/event_loop.rb`. Il posto nell'ordine lo sceglie l'utente |

## Studi di design

| Issue | Studio | Stato |
| --- | --- | --- |
| ICH-600 | Fiber al posto dei thread | Fatto: PR #38, merge `e90c5d3`; design in [studio-fiber.md](studio-fiber.md) |
| ICH-601 | Ractor per il calcolo parallelo | Fatto: PR #45, merge `5be7b06`; design in [studio-ractor.md](studio-ractor.md) |
| ICH-602 | Rilascio del GVL nelle scritture sul terminale | Fatto: PR #47, merge `0d8754a`; design in [studio-gvl.md](studio-gvl.md) |
