# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require_relative "../support/nc_helpers"

# The full loop of Notcurses::UI::App with a real terminal: a child process
# opens a pty, makes it its own controlling terminal (so Ctrl-C and the change
# of size send SIGINT and SIGWINCH from the kernel) and a "user" thread writes
# the keys on the master side, like a person at the keyboard.
RSpec.describe "Notcurses::UI con un terminale (integrazione, pty)" do
  def run_child(script, timeout:) = NcHelpers.run_child(script, timeout:)

  def app_script = <<~'RUBY'
    require 'notcurses'
    require 'io/console'
    require 'pty'
    $stdout.sync = true
    ui = Notcurses::UI

    def wait_for(what)
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 5
      sleep 0.01 until yield || Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
      raise "attesa scaduta: #{what}" unless yield
    end

    Process.setsid
    master, slave = PTY.open
    slave.ioctl(0x540E, 0) # TIOCSCTTY (Linux): the pty becomes the controlling terminal
    slave.winsize = [24, 80]
    STDIN.reopen(slave)
    lock = Mutex.new
    Thread.new do
      loop do
        data = master.readpartial(65_536)
        data.scan(/\e\[6n|\e\[c/) { |q| lock.synchronize { master.write(q == "\e[6n" ? "\e[5;7R" : "\e[?62;22c") } }
      end
    rescue IOError, Errno::EIO
    end
    type = ->(keys) { lock.synchronize { master.write(keys) } }

    Notcurses::Context.open(output: slave.path, termtype: 'xterm-256color', suppress_banners: true) do |nc|
      app = ui::App.new(nc)
      form = ui::Container.new(app.root, size: 5)
      ui::Label.new(form, text: 'Nome:', size: 1)
      name = ui::TextInput.new(form, size: 1)
      pressed = []
      ui::Button.new(form, 'Invia', size: 3) { pressed << name.text }
      # user component that handles the drag (ICH-457): it records presses, moves and releases of the mouse
      track = Class.new do
        include Notcurses::UI::Component

        attr_reader :events

        def initialize(parent)
          @events = []
          attach_component!(parent, size: 1, weight: nil)
        end

        def offer_input(input)
          @events << [input.release? ? :release : :press, input.y] if input.mouse?
          true
        end

        def offer_drag(input)
          @events << [:drag, input.y]
          true
        end
      end.new(app.root)
      log = ui::LogView.new(app.root)
      sizes = []
      app.on_resize { |rows, cols| sizes << [rows, cols, app.root.plane.dims, log.plane.dims] }
      ctrl_x = 0
      app.on_key('x', ctrl: true) { ctrl_x += 1 }
      nc.mice_enable
      failure = nil
      user = Thread.new do
        wait_for('run') { app.running? }
        type.('ab')
        wait_for('testo') { name.text == 'ab' }
        type.("\t")
        wait_for('Tab') { app.focused.is_a?(ui::Button) }
        type.("\r")
        wait_for('Invio') { pressed == ['ab'] }
        # dragged click on the Button (row 4): notcurses loses the motion bit (32), the block must be called once
        type.("\e[<0;2;4M\e[<32;3;4M\e[<32;4;4M\e[<0;4;4m")
        wait_for('drag') { pressed.size == 2 }
        type.("\e[<0;5;2M\e[<0;5;2m") # SGR click on row 2, column 5 (1-based): the TextInput
        wait_for('clic') { app.focused.equal?(name) }
        # drag from the user component (row 6) over the Button (row 4) and over the LogView (row 9): moves and release
        # go only to the component of the press, the Button does not fire and the focus stays (ICH-457)
        type.("\e[<0;3;6M\e[<32;4;4M\e[<32;5;9M\e[<0;5;9m")
        wait_for('drag catturato') { track.events.size == 4 }
        raise "focus dopo il drag: #{app.focused.class}" unless app.focused.equal?(name)
        type.("c\x18") # c and Ctrl+X
        wait_for('Ctrl+X') { name.text == 'abc' && ctrl_x == 1 }
        slave.winsize = [30, 100] # the kernel sends SIGWINCH
        wait_for('resize') { sizes.size == 1 }
        app.post do
          r, w = IO.pipe
          Notcurses::FdPlane.new(log.plane, r) { |_f, bytes| app.post { log.append(bytes) unless log.closed? } }
          Notcurses::Subprocess.new(log.plane, 'echo', 'dal figlio') do |_s, bytes|
            app.post { log.append(bytes) unless log.closed? }
          end
          w.write("riga 1\nriga 2\n")
          w.close
        end
        wait_for('dati') { (log.lines & ['riga 1', 'riga 2', 'dal figlio']).size == 3 }
        type.("\x03") # Ctrl-C: SIGINT from the terminal
      rescue StandardError => e
        failure = e
        app.stop
      end
      reason = app.run
      user.join
      puts "failure #{failure.message}" if failure
      puts "reason #{reason}"
      puts "pressed #{pressed.inspect} text #{name.text.inspect} ctrl_x #{ctrl_x}"
      puts "sizes #{sizes.inspect}"
      puts "track #{track.events.inspect}"
      puts "log #{log.lines.inspect}"
    end
    puts 'fine'
  RUBY

  def eof_script = <<~'RUBY'
    require 'notcurses'
    opts = { output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true, drain_input: false }
    Notcurses::Context.open(**opts) do |nc|
      app = Notcurses::UI::App.new(nc)
      app.after(5) { app.stop }
      puts "reason #{app.run}"
    end
  RUBY

  # Two keys that arrived together on a pipe (fd 0, without a pty): the first
  # one ends the run with stop or with an exception, the second one stays in the
  # notcurses queue with the readiness pipe already empty. Each run has a safety
  # timer of 3 s.
  def queued_keys_script = <<~'RUBY'
    require 'notcurses'
    $stdout.sync = true
    keys_r, keys_w = IO.pipe
    STDIN.reopen(keys_r) # notcurses reads the keys from fd 0
    opts = { output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true, drain_input: false }
    Notcurses::Context.open(**opts) do |nc|
      # one loop per pair: the expired safety timers of the other pair would wake the run
      [['ab', 'stop'], ['cd', 'eccezione']].each do |keys, label|
        ev = Notcurses::UI::EventLoop.new(nc)
        got = []
        ev.on_key('a') { got << :a; ev.stop }
        ev.on_key('b') { got << :b; ev.stop }
        ev.on_key('c') { got << :c; raise 'boom' }
        ev.on_key('d') { got << :d; ev.stop }
        keys_w.write(keys)
        [label, "dopo #{label}"].each do |name|
          safety = ev.after(3) { got << :timeout; ev.stop }
          t0 = Process.clock_gettime(Process::CLOCK_MONOTONIC)
          reason = begin
            ev.run
          rescue RuntimeError => e
            e.message
          end
          fast = Process.clock_gettime(Process::CLOCK_MONOTONIC) - t0 < 1
          puts "#{name}: #{reason} #{got.inspect} #{fast ? 'subito' : 'in ritardo'}"
          safety.cancel
        end
      end
    end
    puts 'fine'
  RUBY

  # Eight runs on the same pty: each one prints the exit reason, the keys that
  # reached on_key and whether stty -g after run is the same as before.
  def ctrl_keys_script = <<~'RUBY'
    require 'notcurses'
    require 'io/console'
    require 'pty'
    $stdout.sync = true

    def wait_for(what)
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 5
      sleep 0.01 until yield || Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
      raise "attesa scaduta: #{what}" unless yield
    end

    Process.setsid
    master, slave = PTY.open
    slave.ioctl(0x540E, 0) # TIOCSCTTY (Linux): the pty becomes the controlling terminal
    slave.winsize = [24, 80]
    STDIN.reopen(slave)
    lock = Mutex.new
    Thread.new do
      loop do
        data = master.readpartial(65_536)
        data.scan(/\e\[6n|\e\[c/) { |q| lock.synchronize { master.write(q == "\e[6n" ? "\e[5;7R" : "\e[?62;22c") } }
      end
    rescue IOError, Errno::EIO
    end
    type = ->(keys) { lock.synchronize { master.write(keys) } }
    stty = ->(flag) { IO.popen(['stty', flag], in: slave, &:read) }

    Notcurses::Context.open(output: slave.path, termtype: 'xterm-256color', suppress_banners: true) do |nc|
      app = Notcurses::UI::App.new(nc)
      keys = []
      %w[q s c].each { |k| app.on_key(k, ctrl: true) { keys << "^#{k}" } }
      app.on_key('z') { keys << 'z' }
      app.on_key('x') { raise 'boom' }
      session = lambda do |name, opts, user|
        keys.clear
        before = stty.('-g')
        failure = nil
        thread = Thread.new do
          wait_for('run') { app.running? }
          user.()
        rescue StandardError => e
          failure = e
          app.stop
        end
        reason = begin
          app.run(**opts)
        rescue RuntimeError => e
          e.message
        end
        thread.join
        same = before == stty.('-g') ? 'uguale' : 'diverso'
        puts "#{name}: #{reason} #{keys.inspect} stty #{same}#{" failure #{failure.message}" if failure}"
      end
      on = { no_flow_control: true, no_linesigs: true }
      session.('accese', on, lambda {
        type.("\x11\x13\x03z") # Ctrl+Q, Ctrl+S, Ctrl+C, z
        wait_for('tasti') { keys.include?('z') }
        app.stop
      })
      session.('spente', {}, lambda {
        type.("\x13\x11z") # the terminal consumes Ctrl+S and Ctrl+Q
        wait_for('z') { keys.include?('z') }
        type.("\x03") # Ctrl-C: SIGINT from the terminal
      })
      session.('eccezione', on, -> { type.('x') })
      session.('solo no_linesigs', { no_linesigs: true }, lambda {
        type.("\x13\x11\x03z") # Ctrl+S and Ctrl+Q stay flow control, Ctrl+C arrives
        wait_for('z') { keys.include?('z') }
        app.stop
      })
      session.('solo no_flow_control', { no_flow_control: true }, lambda {
        type.("\x11z")
        wait_for('z') { keys.include?('z') }
        type.("\x03") # ISIG stays: Ctrl-C sends SIGINT
      })
      ctrl_c = lambda {
        type.("\x03z")
        wait_for('z') { keys.include?('z') }
        app.stop
      }
      nc.linesigs_disable
      session.('isig spento prima con linesigs_disable', on, ctrl_c)
      nc.linesigs_enable
      system('stty', '-isig', in: slave)
      session.('isig spento prima con stty', on, ctrl_c)
      system('stty', 'isig', in: slave)
      system('stty', 'intr', 'undef', in: slave)
      session.('intr rimappato', {}, ctrl_c) # ISIG stays: the byte 0x03 is a key, not a signal
      system('stty', 'intr', '^C', in: slave)
      system('stty', '-ixon', in: slave)
      session.('ixon spento prima', on, lambda {
        type.("\x11z")
        wait_for('z') { keys.include?('z') }
        app.stop
      })
      puts "ixon dopo #{stty.('-a')[/-?ixon\b/]}"
    end
    puts 'fine'
  RUBY

  # Fake kitty terminal: it also answers "\e[?u" with the flags 27, and
  # notcurses turns the keyboard protocol on. kitty.() says whether notcurses
  # has turned it on.
  def kitty_prelude = <<~'RUBY'
    require 'notcurses'
    require 'io/console'
    require 'pty'
    $stdout.sync = true

    def wait_for(what)
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 5
      sleep 0.01 until yield || Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
      raise "attesa scaduta: #{what}" unless yield
    end

    master, slave = PTY.open
    slave.winsize = [24, 80]
    STDIN.reopen(slave)
    lock = Mutex.new
    written = String.new
    answers = { "\e[6n" => "\e[5;7R", "\e[?u" => "\e[?27u", "\e[c" => "\e[?62;22c" }
    Thread.new do
      loop do
        data = master.readpartial(65_536)
        lock.synchronize { written << data }
        data.scan(/\e\[6n|\e\[\?u|\e\[c/) { |q| lock.synchronize { master.write(answers[q]) } }
      end
    rescue IOError, Errno::EIO
    end
    type = ->(keys) { lock.synchronize { master.write(keys) } }
    kitty = -> { lock.synchronize { written.include?("\e[>u\e[=27u") } }
  RUBY

  def kitty_text_script = kitty_prelude + <<~'RUBY'
    Notcurses::Context.open(output: slave.path, termtype: 'xterm-256color', suppress_banners: true) do |nc|
      app = Notcurses::UI::App.new(nc)
      field = Notcurses::UI::TextInput.new(app.root, size: 1)
      app.after(10) { app.stop }
      failure = nil
      user = Thread.new do
        wait_for('run') { app.running? }
        type.("\e[49;2;33u\e[50;2;64u") # kitty Shift+1 and Shift+2 (US keyboard)
        wait_for('testo') { field.text.size == 2 }
        app.stop
      rescue StandardError => e
        failure = e
        app.stop
      end
      reason = app.run
      user.join
      puts "failure #{failure.message}" if failure
      puts "kitty #{kitty.()} reason #{reason} text #{field.text.inspect}"
    end
    puts 'fine'
  RUBY

  # Several runs of the same EventLoop, each one with a safety timer: it prints
  # the exit reason and the keys that reached on_key (the modifiers of Ctrl+C,
  # :x for x), plus " stty changed" if stty -g after run is not the same as
  # before.
  def kitty_signals_script = kitty_prelude + <<~'RUBY'
    stty = ->(flag) { IO.popen(['stty', flag], in: slave, &:read) }
    Notcurses::Context.open(output: slave.path, termtype: 'xterm-256color', suppress_banners: true) do |nc|
      ev = Notcurses::UI::EventLoop.new(nc)
      seen = []
      ev.on_key('c', ctrl: true) { |input| seen << input.modifier_list }
      ev.on_key('x') { seen << :x }
      evtypes = []
      ev.on_input { |input| evtypes << input.evtype } # :press for a byte only if kitty is on (in.c:501)
      quits = 0
      Signal.trap('QUIT') { quits += 1 }
      session = lambda do |name, keys, **opts|
        seen.clear
        before = stty.('-g')
        user = keys && Thread.new do
          wait_for('run') { ev.running? }
          type.(keys)
        end
        timer = ev.after(1) { ev.stop }
        reason = ev.run(**opts)
        timer.cancel
        user&.join
        puts "#{name}: #{reason} #{seen.inspect}#{' stty diverso' if stty.('-g') != before}"
      end
      session.('numlock', "\e[99;133u")
      session.('capslock', "\e[99;69u")
      session.('solo ctrl', "\e[99;5u") # run raises the signal, after it has read the event
      session.('dopo solo ctrl', nil, no_linesigs: true) # ICH-455: the Ctrl+C does not stay in the queue
      session.('ctrl+c e x', "\e[99;5ux")
      session.('dopo ctrl+c e x', nil, no_linesigs: true) # the x stays in the queue
      session.('ctrl+c tenuto e x', "\e[99;5u\e[99;5:2u\e[99;5:3ux")
      session.('dopo ctrl+c tenuto e x', nil, no_linesigs: true) # the repeat does not reach on_key
      session.('ripetizione e rilascio', "\e[99;133:2u\e[99;133:3u")
      session.('ctrl+\\ con numlock', "\e[92;133u")
      session.('no_linesigs', "\e[99;133u", no_linesigs: true)
      session.('no_linesigs solo ctrl', "\e[99;5u", no_linesigs: true)
      session.('xterm modifyOtherKeys', "\e[27;5;99~")
      session.('dopo xterm', nil, no_linesigs: true)
      # ICH-454: ISIG changed outside notcurses
      nc.linesigs_enable # the flag of notcurses goes back on: only run turns it off, stty does not
      system('stty', '-isig', in: slave)
      session.('stty -isig', "\e[99;5u", no_linesigs: true)
      system('stty', 'isig', in: slave)
      nc.linesigs_disable
      system('stty', 'isig', in: slave)
      session.('linesigs_disable e stty isig', "\e[99;5u")
      # ICH-456: one signal per press, nothing for the repeat and the release
      nc.linesigs_enable # the notcurses default: ISIG and its flag on
      session.('solo rilascio', "\e[99;5:3u")
      session.('solo ripetizione', "\e[99;5:2u")
      session.('premuto', "\e[99;5u")
      outside = begin
        type.("\e[99;5:2u\e[99;5:3u") # repeat and release after run, with the context open
        sleep 0.3
        'nessun Interrupt'
      rescue Interrupt
        'Interrupt'
      end
      puts "fuori da run: #{outside}"
      ints = 0
      Signal.trap('INT') { ints += 1 }
      session.('premuto, ripetuto e rilasciato', "\e[99;5u\e[99;5:2u\e[99;5:3u")
      session.('ctrl+\\ premuto, ripetuto e rilasciato', "\e[92;5u\e[92;5:2u\e[92;5:3u")
      system('stty', 'intr', 'undef', in: slave)
      session.('byte 0x03', "\x03") # ISIG stays: with kitty the byte arrives as :press, but it is a key
      system('stty', 'intr', '^C', in: slave)
      session.('tasto classico', 'a')
      puts "kitty #{kitty.()} quits #{quits} ints #{ints} evtypes #{evtypes.inspect}"
    end
    puts 'fine'
  RUBY

  # ICH-538: with loglevel :warning notcurses writes
  # "linedisc signals already disabled" if linesigs_disable finds its flag
  # already off (in.c:2841). The stderr of the child ends up in the output.
  # After linesigs_enable run turns the flag off again: a held Ctrl+C raises
  # only one SIGINT.
  def kitty_loglevel_script = kitty_prelude + <<~'RUBY'
    stty = ->(flag) { IO.popen(['stty', flag], in: slave, &:read) }
    opts = { output: slave.path, termtype: 'xterm-256color', suppress_banners: true, loglevel: :warning }
    Notcurses::Context.open(**opts) do |nc|
      ev = Notcurses::UI::EventLoop.new(nc)
      ints = 0
      Signal.trap('INT') { ints += 1 }
      session = lambda do |name, keys = nil, **run_opts|
        before = stty.('-g')
        user = keys && Thread.new do
          wait_for('run') { ev.running? }
          type.(keys)
        end
        timer = ev.after(keys ? 1 : 0) { ev.stop }
        reason = ev.run(**run_opts)
        timer.cancel
        user&.join
        $stderr.flush
        puts "#{name}: #{reason}#{' stty diverso' if stty.('-g') != before}"
      end
      session.('primo')
      session.('secondo')
      session.('no_linesigs', no_linesigs: true)
      session.('terzo')
      nc.linesigs_enable
      session.('dopo linesigs_enable', "\e[99;5u\e[99;5:2u\e[99;5:3u")
      session.('ultimo')
      puts "kitty #{kitty.()} ints #{ints}"
    end
    puts 'fine'
  RUBY

  # ICH-537: the memory of the signal key that is held down applies to each key
  # and to the context. Prints the exit reason, the keys that reached on_key and
  # the events that reached on_input, as [character, evtype].
  def kitty_held_keys_script = kitty_prelude + <<~'RUBY'
    Notcurses::Context.open(output: slave.path, termtype: 'xterm-256color', suppress_banners: true) do |nc|
      keys = []
      inputs = []
      new_loop = lambda do
        ev = Notcurses::UI::EventLoop.new(nc)
        ev.on_key('c', ctrl: true) { |input| keys << ['c', input.evtype] }
        ev.on_key('\\', ctrl: true) { |input| keys << ['\\', input.evtype] }
        ev.on_input { |input| inputs << [input.id.chr, input.evtype] if input.id < 0x80 }
        ev
      end
      session = lambda do |name, ev, typed, **opts|
        keys.clear
        inputs.clear
        user = typed && Thread.new do
          wait_for('run') { ev.running? }
          type.(typed)
        end
        timer = ev.after(1) { ev.stop }
        reason = ev.run(**opts)
        timer.cancel
        user&.join
        puts "#{name}: #{reason} #{keys.inspect} #{inputs.inspect}"
      end
      a = new_loop.()
      session.('tenuto', a, "\e[99;5u")
      # a new Ctrl+\, then the repeat and the release of the previous Ctrl+C
      session.('altro tasto di segnale', a, "\e[92;5u\e[99;5:2u\e[99;5:3u", no_linesigs: true)
      session.('premuto, ripetuto e rilasciato', a, "\e[99;5u\e[99;5:2u\e[99;5:3u")
      b = new_loop.()
      session.('secondo ciclo', b, nil, no_linesigs: true)
      session.('nuova pressione', b, "\e[99;5u", no_linesigs: true)
      session.('tenuto di nuovo', a, "\e[99;5u")
      # Ctrl released before C: the repeat and the release of C arrive without Ctrl
      session.('lasciato Ctrl prima di C', b, "\e[99;1:2u\e[99;1:3u", no_linesigs: true)
      puts "kitty #{kitty.()}"
    end
    puts 'fine'
  RUBY

  # ICH-536: the signal of a kitty key arrives at once even with the loop busy
  # (a post block, a timer, a handler that sleep). Each line says "at once" if
  # the signal (or the exit from run) arrives within 1 s of the start of run;
  # the key is sent at 0.3 s. Ctrl+Z stops the process: a monitor process sees
  # it stopped in /proc, sends SIGCONT and prints the instant of each stop
  # (CLOCK_MONOTONIC is the same for the two processes).
  def kitty_busy_script = kitty_prelude + <<~'RUBY'
    clock = -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) }
    monitor_src = <<~'MON'
      pid = Integer(ARGV[0])
      finish = Process.clock_gettime(Process::CLOCK_MONOTONIC) + Float(ARGV[1])
      state = -> { s = File.read("/proc/#{pid}/stat"); s[s.rindex(')') + 2] }
      stops = []
      while Process.clock_gettime(Process::CLOCK_MONOTONIC) < finish
        if state.() == 'T'
          stops << Process.clock_gettime(Process::CLOCK_MONOTONIC)
          Process.kill(:CONT, pid)
          sleep 0.01 while state.() == 'T'
        end
        sleep 0.01
      end
      puts stops.join(' ')
    MON
    Notcurses::Context.open(output: slave.path, termtype: 'xterm-256color', suppress_banners: true) do |nc|
      ev = Notcurses::UI::EventLoop.new(nc)
      ev.on_key('x') { sleep 2 }
      start = nil
      when_s = ->(t) { t && t - start < 1 ? 'subito' : format('dopo %.1f s', t ? t - start : -1) }
      session = lambda do |busy, *steps, limit: 4|
        user = Thread.new do
          wait_for('run') { ev.running? }
          steps.each { |step| step.is_a?(Numeric) ? sleep(step) : type.(step) }
        end
        busy&.call
        timer = ev.after(limit) { ev.stop }
        start = clock.()
        reason = ev.run
        ended = clock.()
        timer.cancel
        user.join
        [reason, ended]
      end
      %w[post timer handler].each do |name|
        busy = { 'post' => -> { ev.post { sleep 2 } }, 'timer' => -> { ev.after(0) { sleep 2 } } }[name]
        reason, ended = session.(busy, *(name == 'handler' ? ['x'] : []), 0.3, "\e[99;5u")
        puts "#{name}: #{reason} #{when_s.(ended)}"
      end
      # a trap that counts: run does not exit, and each signal has its instant
      signals = []
      Signal.trap('INT') { signals << [:int, clock.()] }
      Signal.trap('QUIT') { signals << [:quit, clock.()] }
      { 'ctrl+c' => "\e[99;5u\e[99;5:2u\e[99;5:3u", 'ctrl+\\' => "\e[92;5u\e[92;5:2u\e[92;5:3u" }.each do |name, keys|
        signals.clear
        reason, = session.(-> { ev.post { sleep 1.5 } }, 0.3, keys, limit: 2)
        puts "#{name} contato: #{reason} #{signals.map(&:first).inspect} #{when_s.(signals.dig(0, 1))}"
      end
      Signal.trap('INT', 'DEFAULT')
      Signal.trap('QUIT', 'DEFAULT')
      mon_r, mon_w = IO.pipe
      monitor = spawn(RbConfig.ruby, '-e', monitor_src, Process.pid.to_s, '3', out: mon_w)
      mon_w.close
      reason, = session.(-> { ev.post { sleep 1.5 } }, 0.3, "\e[122;5u\e[122;5:2u\e[122;5:3u", limit: 2)
      Process.wait(monitor)
      stops = mon_r.read.split.map(&:to_f)
      puts "ctrl+z: #{reason} #{stops.size} #{when_s.(stops.first)}"
      # more than 8192 keys (the notcurses queue) while a timer sleeps, then Ctrl+C: without the input thread the queue
      # fills up and notcurses discards the Ctrl+C. The keys arrive in chunks, within 1 s: in a single chunk, with the
      # CPU busy, notcurses queues them faster than the thread reads them, and discards the Ctrl+C even with the thread
      # free (in.c:523-527, limit in the YARD of EventLoop#run; ICH-595)
      reason, ended = session.(-> { ev.after(0) { sleep 2 } }, 0.3, *(['a' * 1000, 0.05] * 10), "\e[99;5u")
      puts "coda piena: #{reason} #{format('%.1f s', ended - start)}"
      puts "kitty #{kitty.()}"
    end
    puts 'fine'
  RUBY

  # A context that discards the input does not turn the kitty protocol on, but a
  # terminal can send the sequences anyway (xterm with modifyOtherKeys: 2):
  # notcurses discards the key and raises the signal, run reads nothing.
  def kitty_drain_script = kitty_prelude + <<~'RUBY'
    Notcurses::Context.open(output: slave.path, termtype: 'xterm-256color', suppress_banners: true, drain_input: true) do |nc|
      ev = Notcurses::UI::EventLoop.new(nc)
      user = Thread.new do
        wait_for('run') { ev.running? }
        type.("\e[99;5u")
      end
      timer = ev.after(1) { ev.stop }
      reason = ev.run
      timer.cancel
      user.join
      puts "drain: #{reason}"
    end
    puts 'fine'
  RUBY

  # A full kitty session on App: each key arrives with its CSI u sequence, and
  # the releases (evtype 3) must reach on_input and no component.
  def kitty_app_script = kitty_prelude + <<~'RUBY'
    ui = Notcurses::UI
    Notcurses::Context.open(output: slave.path, termtype: 'xterm-256color', suppress_banners: true) do |nc|
      app = ui::App.new(nc)
      field = ui::TextInput.new(app.root, size: 1)
      pressed = 0
      button = ui::Button.new(app.root, 'Invia', size: 3) { pressed += 1 }
      ctrl_x = 0
      app.on_key('x', ctrl: true) { ctrl_x += 1 }
      releases = []
      app.on_input { |input| releases << input.evtype if input.release? }
      offered = []
      [field, button].each do |component|
        component.define_singleton_method(:offer_input) do |input|
          offered << input.evtype if input.release?
          super(input)
        end
      end
      app.after(10) { app.stop }
      failure = nil
      user = Thread.new do
        wait_for('run') { app.running? }
        type.("\e[97u\e[97;1:3u\e[98;1:1u\e[98;1:2u\e[98;1:3u") # a: press and release, b: press, repeat and release
        wait_for('testo') { field.text == 'abb' && releases.size == 2 }
        type.("\e[120;133u\e[120;133:3u") # Ctrl+X with NumLock
        wait_for('Ctrl+X') { ctrl_x == 1 && releases.size == 3 }
        type.("\e[9u\e[9;1:3u") # Tab
        wait_for('Tab') { app.focused.equal?(button) && releases.size == 4 }
        type.("\e[13u\e[13;1:3u") # Enter
        wait_for('Invio') { pressed == 1 && releases.size == 5 }
        type.("\e[99;5u") # Ctrl+C: run raises the signal
      rescue StandardError => e
        failure = e
        app.stop
      end
      reason = app.run
      user.join
      puts "failure #{failure.message}" if failure
      puts "kitty #{kitty.()} reason #{reason} text #{field.text.inspect} ctrl_x #{ctrl_x} pressed #{pressed}"
      puts "releases #{releases.size} offered #{offered.size}"
    end
    puts 'fine'
  RUBY

  # Resize with the SIGWINCH handler of notcurses (no_winch_sighandler: false): notcurses queues Key::RESIZE only when
  # other input arrives, before that input (in.c:2439-2445).
  def winch_script = <<~'RUBY'
    require 'notcurses'
    require 'io/console'
    require 'pty'
    $stdout.sync = true
    ui = Notcurses::UI

    def wait_for(what)
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 5
      sleep 0.01 until yield || Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
      raise "attesa scaduta: #{what}" unless yield
    end

    Process.setsid
    master, slave = PTY.open
    slave.ioctl(0x540E, 0) # TIOCSCTTY (Linux): the pty becomes the controlling terminal
    slave.winsize = [24, 80]
    STDIN.reopen(slave)
    lock = Mutex.new
    Thread.new do
      loop do
        data = master.readpartial(65_536)
        data.scan(/\e\[6n|\e\[c/) { |q| lock.synchronize { master.write(q == "\e[6n" ? "\e[5;7R" : "\e[?62;22c") } }
      end
    rescue IOError, Errno::EIO
    end
    type = ->(keys) { lock.synchronize { master.write(keys) } }

    opts = { output: slave.path, termtype: 'xterm-256color', suppress_banners: true, no_winch_sighandler: false }
    Notcurses::Context.open(**opts) do |nc|
      app = ui::App.new(nc)
      log = []
      app.on_resize { |rows, cols| log << [:resize, rows, cols] }
      app.on_key('z') { log << [:z, app.root.plane.dims] }
      failure = nil
      user = Thread.new do
        wait_for('run') { app.running? }
        slave.winsize = [30, 100] # the kernel sends SIGWINCH to the handler of notcurses
        sleep 0.2 # the handler must have run before the key
        type.('z')
        wait_for('z') { log.size == 2 }
        app.stop
      rescue StandardError => e
        failure = e
        app.stop
      end
      reason = app.run
      user.join
      puts "failure #{failure.message}" if failure
      puts "reason #{reason} log #{log.inspect}"
    end
    puts 'fine'
  RUBY

  it "tasti veri, clic e drag SGR, resize dal kernel, dati di FdPlane e Subprocess con post, Ctrl-C → :interrupt" do
    skip "TIOCSCTTY e /proc: solo Linux" unless RUBY_PLATFORM.include?("linux")

    out, status, timed_out = run_child(app_script, timeout: 30)
    expect(timed_out).to be(false), "processo figlio bloccato:\n#{out}"
    expect(status.exitstatus).to eq(0), out
    expect(out).not_to include("failure"), out
    expect(out).to include("reason interrupt")
    expect(out).to include('pressed ["ab", "ab"] text "abc" ctrl_x 1')
    expect(out).to include("sizes [[30, 100, [30, 100], [24, 100]]]")
    expect(out).to include("track [[:press, 5], [:drag, 3], [:drag, 8], [:release, 8]]")
    expect(out).to include('"riga 1"', '"riga 2"', '"dal figlio"') # FdPlane and Subprocess arrive in any order
    expect(out).to end_with("fine\n")
  end

  it "a fine input (stdin su /dev/null) run restituisce :eof" do
    out, status, timed_out = run_child(eof_script, timeout: 20)
    expect(timed_out).to be(false), out
    expect(status.exitstatus).to eq(0), out
    expect(out).to include("reason eof")
  end

  it "un tasto rimasto in coda dopo stop o dopo un'eccezione arriva subito nel run successivo" do
    out, status, timed_out = run_child(queued_keys_script, timeout: 30)
    expect(timed_out).to be(false), "processo figlio bloccato:\n#{out}"
    expect(status.exitstatus).to eq(0), out
    expect(out).to include("stop: stop [:a] subito\n", "dopo stop: stop [:a, :b] subito\n")
    expect(out).to include("eccezione: boom [:c] subito\n", "dopo eccezione: stop [:c, :d] subito\n")
    expect(out).to end_with("fine\n")
  end

  it "no_flow_control e no_linesigs: Ctrl+Q, Ctrl+S e Ctrl+C arrivano a on_key, e stty -g torna quello di prima" do
    skip "TIOCSCTTY e /proc: solo Linux" unless RUBY_PLATFORM.include?("linux")

    out, status, timed_out = run_child(ctrl_keys_script, timeout: 30)
    expect(timed_out).to be(false), "processo figlio bloccato:\n#{out}"
    expect(status.exitstatus).to eq(0), out
    expect(out).not_to include("failure"), out
    expect(out).to include('accese: stop ["^q", "^s", "^c", "z"] stty uguale')
    expect(out).to include('spente: interrupt ["z"] stty uguale')
    expect(out).to include("eccezione: boom [] stty uguale")
    expect(out).to include('solo no_linesigs: stop ["^c", "z"] stty uguale')
    expect(out).to include('solo no_flow_control: interrupt ["^q", "z"] stty uguale')
    expect(out).to include('isig spento prima con linesigs_disable: stop ["^c", "z"] stty uguale')
    expect(out).to include('isig spento prima con stty: stop ["^c", "z"] stty uguale')
    expect(out).to include('intr rimappato: stop ["^c", "z"] stty uguale')
    expect(out).to include('ixon spento prima: stop ["^q", "z"] stty uguale')
    expect(out).to include("ixon dopo -ixon")
    expect(out).to end_with("fine\n")
  end

  it "protocollo kitty: il TextInput riceve il testo digitato con Shift, non il tasto senza Shift" do
    skip "pty e /proc: solo Linux" unless RUBY_PLATFORM.include?("linux")

    out, status, timed_out = run_child(kitty_text_script, timeout: 30)
    expect(timed_out).to be(false), "processo figlio bloccato:\n#{out}"
    expect(status.exitstatus).to eq(0), out
    expect(out).not_to include("failure"), out
    expect(out).to include('kitty true reason stop text "!@"')
    expect(out).to end_with("fine\n")
  end

  it 'protocollo kitty: Ctrl+C e Ctrl+\ sono segnali una volta per pressione, anche dopo stty, e non arrivano a on_key' do
    skip "pty e /proc: solo Linux" unless RUBY_PLATFORM.include?("linux")

    out, status, timed_out = run_child(kitty_signals_script, timeout: 60)
    expect(timed_out).to be(false), "processo figlio bloccato:\n#{out}"
    expect(status.exitstatus).to eq(0), out
    expect(out).not_to include("stty diverso") # stty -g after each run is the same as before
    expect(out).to include("numlock: interrupt []\n", "capslock: interrupt []\n", "solo ctrl: interrupt []\n")
    expect(out).to include("dopo solo ctrl: stop []\n") # ICH-455
    expect(out).to include("ctrl+c e x: interrupt []\n", "dopo ctrl+c e x: stop [:x]\n")
    expect(out).to include("ctrl+c tenuto e x: interrupt []\n", "dopo ctrl+c tenuto e x: stop [:x]\n")
    expect(out).to include("ripetizione e rilascio: stop []\n")
    expect(out).to include("ctrl+\\ con numlock: stop []\n")
    expect(out).to include("no_linesigs: stop [[:ctrl, :numlock]]\n", "no_linesigs solo ctrl: stop [[:ctrl]]\n")
    expect(out).to include("xterm modifyOtherKeys: interrupt []\n", "dopo xterm: stop []\n")
    expect(out).to include("stty -isig: stop [[:ctrl]]\n", "linesigs_disable e stty isig: interrupt []\n") # ICH-454
    expect(out).to include("solo rilascio: stop []\n", "solo ripetizione: stop []\n", "premuto: interrupt []\n") # ICH-456
    expect(out).to include("fuori da run: nessun Interrupt\n")
    expect(out).to include("premuto, ripetuto e rilasciato: stop []\n", "ctrl+\\ premuto, ripetuto e rilasciato: stop []\n")
    expect(out).to include("byte 0x03: stop [[:ctrl]]\n")
    expect(out).to include("kitty true quits 2 ints 1 evtypes [:press]") # :press: notcurses has turned the protocol on
    expect(out).to end_with("fine\n")
  end

  it "ICH-538: con loglevel :warning più run di fila non trovano mai il flag dei segnali già spento" do
    skip "pty e /proc: solo Linux" unless RUBY_PLATFORM.include?("linux")

    out, status, timed_out = run_child(kitty_loglevel_script, timeout: 30)
    expect(timed_out).to be(false), "processo figlio bloccato:\n#{out}"
    expect(status.exitstatus).to eq(0), out
    expect(out).not_to include("already disabled"), out
    expect(out).not_to include("stty diverso"), out
    expect(out).to include("primo: stop\n", "secondo: stop\n", "no_linesigs: stop\n", "terzo: stop\n")
    expect(out).to include("dopo linesigs_enable: stop\n", "ultimo: stop\n")
    expect(out).to include("kitty true ints 1") # after linesigs_enable run takes the signal away from notcurses again
    expect(out).to end_with("fine\n")
  end

  it "ICH-537: la ripetizione e il rilascio di un tasto di segnale tenuto non arrivano a un altro run, per tasto e per contesto" do
    skip "pty e /proc: solo Linux" unless RUBY_PLATFORM.include?("linux")

    out, status, timed_out = run_child(kitty_held_keys_script, timeout: 30)
    expect(timed_out).to be(false), "processo figlio bloccato:\n#{out}"
    expect(status.exitstatus).to eq(0), out
    expect(out).to include("tenuto: interrupt [] []\n")
    expect(out).to include(%(altro tasto di segnale: stop [["\\\\", :press]] []\n))
    expect(out).to include("premuto, ripetuto e rilasciato: interrupt [] []\n")
    expect(out).to include("secondo ciclo: stop [] []\n") # another EventLoop on the same context
    expect(out).to include(%(nuova pressione: stop [["c", :press]] []\n))
    expect(out).to include("tenuto di nuovo: interrupt [] []\n", "lasciato Ctrl prima di C: stop [] []\n")
    expect(out).to include("kitty true")
    expect(out).to end_with("fine\n")
  end

  it 'ICH-536: con il ciclo occupato Ctrl+C, Ctrl+\ e Ctrl+Z di kitty alzano subito un solo segnale' do
    skip "pty e /proc: solo Linux" unless RUBY_PLATFORM.include?("linux")

    out, status, timed_out = run_child(kitty_busy_script, timeout: 60)
    expect(timed_out).to be(false), "processo figlio bloccato:\n#{out}"
    expect(status.exitstatus).to eq(0), out
    expect(out).to include("post: interrupt subito\n", "timer: interrupt subito\n", "handler: interrupt subito\n")
    expect(out).to include("ctrl+c contato: stop [:int] subito\n", "ctrl+\\ contato: stop [:quit] subito\n")
    expect(out).to include("ctrl+z: stop 1 subito\n") # SIGSTOP: only one stop, during the post block
    expect(out).to include("coda piena: interrupt")
    expect(out).to include("kitty true")
    expect(out).to end_with("fine\n")
  end

  it "drain_input: il Ctrl+C di kitty resta un segnale di notcurses, perché run non legge i tasti" do
    skip "pty e /proc: solo Linux" unless RUBY_PLATFORM.include?("linux")

    out, status, timed_out = run_child(kitty_drain_script, timeout: 30)
    expect(timed_out).to be(false), "processo figlio bloccato:\n#{out}"
    expect(status.exitstatus).to eq(0), out
    expect(out).to include("drain: interrupt\n")
    expect(out).to end_with("fine\n")
  end

  it "protocollo kitty: CSI u con rilasci e NumLock, Tab, Invio e Ctrl+C → :interrupt, i rilasci solo a on_input" do
    skip "pty e /proc: solo Linux" unless RUBY_PLATFORM.include?("linux")

    out, status, timed_out = run_child(kitty_app_script, timeout: 30)
    expect(timed_out).to be(false), "processo figlio bloccato:\n#{out}"
    expect(status.exitstatus).to eq(0), out
    expect(out).not_to include("failure"), out
    expect(out).to include('kitty true reason interrupt text "abb" ctrl_x 1 pressed 1')
    expect(out).to include("releases 5 offered 0\n") # the 5 releases reach on_input and no component
    expect(out).to end_with("fine\n")
  end

  it "resize con il gestore SIGWINCH di notcurses: on_resize gira prima del tasto che lo porta" do
    skip "TIOCSCTTY e /proc: solo Linux" unless RUBY_PLATFORM.include?("linux")

    out, status, timed_out = run_child(winch_script, timeout: 30)
    expect(timed_out).to be(false), "processo figlio bloccato:\n#{out}"
    expect(status.exitstatus).to eq(0), out
    expect(out).not_to include("failure"), out
    expect(out).to include("reason stop log [[:resize, 30, 100], [:z, [30, 100]]]")
    expect(out).to end_with("fine\n")
  end

  # In a context with margins the methods that draw raise TerminalTooSmallError if the terminal is smaller than the
  # margins: the loop skips the frame and resumes when the terminal grows. Before, run exited with an error, and at 3x5
  # the process aborted.
  describe "con il terminale più piccolo dei margini del contesto (ICH-816)" do
    # Start of the scripts: the pty is the controlling terminal, so winsize sends SIGWINCH. seen is the terminal output,
    # TRIES counts the renders requested by the loop. play runs run while another thread plays the part of the user.
    def small_app_script(body) = <<~'RUBY' + body + "end\nputs 'fine'\n"
      require 'notcurses'
      require 'io/console'
      require 'pty'
      $stdout.sync = true
      ui = Notcurses::UI

      def wait_for(what)
        deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 5
        sleep 0.01 until yield || Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
        raise "attesa scaduta: #{what}" unless yield
      end

      Process.setsid
      master, slave = PTY.open
      slave.ioctl(0x540E, 0) # TIOCSCTTY (Linux): the pty becomes the controlling terminal
      slave.winsize = [24, 80]
      STDIN.reopen(slave)
      seen = String.new(encoding: Encoding::BINARY)
      Thread.new do
        loop do
          data = master.readpartial(65_536)
          seen << data
          data.scan(/\e\[6n|\e\[c/) { |q| master.write(q == "\e[6n" ? "\e[5;7R" : "\e[?62;22c") }
        end
      rescue IOError, Errno::EIO
      end
      TRIES = []
      module CountRenders
        def render
          TRIES << true
          super
        end
      end
      Notcurses::Context.prepend(CountRenders)
      play = lambda do |app, &user|
        failure = nil
        thread = Thread.new do
          wait_for('run') { app.running? }
          user.call
        rescue StandardError => e
          failure = e
        ensure
          app.stop
        end
        reason = app.run
        thread.join
        puts(failure ? "failure #{failure.message}" : "run #{reason}")
      end
      Notcurses::Context.open(output: slave.path, termtype: 'xterm-256color', suppress_banners: true, margins: [1, 2, 3, 4]) do |nc|
        app = ui::App.new(nc)
        label = ui::Label.new(app.root, text: 'PRIMA')
        sizes = []
        app.on_resize { |*dims| sizes << dims }
    RUBY

    def expect_small_app(body, *lines)
      skip "TIOCSCTTY: solo Linux" unless RUBY_PLATFORM.include?("linux")

      out, status, timed_out = run_child(small_app_script(body), timeout: 30)
      expect(timed_out).to be(false), "processo figlio bloccato:\n#{out}"
      expect(out.lines(chomp: true)).to eq([*lines, "fine"])
      expect(status.exitstatus).to eq(0), out
    end

    [[3, 5], [3, 80]].each do |size|
      it "a #{size.join("x")} run continua senza disegnare, e al ritorno lo schermo mostra gli aggiornamenti" do
        expect_small_app("SIZE = #{size}\n#{<<~'RUBY'}",
          ticks = 0
          app.every(0.02) { ticks += 1 }
          pass = lambda do # the loop has seen the resize and has done more iterations
            from = ticks
            wait_for('timer') { ticks > from + 5 }
          end
          play.call(app) do
            wait_for('primo frame') { seen.include?('PRIMA') }
            slave.winsize = SIZE
            pass.call
            app.post { label.text = 'DOPO' }
            pass.call
            puts "piccolo: disegnato #{seen.include?('DOPO')} on_resize #{sizes}"
            slave.winsize = [24, 80]
            wait_for('DOPO') { seen.include?('DOPO') }
            pass.call
            puts "stessa misura: on_resize #{sizes}"
            slave.winsize = SIZE
            pass.call
            slave.winsize = [30, 100]
            wait_for('on_resize') { sizes.any? }
            pass.call
            puts "misura diversa: on_resize #{sizes} radice #{app.root.plane.dims}"
          end
        RUBY
          "piccolo: disegnato false on_resize []", "stessa misura: on_resize []",
          "misura diversa: on_resize [[26, 94]] radice [26, 94]", "run stop")
      end
    end

    # Without other events: the frame skipped at the start must remain to be drawn, and the loop must not spin idle
    it "run avviato con il terminale già piccolo disegna appena il terminale si allarga" do
      expect_small_app(<<~'RUBY', "piccolo: disegnato false, pochi tentativi true", "run stop")
        slave.winsize = [3, 5]
        play.call(app) do
          wait_for('primo tentativo') { TRIES.any? }
          sleep 0.3
          puts "piccolo: disegnato #{seen.include?('PRIMA')}, pochi tentativi #{TRIES.size < 5}"
          slave.winsize = [24, 80]
          wait_for('PRIMA') { seen.include?('PRIMA') }
        end
      RUBY
    end

    # LATE shrinks the terminal at the entry of the C function, after the check: the loop skips this frame too
    it "run continua anche se una misura scende sotto i margini fra il controllo e il C, nel render e nel refresh" do
      expect_small_app(<<~'RUBY', "render: saltato, poi disegnato", "refresh: saltato, poi disegnato", "run stop")
        LATE = {}
        module ShrinkLate
          def ncpile_render(*) = shrink(:render) && super
          def notcurses_refresh(*) = shrink(:refresh) && super
          def notcurses_refresh_nogvl(*) = shrink(:refresh) && super
          def shrink(name) = LATE.delete(name)&.call || true
        end
        Notcurses::FFI.singleton_class.prepend(ShrinkLate)
        play.call(app) do
          wait_for('primo frame') { seen.include?('PRIMA') }
          { render: 'UNO', refresh: 'DUE' }.each do |name, text|
            LATE[name] = -> { slave.winsize = [3, 80] }
            name == :refresh ? Process.kill('WINCH', Process.pid) : app.post { nil }
            wait_for('terminale piccolo') { LATE.empty? && slave.winsize == [3, 80] }
            app.post { label.text = text }
            sleep 0.1
            skipped = !seen.include?(text)
            slave.winsize = [24, 80]
            wait_for(text) { seen.include?(text) }
            puts "#{name}: #{skipped ? 'saltato' : 'disegnato'}, poi disegnato"
          end
        end
      RUBY
    end

    it "con un task sempre pronto i tentativi di render restano sotto max_fps" do
      expect_small_app(<<~'RUBY', "sotto max_fps true", "run stop")
        app.async { |task| loop { task.pass } }
        play.call(app) do
          wait_for('primo frame') { seen.include?('PRIMA') }
          slave.winsize = [3, 5]
          sleep 0.1
          from = TRIES.size
          sleep 0.5
          tries = TRIES.size - from # 60 per second: 30, plus the margin for a long sleep
          puts "sotto max_fps #{tries < 100 || tries}"
        end
      RUBY
    end
  end
end
