# frozen_string_literal: true

require_relative "../support/nc_helpers"

# Close of Context, Direct and Visual while a wrapper operation is in progress:
# from a trap handler that returns to the interrupted code (ICH-464) or from
# another thread during a C call without the GVL (ICH-475). Each scenario runs
# in a child process with a timeout. The hooks on the FFI module open the exact
# window and check the order: a C function called with a pointer already passed
# to its destructor makes the child exit with 6, even when the use-after-free
# would not crash.
RSpec.describe "Close during an operation in progress (integration)" do
  def mkv_path = File.expand_path("../fixtures/visual/frames.mkv", __dir__)

  # MALLOC_PERTURB_ fills the freed memory: a use-after-free that the hooks have
  # missed crashes more often.
  def run_child(script, timeout: 20)
    NcHelpers.run_child(script, timeout:, env: {"TERM" => "xterm-256color", "MALLOC_PERTURB_" => "165"})
  end

  def expect_exit(script, status: 0, timeout: 20)
    output, st, timed_out = run_child(script, timeout: timeout)
    expect(timed_out).to be(false), "the child did not finish within #{timeout} s:\n#{output}"
    expect(st.signaled?).to be(false), "the child died from signal #{st.termsig}:\n#{output}"
    expect(st.exitstatus).to eq(status), "exit status #{st.exitstatus}:\n#{output}"
    output
  end

  # Common start: $freed marks the roots and the visuals passed to the
  # destructor; use! makes the child exit at once with 6 if the pointer has
  # already been freed. $stops counts the stops of the roots.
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
      # malloc can reuse the address of a freed object
      def notcurses_init(*) = super.tap { |p| $freed.delete(p.address) }
      def ncdirect_init(*) = super.tap { |p| $freed.delete(p.address) }
      def ncvisual_from_file(*) = super.tap { |p| $freed.delete(p.address) }
    end)
    OPTS = { output: '/dev/null', termtype: 'xterm-256color' }.freeze
    CTX_OPTS = { **OPTS, suppress_banners: true, drain_input: true }.freeze
    MKV = #{mkv_path.inspect}
  RUBY

  # Points at which an asynchronous exception can arrive: the lines (:line) of
  # the methods chosen by target and the return of the C methods called from
  # those lines (:c_return, where Ruby delivers the interrupts). When target
  # returns :c_return, only the returns of the C methods of that method.
  # record_points counts them in a first run without exceptions; interrupt_at
  # raises Interrupt once, the n-th time that the point is reached.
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

  describe "trap handler that closes and returns to the interrupted code (ICH-464)" do
    it "Context#render: 200 closes in three windows, always ClosedError and no use of the freed context" do
      expect_exit(<<~RUBY, timeout: 60)
        #{prelude}
        $armed = nil
        $fired = 0
        def fire(where)
          return unless $armed == where

          $armed = nil
          Process.kill('USR1', Process.pid) # the handler runs before kill returns
        end
        Notcurses::FFI.singleton_class.prepend(Module.new do
          def notcurses_stdplane(nc) = (fire(:before); use!(nc, :notcurses_stdplane); super)
          def ncpile_render(n) = super.tap { fire(:between) }
          def ncpile_rasterize(n) = (use!($nc_ptr, :ncpile_rasterize); super.tap { fire(:after) })
          # with release_gvl: true (default) and no other thread, the twin function writes the frame (ICH-609)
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

    # The render looks for lost EGCs after the draw, and can draw a second time (ICH-806): a close that arrives from the
    # first draw on lets the call return, like the close of any other interrupted operation (YARD of Context#close).
    it "Context#render and Plane#render_pile return, and the next call raises ClosedError (ICH-806)" do
      expect_exit(<<~'RUBY', timeout: 90)
        require 'notcurses'
        Process.setrlimit(:CORE, 0)
        $armed = nil
        def fire(where)
          return unless $armed == where

          $armed = nil
          Process.kill('USR1', Process.pid) # the handler runs before kill returns
        end
        Notcurses::FFI.singleton_class.prepend(Module.new do
          def ncpile_render(n) = super.tap { $draws += 1; fire(:second) if $draws == 2 }
          def ncpile_rasterize(n) = super.tap { fire(:first) }
          def ncpile_rasterize_nogvl(n) = super.tap { fire(:first) }
          def nccell_release(*) = super.tap { fire(:release) }
        end)
        nine = "b#{"\u{1D167}" * 2_250_000}"
        bad = []
        %i[first release second].product(%i[render render_pile]).each do |where, name|
          $draws = 0
          nc = Notcurses::Context.new(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true, drain_input: true)
          plane = nc.stdplane.create_child(rows: 1, cols: 4, y: 1, x: 0)
          plane.putstr(where == :first ? 'x' : "#{nine}e\u0301\u0301", y: 0, x: 0) # the short EGC is there to be released
          nc.render
          plane.move(0, 0) # the 9 MB are still in the frame: the first draw loses the new ones
          trap('USR1') { nc.close }
          $draws = 0
          $armed = where
          drawn = name == :render ? nc : plane
          begin
            bad << [where, name, :other] unless drawn.public_send(name).equal?(drawn)
          rescue Notcurses::ClosedError
            bad << [where, name, :raised]
          end
          if $armed || !nc.closed?
            bad << [where, name, :not_fired]
            nc.close
          end
          begin
            drawn.public_send(name)
            bad << [where, name, :next_did_not_raise]
          rescue Notcurses::ClosedError
            nil
          end
        end
        warn bad.inspect
        exit(bad.empty? ? 0 : 4)
      RUBY
    end

    it "Direct#putstr: a close between to_ptr and the C call defers the stop" do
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

    it "Plane#dims: a close between to_ptr and the C call defers the stop" do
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

    it "Visual#dims: a Visual#close between to_ptr and the C call defers ncvisual_destroy" do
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
      it "#{mode}: a close during the wait for a key gives ClosedError" do
        expect_exit(<<~RUBY)
          #{prelude}
          keep_open, _w = IO.pipe # stdin open and empty: no event, no EOF
          STDIN.reopen(keep_open)
          root = #{(mode == "direct_get") ? "Notcurses::Direct.new(**OPTS)" : "Notcurses::Context.new(**OPTS, suppress_banners: true)"}
          trap('USR1') { root.close }
          Thread.new { sleep 0.3; Process.kill('USR1', Process.pid) }
          begin
            r = #{(mode == "getvec") ? "root.getvec(4, timeout: 5)" : "root.get(timeout: 5)"}
            warn "return: \#{r.inspect}"
            exit 3
          rescue Notcurses::ClosedError
            exit(root.closed? && Notcurses.active_context.nil? ? 0 : 4)
          end
        RUBY
      end
    end

    it "a close inside the block of Visual#stream defers the stop to the end of the stream" do
      expect_exit(<<~RUBY)
        #{prelude}
        nc = Notcurses::Context.new(**CTX_OPTS)
        trap('USR1') { nc.close }
        v = Notcurses::Visual.from_file(MKV)
        calls = 0
        begin
          v.stream(blitter: :ascii) do |_plane, _at|
            calls += 1
            Process.kill('USR1', Process.pid) if calls == 2 # the handler runs here, inside the callback
            nil
          end
          exit 3
        rescue Notcurses::ClosedError
          warn "calls=\#{calls} stops=\#{$stops}"
          exit(calls == 2 && nc.closed? && Notcurses.active_context.nil? && $stops == 1 ? 0 : 4)
        end
      RUBY
    end

    it "a close inside a resize callback defers the stop to the end of the operation" do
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

    it "trap { close; exit } during an operation exits with its own status and stops notcurses once" do
      output = expect_exit(<<~RUBY, status: 7)
        #{prelude}
        at_exit { puts "stops=\#{$stops}" } # runs before the at_exit of the wrapper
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

    # An asynchronous exception (a second Ctrl+C) can arrive at every line and
    # on return from every C method. interrupt_points raises it once at each of
    # these points of close, of Guard and of release_native!, up to but not
    # including the call of the stop: afterwards, a repeated close stops
    # notcurses only once and frees the registry.
    {
      "Context" => ["Notcurses::Context.new(**CTX_OPTS)", "stop_notcurses(@ptr)"],
      "Direct" => ["Notcurses::Direct.new(**OPTS)", "FFI.ncdirect_stop(@ptr)"]
    }.each do |name, (create, stop_call)|
      it "#{name}#close: an Interrupt at every point before the stop does not lose the stop" do
        expect_exit(<<~RUBY, timeout: 120)
          #{prelude}
          #{interrupt_points}
          KLASS = Notcurses::#{name}
          STOP_LINE = line_of(KLASS, :release_native!, #{stop_call.inspect})
          TARGET = lambda do |t|
            if t.path.end_with?('/notcurses/guard.rb')
              %i[defer settle_if_idle settle].include?(t.method_id)
            elsif t.defined_class == KLASS
              # mute_stdout! (Direct, ICH-222): fd 1 on /dev/null during the stop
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
          warn "points: \#{points.size}; without a stop: \#{bad.join(', ')}"
          exit(points.size > 20 && bad.empty? ? 0 : 4)
        RUBY
      end
    end

    it "Visual#close: an Interrupt at every point before ncvisual_destroy does not lose the destroy" do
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
            # for visual_guard only the returns of the C methods: Ruby delivers an interrupt at the exit of the block,
            # before the ensure, not at the start of its first line
            next :c_return if t.method_id == :visual_guard

            t.method_id == :close || (t.method_id == :release_native! && t.lineno < DESTROY_LINE)
          end
        end
        nc = Notcurses::Context.new(**CTX_OPTS)
        actions = {
          'close' => ->(v) { v.close },
          'close inside decode' => ->(v) { $close_inside = -> { v.close }; v.decode },
          # ICH-682: the destruction deferred by the exit of the pin of a method that is not decode
          'close inside dims' => ->(v) { $close_inside_geom = -> { v.close }; v.dims }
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
        warn "points: \#{total}; without a destroy: \#{bad.join(', ')}"
        exit(total > 20 && bad.empty? ? 0 : 4)
      RUBY
    end
  end

  describe "close from another thread during a C call without the GVL (ICH-475)" do
    # The thread enters the operation and stays in the "C call" (a sleep with
    # the interrupts deferred, like a blocking FFI call) while the main thread
    # closes; then the operation calls the real C function. $in_window holds the
    # pointers that the thread is using in the window.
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

    # At exit Ruby terminates the thread even inside the window, while a real C
    # call continues: this at_exit, registered before the one of the wrapper,
    # runs right after it and checks that it has not freed the pointers in use.
    def exit_check = <<~RUBY
      at_exit do
        if $in_window&.any? { |p| $freed[p.address] }
          warn 'at_exit has freed a pointer in use'
          exit!(6)
        end
      end
    RUBY

    it "Context#close during Visual#decode_loop stops notcurses at once and destroys the visual on return" do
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

    it "Visual#close during Visual#decode defers ncvisual_destroy to the return of the call" do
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

    it "Context#close during Visual.from_file destroys the created visual and raises ClosedError" do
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

    it "Context#close during Visual#stream defers the stop to the end of the stream" do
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

    it "Direct#close during Direct#render_frame defers the stop to the return of the call" do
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

    it "Direct#close during Direct#stream stops the stream at the next frame" do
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
      it "exit with a thread inside #{op}: the at_exit hook does not free the memory in use" do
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

    it "Visual#close during an operation of another thread on another visual destroys the visual at once" do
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

    # The repro of the issue, with the real timing of the C call without the
    # GVL: before the fix 1 exit out of 60 was a SIGSEGV, so it is a regression
    # spec; the specs above open the window in a deterministic way.
    it "the repro of the issue (exit with a thread inside decode_loop) exits with 0 in 20 runs out of 20" do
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

  # For ICH-540, after the prelude: $log records the order of the C calls, fire
  # sends USR1 to its own pid from the point armed in $armed (the handler runs
  # before kill returns), and a plane or a widget passed to its destructor that
  # goes back to the C code makes the child exit with 6 (use! of the prelude).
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

  describe "trap handler that closes a plane or a widget during an operation (ICH-540)" do
    # dims interrupted before the C call by a handler that closes the object:
    # dims returns its value, the next call raises ClosedError, and the
    # destructor comes after the C call
    {
      "Plane#close" => ["target = nc.stdplane.create_child(rows: 2, cols: 3)", "target.close", "[2, 3]",
        :ncplane_destroy],
      "Plane#family_destroy" => ["parent = nc.stdplane.create_child(rows: 3, cols: 3)\n" \
                                 "target = parent.create_child(rows: 1, cols: 2)", "parent.family_destroy", "[1, 2]",
        :ncplane_family_destroy],
      "Widget#close" => ["bar = Notcurses::ProgBar.new(nc.stdplane.create_child(rows: 1, cols: 10))\n" \
                         "target = bar.plane", "bar.close", "[1, 10]", :ncprogbar_destroy]
    }.each do |name, (setup, close, dims, destroy)|
      it "#{name}: the object is destroyed at the end of the interrupted operation" do
        expect_exit(<<~RUBY)
          #{prelude}
          #{plane_hooks}
          #{setup}
          trap('USR1') { #{close} }
          $log.clear # the creation of the planes already calls ncplane_dim_yx
          $armed = :dim
          dims = target.dims
          begin
            target.dims
            warn "no ClosedError: log=\#{$log.inspect}"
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

    it "Plane#close during putstr: the write finishes on the plane, which is still alive" do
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

    it "in the handler the closed object stays open until the end of the operation" do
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

    it "Context#drop_planes raises ContextError and destroys nothing; outside the handler it works" do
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
        warn "error: \#{err&.message} log=\#{$log.inspect}"
        ok = err && dims == [2, 3] && target.dims == [2, 3] && !$log.include?(:ncplane_destroy)
        # the advice of the message: the handler records the request, drop_planes runs after the operation
        want = false
        trap('USR1') { want = true }
        $armed = :dim
        target.dims
        nc.drop_planes if want
        exit(ok && want && target.closed? ? 0 : 4)
      RUBY
    end

    it "an idle handler that calls drop_planes with an open widget destroys it at once, only once" do
      expect_exit(<<~RUBY)
        #{prelude}
        #{plane_hooks}
        bar = Notcurses::ProgBar.new(nc.stdplane.create_child(rows: 1, cols: 10))
        seen = nil
        trap('USR1') do
          nc.drop_planes
          seen = [bar.closed?, $log.count(:ncprogbar_destroy)]
        end
        Process.kill('USR1', Process.pid) # no operation in progress
        nc.stdplane.dims
        nc.close
        exit(seen == [true, 1] && $log.count(:ncprogbar_destroy) == 1 ? 0 : 4)
      RUBY
    end

    # The handler arrives inside the destructor and closes the same object: only
    # one destruction
    {
      "Plane#close" => ["target = nc.stdplane.create_child(rows: 2, cols: 2)", "target.close", :destroy,
        "target.close", "$log.count(:ncplane_destroy) == 1 && target.closed?"],
      "Widget#close" => ["target = Notcurses::ProgBar.new(nc.stdplane.create_child(rows: 1, cols: 10))",
        "target.close", :progbar, "target.close", "$log.count(:ncprogbar_destroy) == 1 && target.closed?"],
      "Plane#family_destroy of an ancestor" => ["parent = nc.stdplane.create_child(rows: 3, cols: 3)\n" \
                                                "target = parent.create_child(rows: 1, cols: 1)", "target.close",
        :family, "parent.family_destroy", "!$log.include?(:ncplane_destroy) && target.closed? && parent.closed?"]
    }.each do |name, (setup, close, point, call, ok)|
      it "#{name} interrupted in the destructor by a handler that closes the same object: one destruction" do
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
      it "handler { #{handler} }: no ncplane_destroy after the stop, one stop" do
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

    it "inside a resize callback the close from the handler raises PlaneError, as before" do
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

    it "handler { close; exit 7 }: the plane is destroyed while the exception propagates, before the stop" do
      output = expect_exit(<<~RUBY, status: 7)
        #{prelude}
        #{plane_hooks}
        at_exit { puts "log=\#{$log.inspect}" } # runs before the at_exit of the wrapper
        target = nc.stdplane.create_child(rows: 2, cols: 2)
        trap('USR1') { target.close; exit 7 }
        $log.clear # the creation of the plane already calls ncplane_dim_yx
        $armed = :dim
        target.dims
        exit 3
      RUBY
      expect(output).to include("log=[:ncplane_destroy]")
    end

    it "with another thread inside an operation the destruction happens at the end of the interrupted operation" do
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

    # A call left in the queue (simulated: for example after an asynchronous
    # exception between the run and the removal from the queue), run again by an
    # idle handler with another thread in an operation: the new run uses the
    # immediate close and does not queue itself again forever (review of PR #66,
    # finding 6)
    it "a leftover call, run again in an idle handler with another thread in an operation, destroys at once" do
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
          nc.stdplane.dims # the exit of this operation runs the call again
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

    # The deferred call belongs to the Fiber of the interrupted operation: the
    # operations of the other Fibers do not run it (review of PR #66, finding 4)
    it "Enumerator on Visual#stream interrupted before the callback: the close waits for the end of the stream" do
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

    # Ruby 3.1 with a Fiber scheduler: Guard.exclusive runs the C call in a new
    # blocking Fiber, whose stack does not have the run of the operation (review
    # of PR #66, finding 5). Since 3.2 the Fiber is the same, and the spec
    # passes also without the fix.
    it "a close from the handler during render_pile under a Fiber scheduler is deferred to the end of the render" do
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

    # Ruby 3.1 with a Fiber scheduler: the callback called by the C code also
    # runs in a new blocking Fiber (Util.guard), and the part of the Tree
    # callback outside callback_scope (prepare_item) did not see the run of
    # Tree#redraw (review of PR #66, round 2, finding 1). Since 3.2 the spec
    # passes also without the fix.
    it "a close from the handler in the callback of Tree#redraw under a Fiber scheduler is deferred to the end of the redraw" do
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

    # The check of family_destroy for open widgets happens when the call is run
    # again: a close of the widget in the same handler, deferred as well, counts
    # (the advice "close the widget first"; review of PR #66, finding 3)
    it "handler { bar.close; parent.family_destroy }: no error, the widget and then the family" do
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

    # While the context is closing, the close that is run again does nothing:
    # the widget stays among the children, and the stop destroys it before
    # notcurses_stop (review of PR #66, finding 2)
    it "handler { bar.close; nc.close } with another thread in an operation: one ncprogbar_destroy, before the stop" do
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

    # A method of Tabbed, Tree or Reel is a single operation: the handler that
    # closes the widget in the C call of the method, or in one of its inner
    # steps (Plane#dims), defers the destruction to the end of the method
    # (review of PR #66, finding 1)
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
      "Tabbed#redraw, in the C call" => [tabbed, tabbed_hooks, :redraw, "w.redraw", "w", :nctabbed_destroy],
      "Tabbed#redraw, in Plane#dims" => [tabbed, tabbed_hooks, :dim, "w.redraw", "w", :nctabbed_destroy],
      "Tree#next, in the C call" => [tree, tree_hooks, :next, "w.next", "'b'", :nctree_destroy],
      "Tree#redraw, in the C call" => [tree, tree_hooks, :redraw, "w.redraw", "w", :nctree_destroy],
      "Reel#redraw, in ncplane_family_destroy" => [reel, "", :family, "w.redraw", "w", :ncplane_destroy],
      "Reel#redraw, in Plane#dims" => [reel, "", :dim, "w.redraw", "w", :ncplane_destroy]
    }.each do |name, (setup, hooks, point, call, value, destroy)|
      it "#{name}: the widget is destroyed at the end of the interrupted method" do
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
            warn "no ClosedError: log=\#{$log.inspect}"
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

    # A Fiber suspended in the block of a tablet keeps the operation of
    # Reel#redraw in progress, like a C callback: the stop stays deferred, and
    # the resume completes it (YARD of Context#close)
    it "Enumerator on the block of a Reel tablet: the stop stays deferred, the resume completes it" do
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

  # For ICH-541, after the prelude: each ncdirect* function called with a
  # pointer already passed to ncdirect_stop makes the child exit with 6.
  def direct_hooks = <<~RUBY
    Notcurses::FFI.singleton_class.prepend(Module.new do
      Notcurses::FFI.singleton_methods.grep(/\\Ancdirect/).each do |name|
        next if %i[ncdirect_stop ncdirect_init ncdirect_core_init].include?(name)

        define_method(name) { |*args, &blk| use!(*args, name); super(*args, &blk) }
      end
    end)
  RUBY

  describe "Fiber suspended in the block of an operation (ICH-541)" do
    it "Enumerator on Direct#stream: close stops at once, the resume gives ClosedError, a new init succeeds" do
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

    it "Enumerator on Direct#stream left halfway: the at_exit hook stops notcurses" do
      output = expect_exit(<<~RUBY)
        at_exit { puts "stops=\#{$stops}" } # registered before the require: it runs after the hook of the wrapper
        #{prelude}
        #{direct_hooks}
        d = Notcurses::Direct.new(**OPTS)
        e = d.to_enum(:stream, MKV)
        e.next
        exit 0
      RUBY
      expect(output).to include("stops=1")
    end

    it "a close in the block of Direct#stream stops at once; the stream raises ClosedError" do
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

    it "a handler that closes during the block stops at once; during a frame it defers the stop to the end of the frame" do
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
          # the raster of the same frame raises ClosedError: the block does not run, the stop happens at the exit of the
          # frame
          d.stream(MKV) { log << [:block, $stops] }
          exit 3
        rescue Notcurses::ClosedError
          nil
        end
        warn "log=\#{log.inspect} stops=\#{$stops}"
        exit(log == [[:handler, 1], [:block, 1], [:handler, 1]] && $stops == 2 ? 0 : 4)
      RUBY
    end

    it "the block of Direct#stream resumes a Fiber that closes: ClosedError, one stop" do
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

    it "Direct#stream returns self, the value of break, and lets a StopIteration of the block through" do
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

    it "Enumerator on the block of Visual.from_plane: close stops at once" do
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

    # Remaining limit: the block of Visual#stream runs in a C callback, and
    # after the callback the C code still uses the context (ffmpeg.c:513-548)
    it "Enumerator on the block of Visual#stream: the stop stays deferred, the resume completes it" do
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

  # ICH-668: a trap handler that closes the visual during an operation that uses
  # it, and then calls decode, decode_loop or stream, does not make the exit of
  # visual_guard destroy it: the destruction stays at the exit of the outermost
  # operation.
  describe "trap handler that closes the visual and calls decode, decode_loop or stream (ICH-668)" do
    # The handler runs on return from ncvisual_resize_noninterpolative (rotate
    # still has to read the private fields and call put_bytes) or right before
    # ncvisual_blit. ncvisual_destroy with an operation in progress makes the
    # child exit with 6 before it frees the visual: even without the fix the
    # pointer is not used after the release.
    ops = {
      "rotate" => ["def ncvisual_resize_noninterpolative(v, *rest) = super.tap { fire }",
        "v.rotate(Math::PI / 2)", :write],
      "blit" => ["def ncvisual_blit(nc, v, *rest) = (fire; $log << :blit; super)",
        "v.blit(plane: nc.stdplane, blitter: :ascii)", :blit]
    }
    calls = {"decode" => "v.decode", "decode_loop" => "v.decode_loop", "stream" => "v.stream(plane: nc.stdplane)"}
    ops.each do |op, (hook, action, use)|
      calls.each do |name, call|
        it "Visual##{op}: the handler that closes the visual and calls #{name} does not trigger an early ncvisual_destroy" do
          expect_exit(<<~RUBY)
            #{prelude}
            $log = []
            $armed = false
            $watch = false
            def fire
              return unless $armed

              $armed = false
              $watch = true
              Process.kill('USR1', Process.pid) # the handler runs before kill returns
            end
            Notcurses::FFI.singleton_class.prepend(Module.new do
              #{hook}
              def ncvisual_destroy(v)
                if Notcurses::Guard.busy.positive?
                  warn "ncvisual_destroy with an operation in progress: \#{$log.inspect}"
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
                $log << :ran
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

    # Outside an outer operation the destruction stays at the exit of stream, in
    # its thread, even with an operation in progress in another thread: the
    # Guard.run of stream does not count as an outer operation.
    it "Visual#close during Visual#stream destroys the visual on return, even with an operation of another thread" do
      expect_exit(<<~RUBY)
        #{prelude}
        $inside = Queue.new
        $destroyed = {}
        Notcurses::FFI.singleton_class.prepend(Module.new do
          def ncvisual_stream(nc, v, *rest)
            $inside << true
            Thread.handle_interrupt(Object => :never) { sleep 0.3 } # the C call without the GVL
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
        warn "destroyed by \#{at_return.inspect}"
        exit(at_return.equal?(Thread.main) ? 0 : 4)
      RUBY
    end

    # Review of ICH-668 (finding 2): inside another operation of the thread the
    # destruction is queued even if the outer operation does not use the closed
    # visual (decode of v2 in the block of v1.stream, close from another thread
    # during the decoding): it happens at the exit of v1.stream (YARD of close).
    it "Visual#decode in the stream block of another visual: the close from another thread waits for the stream" do
      expect_exit(<<~RUBY)
        #{prelude}
        $inside = Queue.new
        $destroyed = []
        Notcurses::FFI.singleton_class.prepend(Module.new do
          def ncvisual_decode(v)
            return super unless v.address == $v2
            $inside << true
            Thread.handle_interrupt(Object => :never) { sleep 0.3 } # the C call without the GVL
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
        warn "in the block=\#{seen.inspect} after the stream=\#{after}"
        exit(seen == [true, false] && after ? 0 : 4)
      RUBY
    end
  end

  # ICH-682: a close that arrives while an operation uses the visual, from a
  # Fiber or a thread created by the trap handler (whose stack does not have the
  # interrupted run) or from the handler while another thread uses the visual,
  # leaves the destruction to the exit of the operation. The handler runs inside
  # the C call of the operation, before the last use of the pointer;
  # ncvisual_destroy of the target visual with an operation in progress makes
  # the child exit with 6 before it frees the visual.
  describe "trap handler that closes the visual from a new Fiber or thread, or while another thread uses it (ICH-682)" do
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

    # hook and action: the entry of ops; handler: body of the handler; worker:
    # the operation runs in a thread that is not the main one, which sends the
    # signal and waits for the end of the handler.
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
          Process.kill('USR1', Process.pid) # the handler runs in the main thread
          $handled.pop if #{worker} # the worker resumes after the end of the handler
        end
        Notcurses::FFI.singleton_class.prepend(Module.new do
          #{hook}
          def ncvisual_destroy(v)
            if v.address == $target
              if Notcurses::Guard.busy.positive?
                warn "ncvisual_destroy with an operation in progress: \#{$log.inspect}"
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

    # Call in the handler that records whether it succeeded or raised
    # ClosedError.
    def call_body(call)
      "begin; #{call}; $log << :ran; rescue Notcurses::ClosedError; $log << :closed_error; end"
    end

    %w[rotate blit].each do |op|
      calls.each do |name, call|
        it "Visual##{op}: the handler that closes and calls #{name} in a new Fiber does not trigger an early ncvisual_destroy" do
          hook, action, use = ops.fetch(op)
          handler = "v.close\n#{launchers.fetch("Fiber.new { }.resume").call(call_body(call))}"
          expect_exit("EXPECTED = #{[:closed_error, use, :destroy].inspect}\n#{script(hook, action, handler)}")
        end
      end
    end

    launchers.except("Fiber.new { }.resume").each do |launcher, wrap|
      it "Visual#rotate: the handler that closes and calls decode with #{launcher} does not trigger an early ncvisual_destroy" do
        hook, action, = ops.fetch("rotate")
        handler = "v.close\n#{wrap.call(call_body("v.decode"))}"
        expect_exit("EXPECTED = [:closed_error, :write, :destroy]\n#{script(hook, action, handler)}")
      end
    end

    it "Visual#rotate: the handler that closes in a new Fiber does not trigger an early ncvisual_destroy" do
      hook, action, = ops.fetch("rotate")
      expect_exit("EXPECTED = [:write, :destroy]\n#{script(hook, action, "Fiber.new { v.close }.resume")}")
    end

    it "Visual#at: the handler that closes and calls decode in a new Fiber does not trigger an early ncvisual_destroy" do
      hook, action, = ops.fetch("at")
      handler = "v.close\n#{launchers.fetch("Fiber.new { }.resume").call(call_body("v.decode"))}"
      expect_exit("EXPECTED = [:closed_error, :at, :destroy]\n#{script(hook, action, handler)}")
    end

    %w[rotate blit].each do |op|
      it "Visual##{op} in a thread that is not the main one: the close from the handler waits for the end of the operation" do
        hook, action, use = ops.fetch(op)
        expect_exit("EXPECTED = #{[:closed, use, :destroy].inspect}\n" \
                    "#{script(hook, action, "v.close\n$log << :closed", worker: true)}")
      end
    end
  end

  describe "plane or widget closed from a new Fiber or thread of the handler, or from another thread (ICH-725)" do
    # After plane_hooks. $using counts the C calls in progress on a plane: a
    # destructor that starts in the meantime makes the child exit with 6, before
    # the C call. Guard.busy is of no use here: the idle destruction runs inside
    # the Guard.run of the immediate form. $in_use is a block run once inside
    # the first C call; $worker_fire makes a thread that is not the main one
    # send the signal, and that thread resumes after the end of the handler
    # ($handled).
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
          Process.kill('USR1', Process.pid) # the handler runs in the main thread
          $handled.pop
        end
        yield
      ensure
        $using -= 1
      end
      def early!(what)
        return unless $using.positive?

        warn "\#{what} with a C call in progress on a plane: \#{$log.inspect}"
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

    # dims of the main thread interrupted before the C call: the destructor
    # comes after the C call, once, and until then the object appears open
    targets.each do |name, (setup, close, dims, destroy)|
      launchers.each do |launcher, wrap|
        it "#{name} from the handler with #{launcher}: the destruction happens after the interrupted operation" do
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
            $log.clear # the creation of the planes already calls ncplane_dim_yx
            $armed = :dim
            dims = target.dims
            begin
              target.dims
              warn "no ClosedError: log=\#{$log.inspect}"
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
      it "Visual#blit(plane:) interrupted: Plane#close from the handler with #{launcher} waits for the end of the blit" do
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

      it "handler { target.close } plus #{launcher} that closes again: only one destruction" do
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

      # the idle request does not overtake the one of the handler (ICH-540)
      it "handler { bar.close; #{launcher} with parent.family_destroy }: no error, the widget and then the family" do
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
        expect(output).not_to include("deferred close failed")
      end

      ["#{wrap.call("target.close")}; nc.close", "nc.close; #{wrap.call("target.close")}"].each do |handler|
        it "handler { #{handler} }: no ncplane_destroy after the stop, one stop" do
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
      it "#{name} from the handler while a thread that is not the main one uses the plane: it waits for the end of the operation" do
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

      it "#{name} from a thread that is not the main one during an operation of the main one: it returns with the object open" do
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

    # An asynchronous exception on return from the C destructor: the wrapper
    # already appears closed, and the job left in the queue does not call the
    # destructor a second time (the second call makes the child exit with 6,
    # before the C call)
    {
      "Plane#close" => ["target.close", :ncplane_destroy],
      "Plane#family_destroy" => ["target.family_destroy", :ncplane_family_destroy]
    }.each do |name, (close, destroy)|
      it "idle #{name} interrupted on return from the C destructor: no second destruction" do
        expect_exit(<<~RUBY)
          #{prelude}
          #{plane_hooks}
          $calls = 0
          Notcurses::FFI.singleton_class.prepend(Module.new do
            def #{destroy}(p)
              if (($calls += 1) > 1)
                warn "second call of #{destroy}"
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

    # the error of the last call of later does not leave in the queue an idle
    # job that can already run
    it "handler { family_destroy with an open widget; Fiber.new { other.close }.resume }: the other plane closes" do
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

    # the two queues respect the order of the requests: the widget, requested
    # first as an idle job, then the family, requested by the handler
    launchers.each do |launcher, wrap|
      it "handler { #{launcher} with bar.close; parent.family_destroy }: no error, the widget and then the family" do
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
        expect(output).not_to include("deferred close failed")
      end

      # three requests that alternate between the two queues, and a repeated
      # close: the order stays the one of the requests (second review of PR #78)
      {
        "other.close; #{launcher} with bar.close; parent.family_destroy" =>
          ["other.close", wrap.call("bar.close"), "parent.family_destroy"],
        "#{launcher} with bar.close; parent.family_destroy; bar.close again" =>
          [wrap.call("bar.close"), "parent.family_destroy", wrap.call("bar.close")]
      }.each do |title, calls|
        it "handler { #{title} }: no error, the widget and then the family" do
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
          expect(output).not_to include("deferred close failed")
        end
      end
    end

    # An asynchronous exception during the cleanup of the wrappers, after the C
    # destructor: the wrappers are already closed, and the job left in the queue
    # does not ask the C code for more work (second review of PR #78)
    it "idle Plane#family_destroy interrupted during the cleanup of the wrappers: the whole family is closed" do
      expect_exit(<<~RUBY)
        #{prelude}
        #{plane_hooks}
        $calls = 0
        $cut = false
        Notcurses::FFI.singleton_class.prepend(Module.new do
          def ncplane_family_destroy(p)
            if (($calls += 1) > 1)
              warn "second call of ncplane_family_destroy"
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
        # before another operation, and without at_exit: with a wrapper left open the queued job would ask the C code
        # for the descendants of a freed plane (rule 11)
        exit!(4) unless interrupted && closed.all?
        nc.stdplane.dims
        nc.stdplane.dims
        nc.close
        exit($calls == 1 ? 0 : 4)
      RUBY
    end

    # An asynchronous exception before the C destructor, while family_destroy
    # marks the descendants closed: the C code has not started, no wrapper stays
    # closed on a live plane, and the repeated destruction closes the whole
    # family and cleans the registry (third review of PR #78)
    {
      "called directly" => ["target.family_destroy", "target.family_destroy"],
      "run when idle" => [<<~CALL.chomp, "nc.stdplane.dims"]
        trap('USR1') { Fiber.new { target.family_destroy }.resume }
        $armed = :dim
        nc.stdplane.dims
      CALL
    }.each do |how, (first, again)|
      it "Plane#family_destroy #{how}, interrupted before the C destructor: the descendants stay open" do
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

    # Limit written in the YARD of Plane#family_destroy: with another thread
    # inside an operation, the close of the widget requested first by a new
    # Fiber waits for that thread, the destruction requested by the handler does
    # not (ICH-540)
    it "handler { new Fiber with bar.close; parent.family_destroy } with another thread in an operation: PlaneError" do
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
        parent.family_destroy # the advice of the YARD: repeat the destruction
        warn "err=\#{err&.message} during=\#{during.inspect} idle=\#{idle.inspect}"
        ok = err && during == [false, false] && idle == [true, false] && parent.closed?
        nc.close
        exit(ok ? 0 : 4)
      RUBY
    end

    it "idle Plane#close interrupted during the cleanup of the wrapper: a borrowed plane is already closed" do
      expect_exit(<<~RUBY)
        #{prelude}
        #{plane_hooks}
        $calls = 0
        $cut = false
        Notcurses::FFI.singleton_class.prepend(Module.new do
          def ncplane_destroy(p)
            if (($calls += 1) > 1)
              warn "second call of ncplane_destroy"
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

    it "Context#drop_planes from the handler in a new Fiber raises ContextError and destroys nothing" do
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
        warn "error: \#{err&.message} log=\#{$log.inspect}"
        ok = err && dims == [2, 3] && target.dims == [2, 3] && !$log.include?(:ncplane_destroy)
        # the advice of the message: the handler records the request, drop_planes runs after the operation
        want = false
        trap('USR1') { Fiber.new { want = true }.resume }
        $armed = :dim
        target.dims
        nc.drop_planes if want
        exit(ok && want && target.closed? ? 0 : 4)
      RUBY
    end

    it "Context#drop_planes from a thread that is not the main one with an operation in progress elsewhere does not raise, as before" do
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

    # the deferred branch does not enter Guard.run: there it would wait for the
    # gate of the main thread, which is stopped in the join
    it "Plane#family_destroy from the handler with Thread.new { }.join during the write without the GVL does not hang" do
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

    # the checks that do not touch the C code raise at once in the code that
    # asks; the error of the destruction run when idle is a warning, it does not
    # leave the operation that empties the queue
    it "family_destroy from a thread that is not the main one: the plane that is not owned raises at once, the open widget gives a warning" do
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
      expect(output).to include("deferred close failed").and include("open widget")
    end
  end
end
