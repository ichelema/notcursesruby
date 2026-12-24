# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require "json"
require "tempfile"
require "timeout"
require_relative "../support/nc_helpers"

RSpec.describe Notcurses::FdPlane do
  # each example uses threads: a hang of the wrapper must not stop the suite
  around { |example| Timeout.timeout(20) { example.run } }

  def open_fds = NcHelpers.open_fd_count

  def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

  # Queue#pop with a limit (Queue#pop(timeout:) requires Ruby 3.2).
  def pop(queue, seconds = 5) = Timeout.timeout(seconds) { queue.pop }

  # Waits until the block returns a truthy value.
  def wait_until(seconds = 5)
    deadline = now + seconds
    until yield
      raise "condition not reached in time" if now > deadline

      sleep 0.01
    end
  end

  describe "with a shared context" do
    include_context "with a notcurses context"

    let(:plane) { nc.stdplane.create_child(rows: 5, cols: 40) }

    after { plane.close }

    it "passes the bytes to the block in the reader thread and calls on_done: at end of file" do
      reader, writer = IO.pipe
      events = Queue.new
      done = ->(f, error) { events << [:done, f, error] }
      fdp = described_class.new(plane, reader, on_done: done) do |f, bytes|
        events << [:data, f, bytes, Thread.current == Thread.main]
        f.plane.putstr(bytes)
      end
      expect(plane).to be_scrolling
      expect(fdp.plane).to equal(plane)
      expect(fdp.context).to equal(nc)
      expect(fdp.to_ptr.address).to eq(plane.address)
      writer.write("abc")
      kind, obj, bytes, main = pop(events)
      expect([kind, obj, bytes, bytes.encoding, main]).to eq([:data, fdp, "abc", Encoding::BINARY, false])
      writer.write("def\n")
      expect(pop(events)[2]).to eq("def\n")
      expect(fdp).not_to be_done
      writer.close
      expect(pop(events)).to eq([:done, fdp, nil])
      wait_until { fdp.done? }
      expect(plane.contents(rows: 1)).to start_with("abcdef")
      expect(fdp.close).to be_nil
      expect(reader).to be_closed # the IO goes to the FdPlane, like the fd in ncfdplane_destroy
    end

    it "accepts on_data: instead of the block and uses it with open" do
      reader, writer = IO.pipe
      seen = Queue.new
      kept = nil
      result = described_class.open(plane, reader, on_data: ->(_f, bytes) { seen << bytes }) do |fdp|
        kept = fdp
        writer.write("x")
        pop(seen)
      end
      expect(result).to eq("x")
      expect(kept).to be_closed
      expect(reader).to be_closed
      writer.close
    end

    it "validates the arguments before it starts the thread" do
      reader, writer = IO.pipe
      noop = ->(*) {}
      expect { described_class.new(plane, reader) }.to raise_error(ArgumentError, /block/)
      expect { described_class.new(plane, reader, on_data: noop) { nil } }.to raise_error(ArgumentError, /not both/)
      expect { described_class.new(plane, reader, on_data: 42) }.to raise_error(TypeError)
      expect { described_class.new(plane, reader, on_done: "fine") { nil } }.to raise_error(TypeError)
      expect { described_class.new(plane, 0) { nil } }.to raise_error(TypeError)
      expect { described_class.new(plane, reader, follow: "yes") { nil } }.to raise_error(TypeError)
      expect { described_class.new(:plane, reader) { nil } }.to raise_error(TypeError)
      closed = plane.create_child(rows: 1, cols: 1)
      closed.close
      expect { described_class.new(closed, reader) { nil } }.to raise_error(Notcurses::ClosedError)
      writer.close
      reader.close
      expect { described_class.new(plane, reader) { nil } }.to raise_error(ArgumentError, /closed/)
    end

    # ICH-789: io.is_a?(IO), plane.is_a?(Plane), data.nil?/on_done.nil? and class in the messages are code of the
    # argument; the pointer of the plane is read with Util.ptr_of.
    it "rejects an io and a plane that claim to be an IO or a Plane without calling their methods" do
      liar = NcHelpers::Hostile.new(is_a?: true)
      expect { described_class.new(plane, liar) { nil } }
        .to raise_error(TypeError, "io must be an IO, not NcHelpers::Hostile")
      expect(liar.calls).to be_empty
      reader, writer = IO.pipe
      expect { described_class.new(liar, reader) { nil } }
        .to raise_error(TypeError, "plane must be Notcurses::Plane, not NcHelpers::Hostile")
      expect(liar.calls).to be_empty
    ensure
      writer&.close
      reader&.close
    end

    it "callbacks does not call nil? of on_data: and on_done: before respond_to?(:call)" do
      data = NcHelpers::Hostile.new(nil?: true, respond_to?: false)
      expect { described_class.new(plane, :io, on_data: data) }
        .to raise_error(TypeError, "on_data: must be an object that responds to call, not NcHelpers::Hostile")
      expect(data.calls).to eq([:respond_to?])
      done = NcHelpers::Hostile.new(nil?: true, respond_to?: false)
      expect { described_class.new(plane, :io, on_done: done) { nil } }
        .to raise_error(TypeError, "on_done: must be an object that responds to call, not NcHelpers::Hostile")
      expect(done.calls).to eq([:respond_to?])
    end

    # ICH-789: start! enabled scrolling with plane.scrolling = true, which called to_ptr of the received plane (and
    # closed? via Resource#to_ptr): a redefined to_ptr ran, and could close the plane before the C call. Now the C call
    # uses the pointer of Util.ptr_of.
    it "new does not call to_ptr or closed? redefined on the plane" do
      reader, writer = IO.pipe
      calls = []
      plane.instance_variable_set(:@user_calls, calls)
      plane.singleton_class.module_eval(<<~RUBY, __FILE__, __LINE__ + 1)
        def to_ptr(...)
          @user_calls << :to_ptr
          super
        end

        def closed?(...)
          @user_calls << :closed?
          super
        end
      RUBY
      fdp = described_class.new(plane, reader) { nil }
      begin
        expect(calls).to be_empty
      ensure
        fdp.close
      end
    ensure
      writer&.close
      reader&.close unless reader&.closed?
    end

    it "with follow: reads again after the end of the file without consuming CPU" do
      file = Tempfile.new("fdplane")
      file.write("a")
      file.flush
      seen = Queue.new
      dones = Queue.new
      on_done = ->(*) { dones << :done }
      source = File.open(file.path)
      fdp = described_class.new(plane, source, follow: true, on_done: on_done) { |_f, bytes| seen << bytes }
      expect(pop(seen)).to eq("a")
      cpu = Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID)
      sleep 0.5
      expect(Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID) - cpu).to be < 0.2 # the C code: 100% CPU
      file.write("b")
      file.flush
      expect(pop(seen)).to eq("b")
      expect(dones).to be_empty
      expect(fdp).not_to be_done
      started = now
      fdp.close
      expect(now - started).to be < 1
    ensure
      file&.close!
    end

    it "a read error reaches on_done: and ends the reading" do
      reader, writer = IO.pipe
      done = Queue.new
      fdp = described_class.new(plane, writer, on_done: ->(_f, error) { done << error }) { nil } # write-only IO
      expect(pop(done)).to be_a(IOError)
      wait_until { fdp.done? }
      fdp.close
      expect(writer).to be_closed
      reader.close
    end

    it "close immediately stops a thread that waits for data and closes all the fds" do
      before = open_fds
      reader, writer = IO.pipe
      fdp = described_class.new(plane, reader) { nil }
      sleep 0.1
      started = now
      expect(fdp.close).to be_nil
      expect(now - started).to be < 1
      writer.close
      expect(open_fds).to eq(before)
    end

    it "close interrupts a block that waits" do
      reader, writer = IO.pipe
      inside = Queue.new
      fdp = described_class.new(plane, reader) do |_f, _bytes|
        inside << true
        sleep 30
      end
      writer.write("x")
      pop(inside)
      started = now
      fdp.close
      expect(now - started).to be < 1
      writer.close
    end

    it "close does not interrupt the block in the middle of a computation (only at its waits)" do
      reader, writer = IO.pipe
      inside = Queue.new
      finished = Queue.new
      fdp = described_class.new(plane, reader) do |_f, _bytes|
        inside << true
        t = now
        nil while now - t < 0.3 # like a sequence of wrapper calls: no waits
        finished << true
      end
      writer.write("x")
      pop(inside)
      fdp.close
      expect(finished.size).to eq(1)
      writer.close
    end

    it "close waits for the block in progress, which can still use the FdPlane" do
      reader, writer = IO.pipe
      inside = Queue.new
      seen = []
      fdp = described_class.new(plane, reader) do |f, _bytes|
        inside << true
        deadline = now + 5
        # the kill of close stays pending until the first wait of the block: Thread.pass does not deliver it (the text
        # checks of Plane#putstr and #puttext also deliver it: see the specs of ICH-227)
        Thread.pass until Thread.pending_interrupt? || now > deadline
        seen << f.plane
      end
      writer.write("x")
      pop(inside)
      expect { fdp.close }.not_to raise_error
      expect(seen).to eq([plane])
      expect(fdp).to be_closed
    ensure
      writer&.close
    end

    it "close from the block does not wait for itself and leaves the object closed" do
      reader, writer = IO.pipe
      events = Queue.new
      fdp = described_class.new(plane, reader) do |f, _bytes|
        events << f.close
        events << (begin; f.plane; rescue Notcurses::ClosedError => e; e; end)
      end
      writer.write("x")
      expect(pop(events)).to be_nil
      expect(pop(events)).to be_a(Notcurses::ClosedError)
      expect(fdp).to be_closed
      expect(reader).to be_closed
      writer.close
    end

    it "an exception in the block stops the reading and is raised again by close, once" do
      reader, writer = IO.pipe
      dones = Queue.new
      fdp = described_class.new(plane, reader, on_done: ->(*) { dones << :done }) do |_f, bytes|
        raise ArgumentError, "boom #{bytes}"
      end
      writer.write("z")
      wait_until { fdp.done? }
      writer.close
      expect { fdp.close }.to raise_error(ArgumentError, "boom z")
      expect(fdp).to be_closed
      expect(fdp.close).to be_nil
      expect(dones).to be_empty
      expect(reader).to be_closed
    end

    it "the block always runs in the blocking Fiber of the reader thread: Util.guard does not create Fibers (ICH-604)" do
      reader, writer = IO.pipe
      fibers = Queue.new
      fdp = described_class.new(plane, reader) { |_f, _bytes| fibers << [Fiber.current, Fiber.current.blocking?] }
      writer.write("a")
      first = pop(fibers)
      writer.write("b")
      second = pop(fibers)
      expect(second.first).to equal(first.first)
      expect(first.last).to be_truthy
      writer.close
      fdp.close
    end

    it "an exception in on_done: is raised again by close" do
      reader, writer = IO.pipe
      fdp = described_class.new(plane, reader, on_done: ->(*) { raise "broken end" }) { nil }
      writer.close
      wait_until { fdp.done? }
      expect { fdp.close }.to raise_error(RuntimeError, "broken end")
    end

    it "a plane closed while the thread runs gives ClosedError to the block, without a use-after-free" do
      own = nc.stdplane.create_child(rows: 3, cols: 10)
      reader, writer = IO.pipe
      fdp = described_class.new(own, reader) { |f, bytes| f.plane.putstr(bytes) }
      own.close
      writer.write("x")
      wait_until { fdp.done? }
      writer.close
      expect { fdp.close }.to raise_error(Notcurses::ClosedError)
    end

    it "close is idempotent, destroy is an alias, and after the close the methods raise ClosedError" do
      reader, writer = IO.pipe
      fdp = described_class.new(plane, reader) { nil }
      expect(fdp.destroy).to be_nil
      expect(fdp.close).to be_nil
      expect(fdp).to be_closed
      expect(fdp.inspect).to include("closed")
      expect { fdp.plane }.to raise_error(Notcurses::ClosedError)
      expect { fdp.done? }.to raise_error(Notcurses::ClosedError)
      expect { fdp.to_ptr }.to raise_error(Notcurses::ClosedError)
      expect(plane).not_to be_closed # the plane does not belong to the FdPlane
      writer.close
    end

    it "drop_planes closes it before it destroys the planes, without a hang" do
      reader, writer = IO.pipe
      fdp = described_class.new(plane, reader) { nil }
      sleep 0.05
      started = now
      nc.drop_planes
      expect(now - started).to be < 1
      expect(fdp).to be_closed
      expect(reader).to be_closed
      writer.close
    end

    # ICH-227. For Ruby, the search with a regex on a long text (from Ruby 3.2, from 127 characters) and the split into
    # grapheme clusters (on Ruby 3.1 always) are waits too: there the kill of close arrives even under
    # Thread.handle_interrupt(Object => :on_blocking). putstr and puttext do them all before the first C write: close
    # stops them before they write, never in the middle of the text.
    describe "close during a text method (ICH-227)" do
      texts = {
        "ASCII" => "parola " * 60,
        "accented letters" => "pàrola " * 60,
        "combining marks" => "cafe\u{301} " * 60,
        "flags and ZWJ emoji" => "\u{1F1EE}\u{1F1F9} \u{1F468}\u{200D}\u{1F469} " * 20
      }.freeze
      # texts that putstr writes in several pieces, that is with several C calls: lines, long EGCs, ZWJ sequences
      pieces = {
        "lines with accented letters" => "riga é\n" * 20,
        "lines with combining marks" => "cafe\u{301}\n" * 20,
        "flags and ZWJ emoji" => texts["flags and ZWJ emoji"]
      }.freeze

      # A plane like that of an FdPlane (scrolling is on), closed at the end of the block. With page: the block receives
      # that plane, which still belongs to the code that created it.
      def with_page(rows, page: nil)
        own = nc.stdplane.create_child(rows: rows, cols: 100) unless page
        own&.scrolling = true
        yield(page || own)
      ensure
        own&.close
      end

      # The content of the plane after the whole write, done by the thread of the spec.
      def whole(rows = 30)
        with_page(rows) do |page|
          yield page
          page.contents
        end
      end

      # In the reader thread: waits until close sends the kill. Thread.pass does not deliver it.
      # @return [Boolean] true if the kill is pending
      def await_kill
        deadline = now + 5
        Thread.pass until Thread.pending_interrupt? || now > deadline
        Thread.pending_interrupt?
      end

      # Runs the block in the reader thread of an FdPlane, on a new plane or on page, and calls close when ready
      # receives a value.
      # @return [String] the content of the plane after close
      def contents_after_close(rows, ready, page: nil)
        with_page(rows, page: page) do |target|
          reader, writer = IO.pipe
          fdp = described_class.new(target, reader) { |f, _bytes| yield f.plane }
          begin
            writer.write("x")
            pop(ready)
          ensure
            # even if the wait for ready times out: the reader stops before with_page closes the plane
            fdp.close
          end
          target.contents
        ensure
          writer&.close
        end
      end

      # Runs the block in the reader thread of an FdPlane, with the kill of close already pending.
      # @return [Array(String, Boolean)] the content of the plane after close; true if the kill was pending
      def close_before(rows = 30)
        inside = Queue.new
        pending = nil
        contents = contents_after_close(rows, inside) do |plane|
          inside << true
          pending = await_kill
          yield plane
        end
        [contents, pending]
      end

      # Like close_before, but the kill arrives after the first C write of the block: the stub stops the reader thread
      # right after the first successful ncplane_putegc_yx on the plane, that is after the first EGC of the text, until
      # close has sent the kill. The Ruby loop of FFI.ncplane_putstr_yx (inline_reimpl.rb) writes the rest of the first
      # piece, one ncplane_putegc_yx per EGC, with the kill already pending.
      def close_after_first_write(rows = 30, page: nil)
        first_write = Queue.new
        target = pending = nil
        allow(Notcurses::FFI).to receive(:ncplane_putegc_yx).and_wrap_original do |original, *args|
          rc = original.call(*args)
          if pending.nil? && !rc.negative? && args.first.address == target
            first_write << true
            pending = await_kill
          end
          rc
        end
        contents = contents_after_close(rows, first_write, page: page) do |plane|
          target = plane.to_ptr.address
          yield plane
        end
        [contents, pending]
      end

      %i[putstr puttext].each do |method|
        it "#{method} with the kill of close already pending writes the whole text or nothing" do
          texts.each do |name, text|
            write = ->(p) { p.public_send(method, text) }
            contents, pending = close_before(&write)
            expect(pending).to be(true), name
            expect(["", whole(&write)]).to include(contents), name
          end
        end

        it "#{method} inside Thread.handle_interrupt(Object => :never) writes the whole text even with the kill pending" do
          texts.each do |name, text|
            write = ->(p) { p.public_send(method, text) }
            contents, pending = close_before { |p| Thread.handle_interrupt(Object => :never) { write.call(p) } }
            expect(pending).to be(true), name
            expect(contents).to eq(whole(&write)), name
          end
        end
      end

      # with 3 rows the plane scrolls: between one row and the next there is also the scroll
      texts.to_a.product([30, 3]).each do |(name, text), rows|
        it "puttext writes the whole text if the kill arrives after the first C write: #{name}, plane of #{rows} rows" do
          write = ->(p) { p.puttext(text) }
          contents, pending = close_after_first_write(rows, &write)
          expect(pending).to be(true)
          expect(contents).to eq(whole(rows, &write))
        end
      end

      pieces.each do |name, text|
        it "putstr writes the whole text if the kill arrives after the first C write: #{name}" do
          write = ->(p) { p.putstr(text) }
          contents, pending = close_after_first_write(&write)
          expect(pending).to be(true)
          expect(contents).to eq(whole(&write))
        end
      end

      # Targeted review of PR #60, finding N1. A resize callback can bring to 1 column a plane with autogrow too, not
      # only the stdplane that scrolls. write_text! then checks the wide characters again, in the middle of the text: it
      # must not split the text into graphemes again, which for Ruby 3.1 is a wait.
      it "puttext writes the whole text if a resize callback brings the plane to 1 column after the first C write" do
        page = nc.stdplane.create_child(rows: 1, cols: 6, autogrow: true)
        shrunk = false
        child = page.create_child(rows: 1, cols: 1, resize: lambda { |_plane|
          next if shrunk

          shrunk = true
          page.resize(2, 1)
        })
        contents, pending = close_after_first_write(page: page) { |p| p.puttext("a\nb") }
        expect([pending, shrunk]).to eq([true, true])
        expect([contents, page.dims]).to eq(["ab", [2, 1]])
      ensure
        child&.close
        page&.close
      end

      # Review of PR #60, finding 1: documented limit (user decision of 2026-12-05). On a plane with autogrow the C code
      # calls the resize callbacks of the children inside the write, at each growth (scroll_down, notcurses.c:1769-1770;
      # ncplane_resize_internal, notcurses.c:1009; resize_callbacks_children, notcurses.c:807-815). A Ruby callback that
      # waits is a wait of the block: the kill of close arrives there, and skips the rest of scroll_down (the cursor
      # stays on the old row, notcurses.c:1766 and 1771).
      describe "on a plane with autogrow, while the resize callback of a child waits" do
        # The case runs in a child process with a deadline (rule 11): close waits for a thread stopped in a callback,
        # and a regression that hangs it must not stop the suite or affect the examples after it. In the child the block
        # of an FdPlane writes on a plane with autogrow, and the resize callback of a child of the plane waits for gate.
        # NC_MODE chooses the case: limit (close while the callback waits), mask (the write inside
        # Thread.handle_interrupt(Object => :never)), horizontal (like limit, but the block turns scrolling off). The
        # child prints a JSON line with the state of the plane after close.
        def callback_script = <<~'RUBY'
          require 'json'
          require 'notcurses'

          method = ENV.fetch('NC_METHOD').to_sym
          mode = ENV.fetch('NC_MODE')
          wide = mode == 'horizontal'
          Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                                  drain_input: true) do |nc|
            page = nc.stdplane.create_child(rows: wide ? 2 : 1, cols: wide ? 3 : 8, autogrow: true)
            ready = Queue.new
            gate = Queue.new
            reader_thread = nil
            page.create_child(rows: 1, cols: 1, resize: lambda { |_plane|
              reader_thread = Thread.current
              ready << true
              gate.pop
            })
            reader, writer = IO.pipe
            fdp = Notcurses::FdPlane.new(page, reader) do |f, _bytes|
              f.plane.scrolling = false if wide
              write = -> { f.plane.public_send(method, wide ? 'abcdef' : "abc\ndef") }
              mode == 'mask' ? Thread.handle_interrupt(Object => :never) { write.call } : write.call
            end
            writer.write('x')
            ready.pop
            state = {}
            if mode == 'mask'
              closer = Thread.new { fdp.close }
              # gate opens only when close has sent the kill: the reader thread has it pending
              sleep 0.01 until reader_thread.pending_interrupt? || !closer.alive?
              state[:waiting] = closer.join(0.3).nil?
              gate.close
              state[:returned] = !closer.join(5).nil?
            else
              started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
              fdp.close
              state[:close_ms] = ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000).round
              gate.close
            end
            state.merge!(contents: page.contents, dims: page.dims, cursor: page.cursor)
            unless mode == 'mask'
              # a write without coordinates starts from the cursor left by the interruption
              page.putstr('Z')
              state[:after] = page.contents
            end
            puts JSON.generate(state)
          end
        RUBY

        # @return [Hash] the state printed by the child
        def callback_case(method, mode)
          env = {"TERM" => "xterm-256color", "NC_METHOD" => method.to_s, "NC_MODE" => mode}
          out, status, timed_out = NcHelpers.run_child(callback_script, timeout: 10, env: env)
          expect([timed_out, status.exitstatus]).to eq([false, 0]), out
          JSON.parse(out.force_encoding("UTF-8").lines.last)
        end

        %i[putstr puttext].each do |method|
          it "close stops #{method} at the wait of the callback: the text stays written up to there" do
            state = callback_case(method, "limit")
            expect(state["close_ms"]).to be < 1000
            # the plane has already grown and the cursor is at the start of the written row: the write after it covers
            # the row
            expect(state.values_at("contents", "dims", "cursor", "after")).to eq(["abc", [2, 8], [0, 0], "Zbc"])
          end

          # the advice of the YARD docs (rule 22), with its warning: close also waits for the callback
          it "#{method} inside Thread.handle_interrupt(Object => :never) writes everything, and close waits for the callback" do
            state = callback_case(method, "mask")
            expect(state.values_at("waiting", "returned", "contents", "dims")).to eq([true, true, "abcdef", [2, 8]])
          end
        end

        # Targeted review, finding N3: without scrolling, autogrow widens the plane (ncplane_put, notcurses.c:1895-1896)
        # and does not bring the cursor back to the start of the row.
        it "with scrolling turned off by the block the plane grows in width and the cursor stays after the text" do
          state = callback_case(:putstr, "horizontal")
          expect(state.values_at("contents", "dims", "cursor", "after")).to eq(["abc", [2, 4], [0, 3], "abcZ"])
        end
      end
    end
  end

  describe "closing the context" do
    it "Context#close closes an FdPlane that is reading before notcurses_stop" do
      reader, writer = IO.pipe
      fdp = nil
      started = nil
      NcHelpers.open_context do |ctx|
        pl = ctx.stdplane.create_child(rows: 3, cols: 10)
        fdp = described_class.new(pl, reader) { |f, bytes| f.plane.putstr(bytes) }
        writer.write("x")
        started = now
      end
      expect(now - started).to be < 1
      expect(fdp).to be_closed
      expect(reader).to be_closed
      writer.close
    end

    it "Context#close raises the exception of the block again after notcurses_stop" do
      reader, writer = IO.pipe
      ctx = NcHelpers.open_context
      fdp = described_class.new(ctx.stdplane, reader) { raise IndexError, "in the block" }
      writer.write("x")
      wait_until { fdp.done? }
      expect { ctx.close }.to raise_error(IndexError, "in the block")
      expect(ctx).to be_closed
      expect(Notcurses.active_context).to be_nil
      writer.close
    end
  end
end
