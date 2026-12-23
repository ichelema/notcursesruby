# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

module Notcurses
  # Radice della gerarchia delle eccezioni del wrapper. Gli errori di argomento
  # (tipo o intervallo sbagliato) sono invece +TypeError+ e +ArgumentError+, e
  # vengono sollevati prima di qualsiasi chiamata C.
  class Error < StandardError; end

  # +notcurses_init+ o +ncdirect_init+ restituiscono NULL, oppure un altro
  # contesto è già attivo nel processo (notcurses ne ammette uno solo).
  class InitError < Error; end

  # Uso di un oggetto dopo +close+/+destroy+, o dopo la chiusura del suo
  # proprietario (per esempio un piano dopo la chiusura del contesto).
  class ClosedError < Error; end

  # +notcurses_render+, +ncpile_render+, +ncpile_rasterize+ o
  # +notcurses_refresh+ restituiscono -1.
  class RenderError < Error; end

  # Il terminale è più piccolo dei margini del contesto (margins: di
  # {Context#initialize}). La sollevano, prima della chiamata C, le operazioni
  # che disegnano: {Context#render}, {Context#refresh}, {Plane#render_pile} e le
  # dissolvenze, {Visual#stream} senza blocco e, sullo stdplane che scorre,
  # {Plane#scrollup}, {Plane#scrollup_child} e le scritture che vanno a capo.
  # notcurses 3.0.18 sottrarrebbe i margini da misure senza segno
  # (render.c:84-91), fino all'abort del processo. Un terminale grande quanto i
  # margini si disegna ancora, in un'area 1x1.
  #
  # Quando il terminale torna abbastanza grande la stessa chiamata riesce. Dopo
  # l'allargamento chiama prima {Context#refresh}: il solo render non riscrive
  # le celle che per notcurses sono invariate, e il terminale può averle
  # tagliate. {UI::EventLoop#run} salta il frame e lo fa da solo.
  #
  # Il controllo viene subito prima della chiamata C, che rilegge il terminale da
  # sola pochi microsecondi dopo. Se in quel tempo scende sotto i margini una
  # sola misura, il render e il refresh sollevano lo stesso errore, purché il
  # sistema neghi al C i circa 64 GiB che chiede: se li concede, il C comincia a
  # riempirli. Se scendono sotto tutte e due, il processo può ancora abortire:
  # serve un resize che le porti sotto insieme, in quell'istante. Il tempo è più
  # lungo in due casi:
  # - con no_winch_sighandler: false, perché dopo un resize il C rilegge le
  #   misure alla fine del frame (render.c:1538-1541);
  # - con una {Plane#hline} che va a capo più volte sullo stdplane che scorre,
  #   perché il C fa un render a ogni a capo.
  #
  # Una scrittura interrotta fra due a capo lascia il testo già scritto, e una
  # dissolvenza i colori del passo già applicati.
  class TerminalTooSmallError < RenderError; end

  # Operazione su un contesto fallita (cursore, mouse, schermo alternativo,
  # segnali di linea, palette).
  class ContextError < Error; end

  # Operazione su un piano fallita (-1 o NULL dal C).
  class PlaneError < Error; end

  # Operazione su una cella fallita (+nccell_load+, +nccell_duplicate+, ...).
  class CellError < Error; end

  # Operazione +ncvisual_*+ o +ncblit_*+ fallita.
  class VisualError < Error; end

  # Errore di input: +notcurses_get+ o +ncdirect_get+ restituiscono
  # +(uint32_t)-1+.
  class InputError < Error; end

  # Creazione o operazione di un widget fallita.
  class WidgetError < Error; end

  # Operazione +ncdirect_*+ fallita.
  class DirectError < Error; end
end
