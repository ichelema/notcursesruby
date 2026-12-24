# Ambiente

## Macchine

- Il checkout è su due macchine Linux x86_64: la VPS `infomaniak` (Arch Linux, hostname `ov-beb073`, senza display)
  e la macchina Linux locale (CachyOS). Sulla VPS Podman riproduce il container della CI, con l'immagine e i passi di
  `ci.yml`.

## notcurses nei worktree e nelle build locali

- I sorgenti C (regola 20) stanno in `<repo>/notcurses/`, un clone locale che git ignora: esiste solo nel checkout
  principale, e da un worktree si legge con il percorso assoluto `<repo>/notcurses/src/`, in sola lettura. `git clean
  -ffdx` lo cancella; `git clean -fdx` e `git stash -a` no. Si ricrea dalla radice del checkout principale con:

  ```sh
  git clone --branch v3.0.18 --depth 1 https://github.com/dankamongmen/notcurses notcurses
  git -C notcurses fetch --depth 1 origin b26048eebc74d5d254717d3332fa484718f9efe6:refs/tags/v3.0.17-22-gb26048eeb
  ```

  Il secondo comando prende il commit delle citazioni vecchie ([bug-notcurses.md](bug-notcurses.md)); il tag lo
  protegge da `git gc`. Una sessione isolata in un worktree (`EnterWorktree`) legge i file del clone, ma non può
  lanciare git lì.
- `rg` e `fd` saltano `notcurses/` quando partono dalla radice, perché git lo ignora: passa il percorso (`rg <testo>
  notcurses/src`). `ugrep` lo legge sempre.
- Le immagini delle spec (`NcHelpers.image_path`) vengono dal clone o, dove manca (CI, worktree, copia di `bin/mutate`),
  da `/usr/share/notcurses`: le installa il pacchetto `notcurses` su Arch e `notcurses-data` su Debian, dove
  `libnotcurses3` da sola non basta (prova del 2026-12-24 su Debian sid). `worldmap.png` e `changes.jpg` non vanno
  copiate nel repository: la prima è di Vecteezy, che vieta di ridistribuirla, e l'origine della seconda non è
  documentata.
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
2. Porta il clone locale `notcurses/` al tag nuovo su ogni macchina (git non ne registra la versione) e tieni il tag
   vecchio, che serve al passo 5. Fai il diff a monte degli header pubblici e di `internal.h`, `egcpool.h`, `fbuf.h`,
   `visual-details.h` e `reader.c`. `spec/ffi_layout_spec.rb` controlla solo gli header pubblici, e solo `sizeof` e
   offset: non vede le struct private né un campo nuovo nel padding finale di una struct.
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
  parte quando lui preme Yes, anche a lavoro andato avanti: nel lotto 73 un `mkdir -p` del reviewer ha ricreato la
  cartella `review+…` dopo la rimozione del worktree. Prima di aprire un'altra review guarda `.claude/worktrees/`.
