# Ambiente

## Macchine

- Il checkout è su due macchine Linux x86_64: la VPS `infomaniak` (Arch Linux, hostname `ov-beb073`, senza display)
  e la macchina Linux locale (CachyOS). Sulla VPS Podman riproduce il container della CI, con l'immagine e i passi di
  `ci.yml`.

## notcurses nei worktree e nelle build locali

- Nei worktree il submodule `notcurses` non va inizializzato. I sorgenti C (regola 20) si leggono dal checkout
  principale, in `<repo>/notcurses/src/`, in sola lettura. Le immagini delle spec arrivano dal link
  `<worktree>/notcurses/data` verso `<repo>/notcurses/data`, che crea `bin/gate`. Git non vede il link, e
  `git worktree remove` lo toglie senza `--force` e senza toccare la cartella di destinazione (prova del 2026-11-23).
- Il Ruby di mise ha `DT_RPATH=/./lib`, cioè `/usr/lib`, che il loader cerca prima di `LD_LIBRARY_PATH`: con
  `LD_LIBRARY_PATH` una prova carica ancora le librerie di sistema. Per caricare una build locale lancia
  `unshare --map-root-user --mount bash <script> <comando>`: lo script fa il `mount --bind` di
  `libnotcurses.so.3.0.18`, `libnotcurses-core.so.3.0.18` e `libnotcurses-ffi.so.3.0.18` della build sopra quelli
  di `/usr/lib`, poi `exec` del comando. Controlla in `/proc/self/maps` quale libreria è caricata (lotto 4).
- La build di notcurses di Arch ha solo lo stub di `ncplane_qrcode`: `Plane#qrcode` si prova solo con una build con
  libqrcodegen (pacchetto `qrcodegen-cmake`, lotto 26, circa 2 minuti): `cmake -S notcurses -B <build>
  -DCMAKE_BUILD_TYPE=None -DUSE_QRCODEGEN=on -DUSE_MULTIMEDIA=none -DUSE_PANDOC=off -DUSE_POC=off -DUSE_STATIC=off
  -DBUILD_EXECUTABLES=off -DUSE_CXX=off -DUSE_DOCTEST=off`, poi `cmake --build <build> -j3`. Con questa build
  `/proc/self/maps` contiene `libqrcodegen`. Con `-DUSE_MULTIMEDIA=none` la build dà 11 fallimenti in
  `spec/notcurses/visual_spec.rb`, uguali su `master`: sono dell'ambiente, non del lotto (lotto 6).
- Una prova che cambia la finestra si fa con Kitty su Xvfb (skill `verify`), perché `ncvt` non cambia misura:
  `kitty @ resize-os-window --action resize --unit cells --width C --height R`. Tre trappole (lotto 71): senza
  `-o remember_window_size=no` Kitty parte con la misura della finestra precedente; un resize si applica dopo circa
  0,1 s, quindi una misura tenuta per meno tempo non arriva al programma; `kitty @ send-text` prende per un'opzione un
  testo che comincia con `-`.

## Versione nuova di notcurses

1. In `ci.yml` cambia `ARCH_SNAPSHOT` e il digest dell'immagine `archlinux:base`: la chiave della cache dei
   pacchetti cambia da sola.
2. Fai il diff a monte degli header pubblici e di `internal.h`, `egcpool.h`, `fbuf.h`, `visual-details.h` e `reader.c`.
   `spec/ffi_layout_spec.rb` controlla solo gli header pubblici, e solo `sizeof` e offset: non vede le struct
   private né un campo nuovo nel padding finale di una struct.
3. Esegui sulla libreria nuova le spec dei workaround dei campi privati, con i controlli accesi
   (`PRIVATE_LAYOUT_VERSION` di `lib/notcurses/util.rb`). Con un'altra versione i workaround si spengono senza
   avviso, e `Visual#rotate` passa al percorso pixel per pixel.
4. Nei log della CI controlla che `spec/ffi_layout_spec.rb` non abbia esempi `pending`: senza `gcc` o senza gli
   header di notcurses la spec va in skip e la CI resta verde (ICH-309).
5. Ricalcola le citazioni `file.c:riga` con gli hunk di `git diff -U0 <vecchio> <nuovo>` e controlla ogni numero
   sulla riga citata: nel lotto 47 uno script che seguiva solo i numeri dopo `file.c:` ha perso 12 citazioni
   continuate dopo una parola, a capo o fra parentesi.
6. Per provare una spec con la libreria vecchia monta il pacchetto dell'Arch Linux Archive come una build locale
   (sezione sopra).

## GitHub e CI

- Il ruleset `master-auto-merge` protegge `master`: chiede una PR e i check `ci-ok` e `trinity/review`, e vieta
  force push e cancellazione. L'account dei push ha il bypass `always`: un push diretto passa con l'avviso
  «Bypassed rule violations».
- La CI gira solo su Linux. Dopo un cambio a `notcurses_stop` o a `Context#close` esegui la suite a mano su macOS:
  i 2 esempi della chiusura del contesto passano su Linux anche senza il fix.

## Shell

- Blast Radius (`~/.claude/mods/blast-radius`) lascia passare senza conferma un `rm -rf` sotto `~/.claude/tmp/` e
  sotto `$CLAUDE_CODE_TMPDIR`, dove stanno gli scratchpad. Lascia passare anche un `rm -rf` di `.review-tmp/` se il
  comando contiene `.claude/worktrees/review+…/.review-tmp`. Un comando in attesa che l'utente conferma più tardi
  parte quando lui preme Yes, anche a lavoro andato avanti.
