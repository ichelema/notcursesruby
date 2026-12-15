# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require_relative "../support/nc_helpers"

# Chiusura di Context, Direct e Visual mentre un'operazione del wrapper è in
# corso: da un gestore trap che torna al codice interrotto (ICH-464) o da un
# altro thread durante una chiamata C senza GVL (ICH-475). Ogni scenario gira
# in un processo figlio con un timeout. Gli hook sul modulo FFI aprono la
# finestra esatta e controllano l'ordine: una funzione C chiamata con un
# puntatore già passato al suo distruttore fa uscire il figlio con 6, anche
# quando l'use-after-free non andrebbe in crash.
RSpec.describe "Chiusura durante un'operazione in corso (integrazione)" do
  def mkv_path = File.expand_path("../fixtures/visual/frames.mkv", __dir__)

  # MALLOC_PERTURB_ riempie la memoria liberata: un use-after-free sfuggito
  # agli hook va più spesso in crash.
  def run_child(script, timeout: 20)
    NcHelpers.run_child(script, timeout:, env: {"TERM" => "xterm-256color", "MALLOC_PERTURB_" => "165"})
  end

  def expect_exit(script, status: 0, timeout: 20)
    output, st, timed_out = run_child(script, timeout: timeout)
    expect(timed_out).to be(false), "il figlio non è terminato in #{timeout} s:\n#{output}"
    expect(st.signaled?).to be(false), "il figlio è morto per il segnale #{st.termsig}:\n#{output}"
    expect(st.exitstatus).to eq(status), "stato di uscita #{st.exitstatus}:\n#{output}"
    output
  end

  # Inizio comune: $freed segna le radici e i visual passati al distruttore;
  # use! fa uscire subito il figlio con 6 se il puntatore è già stato liberato.
  # $stops conta gli stop delle radici.
  def prelude = <<~RUBY
    require 'notcurses'
    $stdout.sync = true
    $freed = {}
    $stops = 0
    def use!(*ptrs, what)
      ptrs.each do |p|
        next unless p.is_a?(::FFI::Pointer) && $freed[p.address]

        warn "use-after-free: \#{what}"
        exit!(6)
      end
    end
    Notcurses::FFI.singleton_class.prepend(Module.new do
      def notcurses_stop(nc) = ($stops += 1; $freed[nc.address] = true; super)
      def ncdirect_stop(n) = ($stops += 1; $freed[n.address] = true; super)
      def ncvisual_destroy(v) = (use!(v, :ncvisual_destroy); $freed[v.address] = true; super)
      # malloc può riusare l'indirizzo di un oggetto liberato
      def notcurses_init(*) = super.tap { |p| $freed.delete(p.address) }
      def ncdirect_init(*) = super.tap { |p| $freed.delete(p.address) }
      def ncvisual_from_file(*) = super.tap { |p| $freed.delete(p.address) }
    end)
    OPTS = { output: '/dev/null', termtype: 'xterm-256color' }.freeze
    CTX_OPTS = { **OPTS, suppress_banners: true, drain_input: true }.freeze
    MKV = #{mkv_path.inspect}
  RUBY

  # Punti in cui un'eccezione asincrona può arrivare: le righe (:line) dei
  # metodi scelti da target e il ritorno dei metodi C chiamati da quelle righe
  # (:c_return, dove Ruby consegna le interruzioni). Con target che
  # restituisce :c_return, di quel metodo solo i ritorni dei metodi C.
  # record_points li conta in una prima esecuzione senza eccezioni;
  # interrupt_at solleva Interrupt una volta, la n-esima volta che il punto
  # viene raggiunto.
  def interrupt_points = <<~RUBY
    def line_of(klass, meth, text)
      file, first = klass.instance_method(meth).source_location
      File.readlines(file).each_with_index.find { |l, i| i + 1 > first && l.include?(text) }.last + 1
    end
    def point_key(t) = t.event == :line ? [:line, t.path, t.lineno] : [:c_return, t.path, t.lineno, t.method_id]
    def point_name((key, n)) = "\#{File.basename(key[1])}:\#{key[2]}\#{" \#{key[3]}" if key[3]} #\#{n}"
    def record_points(target)
      lines = {}
      seen = Hash.new(0)
      points = []
      tp = TracePoint.new(:line, :c_return) do |t|
        if t.event == :line
          next unless (mode = target.call(t))

          lines[[t.path, t.lineno]] = true
          next if mode == :c_return
        elsif !lines[[t.path, t.lineno]]
          next
        end
        key = point_key(t)
        points << [key, seen[key] += 1]
      end
      tp.enable { yield }
      points
    end
    def interrupt_at((key, n))
      seen = 0
      fired = false
      tp = TracePoint.new(:line, :c_return) do |t|
        next if fired || point_key(t) != key || (seen += 1) != n

        fired = true
        raise Interrupt
      end
      begin
        tp.enable { yield }
      rescue Interrupt
        nil
      end
      fired
    end
  RUBY

  describe "gestore trap che chiude e torna al codice interrotto (ICH-464)" do
    it "Context#render: 200 chiusure in tre finestre, sempre ClosedError e nessun uso del contesto liberato" do
      expect_exit(<<~RUBY, timeout: 60)
        #{prelude}
        $armed = nil
        $fired = 0
        def fire(where)
          return unless $armed == where

          $armed = nil
          Process.kill('USR1', Process.pid) # il gestore gira prima del ritorno di kill
        end
        Notcurses::FFI.singleton_class.prepend(Module.new do
          def notcurses_stdplane(nc) = (fire(:before); use!(nc, :notcurses_stdplane); super)
          def ncpile_render(n) = super.tap { fire(:between) }
          def ncpile_rasterize(n) = (use!($nc_ptr, :ncpile_rasterize); super.tap { fire(:after) })
          # con release_gvl: true (default) e nessun altro thread, il frame lo scrive la gemella (ICH-609)
          def ncpile_rasterize_nogvl(n) = (use!($nc_ptr, :ncpile_rasterize_nogvl); super.tap { fire(:after) })
        end)
        nc = nil
        trap('USR1') { $fired += 1; nc.close }
        ok = 0
        200.times do |i|
          nc = Notcurses::Context.new(**CTX_OPTS)
          $nc_ptr = nc.to_ptr
          nc.stdplane.putstr('x')
          $armed = %i[before between after][i % 3]
          begin
            nc.render
            nc.render
          rescue Notcurses::ClosedError
            ok += 1 if nc.closed? && Notcurses.active_context.nil?
          end
        end
        warn "ok=\#{ok} fired=\#{$fired} stops=\#{$stops}"
        exit(ok == 200 && $fired == 200 && $stops == 200 ? 0 : 4)
      RUBY
    end

    it "Direct#putstr: un close fra to_ptr e la chiamata C rinvia lo stop" do
      expect_exit(<<~RUBY)
        #{prelude}
        $armed = true
        Notcurses::FFI.singleton_class.prepend(Module.new do
          def ncdirect_putstr(n, *rest)
            Process.kill('USR1', Process.pid) if $armed
            $armed = false
            use!(n, :ncdirect_putstr)
            super
          end
        end)
        d = Notcurses::Direct.new(**OPTS)
        trap('USR1') { d.close }
        begin
          d.putstr('x')
          d.putstr('y')
          exit 3
        rescue Notcurses::ClosedError
          exit(d.closed? && Notcurses.active_context.nil? && $stops == 1 ? 0 : 4)
        end
      RUBY
    end

    it "Plane#dims: un close fra to_ptr e la chiamata C rinvia lo stop" do
      expect_exit(<<~RUBY)
        #{prelude}
        $armed = false
        Notcurses::FFI.singleton_class.prepend(Module.new do
          def ncplane_dim_yx(n, *rest)
            Process.kill('USR1', Process.pid) if $armed
            $armed = false
            use!($nc_ptr, :ncplane_dim_yx)
            super
          end
        end)
        nc = Notcurses::Context.new(**CTX_OPTS)
        $nc_ptr = nc.to_ptr
        plane = nc.stdplane.create_child(rows: 2, cols: 3)
        trap('USR1') { nc.close }
        $armed = true
        begin
          dims = plane.dims
          plane.dims
          exit 3
        rescue Notcurses::ClosedError
          exit(dims == [2, 3] && plane.closed? && Notcurses.active_context.nil? && $stops == 1 ? 0 : 4)
        end
      RUBY
    end

    it "Visual#dims: un Visual#close fra to_ptr e la chiamata C rinvia ncvisual_destroy" do
      expect_exit(<<~RUBY)
        #{prelude}
        $armed = false
        Notcurses::FFI.singleton_class.prepend(Module.new do
          def ncvisual_geom(nc, v, *rest)
            Process.kill('USR1', Process.pid) if $armed
            $armed = false
            use!(v, :ncvisual_geom)
            super
          end
        end)
        nc = Notcurses::Context.new(**CTX_OPTS)
        v = Notcurses::Visual.from_file(MKV)
        addr = v.to_ptr.address
        trap('USR1') { v.close }
        $armed = true
        begin
          dims = v.dims
          v.dims
          exit 3
        rescue Notcurses::ClosedError
          exit(dims.all?(&:positive?) && v.closed? && $freed.key?(addr) ? 0 : 4)
        ensure
          nc.close
        end
      RUBY
    end

    %w[get getvec direct_get].each do |mode|
      it "#{mode}: un close durante l'attesa di un tasto dà ClosedError" do
        expect_exit(<<~RUBY)
          #{prelude}
          keep_open, _w = IO.pipe # stdin aperto e vuoto: nessun evento, nessun EOF
          STDIN.reopen(keep_open)
          root = #{(mode == "direct_get") ? "Notcurses::Direct.new(**OPTS)" : "Notcurses::Context.new(**OPTS, suppress_banners: true)"}
          trap('USR1') { root.close }
          Thread.new { sleep 0.3; Process.kill('USR1', Process.pid) }
          begin
            r = #{(mode == "getvec") ? "root.getvec(4, timeout: 5)" : "root.get(timeout: 5)"}
            warn "ritorno: \#{r.inspect}"
            exit 3
          rescue Notcurses::ClosedError
            exit(root.closed? && Notcurses.active_context.nil? ? 0 : 4)
          end
        RUBY
      end
    end

    it "un close dentro il blocco di Visual#stream rinvia lo stop alla fine dello stream" do
      expect_exit(<<~RUBY)
        #{prelude}
        nc = Notcurses::Context.new(**CTX_OPTS)
        trap('USR1') { nc.close }
        v = Notcurses::Visual.from_file(MKV)
        calls = 0
        begin
          v.stream(blitter: :ascii) do |_plane, _at|
            calls += 1
            Process.kill('USR1', Process.pid) if calls == 2 # il gestore gira qui, dentro il callback
            nil
          end
          exit 3
        rescue Notcurses::ClosedError
          warn "calls=\#{calls} stops=\#{$stops}"
          exit(calls == 2 && nc.closed? && Notcurses.active_context.nil? && $stops == 1 ? 0 : 4)
        end
      RUBY
    end

    it "un close dentro un callback di resize rinvia lo stop alla fine dell'operazione" do
      expect_exit(<<~RUBY)
        #{prelude}
        nc = Notcurses::Context.new(**CTX_OPTS)
        trap('USR1') { nc.close }
        parent = nc.stdplane.create_child(rows: 4, cols: 4)
        parent.create_child(rows: 1, cols: 1, resize: ->(_p) { Process.kill('USR1', Process.pid) })
        begin
          parent.resize(5, 5)
          nc.render
          exit 3
        rescue Notcurses::ClosedError
          exit(nc.closed? && Notcurses.active_context.nil? && $stops == 1 ? 0 : 4)
        end
      RUBY
    end

    it "trap { close; exit } durante un'operazione esce con il proprio stato e ferma notcurses una volta" do
      output = expect_exit(<<~RUBY, status: 7)
        #{prelude}
        at_exit { puts "stops=\#{$stops}" } # gira prima dell'at_exit del wrapper
        Notcurses::FFI.singleton_class.prepend(Module.new do
          def ncpile_render(n) = super.tap { Process.kill('USR1', Process.pid) if $armed; $armed = false }
          def ncpile_rasterize(n) = (use!($nc_ptr, :ncpile_rasterize); super)
          def ncpile_rasterize_nogvl(n) = (use!($nc_ptr, :ncpile_rasterize_nogvl); super) # ICH-609
        end)
        nc = Notcurses::Context.new(**CTX_OPTS)
        $nc_ptr = nc.to_ptr
        trap('USR1') { nc.close; exit 7 }
        $armed = true
        nc.render
        exit 3
      RUBY
      expect(output).to include("stops=1")
    end

    # Un'eccezione asincrona (un secondo Ctrl+C) può arrivare a ogni riga e al
    # ritorno di ogni metodo C. interrupt_points la solleva una volta in ognuno
    # di questi punti di close, di Guard e di release_native! fino alla
    # chiamata dello stop esclusa: dopo, un close ripetuto ferma notcurses una
    # sola volta e libera il registro.
    {
      "Context" => ["Notcurses::Context.new(**CTX_OPTS)", "stop_notcurses(@ptr)"],
      "Direct" => ["Notcurses::Direct.new(**OPTS)", "FFI.ncdirect_stop(@ptr)"]
    }.each do |name, (create, stop_call)|
      it "#{name}#close: un Interrupt in ogni punto prima dello stop non fa perdere lo stop" do
        expect_exit(<<~RUBY, timeout: 120)
          #{prelude}
          #{interrupt_points}
          KLASS = Notcurses::#{name}
          STOP_LINE = line_of(KLASS, :release_native!, #{stop_call.inspect})
          TARGET = lambda do |t|
            if t.path.end_with?('/notcurses/guard.rb')
              %i[defer settle_if_idle settle].include?(t.method_id)
            elsif t.defined_class == KLASS
              # mute_stdout! (Direct, ICH-222): il fd 1 su /dev/null durante lo stop
              %i[close mute_stdout!].include?(t.method_id) ||
                (t.method_id == :release_native! && t.lineno < STOP_LINE)
            end
          end
          fd1 = -> { IO.for_fd(1, autoclose: false).stat.then { |s| [s.dev, s.ino] } }
          OUT = fd1.call
          root = #{create}
          points = record_points(TARGET) { root.close }
          bad = []
          points.each do |point|
            root = #{create}
            stops = $stops
            fired = interrupt_at(point) { root.close }
            root.close
            bad << point_name(point) unless fired && $stops == stops + 1 && Notcurses.active_context.nil? &&
                                            fd1.call == OUT
          rescue Exception => e # rubocop:disable Lint/RescueException
            bad << "\#{point_name(point)} (\#{e.class})"
            break
          end
          warn "punti: \#{points.size}; senza stop: \#{bad.join(', ')}"
          exit(points.size > 20 && bad.empty? ? 0 : 4)
        RUBY
      end
    end

    it "Visual#close: un Interrupt in ogni punto prima di ncvisual_destroy non fa perdere il destroy" do
      expect_exit(<<~RUBY, timeout: 120)
        #{prelude}
        #{interrupt_points}
        $destroys = Hash.new(0)
        Notcurses::FFI.singleton_class.prepend(Module.new do
          def ncvisual_destroy(v) = ($destroys[v.address] += 1; super)
          def ncvisual_decode(v) = ($close_inside&.call; $close_inside = nil; super)
          def ncvisual_geom(*args) = ($close_inside_geom&.call; $close_inside_geom = nil; super)
        end)
        DESTROY_LINE = line_of(Notcurses::Visual, :release_native!, 'FFI.ncvisual_destroy(@ptr)')
        TARGET = lambda do |t|
          if t.path.end_with?('/notcurses/guard.rb')
            %i[defer settle_if_idle settle running_here?].include?(t.method_id)
          elsif t.defined_class == Notcurses::Visual
            # di visual_guard solo i ritorni dei metodi C: Ruby consegna un'interruzione all'uscita del blocco,
            # prima dell'ensure, non all'inizio della sua prima riga
            next :c_return if t.method_id == :visual_guard

            t.method_id == :close || (t.method_id == :release_native! && t.lineno < DESTROY_LINE)
          end
        end
        nc = Notcurses::Context.new(**CTX_OPTS)
        actions = {
          'close' => ->(v) { v.close },
          'close dentro decode' => ->(v) { $close_inside = -> { v.close }; v.decode },
          # ICH-682: la distruzione rinviata dall'uscita del pin di un metodo che non è decode
          'close dentro dims' => ->(v) { $close_inside_geom = -> { v.close }; v.dims }
        }
        bad = []
        total = 0
        actions.each do |label, action|
          points = record_points(TARGET) { action.call(Notcurses::Visual.from_file(MKV)) }
          total += points.size
          points.each do |point|
            v = Notcurses::Visual.from_file(MKV)
            addr = v.to_ptr.address
            before = $destroys[addr]
            fired = interrupt_at(point) { action.call(v) }
            $close_inside = $close_inside_geom = nil
            v.close
            bad << "\#{label}: \#{point_name(point)}" unless fired && $destroys[addr] == before + 1
          end
        end
        nc.close
        warn "punti: \#{total}; senza destroy: \#{bad.join(', ')}"
        exit(total > 20 && bad.empty? ? 0 : 4)
      RUBY
    end
  end

  describe "chiusura da un altro thread durante una chiamata C senza GVL (ICH-475)" do
    # Il thread entra nell'operazione e resta nella "chiamata C" (uno sleep con
    # le interruzioni rinviate, come una chiamata FFI blocking) mentre il thread
    # principale chiude; poi l'operazione chiama il C vero.
    # $in_window contiene i puntatori che il thread sta usando nella finestra.
    def thread_prelude = <<~RUBY
      $inside = Queue.new
      def window(*ptrs, what)
        $in_window = ptrs
        $inside << true
        Thread.handle_interrupt(Object => :never) { sleep 0.3 }
        use!(*ptrs, what)
      ensure
        $in_window = nil
      end
    RUBY

    # All'uscita Ruby termina il thread anche dentro la finestra, mentre una
    # chiamata C vera continua: questo at_exit, registrato prima di quello del
    # wrapper, gira subito dopo e controlla che non abbia liberato i puntatori
    # in uso.
    def exit_check = <<~RUBY
      at_exit do
        if $in_window&.any? { |p| $freed[p.address] }
          warn 'at_exit ha liberato un puntatore in uso'
          exit!(6)
        end
      end
    RUBY

    it "Context#close durante Visual#decode_loop ferma subito notcurses e distrugge il visual al ritorno" do
      expect_exit(<<~RUBY)
        #{prelude}
        #{thread_prelude}
        Notcurses::FFI.singleton_class.prepend(Module.new do
          def ncvisual_decode_loop(v) = (window(v, :ncvisual_decode_loop) if $arm; super)
        end)
        nc = Notcurses::Context.new(**CTX_OPTS)
        v = Notcurses::Visual.from_file(MKV)
        $arm = true
        t = Thread.new do
          loop { v.decode_loop }
        rescue Notcurses::ClosedError
          :closed
        end
        $inside.pop
        nc.close
        stopped_now = $stops == 1 && Notcurses.active_context.nil? && v.closed?
        r = t.value
        warn "stopped_now=\#{stopped_now} r=\#{r.inspect} freed=\#{$freed.size}"
        exit(stopped_now && r == :closed && $freed.size == 2 ? 0 : 4)
      RUBY
    end

    it "Visual#close durante Visual#decode rinvia ncvisual_destroy al ritorno della chiamata" do
      expect_exit(<<~RUBY)
        #{prelude}
        #{thread_prelude}
        Notcurses::FFI.singleton_class.prepend(Module.new do
          def ncvisual_decode(v) = (window(v, :ncvisual_decode) if $arm; super)
        end)
        nc = Notcurses::Context.new(**CTX_OPTS)
        v = Notcurses::Visual.from_file(MKV)
        $arm = true
        t = Thread.new do
          loop { v.decode }
        rescue Notcurses::ClosedError
          :closed
        end
        $inside.pop
        v.close
        closed_now = v.closed?
        r = t.value
        exit(closed_now && r == :closed && $freed.size == 1 && !nc.closed? ? 0 : 4)
      RUBY
    end

    it "Context#close durante Visual.from_file distrugge il visual creato e solleva ClosedError" do
      expect_exit(<<~RUBY)
        #{prelude}
        #{thread_prelude}
        $created = []
        Notcurses::FFI.singleton_class.prepend(Module.new do
          def ncvisual_from_file(f) = (window(:ncvisual_from_file) if $arm; super.tap { |p| $created << p.address })
        end)
        nc = Notcurses::Context.new(**CTX_OPTS)
        $arm = true
        t = Thread.new do
          Notcurses::Visual.from_file(MKV)
          :returned
        rescue Notcurses::ClosedError
          :closed
        end
        $inside.pop
        nc.close
        r = t.value
        warn "r=\#{r.inspect} created=\#{$created.size} freed=\#{$freed.keys.size}"
        exit(r == :closed && $created.size == 1 && $freed.key?($created.first) ? 0 : 4)
      RUBY
    end

    it "Context#close durante Visual#stream rinvia lo stop alla fine dello stream" do
      expect_exit(<<~RUBY)
        #{prelude}
        #{thread_prelude}
        Notcurses::FFI.singleton_class.prepend(Module.new do
          def ncvisual_stream(nc, v, *rest) = (window(nc, v, :ncvisual_stream) if $arm; super)
        end)
        nc = Notcurses::Context.new(**CTX_OPTS)
        v = Notcurses::Visual.from_file(MKV)
        $arm = true
        t = Thread.new do
          v.stream(blitter: :ascii, timescale: 0.01)
          :returned
        rescue Notcurses::ClosedError
          :closed
        end
        $inside.pop
        nc.close
        closed_now = nc.closed?
        r = t.value
        warn "closed_now=\#{closed_now} r=\#{r.inspect} stops=\#{$stops}"
        exit(closed_now && r == :closed && $stops == 1 && Notcurses.active_context.nil? ? 0 : 4)
      RUBY
    end

    it "Direct#close durante Direct#render_frame rinvia lo stop al ritorno della chiamata" do
      expect_exit(<<~RUBY)
        #{prelude}
        #{thread_prelude}
        Notcurses::FFI.singleton_class.prepend(Module.new do
          def ncdirect_render_frame(n, *rest) = (window(n, :ncdirect_render_frame) if $arm; super)
        end)
        d = Notcurses::Direct.new(**OPTS)
        $arm = true
        t = Thread.new do
          loop { d.render_frame(MKV).close }
        rescue Notcurses::ClosedError
          :closed
        end
        $inside.pop
        d.close
        closed_now = d.closed?
        r = t.value
        exit(closed_now && r == :closed && $stops == 1 && Notcurses.active_context.nil? ? 0 : 4)
      RUBY
    end

    it "Direct#close durante Direct#stream ferma lo stream al frame successivo" do
      expect_exit(<<~RUBY)
        #{prelude}
        #{thread_prelude}
        Notcurses::FFI.singleton_class.prepend(Module.new do
          def ncdirect_cursor_up(n, *rest) = (window(n, :ncdirect_cursor_up) if $arm; super)
          def ncdirect_raster_frame(n, *rest) = (use!(n, :ncdirect_raster_frame); super)
        end)
        d = Notcurses::Direct.new(**OPTS)
        $arm = true
        t = Thread.new do
          loop { d.stream(MKV) }
        rescue Notcurses::ClosedError
          :closed
        end
        $inside.pop
        d.close
        closed_now = d.closed?
        r = t.value
        exit(closed_now && r == :closed && $stops == 1 && Notcurses.active_context.nil? ? 0 : 4)
      RUBY
    end

    {
      "Visual#decode_loop" => ["ncvisual_decode_loop(v)", "window(v, :ncvisual_decode_loop)",
        "v = Notcurses::Visual.from_file(MKV)", "v.decode_loop"],
      "Visual#stream" => ["ncvisual_stream(nc, v, *rest)", "window(nc, v, :ncvisual_stream)",
        "v = Notcurses::Visual.from_file(MKV)", "v.stream(blitter: :ascii, timescale: 0.01)"],
      "Direct#render_frame" => ["ncdirect_render_frame(n, *rest)", "window(n, :ncdirect_render_frame)",
        nil, "root.render_frame(MKV).close"],
      "Direct#stream" => ["ncdirect_cursor_up(n, *rest)", "window(n, :ncdirect_cursor_up)", nil, "root.stream(MKV)"]
    }.each do |op, (signature, hook, setup, call)|
      it "exit con un thread dentro #{op}: l'hook at_exit non libera la memoria in uso" do
        direct = op.start_with?("Direct")
        expect_exit(<<~RUBY)
          #{exit_check}
          #{prelude}
          #{thread_prelude}
          Notcurses::FFI.singleton_class.prepend(Module.new do
            def #{signature} = (#{hook} if $arm; super)
          end)
          root = #{direct ? "Notcurses::Direct.new(**OPTS)" : "Notcurses::Context.new(**CTX_OPTS)"}
          #{setup}
          $arm = true
          Thread.new do
            loop { #{call} }
          rescue Notcurses::ClosedError
            nil
          end
          $inside.pop
          exit 0
        RUBY
      end
    end

    it "Visual#close durante un'operazione di un altro thread su un altro visual distrugge subito il visual" do
      expect_exit(<<~RUBY)
        #{prelude}
        nc = Notcurses::Context.new(**CTX_OPTS)
        streaming = Notcurses::Visual.from_file(MKV)
        t = Thread.new do
          streaming.stream(blitter: :ascii) { sleep 0.05; nil }
        rescue Notcurses::ClosedError
          :closed
        end
        sleep 0.01 until Notcurses::Guard.busy.positive?
        v = Notcurses::Visual.from_file(MKV)
        addr = v.to_ptr.address
        v.close
        destroyed_now = $freed.key?(addr)
        streaming.close
        r = t.value
        nc.close
        warn "destroyed_now=\#{destroyed_now} r=\#{r.inspect}"
        exit(destroyed_now && r == :closed ? 0 : 4)
      RUBY
    end

    # Il repro della issue, con i tempi veri della chiamata C senza GVL: prima
    # del fix 1 uscita su 60 era un SIGSEGV, quindi è una spec di regressione;
    # le spec qui sopra aprono la finestra in modo deterministico.
    it "il repro della issue (exit con un thread dentro decode_loop) esce con 0 in 20 corse su 20" do
      script = <<~RUBY
        require 'notcurses'
        nc = Notcurses::Context.new(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true, drain_input: true)
        v = Notcurses::Visual.from_file(#{mkv_path.inspect})
        Thread.new { loop { v.decode_loop } rescue nil }
        sleep 0.15
        exit 0
      RUBY
      20.times { expect_exit(script) }
    end
  end

  # Per ICH-540, dopo il prelude: $log registra l'ordine delle chiamate C, fire
  # manda USR1 al proprio pid dal punto armato in $armed (il gestore gira prima
  # del ritorno di kill), e un piano o un widget passato al suo distruttore che
  # torna al C fa uscire il figlio con 6 (use! del prelude).
  def plane_hooks = <<~RUBY
    $log = []
    $armed = nil
    def fire(where)
      return unless $armed == where

      $armed = nil
      Process.kill('USR1', Process.pid)
    end
    def destroyed!(p, what) = (use!(p, what); $log << what; $freed[p.address] = true)
    Notcurses::FFI.singleton_class.prepend(Module.new do
      def ncplane_destroy(p) = (fire(:destroy); destroyed!(p, :ncplane_destroy); super)
      def ncplane_family_destroy(p) = (fire(:family); destroyed!(p, :ncplane_family_destroy); super)
      def ncprogbar_destroy(p) = (fire(:progbar); destroyed!(p, :ncprogbar_destroy); super)
      def ncplane_create(*) = super.tap { |p| $freed.delete(p.address) }
      def ncplane_dim_yx(p, *rest) = (fire(:dim); use!(p, :ncplane_dim_yx); $log << :dim; super)
      def ncplane_putegc_yx(p, *rest) = (use!(p, :ncplane_putegc_yx); super)
      def notcurses_stop(nc) = ($log << :notcurses_stop; super)
    end)
    nc = Notcurses::Context.new(**CTX_OPTS)
  RUBY

  describe "gestore trap che chiude un piano o un widget durante un'operazione (ICH-540)" do
    # dims interrotta prima della chiamata C da un gestore che chiude l'oggetto:
    # dims restituisce il suo valore, la chiamata dopo solleva ClosedError, e
    # il distruttore arriva dopo la chiamata C
    {
      "Plane#close" => ["target = nc.stdplane.create_child(rows: 2, cols: 3)", "target.close", "[2, 3]",
        :ncplane_destroy],
      "Plane#family_destroy" => ["parent = nc.stdplane.create_child(rows: 3, cols: 3)\n" \
                                 "target = parent.create_child(rows: 1, cols: 2)", "parent.family_destroy", "[1, 2]",
        :ncplane_family_destroy],
      "Widget#close" => ["bar = Notcurses::ProgBar.new(nc.stdplane.create_child(rows: 1, cols: 10))\n" \
                         "target = bar.plane", "bar.close", "[1, 10]", :ncprogbar_destroy]
    }.each do |name, (setup, close, dims, destroy)|
      it "#{name}: l'oggetto si distrugge alla fine dell'operazione interrotta" do
        expect_exit(<<~RUBY)
          #{prelude}
          #{plane_hooks}
          #{setup}
          trap('USR1') { #{close} }
          $log.clear # la creazione dei piani chiama già ncplane_dim_yx
          $armed = :dim
          dims = target.dims
          begin
            target.dims
            warn "nessun ClosedError: log=\#{$log.inspect}"
            exit 3
          rescue Notcurses::ClosedError
            at = $log.index(#{destroy.inspect})
            warn "dims=\#{dims.inspect} log=\#{$log.inspect}"
            exit(dims == #{dims} && at && $log.index(:dim) < at ? 0 : 4)
          ensure
            nc.close
          end
        RUBY
      end
    end

    it "Plane#close durante putstr: la scrittura finisce sul piano ancora vivo" do
      expect_exit(<<~RUBY)
        #{prelude}
        #{plane_hooks}
        target = nc.stdplane.create_child(rows: 2, cols: 20)
        trap('USR1') { target.close }
        $armed = :dim
        target.putstr('hello world')
        ok = target.closed? && $log.count(:ncplane_destroy) == 1
        nc.close
        exit(ok ? 0 : 4)
      RUBY
    end

    it "nel gestore l'oggetto chiuso resta aperto fino alla fine dell'operazione" do
      expect_exit(<<~RUBY)
        #{prelude}
        #{plane_hooks}
        target = nc.stdplane.create_child(rows: 1, cols: 5)
        seen = nil
        trap('USR1') { target.close; seen = target.closed? }
        $armed = :dim
        nc.stdplane.dims
        ok = seen == false && target.closed?
        nc.close
        exit(ok ? 0 : 4)
      RUBY
    end

    it "Context#drop_planes solleva ContextError e non distrugge niente; fuori dal gestore funziona" do
      expect_exit(<<~RUBY)
        #{prelude}
        #{plane_hooks}
        target = nc.stdplane.create_child(rows: 2, cols: 3)
        err = nil
        trap('USR1') do
          nc.drop_planes
        rescue Notcurses::ContextError => e
          err = e
        end
        $armed = :dim
        dims = target.dims
        warn "errore: \#{err&.message} log=\#{$log.inspect}"
        ok = err && dims == [2, 3] && target.dims == [2, 3] && !$log.include?(:ncplane_destroy)
        # il consiglio del messaggio: il gestore segna la richiesta, drop_planes gira dopo l'operazione
        want = false
        trap('USR1') { want = true }
        $armed = :dim
        target.dims
        nc.drop_planes if want
        exit(ok && want && target.closed? ? 0 : 4)
      RUBY
    end

    it "un gestore a riposo che chiama drop_planes con un widget aperto lo distrugge subito, una volta" do
      expect_exit(<<~RUBY)
        #{prelude}
        #{plane_hooks}
        bar = Notcurses::ProgBar.new(nc.stdplane.create_child(rows: 1, cols: 10))
        seen = nil
        trap('USR1') do
          nc.drop_planes
          seen = [bar.closed?, $log.count(:ncprogbar_destroy)]
        end
        Process.kill('USR1', Process.pid) # nessuna operazione in corso
        nc.stdplane.dims
        nc.close
        exit(seen == [true, 1] && $log.count(:ncprogbar_destroy) == 1 ? 0 : 4)
      RUBY
    end

    # Il gestore arriva dentro il distruttore e chiude lo stesso oggetto: una
    # sola distruzione
    {
      "Plane#close" => ["target = nc.stdplane.create_child(rows: 2, cols: 2)", "target.close", :destroy,
        "target.close", "$log.count(:ncplane_destroy) == 1 && target.closed?"],
      "Widget#close" => ["target = Notcurses::ProgBar.new(nc.stdplane.create_child(rows: 1, cols: 10))",
        "target.close", :progbar, "target.close", "$log.count(:ncprogbar_destroy) == 1 && target.closed?"],
      "Plane#family_destroy di un antenato" => ["parent = nc.stdplane.create_child(rows: 3, cols: 3)\n" \
                                                "target = parent.create_child(rows: 1, cols: 1)", "target.close",
        :family, "parent.family_destroy", "!$log.include?(:ncplane_destroy) && target.closed? && parent.closed?"]
    }.each do |name, (setup, close, point, call, ok)|
      it "#{name} interrotto nel distruttore da un gestore che chiude lo stesso oggetto: una distruzione" do
        expect_exit(<<~RUBY)
          #{prelude}
          #{plane_hooks}
          #{setup}
          trap('USR1') { #{close} }
          $armed = #{point.inspect}
          #{call}
          nc.stdplane.dims
          warn "log=\#{$log.inspect}"
          ok = #{ok}
          nc.close
          exit(ok ? 0 : 4)
        RUBY
      end
    end

    ["target.close; nc.close", "nc.close; target.close"].each do |handler|
      it "gestore { #{handler} }: nessuna ncplane_destroy dopo lo stop, uno stop" do
        expect_exit(<<~RUBY)
          #{prelude}
          #{plane_hooks}
          target = nc.stdplane.create_child(rows: 2, cols: 2)
          trap('USR1') { #{handler} }
          $armed = :dim
          dims = target.dims
          stop = $log.index(:notcurses_stop)
          warn "log=\#{$log.inspect}"
          exit(dims == [2, 2] && stop && !$log[stop..].include?(:ncplane_destroy) && $stops == 1 ? 0 : 4)
        RUBY
      end
    end

    it "dentro un callback di resize il close dal gestore solleva PlaneError, come prima" do
      expect_exit(<<~RUBY)
        #{prelude}
        #{plane_hooks}
        parent = nc.stdplane.create_child(rows: 4, cols: 4)
        target = nc.stdplane.create_child(rows: 2, cols: 2)
        err = nil
        trap('USR1') do
          target.close
        rescue Notcurses::PlaneError => e
          err = e
        end
        parent.create_child(rows: 1, cols: 1, resize: ->(_p) { Process.kill('USR1', Process.pid) })
        parent.resize(5, 5)
        ok = err && !target.closed? && !$log.include?(:ncplane_destroy)
        nc.close
        exit(ok ? 0 : 4)
      RUBY
    end

    it "gestore { close; exit 7 }: il piano si distrugge mentre l'eccezione esce, prima dello stop" do
      output = expect_exit(<<~RUBY, status: 7)
        #{prelude}
        #{plane_hooks}
        at_exit { puts "log=\#{$log.inspect}" } # gira prima dell'at_exit del wrapper
        target = nc.stdplane.create_child(rows: 2, cols: 2)
        trap('USR1') { target.close; exit 7 }
        $log.clear # la creazione del piano chiama già ncplane_dim_yx
        $armed = :dim
        target.dims
        exit 3
      RUBY
      expect(output).to include("log=[:ncplane_destroy]")
    end

    it "con un altro thread dentro un'operazione la distruzione avviene alla fine dell'operazione interrotta" do
      expect_exit(<<~RUBY)
        #{prelude}
        #{plane_hooks}
        target = nc.stdplane.create_child(rows: 2, cols: 2)
        release = Queue.new
        entered = Queue.new
        t = Thread.new { Notcurses::Guard.run { entered << 1; release.pop } }
        entered.pop
        trap('USR1') { target.close }
        $armed = :dim
        target.dims
        now = [$log.include?(:ncplane_destroy), target.closed?]
        release << 1
        t.join
        nc.close
        exit(now == [true, true] ? 0 : 4)
      RUBY
    end

    # Una chiamata rimasta in coda (simulata: per esempio dopo un'eccezione
    # asincrona fra l'esecuzione e l'uscita dalla coda), rieseguita da un
    # gestore a riposo con un altro thread in un'operazione: la riesecuzione
    # usa la chiusura immediata e non si rimette in coda all'infinito (review
    # della PR #66, finding 6)
    it "una chiamata rimasta, rieseguita in un gestore a riposo con un altro thread in un'operazione, distrugge subito" do
      expect_exit(<<~RUBY, timeout: 10)
        #{prelude}
        #{plane_hooks}
        later = Notcurses::Guard.instance_variable_get(:@later)
        target = nc.stdplane.create_child(rows: 2, cols: 2)
        kept = nil
        trap('USR1') { target.close; kept = later.pop }
        $armed = :dim
        nc.stdplane.dims
        release = Queue.new
        entered = Queue.new
        t = Thread.new { Notcurses::Guard.run { entered << 1; release.pop } }
        entered.pop
        seen = nil
        trap('USR1') do
          later << kept
          nc.stdplane.dims # l'uscita di questa operazione riesegue la chiamata
          seen = [target.closed?, later.size]
        end
        Process.kill('USR1', Process.pid)
        release << 1
        t.join
        warn "seen=\#{seen.inspect} log=\#{$log.inspect}"
        nc.close
        exit(kept && seen == [true, 0] && $log.count(:ncplane_destroy) == 1 ? 0 : 4)
      RUBY
    end

    # La chiamata rinviata appartiene al Fiber dell'operazione interrotta: le
    # operazioni degli altri Fiber non la eseguono (review della PR #66,
    # finding 4)
    it "Enumerator su Visual#stream interrotto prima del callback: il close aspetta la fine dello stream" do
      expect_exit(<<~RUBY)
        #{prelude}
        #{plane_hooks}
        Notcurses::FFI.singleton_class.prepend(Module.new do
          def ncvisual_stream(nc, v, *rest) = (fire(:stream); super)
        end)
        v = Notcurses::Visual.from_file(MKV)
        target = nc.stdplane.create_child(rows: 1, cols: 1)
        trap('USR1') { target.close }
        e = Enumerator.new { |y| v.stream(blitter: :ascii) { |_p, at| y << at; nil } }
        $armed = :stream
        e.next
        err = begin
          nc.stdplane.dims
          nil
        rescue Notcurses::Error => x
          x
        end
        open_mid = !target.closed?
        loop { e.next }
        warn "err=\#{err&.message} open_mid=\#{open_mid} log=\#{$log.inspect}"
        ok = $armed.nil? && err.nil? && open_mid && target.closed? && $log.count(:ncplane_destroy) == 1
        v.close
        nc.close
        exit(ok ? 0 : 4)
      RUBY
    end

    # Ruby 3.1 con un Fiber scheduler: Guard.exclusive esegue la chiamata C in
    # un Fiber bloccante nuovo, sulla cui pila non c'è la run dell'operazione
    # (review della PR #66, finding 5). Dalla 3.2 il Fiber è lo stesso, e la
    # spec passa anche senza il fix.
    it "un close dal gestore durante render_pile sotto un Fiber scheduler si rinvia alla fine del render" do
      expect_exit(<<~RUBY)
        #{prelude}
        #{plane_hooks}
        Notcurses::FFI.singleton_class.prepend(Module.new do
          def ncpile_rasterize_nogvl(p) = (fire(:raster); use!(p, :ncpile_rasterize_nogvl); $log << :raster; super)
          def ncpile_rasterize(p) = (fire(:raster); use!(p, :ncpile_rasterize); $log << :raster; super)
        end)
        scheduler = Class.new do
          def kernel_sleep(*) = true
          def io_wait(_io, events, _timeout) = events
          def block(*) = true
          def unblock(*) = nil
          def fiber_interrupt(*) = nil
          def close = nil
          def fiber(&block) = Fiber.new(blocking: false, &block).tap(&:resume)
        end.new
        pile = nc.create_pile(rows: 2, cols: 4)
        trap('USR1') { pile.close }
        $log.clear
        $armed = :raster
        Fiber.set_scheduler(scheduler)
        Fiber.schedule { pile.render_pile }
        Fiber.set_scheduler(nil)
        warn "log=\#{$log.inspect}"
        at = $log.index(:ncplane_destroy)
        ok = $armed.nil? && pile.closed? && at && $log.index(:raster) < at
        nc.close
        exit(ok ? 0 : 4)
      RUBY
    end

    # Ruby 3.1 con un Fiber scheduler: anche il callback chiamato dal C gira in
    # un Fiber bloccante nuovo (Util.guard), e la parte del callback di Tree
    # fuori da callback_scope (prepare_item) non vedeva la run di
    # Tree#redraw (review della PR #66, round 2, finding 1). Dalla 3.2 la spec
    # passa anche senza il fix.
    it "un close dal gestore nel callback di Tree#redraw sotto un Fiber scheduler si rinvia alla fine del redraw" do
      expect_exit(<<~RUBY)
        #{prelude}
        #{plane_hooks}
        Notcurses::FFI.singleton_class.prepend(Module.new do
          def nctree_redraw(p) = (use!(p, :nctree_redraw); super.tap { $log << :redraw })
          def ncplane_erase(p) = (fire(:erase); use!(p, :ncplane_erase); super)
          def nctree_destroy(p) = (destroyed!(p, :nctree_destroy); super)
        end)
        scheduler = Class.new do
          def kernel_sleep(*) = true
          def io_wait(_io, events, _timeout) = events
          def block(*) = true
          def unblock(*) = nil
          def fiber_interrupt(*) = nil
          def close = nil
          def fiber(&block) = Fiber.new(blocking: false, &block).tap(&:resume)
        end.new
        tree = Notcurses::Tree.new(nc.stdplane.create_child(rows: 4, cols: 20), items: %w[a b]) do |p, v, _d|
          p&.putstr(v, y: 0, x: 0)
          1
        end
        trap('USR1') { tree.close }
        $log.clear
        $armed = :erase
        Fiber.set_scheduler(scheduler)
        Fiber.schedule { tree.redraw }
        Fiber.set_scheduler(nil)
        warn "log=\#{$log.inspect}"
        at = $log.index(:nctree_destroy)
        ok = $armed.nil? && tree.closed? && at && $log.index(:redraw) && $log.index(:redraw) < at
        nc.close
        exit(ok ? 0 : 4)
      RUBY
    end

    # Il controllo dei widget aperti di family_destroy avviene alla
    # riesecuzione: un close del widget nello stesso gestore, anche lui
    # rinviato, conta (il consiglio «chiudi prima il widget»; review della PR
    # #66, finding 3)
    it "gestore { bar.close; parent.family_destroy }: nessun errore, il widget e poi la famiglia" do
      expect_exit(<<~RUBY)
        #{prelude}
        #{plane_hooks}
        parent = nc.stdplane.create_child(rows: 3, cols: 10)
        bar = Notcurses::ProgBar.new(parent.create_child(rows: 1, cols: 10))
        other = nc.stdplane.create_child(rows: 1, cols: 1)
        err = nil
        trap('USR1') do
          bar.close
          parent.family_destroy
        rescue Notcurses::Error => e
          err = e
        end
        $log.clear
        $armed = :dim
        other.dims
        warn "err=\#{err&.message} log=\#{$log.inspect}"
        order = [$log.index(:ncprogbar_destroy), $log.index(:ncplane_family_destroy)]
        ok = err.nil? && bar.closed? && parent.closed? && order.all? && order[0] < order[1]
        nc.close
        exit(ok ? 0 : 4)
      RUBY
    end

    # Con il contesto in chiusura il close rieseguito non fa niente: il widget
    # resta fra i figli, e lo stop lo distrugge prima di notcurses_stop
    # (review della PR #66, finding 2)
    it "gestore { bar.close; nc.close } con un altro thread in un'operazione: un ncprogbar_destroy, prima dello stop" do
      expect_exit(<<~RUBY)
        #{prelude}
        #{plane_hooks}
        bar = Notcurses::ProgBar.new(nc.stdplane.create_child(rows: 1, cols: 10))
        target = nc.stdplane.create_child(rows: 2, cols: 2)
        release = Queue.new
        entered = Queue.new
        t = Thread.new { Notcurses::Guard.run { entered << 1; release.pop } }
        entered.pop
        trap('USR1') { bar.close; nc.close }
        $armed = :dim
        target.dims
        release << 1
        t.join
        warn "log=\#{$log.inspect} stops=\#{$stops}"
        bar_at = $log.index(:ncprogbar_destroy)
        exit($log.count(:ncprogbar_destroy) == 1 && bar_at < $log.index(:notcurses_stop) && $stops == 1 ? 0 : 4)
      RUBY
    end

    # Un metodo di Tabbed, Tree o Reel è una sola operazione: il gestore che
    # chiude il widget nella chiamata C del metodo, o in un suo passo interno
    # (Plane#dims), rinvia la distruzione alla fine del metodo (review della
    # PR #66, finding 1)
    tabbed = "w = Notcurses::Tabbed.new(nc.stdplane.create_child(rows: 4, cols: 20))\nw.add('a') { |_t, _c| }"
    tabbed_hooks = "def nctabbed_redraw(p) = (fire(:redraw); use!(p, :nctabbed_redraw); $log << :redraw; super)\n" \
                   "def nctabbed_destroy(p) = (destroyed!(p, :nctabbed_destroy); super)"
    tree = "w = Notcurses::Tree.new(nc.stdplane.create_child(rows: 4, cols: 20), items: %w[a b]) " \
           "{ |p, v, _d| p&.putstr(v, y: 0, x: 0); 1 }"
    tree_hooks = "def nctree_redraw(p) = (fire(:redraw); use!(p, :nctree_redraw); $log << :redraw; super)\n" \
                 "def nctree_next(p) = (fire(:next); use!(p, :nctree_next); $log << :next; super)\n" \
                 "def nctree_destroy(p) = (destroyed!(p, :nctree_destroy); super)"
    reel = "w = Notcurses::Reel.new(nc.stdplane.create_child(rows: 8, cols: 20))\n" \
           "w.add { |t, _top| t.plane&.putstr('x', y: 0, x: 0); 1 }"
    {
      "Tabbed#redraw, nella chiamata C" => [tabbed, tabbed_hooks, :redraw, "w.redraw", "w", :nctabbed_destroy],
      "Tabbed#redraw, in Plane#dims" => [tabbed, tabbed_hooks, :dim, "w.redraw", "w", :nctabbed_destroy],
      "Tree#next, nella chiamata C" => [tree, tree_hooks, :next, "w.next", "'b'", :nctree_destroy],
      "Tree#redraw, nella chiamata C" => [tree, tree_hooks, :redraw, "w.redraw", "w", :nctree_destroy],
      "Reel#redraw, in ncplane_family_destroy" => [reel, "", :family, "w.redraw", "w", :ncplane_destroy],
      "Reel#redraw, in Plane#dims" => [reel, "", :dim, "w.redraw", "w", :ncplane_destroy]
    }.each do |name, (setup, hooks, point, call, value, destroy)|
      it "#{name}: il widget si distrugge alla fine del metodo interrotto" do
        expect_exit(<<~RUBY)
          #{prelude}
          #{plane_hooks}
          Notcurses::FFI.singleton_class.prepend(Module.new do
            #{hooks}
          end)
          #{setup}
          trap('USR1') { w.close }
          $log.clear
          $armed = #{point.inspect}
          value = #{call}
          begin
            #{call}
            warn "nessun ClosedError: log=\#{$log.inspect}"
            exit 3
          rescue Notcurses::ClosedError
            warn "log=\#{$log.inspect}"
            exit($armed.nil? && value == #{value} && w.closed? && $log.index(#{destroy.inspect}) ? 0 : 4)
          ensure
            nc.close
          end
        RUBY
      end
    end

    # Un Fiber sospeso nel blocco di un tablet tiene in corso l'operazione di
    # Reel#redraw, come un callback C: lo stop resta rinviato, e la ripresa lo
    # completa (YARD di Context#close)
    it "Enumerator sul blocco di un tablet di Reel: lo stop resta rinviato, la ripresa lo completa" do
      expect_exit(<<~RUBY)
        #{prelude}
        nc = Notcurses::Context.new(**CTX_OPTS)
        reel = Notcurses::Reel.new(nc.stdplane.create_child(rows: 8, cols: 20))
        $y = nil
        reel.add { |_t, _top| $y ? $y << :tablet : nil; 1 }
        e = Enumerator.new { |y| $y = y; reel.redraw }
        e.next
        nc.close
        deferred = [nc.closed?, $stops]
        resumed = begin
          e.next
        rescue Notcurses::ClosedError
          :closed
        end
        warn "deferred=\#{deferred.inspect} resumed=\#{resumed} stops=\#{$stops}"
        exit(deferred == [true, 0] && resumed == :closed && $stops == 1 && Notcurses.active_context.nil? ? 0 : 4)
      RUBY
    end
  end

  # Per ICH-541, dopo il prelude: ogni funzione ncdirect* chiamata con un
  # puntatore già passato a ncdirect_stop fa uscire il figlio con 6.
  def direct_hooks = <<~RUBY
    Notcurses::FFI.singleton_class.prepend(Module.new do
      Notcurses::FFI.singleton_methods.grep(/\\Ancdirect/).each do |name|
        next if %i[ncdirect_stop ncdirect_init ncdirect_core_init].include?(name)

        define_method(name) { |*args, &blk| use!(*args, name); super(*args, &blk) }
      end
    end)
  RUBY

  describe "Fiber sospeso nel blocco di un'operazione (ICH-541)" do
    it "Enumerator su Direct#stream: close ferma subito, la ripresa dà ClosedError, un nuovo init riesce" do
      expect_exit(<<~RUBY)
        #{prelude}
        #{direct_hooks}
        d = Notcurses::Direct.new(**OPTS)
        e = d.to_enum(:stream, MKV)
        first = e.next
        busy = Notcurses::Guard.busy
        d.close
        stops = $stops
        free = Notcurses.active_context.nil?
        second = begin
          e.next
        rescue Notcurses::ClosedError
          :closed
        end
        Notcurses::Direct.new(**OPTS).close
        warn "first=\#{first} busy=\#{busy} stops=\#{stops} free=\#{free} second=\#{second} fine=\#{$stops}"
        exit([first, busy, stops, free, second, $stops] == [0, 0, 1, true, :closed, 2] ? 0 : 4)
      RUBY
    end

    it "Enumerator su Direct#stream lasciato a metà: l'hook at_exit ferma notcurses" do
      output = expect_exit(<<~RUBY)
        at_exit { puts "stops=\#{$stops}" } # registrato prima del require: gira dopo l'hook del wrapper
        #{prelude}
        #{direct_hooks}
        d = Notcurses::Direct.new(**OPTS)
        e = d.to_enum(:stream, MKV)
        e.next
        exit 0
      RUBY
      expect(output).to include("stops=1")
    end

    it "un close nel blocco di Direct#stream ferma subito; lo stream solleva ClosedError" do
      expect_exit(<<~RUBY)
        #{prelude}
        #{direct_hooks}
        d = Notcurses::Direct.new(**OPTS)
        blocks = 0
        in_block = nil
        begin
          d.stream(MKV) { blocks += 1; d.close; in_block = $stops }
          exit 3
        rescue Notcurses::ClosedError
          exit([blocks, in_block, $stops, Notcurses.active_context] == [1, 1, 1, nil] ? 0 : 4)
        end
      RUBY
    end

    it "un gestore che chiude durante il blocco ferma subito; durante un frame rinvia lo stop alla fine del frame" do
      expect_exit(<<~RUBY)
        #{prelude}
        #{direct_hooks}
        armed = false
        Notcurses::FFI.singleton_class.prepend(Module.new do
          define_method(:ncdirectf_render) do |*a|
            Process.kill('USR1', Process.pid) if armed
            armed = false
            super(*a)
          end
        end)
        log = []
        d = Notcurses::Direct.new(**OPTS)
        trap('USR1') { d.close; log << [:handler, $stops] }
        begin
          d.stream(MKV) { Process.kill('USR1', Process.pid); log << [:block, $stops] }
          exit 3
        rescue Notcurses::ClosedError
          nil
        end
        d = Notcurses::Direct.new(**OPTS)
        armed = true
        begin
          # il raster dello stesso frame solleva ClosedError: il blocco non gira, lo stop avviene all'uscita del frame
          d.stream(MKV) { log << [:block, $stops] }
          exit 3
        rescue Notcurses::ClosedError
          nil
        end
        warn "log=\#{log.inspect} stops=\#{$stops}"
        exit(log == [[:handler, 1], [:block, 1], [:handler, 1]] && $stops == 2 ? 0 : 4)
      RUBY
    end

    it "il blocco di Direct#stream riprende un Fiber che chiude: ClosedError, uno stop" do
      expect_exit(<<~RUBY)
        #{prelude}
        #{direct_hooks}
        d = Notcurses::Direct.new(**OPTS)
        closer = Enumerator.new { |y| y << :ready; d.close; y << :closed }
        closer.next
        begin
          d.stream(MKV) { closer.next }
          exit 3
        rescue Notcurses::ClosedError
          exit($stops == 1 && Notcurses.active_context.nil? ? 0 : 4)
        end
      RUBY
    end

    it "Direct#stream restituisce self, il valore di break, e lascia uscire una StopIteration del blocco" do
      expect_exit(<<~RUBY)
        #{prelude}
        #{direct_hooks}
        d = Notcurses::Direct.new(**OPTS)
        frames = []
        same = d.stream(MKV) { |i| frames << [i, Notcurses::Guard.busy] }.equal?(d)
        broke = d.stream(MKV) { |i| break :out if i == 1 }
        stop = begin
          d.stream(MKV) { raise StopIteration }
          :swallowed
        rescue StopIteration
          :raised
        end
        d.close
        warn "frames=\#{frames.inspect} broke=\#{broke.inspect} stop=\#{stop}"
        ok = same && frames.size > 1 && frames.map(&:last).uniq == [0] && broke == :out && stop == :raised
        exit(ok ? 0 : 4)
      RUBY
    end

    it "Enumerator sul blocco di Visual.from_plane: close ferma subito" do
      expect_exit(<<~RUBY)
        #{prelude}
        nc = Notcurses::Context.new(**CTX_OPTS)
        nc.stdplane.putstr(' ')
        e = Enumerator.new do |y|
          Notcurses::Visual.from_plane(nc.stdplane, blitter: :ascii, rows: 1, cols: 1) { |v| y << v }
        end
        e.next
        nc.close
        exit($stops == 1 && Notcurses.active_context.nil? ? 0 : 4)
      RUBY
    end

    # Limite residuo: il blocco di Visual#stream gira in un callback C, e dopo
    # il callback il C usa ancora il contesto (ffmpeg.c:513-548)
    it "Enumerator sul blocco di Visual#stream: lo stop resta rinviato, la ripresa lo completa" do
      expect_exit(<<~RUBY)
        #{prelude}
        nc = Notcurses::Context.new(**CTX_OPTS)
        v = Notcurses::Visual.from_file(MKV)
        e = Enumerator.new { |y| v.stream(blitter: :ascii) { |_p, at| y << at; nil } }
        e.next
        nc.close
        deferred = [nc.closed?, $stops]
        resumed = begin
          e.next
        rescue Notcurses::ClosedError
          :closed
        end
        warn "deferred=\#{deferred.inspect} resumed=\#{resumed} stops=\#{$stops}"
        exit(deferred == [true, 0] && resumed == :closed && $stops == 1 && Notcurses.active_context.nil? ? 0 : 4)
      RUBY
    end
  end

  # ICH-668: un gestore trap che chiude il visual durante un'operazione che lo
  # usa, e poi chiama decode, decode_loop o stream, non lo fa distruggere
  # dall'uscita di visual_guard: la distruzione resta all'uscita
  # dell'operazione più esterna.
  describe "gestore trap che chiude il visual e chiama decode, decode_loop o stream (ICH-668)" do
    # Il gestore gira al ritorno di ncvisual_resize_noninterpolative (a rotate
    # restano la lettura dei campi privati e put_bytes) o subito prima di
    # ncvisual_blit. ncvisual_destroy con un'operazione in corso fa uscire il
    # figlio con 6 prima di liberare il visual: anche senza il fix il puntatore
    # non viene usato dopo il rilascio.
    ops = {
      "rotate" => ["def ncvisual_resize_noninterpolative(v, *rest) = super.tap { fire }",
        "v.rotate(Math::PI / 2)", :write],
      "blit" => ["def ncvisual_blit(nc, v, *rest) = (fire; $log << :blit; super)",
        "v.blit(plane: nc.stdplane, blitter: :ascii)", :blit]
    }
    calls = {"decode" => "v.decode", "decode_loop" => "v.decode_loop", "stream" => "v.stream(plane: nc.stdplane)"}
    ops.each do |op, (hook, action, use)|
      calls.each do |name, call|
        it "Visual##{op}: il gestore che chiude il visual e chiama #{name} non anticipa ncvisual_destroy" do
          expect_exit(<<~RUBY)
            #{prelude}
            $log = []
            $armed = false
            $watch = false
            def fire
              return unless $armed

              $armed = false
              $watch = true
              Process.kill('USR1', Process.pid) # il gestore gira prima del ritorno di kill
            end
            Notcurses::FFI.singleton_class.prepend(Module.new do
              #{hook}
              def ncvisual_destroy(v)
                if Notcurses::Guard.busy.positive?
                  warn "ncvisual_destroy con un'operazione in corso: \#{$log.inspect}"
                  exit!(6)
                end
                $log << :destroy
                super
              end
            end)
            ::FFI::Pointer.prepend(Module.new { def put_bytes(*) = super.tap { $log << :write if $watch } })
            nc = Notcurses::Context.new(**CTX_OPTS)
            v = Notcurses::Visual.from_file(MKV)
            trap('USR1') do
              v.close
              begin
                #{call}
                $log << :eseguita
              rescue Notcurses::ClosedError
                $log << :closed_error
              end
            end
            $armed = true
            #{action}
            $watch = false
            warn $log.inspect
            exit($log == [:closed_error, #{use.inspect}, :destroy] && v.closed? ? 0 : 4)
          RUBY
        end
      end
    end

    # Fuori da un'operazione esterna la distruzione resta all'uscita di stream,
    # nel suo thread, anche con un'operazione in corso in un altro thread: la
    # Guard.run di stream non conta come operazione esterna.
    it "Visual#close durante Visual#stream distrugge il visual al ritorno, anche con un'operazione di un altro thread" do
      expect_exit(<<~RUBY)
        #{prelude}
        $inside = Queue.new
        $destroyed = {}
        Notcurses::FFI.singleton_class.prepend(Module.new do
          def ncvisual_stream(nc, v, *rest)
            $inside << true
            Thread.handle_interrupt(Object => :never) { sleep 0.3 } # la chiamata C senza GVL
            super
          end
          def ncvisual_destroy(v) = ($destroyed[v.address] = Thread.current; super)
        end)
        nc = Notcurses::Context.new(**CTX_OPTS)
        v = Notcurses::Visual.from_file(MKV)
        addr = v.to_ptr.address
        ready = Queue.new
        release = Queue.new
        other = Thread.new { Notcurses::Guard.run { ready << true; release.pop } }
        ready.pop
        closer = Thread.new { $inside.pop; v.close }
        begin
          v.stream(blitter: :ascii, timescale: 0.01)
          exit 3
        rescue Notcurses::ClosedError
          at_return = $destroyed[addr]
        end
        closer.join
        release << true
        other.join
        nc.close
        warn "distrutto da \#{at_return.inspect}"
        exit(at_return.equal?(Thread.main) ? 0 : 4)
      RUBY
    end

    # Review di ICH-668 (finding 2): dentro un'altra operazione del thread la
    # distruzione va in coda anche se l'operazione esterna non usa il visual
    # chiuso (decode di v2 nel blocco di v1.stream, close da un altro thread
    # durante la decodifica): avviene all'uscita di v1.stream (YARD di close).
    it "Visual#decode nel blocco di stream di un altro visual: il close da un altro thread aspetta lo stream" do
      expect_exit(<<~RUBY)
        #{prelude}
        $inside = Queue.new
        $destroyed = []
        Notcurses::FFI.singleton_class.prepend(Module.new do
          def ncvisual_decode(v)
            return super unless v.address == $v2
            $inside << true
            Thread.handle_interrupt(Object => :never) { sleep 0.3 } # la chiamata C senza GVL
            super
          end
          def ncvisual_destroy(v) = ($destroyed << v.address; super)
        end)
        nc = Notcurses::Context.new(**CTX_OPTS)
        v1 = Notcurses::Visual.from_file(MKV)
        v2 = Notcurses::Visual.from_file(MKV)
        $v2 = v2.to_ptr.address
        closer = Thread.new { $inside.pop; v2.close }
        seen = nil
        v1.stream(blitter: :ascii, timescale: 0.01) do
          v2.decode
          closer.join
          seen = [v2.closed?, $destroyed.include?($v2)]
          :stop
        end
        after = $destroyed.include?($v2)
        v1.close
        nc.close
        warn "nel blocco=\#{seen.inspect} dopo lo stream=\#{after}"
        exit(seen == [true, false] && after ? 0 : 4)
      RUBY
    end
  end

  # ICH-682: un close che arriva mentre un'operazione usa il visual, da un
  # Fiber o da un thread creato dal gestore trap (la cui pila non ha la run
  # interrotta) o dal gestore mentre un altro thread usa il visual, lascia la
  # distruzione all'uscita dell'operazione. Il gestore gira dentro la chiamata
  # C dell'operazione, prima dell'ultimo uso del puntatore; ncvisual_destroy
  # del visual bersaglio con un'operazione in corso fa uscire il figlio con 6
  # prima di liberarlo.
  describe "gestore trap che chiude il visual da un Fiber o da un thread nuovo, o mentre un altro thread lo usa (ICH-682)" do
    ops = {
      "rotate" => ["def ncvisual_resize_noninterpolative(v, *rest) = super.tap { fire }",
        "v.rotate(Math::PI / 2)", :write],
      "blit" => ["def ncvisual_blit(nc, v, *rest) = (fire; $log << :blit; super)",
        "v.blit(plane: nc.stdplane, blitter: :ascii)", :blit],
      "at" => ["def ncvisual_at_yx(v, *rest) = (fire; $log << :at; super)", "v.at(0, 0)", :at]
    }
    calls = {"decode" => "v.decode", "decode_loop" => "v.decode_loop", "stream" => "v.stream(plane: nc.stdplane)"}
    launchers = {
      "Fiber.new { }.resume" => ->(body) { "Fiber.new { #{body} }.resume" },
      "Thread.new { }.join" => ->(body) { "Thread.new { #{body} }.join" },
      "Enumerator#next" => ->(body) { "Enumerator.new { |y| #{body}; y << nil }.next" }
    }

    # hook e action: la riga di ops; handler: corpo del gestore; worker:
    # l'operazione gira in un thread non principale, che manda il segnale e
    # aspetta la fine del gestore.
    def script(hook, action, handler, worker: false)
      <<~RUBY
        #{prelude}
        $log = []
        $armed = false
        $watch = false
        $handled = Queue.new
        def fire
          return unless $armed

          $armed = false
          $watch = true
          Process.kill('USR1', Process.pid) # il gestore gira nel thread principale
          $handled.pop if #{worker} # il worker riprende dopo la fine del gestore
        end
        Notcurses::FFI.singleton_class.prepend(Module.new do
          #{hook}
          def ncvisual_destroy(v)
            if v.address == $target
              if Notcurses::Guard.busy.positive?
                warn "ncvisual_destroy con un'operazione in corso: \#{$log.inspect}"
                exit!(6)
              end
              $log << :destroy
            end
            super
          end
        end)
        ::FFI::Pointer.prepend(Module.new { def put_bytes(*) = super.tap { $log << :write if $watch } })
        nc = Notcurses::Context.new(**CTX_OPTS)
        v = Notcurses::Visual.from_file(MKV)
        $target = v.to_ptr.address
        trap('USR1') do
          #{handler}
          $handled << true
        end
        $armed = true
        #{worker ? "Thread.new { #{action} }.join" : action}
        $watch = false
        warn $log.inspect
        exit(($log == EXPECTED) && v.closed? ? 0 : 4)
      RUBY
    end

    # Chiamata nel gestore che registra se è riuscita o ha sollevato ClosedError.
    def call_body(call)
      "begin; #{call}; $log << :eseguita; rescue Notcurses::ClosedError; $log << :closed_error; end"
    end

    %w[rotate blit].each do |op|
      calls.each do |name, call|
        it "Visual##{op}: il gestore che chiude e chiama #{name} in un Fiber nuovo non anticipa ncvisual_destroy" do
          hook, action, use = ops.fetch(op)
          handler = "v.close\n#{launchers.fetch("Fiber.new { }.resume").call(call_body(call))}"
          expect_exit("EXPECTED = #{[:closed_error, use, :destroy].inspect}\n#{script(hook, action, handler)}")
        end
      end
    end

    launchers.except("Fiber.new { }.resume").each do |launcher, wrap|
      it "Visual#rotate: il gestore che chiude e chiama decode con #{launcher} non anticipa ncvisual_destroy" do
        hook, action, = ops.fetch("rotate")
        handler = "v.close\n#{wrap.call(call_body("v.decode"))}"
        expect_exit("EXPECTED = [:closed_error, :write, :destroy]\n#{script(hook, action, handler)}")
      end
    end

    it "Visual#rotate: il gestore che chiude in un Fiber nuovo non anticipa ncvisual_destroy" do
      hook, action, = ops.fetch("rotate")
      expect_exit("EXPECTED = [:write, :destroy]\n#{script(hook, action, "Fiber.new { v.close }.resume")}")
    end

    it "Visual#at: il gestore che chiude e chiama decode in un Fiber nuovo non anticipa ncvisual_destroy" do
      hook, action, = ops.fetch("at")
      handler = "v.close\n#{launchers.fetch("Fiber.new { }.resume").call(call_body("v.decode"))}"
      expect_exit("EXPECTED = [:closed_error, :at, :destroy]\n#{script(hook, action, handler)}")
    end

    %w[rotate blit].each do |op|
      it "Visual##{op} in un thread non principale: il close dal gestore aspetta la fine dell'operazione" do
        hook, action, use = ops.fetch(op)
        expect_exit("EXPECTED = #{[:closed, use, :destroy].inspect}\n" \
                    "#{script(hook, action, "v.close\n$log << :closed", worker: true)}")
      end
    end
  end

  describe "piano o widget chiuso da un Fiber o da un thread nuovo del gestore, o da un altro thread (ICH-725)" do
    # Dopo plane_hooks. $using conta le chiamate C in corso su un piano: un
    # distruttore che parte intanto fa uscire il figlio con 6, prima del C.
    # Guard.busy qui non serve: la distruzione a riposo gira dentro la Guard.run
    # della forma immediata. $in_use è un blocco eseguito una volta dentro la
    # prima chiamata C; $worker_fire fa mandare il segnale a un thread non
    # principale, che riprende dopo la fine del gestore ($handled).
    def idle_hooks = <<~RUBY
      $using = 0
      $in_use = nil
      $worker_fire = false
      $handled = Queue.new
      def in_c
        $using += 1
        if (job = $in_use)
          $in_use = nil
          job.call
        end
        if $worker_fire && !Thread.current.equal?(Thread.main)
          $worker_fire = false
          Process.kill('USR1', Process.pid) # il gestore gira nel thread principale
          $handled.pop
        end
        yield
      ensure
        $using -= 1
      end
      def early!(what)
        return unless $using.positive?

        warn "\#{what} con una chiamata C in corso su un piano: \#{$log.inspect}"
        exit!(6)
      end
      Notcurses::FFI.singleton_class.prepend(Module.new do
        def ncplane_dim_yx(*) = in_c { super }
        def ncvisual_blit(*) = in_c { fire(:blit); $log << :blit; super }
        def ncplane_destroy(p) = (early!(:ncplane_destroy); super)
        def ncplane_family_destroy(p) = (early!(:ncplane_family_destroy); super)
        def ncprogbar_destroy(p) = (early!(:ncprogbar_destroy); super)
      end)
    RUBY

    targets = {
      "Plane#close" => ["target = nc.stdplane.create_child(rows: 2, cols: 3)", "target.close", "[2, 3]",
        :ncplane_destroy],
      "Plane#family_destroy" => ["target = nc.stdplane.create_child(rows: 3, cols: 3)\n" \
                                 "target.create_child(rows: 1, cols: 2)", "target.family_destroy", "[3, 3]",
        :ncplane_family_destroy],
      "Widget#close" => ["bar = Notcurses::ProgBar.new(nc.stdplane.create_child(rows: 1, cols: 10))\n" \
                         "target = bar.plane", "bar.close", "[1, 10]", :ncprogbar_destroy]
    }
    launchers = {
      "Fiber.new { }.resume" => ->(body) { "Fiber.new { #{body} }.resume" },
      "Thread.new { }.join" => ->(body) { "Thread.new { #{body} }.join" }
    }

    # dims del thread principale interrotta prima della chiamata C: il
    # distruttore arriva dopo la chiamata C, una volta, e fino ad allora
    # l'oggetto risulta aperto
    targets.each do |name, (setup, close, dims, destroy)|
      launchers.each do |launcher, wrap|
        it "#{name} dal gestore con #{launcher}: la distruzione avviene dopo l'operazione interrotta" do
          expect_exit(<<~RUBY)
            #{prelude}
            #{plane_hooks}
            #{idle_hooks}
            #{setup}
            seen = nil
            trap('USR1') do
              #{wrap.call(close)}
              seen = target.closed?
            end
            $log.clear # la creazione dei piani chiama già ncplane_dim_yx
            $armed = :dim
            dims = target.dims
            begin
              target.dims
              warn "nessun ClosedError: log=\#{$log.inspect}"
              exit 3
            rescue Notcurses::ClosedError
              at = $log.index(#{destroy.inspect})
              warn "dims=\#{dims.inspect} seen=\#{seen.inspect} log=\#{$log.inspect}"
              ok = dims == #{dims} && seen == false && at && $log.index(:dim) < at && $log.count(#{destroy.inspect}) == 1
              exit(ok ? 0 : 4)
            ensure
              nc.close
            end
          RUBY
        end
      end
    end

    launchers.each do |launcher, wrap|
      it "Visual#blit(plane:) interrotto: Plane#close dal gestore con #{launcher} aspetta la fine del blit" do
        expect_exit(<<~RUBY)
          #{prelude}
          #{plane_hooks}
          #{idle_hooks}
          v = Notcurses::Visual.from_file(MKV)
          target = nc.stdplane.create_child(rows: 4, cols: 8)
          trap('USR1') { #{wrap.call("target.close")} }
          $log.clear
          $armed = :blit
          v.blit(plane: target, blitter: :ascii)
          warn "log=\#{$log.inspect}"
          at = $log.index(:ncplane_destroy)
          ok = target.closed? && at && $log.index(:blit) < at
          v.close
          nc.close
          exit(ok ? 0 : 4)
        RUBY
      end

      it "gestore { target.close } più #{launcher} che richiude: una sola distruzione" do
        expect_exit(<<~RUBY)
          #{prelude}
          #{plane_hooks}
          #{idle_hooks}
          target = nc.stdplane.create_child(rows: 2, cols: 2)
          trap('USR1') do
            #{wrap.call("target.close")}
            target.close
            #{wrap.call("target.close")}
          end
          $log.clear
          $armed = :dim
          target.dims
          nc.stdplane.dims
          warn "log=\#{$log.inspect}"
          ok = target.closed? && $log.count(:ncplane_destroy) == 1
          nc.close
          exit(ok ? 0 : 4)
        RUBY
      end

      # la richiesta a riposo non passa davanti a quella del gestore (ICH-540)
      it "gestore { bar.close; #{launcher} con parent.family_destroy }: nessun errore, il widget e poi la famiglia" do
        output = expect_exit(<<~RUBY)
          #{prelude}
          #{plane_hooks}
          #{idle_hooks}
          parent = nc.stdplane.create_child(rows: 3, cols: 10)
          bar = Notcurses::ProgBar.new(parent.create_child(rows: 1, cols: 10))
          other = nc.stdplane.create_child(rows: 1, cols: 1)
          err = nil
          trap('USR1') do
            bar.close
            #{wrap.call("parent.family_destroy")}
          rescue Notcurses::Error => e
            err = e
          end
          $log.clear
          $armed = :dim
          begin
            other.dims
          rescue Notcurses::Error => e
            err = e
          end
          puts "err=\#{err&.message} log=\#{$log.inspect}"
          order = [$log.index(:ncprogbar_destroy), $log.index(:ncplane_family_destroy)]
          ok = err.nil? && bar.closed? && parent.closed? && order.all? && order[0] < order[1]
          nc.close
          exit(ok ? 0 : 4)
        RUBY
        expect(output).not_to include("chiusura rinviata fallita")
      end

      ["#{wrap.call("target.close")}; nc.close", "nc.close; #{wrap.call("target.close")}"].each do |handler|
        it "gestore { #{handler} }: nessuna ncplane_destroy dopo lo stop, uno stop" do
          expect_exit(<<~RUBY)
            #{prelude}
            #{plane_hooks}
            #{idle_hooks}
            target = nc.stdplane.create_child(rows: 2, cols: 2)
            trap('USR1') { #{handler} }
            $armed = :dim
            dims = target.dims
            stop = $log.index(:notcurses_stop)
            warn "log=\#{$log.inspect}"
            exit(dims == [2, 2] && stop && !$log[stop..].include?(:ncplane_destroy) && $stops == 1 ? 0 : 4)
          RUBY
        end
      end
    end

    targets.each do |name, (setup, close, dims, destroy)|
      it "#{name} dal gestore mentre un thread non principale usa il piano: aspetta la fine dell'operazione" do
        expect_exit(<<~RUBY)
          #{prelude}
          #{plane_hooks}
          #{idle_hooks}
          #{setup}
          seen = nil
          trap('USR1') do
            #{close}
            seen = target.closed?
            $handled << true
          end
          $log.clear
          $worker_fire = true
          dims = Thread.new { target.dims }.value
          at = $log.index(#{destroy.inspect})
          warn "dims=\#{dims.inspect} seen=\#{seen.inspect} log=\#{$log.inspect}"
          ok = dims == #{dims} && seen == false && target.closed? && at && $log.index(:dim) < at
          nc.close
          exit(ok ? 0 : 4)
        RUBY
      end

      it "#{name} da un thread non principale durante un'operazione del principale: torna con l'oggetto aperto" do
        expect_exit(<<~RUBY)
          #{prelude}
          #{plane_hooks}
          #{idle_hooks}
          #{setup}
          seen = nil
          $log.clear
          $in_use = -> { Thread.new { #{close}; seen = target.closed? }.join }
          dims = target.dims
          at = $log.index(#{destroy.inspect})
          warn "dims=\#{dims.inspect} seen=\#{seen.inspect} log=\#{$log.inspect}"
          ok = dims == #{dims} && seen == false && target.closed? && at && $log.index(:dim) < at
          nc.close
          exit(ok ? 0 : 4)
        RUBY
      end
    end

    # Un'eccezione asincrona al ritorno del distruttore C: il wrapper risulta
    # già chiuso, e il lavoro rimasto in coda non chiama il distruttore una
    # seconda volta (la seconda chiamata fa uscire il figlio con 6, prima del C)
    {
      "Plane#close" => ["target.close", :ncplane_destroy],
      "Plane#family_destroy" => ["target.family_destroy", :ncplane_family_destroy]
    }.each do |name, (close, destroy)|
      it "#{name} a riposo interrotto al ritorno del distruttore C: nessuna seconda distruzione" do
        expect_exit(<<~RUBY)
          #{prelude}
          #{plane_hooks}
          $calls = 0
          Notcurses::FFI.singleton_class.prepend(Module.new do
            def #{destroy}(p)
              if (($calls += 1) > 1)
                warn "seconda chiamata di #{destroy}"
                exit!(6)
              end
              super.tap { Process.kill('USR2', Process.pid) }
            end
          end)
          target = nc.stdplane.create_child(rows: 3, cols: 3)
          child = target.create_child(rows: 1, cols: 1)
          trap('USR2') { raise Interrupt }
          trap('USR1') { Fiber.new { #{close} }.resume }
          $armed = :dim
          interrupted = begin
            nc.stdplane.dims
            false
          rescue Interrupt
            true
          end
          closed = [target.closed?, #{(destroy == :ncplane_family_destroy) ? "child.closed?" : "true"}]
          nc.stdplane.dims
          nc.stdplane.dims
          warn "interrupted=\#{interrupted} closed=\#{closed.inspect} calls=\#{$calls}"
          nc.close
          exit(interrupted && closed == [true, true] && $calls == 1 ? 0 : 4)
        RUBY
      end
    end

    # l'errore dell'ultima chiamata di later non lascia in coda un lavoro a
    # riposo già eseguibile
    it "gestore { family_destroy con un widget aperto; Fiber.new { altro.close }.resume }: l'altro piano si chiude" do
      expect_exit(<<~RUBY)
        #{prelude}
        #{plane_hooks}
        #{idle_hooks}
        parent = nc.stdplane.create_child(rows: 3, cols: 10)
        bar = Notcurses::ProgBar.new(parent.create_child(rows: 1, cols: 10))
        target = nc.stdplane.create_child(rows: 1, cols: 1)
        trap('USR1') do
          parent.family_destroy
          Fiber.new { target.close }.resume
        end
        $armed = :dim
        err = begin
          nc.stdplane.dims
          nil
        rescue Notcurses::PlaneError => e
          e
        end
        warn "err=\#{err&.message} log=\#{$log.inspect}"
        ok = err && target.closed? && !parent.closed? && !bar.closed?
        nc.close
        exit(ok ? 0 : 4)
      RUBY
    end

    # le due code rispettano l'ordine delle richieste: il widget chiesto prima
    # a riposo, poi la famiglia chiesta dal gestore
    launchers.each do |launcher, wrap|
      it "gestore { #{launcher} con bar.close; parent.family_destroy }: nessun errore, il widget e poi la famiglia" do
        output = expect_exit(<<~RUBY)
          #{prelude}
          #{plane_hooks}
          #{idle_hooks}
          parent = nc.stdplane.create_child(rows: 3, cols: 10)
          bar = Notcurses::ProgBar.new(parent.create_child(rows: 1, cols: 10))
          other = nc.stdplane.create_child(rows: 1, cols: 1)
          err = nil
          trap('USR1') do
            #{wrap.call("bar.close")}
            parent.family_destroy
          end
          $log.clear
          $armed = :dim
          begin
            other.dims
          rescue Notcurses::Error => e
            err = e
          end
          puts "err=\#{err&.message} log=\#{$log.inspect}"
          order = [$log.index(:ncprogbar_destroy), $log.index(:ncplane_family_destroy)]
          ok = err.nil? && bar.closed? && parent.closed? && order.all? && order[0] < order[1]
          nc.close
          exit(ok ? 0 : 4)
        RUBY
        expect(output).not_to include("chiusura rinviata fallita")
      end

      # tre richieste alternate fra le due code, e un close ripetuto: l'ordine
      # resta quello delle richieste (seconda review della PR #78)
      {
        "other.close; #{launcher} con bar.close; parent.family_destroy" =>
          ["other.close", wrap.call("bar.close"), "parent.family_destroy"],
        "#{launcher} con bar.close; parent.family_destroy; di nuovo bar.close" =>
          [wrap.call("bar.close"), "parent.family_destroy", wrap.call("bar.close")]
      }.each do |title, calls|
        it "gestore { #{title} }: nessun errore, il widget e poi la famiglia" do
          output = expect_exit(<<~RUBY)
            #{prelude}
            #{plane_hooks}
            #{idle_hooks}
            parent = nc.stdplane.create_child(rows: 3, cols: 10)
            bar = Notcurses::ProgBar.new(parent.create_child(rows: 1, cols: 10))
            other = nc.stdplane.create_child(rows: 1, cols: 1)
            err = nil
            trap('USR1') do
              #{calls.join("\n              ")}
            end
            $log.clear
            $armed = :dim
            begin
              nc.stdplane.dims
            rescue Notcurses::Error => e
              err = e
            end
            puts "err=\#{err&.message} log=\#{$log.inspect}"
            order = [$log.index(:ncprogbar_destroy), $log.index(:ncplane_family_destroy)]
            ok = err.nil? && bar.closed? && parent.closed? && order.all? && order[0] < order[1] &&
              $log.count(:ncprogbar_destroy) == 1
            nc.close
            exit(ok ? 0 : 4)
          RUBY
          expect(output).not_to include("chiusura rinviata fallita")
        end
      end
    end

    # Un'eccezione asincrona durante la pulizia dei wrapper, dopo il
    # distruttore C: i wrapper sono già chiusi, e il lavoro rimasto in coda
    # non chiede altro lavoro al C (seconda review della PR #78)
    it "Plane#family_destroy a riposo interrotto durante la pulizia dei wrapper: tutta la famiglia è chiusa" do
      expect_exit(<<~RUBY)
        #{prelude}
        #{plane_hooks}
        $calls = 0
        $cut = false
        Notcurses::FFI.singleton_class.prepend(Module.new do
          def ncplane_family_destroy(p)
            if (($calls += 1) > 1)
              warn "seconda chiamata di ncplane_family_destroy"
              exit!(6)
            end
            $cut = true
            super
          end
        end)
        Notcurses::Plane.prepend(Module.new do
          def invalidate!
            super
            return unless $cut

            $cut = false
            raise Interrupt
          end
        end)
        target = nc.stdplane.create_child(rows: 3, cols: 3)
        kids = Array.new(3) { target.create_child(rows: 1, cols: 1) }
        trap('USR1') { Fiber.new { target.family_destroy }.resume }
        $armed = :dim
        interrupted = begin
          nc.stdplane.dims
          false
        rescue Interrupt
          true
        end
        closed = [target, *kids].map(&:closed?)
        warn "interrupted=\#{interrupted} closed=\#{closed.inspect} calls=\#{$calls}"
        # prima di un'altra operazione, e senza at_exit: con un wrapper rimasto aperto il lavoro in coda
        # chiederebbe al C i discendenti di un piano liberato (regola 11)
        exit!(4) unless interrupted && closed.all?
        nc.stdplane.dims
        nc.stdplane.dims
        nc.close
        exit($calls == 1 ? 0 : 4)
      RUBY
    end

    # Un'eccezione asincrona prima del distruttore C, mentre family_destroy
    # marca chiusi i discendenti: il C non è partito, nessun wrapper resta
    # chiuso su un piano vivo, e la distruzione ripetuta chiude tutta la
    # famiglia e pulisce il registro (terza review della PR #78)
    {
      "chiamato direttamente" => ["target.family_destroy", "target.family_destroy"],
      "a riposo" => [<<~CALL.chomp, "nc.stdplane.dims"]
        trap('USR1') { Fiber.new { target.family_destroy }.resume }
        $armed = :dim
        nc.stdplane.dims
      CALL
    }.each do |how, (first, again)|
      it "Plane#family_destroy #{how}, interrotto prima del distruttore C: i discendenti restano aperti" do
        expect_exit(<<~RUBY)
          #{prelude}
          #{plane_hooks}
          $calls = 0
          $cut = true
          Notcurses::FFI.singleton_class.prepend(Module.new do
            def ncplane_family_destroy(p)
              $calls += 1
              super
            end
          end)
          Notcurses::Plane.prepend(Module.new do
            def mark_closed!(*)
              super
              return unless $cut

              $cut = false
              raise Interrupt
            end
          end)
          target = nc.stdplane.create_child(rows: 3, cols: 3)
          kids = Array.new(3) { target.create_child(rows: 1, cols: 1) }
          addrs = kids.map(&:address)
          interrupted = begin
            #{first.gsub("\n", "\n            ")}
            false
          rescue Interrupt
            true
          end
          before = [[target, *kids].map(&:closed?), $calls]
          #{again}
          after = [[target, *kids].map(&:closed?), $calls]
          left = addrs.count { |a| nc.instance_variable_get(:@planes).key?(a) }
          warn "interrupted=\#{interrupted} before=\#{before.inspect} after=\#{after.inspect} left=\#{left}"
          nc.close
          ok = interrupted && before == [[false] * 4, 0] && after == [[true] * 4, 1] && left.zero?
          exit(ok ? 0 : 4)
        RUBY
      end
    end

    # Limite scritto nello YARD di Plane#family_destroy: con un altro thread
    # dentro un'operazione il close del widget chiesto prima da un Fiber nuovo
    # aspetta quel thread, la distruzione chiesta dal gestore no (ICH-540)
    it "gestore { Fiber nuovo con bar.close; parent.family_destroy } con un altro thread in un'operazione: PlaneError" do
      expect_exit(<<~RUBY)
        #{prelude}
        #{plane_hooks}
        parent = nc.stdplane.create_child(rows: 3, cols: 10)
        bar = Notcurses::ProgBar.new(parent.create_child(rows: 1, cols: 10))
        other = nc.stdplane.create_child(rows: 1, cols: 1)
        release = Queue.new
        entered = Queue.new
        t = Thread.new { Notcurses::Guard.run { entered << 1; release.pop } }
        entered.pop
        trap('USR1') do
          Fiber.new { bar.close }.resume
          parent.family_destroy
        end
        $armed = :dim
        err = begin
          other.dims
          nil
        rescue Notcurses::PlaneError => e
          e
        end
        during = [bar.closed?, parent.closed?]
        release << 1
        t.join
        idle = [bar.closed?, parent.closed?]
        parent.family_destroy # il consiglio dello YARD: ripetere la distruzione
        warn "err=\#{err&.message} during=\#{during.inspect} idle=\#{idle.inspect}"
        ok = err && during == [false, false] && idle == [true, false] && parent.closed?
        nc.close
        exit(ok ? 0 : 4)
      RUBY
    end

    it "Plane#close a riposo interrotto durante la pulizia del wrapper: un piano preso in prestito è già chiuso" do
      expect_exit(<<~RUBY)
        #{prelude}
        #{plane_hooks}
        $calls = 0
        $cut = false
        Notcurses::FFI.singleton_class.prepend(Module.new do
          def ncplane_destroy(p)
            if (($calls += 1) > 1)
              warn "seconda chiamata di ncplane_destroy"
              exit!(6)
            end
            $cut = true
            super
          end
        end)
        Notcurses::Context.prepend(Module.new do
          def untrack_plane(plane)
            return super unless $cut

            $cut = false
            raise Interrupt
          end
        end)
        target = nc.stdplane.create_child(rows: 1, cols: 1)
        borrowed = Notcurses::Plane.new(target.address_ptr, owned: false, context: nc, tracked: false)
        trap('USR1') { Fiber.new { target.close }.resume }
        $armed = :dim
        interrupted = begin
          nc.stdplane.dims
          false
        rescue Interrupt
          true
        end
        closed = [target.closed?, borrowed.closed?]
        nc.stdplane.dims
        warn "interrupted=\#{interrupted} closed=\#{closed.inspect} calls=\#{$calls}"
        nc.close
        exit(interrupted && closed == [true, true] && $calls == 1 ? 0 : 4)
      RUBY
    end

    it "Context#drop_planes dal gestore in un Fiber nuovo solleva ContextError e non distrugge niente" do
      expect_exit(<<~RUBY)
        #{prelude}
        #{plane_hooks}
        #{idle_hooks}
        target = nc.stdplane.create_child(rows: 2, cols: 3)
        err = nil
        trap('USR1') do
          Fiber.new do
            nc.drop_planes
          rescue Notcurses::ContextError => e
            err = e
          end.resume
        end
        $armed = :dim
        dims = target.dims
        warn "errore: \#{err&.message} log=\#{$log.inspect}"
        ok = err && dims == [2, 3] && target.dims == [2, 3] && !$log.include?(:ncplane_destroy)
        # il consiglio del messaggio: il gestore segna la richiesta, drop_planes gira dopo l'operazione
        want = false
        trap('USR1') { Fiber.new { want = true }.resume }
        $armed = :dim
        target.dims
        nc.drop_planes if want
        exit(ok && want && target.closed? ? 0 : 4)
      RUBY
    end

    it "Context#drop_planes da un thread non principale con un'operazione in corso altrove non solleva, come prima" do
      expect_exit(<<~RUBY)
        #{prelude}
        #{plane_hooks}
        target = nc.stdplane.create_child(rows: 2, cols: 3)
        release = Queue.new
        entered = Queue.new
        t = Thread.new { Notcurses::Guard.run { entered << 1; release.pop } }
        entered.pop
        err = Thread.new do
          nc.drop_planes
          nil
        rescue Notcurses::Error => e
          e
        end.value
        release << 1
        t.join
        warn "err=\#{err&.message}"
        ok = err.nil? && target.closed?
        nc.close
        exit(ok ? 0 : 4)
      RUBY
    end

    # il ramo rinviato non entra in Guard.run: lì aspetterebbe la porta del
    # thread principale, fermo nel join
    it "Plane#family_destroy dal gestore con Thread.new { }.join durante la scrittura senza GVL non si blocca" do
      expect_exit(<<~RUBY, timeout: 10)
        #{prelude}
        #{plane_hooks}
        #{idle_hooks}
        parent = nc.stdplane.create_child(rows: 3, cols: 3)
        parent.create_child(rows: 1, cols: 1)
        $fired = false
        Notcurses::FFI.singleton_class.prepend(Module.new do
          def ncpile_rasterize_nogvl(n)
            unless $fired
              $fired = true
              Process.kill('USR1', Process.pid)
            end
            super
          end
        end)
        trap('USR1') { Thread.new { parent.family_destroy }.join }
        nc.render
        warn "fired=\#{$fired.inspect} log=\#{$log.inspect}"
        ok = $fired && parent.closed? && $log.count(:ncplane_family_destroy) == 1
        nc.close
        exit(ok ? 0 : 4)
      RUBY
    end

    # i controlli che non toccano il C sollevano subito a chi chiede; l'errore
    # della distruzione eseguita a riposo è un avviso, non esce dall'operazione
    # che svuota la coda
    it "family_destroy da un thread non principale: il piano non posseduto solleva subito, il widget aperto dà un avviso" do
      output = expect_exit(<<~RUBY)
        #{prelude}
        #{plane_hooks}
        #{idle_hooks}
        parent = nc.stdplane.create_child(rows: 3, cols: 10)
        bar = Notcurses::ProgBar.new(parent.create_child(rows: 1, cols: 10))
        now = later = :none
        $in_use = lambda do
          Thread.new do
            now = begin
              nc.stdplane.family_destroy
            rescue Notcurses::PlaneError => e
              e.class
            end
            later = begin
              parent.family_destroy
            rescue Notcurses::PlaneError => e
              e.class
            end
          end.join
        end
        err = nil
        begin
          nc.stdplane.dims
        rescue Notcurses::Error => e
          err = e
        end
        puts "now=\#{now.inspect} later=\#{later.inspect} err=\#{err.inspect}"
        ok = now == Notcurses::PlaneError && later.nil? && err.nil? && !parent.closed? && !bar.closed?
        nc.close
        exit(ok ? 0 : 4)
      RUBY
      expect(output).to include("chiusura rinviata fallita").and include("widget aperto")
    end
  end
end
