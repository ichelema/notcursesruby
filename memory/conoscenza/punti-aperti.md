# Punti aperti

Difetti sospetti e spec instabili che non sono issue. Quando un punto diventa una issue o si chiude, rimuovi la sua
voce.

- **Blocco raro in `Context#close` su macOS, causa ignota.** Una volta in 62 suite con `--order rand:2026` rspec si è
  fermato fino al timeout di 600 s: `notcurses_stop → free_terminfo_cache → stop_inputlayer → pthread_join`, con il
  thread di input di notcurses in `poll` anche dopo il `pthread_cancel`. Mai riprodotto (61 suite, 2.000 aperture e
  chiusure). Ipotesi non provate: su macOS `block_on_input` chiama `poll` senza la maschera dei segnali
  (`in.c:2556-2558`, «FIXME smask?») mentre alcune spec mandano segnali al processo, oppure una gara su Darwin fra
  `pthread_cancel` e `poll`. Alla prossima occorrenza traccia inizio e fine di ogni esempio e prendi `sample <pid> 2`
  durante il blocco.
- **Celle nuove non azzerate in un resize da almeno 2^28 celle, dedotto dal C.** Nel ramo `realloc` di
  `ncplane_resize_internal` (colonne invariate e larghezza intera conservata) `tozorch` è un `unsigned`
  (`notcurses.c:965`): da 4 GiB di celle nuove la misura è troncata e la `memset` ne azzera solo una parte. Con glibc
  le celle risultano zero, perché le pagine sono nuove (letto con 2^28 + 512 celle, anche con
  `glibc.malloc.mmap_max=0`, 2026-12-22); con un altro allocatore potrebbero essere sporche. Il limite di `Plane.area!`
  non lo copre: dipende dalle celle aggiunte, non dall'area.

## Spec instabili

Da sola ogni spec passa, e il rilancio del job (`gh run rerun <id> --failed`) o del gate è verde. Causa non trovata.

- `spec/notcurses/subprocess_spec.rb:227` («close dal blocco restituisce lo stato senza aspettare se stesso»):
  `Timeout::Error` nell'helper `pop` da 5 s, nella CI in ordine normale con Ruby 3.1 e 3.2 (3 volte, l'ultima il
  2026-12-20). Una volta anche `:310` («Context#close uccide e raccoglie un figlio vivo…»): `open_fds` 6 al posto
  di 7.
- `spec/notcurses/ui/background_spec.rb:95` («controlla gli argomenti prima di avviare un Ractor»): `Ractor.count` 2
  al posto di 1, con Ruby 4.0 in ordine casuale, nella CI e nel gate (4 volte, l'ultima il 2026-12-18). Ipotesi: un
  Ractor di una spec precedente ancora vivo.
- `spec/integration/run_child_spec.rb:80` e `:59` (nipote che tiene aperto l'output): `gone?` vede il nipote ancora
  vivo (`expected true, got false`) nella suite del gate in più processi (3 volte, l'ultima il 2026-12-20). Ipotesi:
  `ps` legge lo stato subito dopo il `SIGKILL` di `pipe_holders`, prima che il processo muoia.
- `spec/integration/ui_pty_spec.rb:712` («no_flow_control e no_linesigs…»): i tasti non arrivano a `on_key` e il
  figlio va in timeout («attesa scaduta: tasti»), nella CI con Ruby 3.1.7 in ordine casuale (una volta, il
  2026-12-21).
- `spec/notcurses/ui/scheduler_spec.rb:173` («kernel_sleep: sleep in un task non ferma il ciclo…»): `:timer` arriva dopo
  il primo giro di `:a` e `:b` invece che dopo il terzo, nella CI con Ruby 3.3 in ordine normale (una volta, il
  2026-12-22). Ipotesi: il timer da 0,05 s parte prima di `run`, e su un runner lento scade prima che i task finiscano.
