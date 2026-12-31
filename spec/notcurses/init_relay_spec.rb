# frozen_string_literal: true

require "io/console"
require "pty"
require_relative "../support/nc_helpers"

# ICH-820: the relay of the replies of the terminal, without notcurses. In place
# of fd 0 there is an fd on a test pty. The real init, in a child process, is in
# spec/integration/init_relay_spec.rb.
RSpec.describe "InitRelay", if: RUBY_PLATFORM.include?("linux") do
  let(:relay_class) { Notcurses.const_get(:InitRelay) }

  describe ".unit_size" do
    {
      "" => nil, "a" => 1, "abc\e[A" => 3, "x" * 3000 => 1024,
      "\e" => nil, "\e\e[A" => 1, "\eq" => 2,
      "\e[" => nil, "\e[A" => 3, "\e[5;7R" => 6, "\e[?62;22" => nil, "\e[?62;22cz" => 9, "\e[5;\e[A" => 4,
      "\eO" => nil, "\eOP" => 3, "\eO\e[A" => 2,
      "\e]" => nil, "\e]4;1;rgb:0/0/0" => nil, "\e]4;1;rgb:0/0/0\e" => nil, "\e]4;1;rgb:0/0/0\e\\z" => 17,
      "\e]4;1;rgb:0/0/0\az" => 16, "\e]4;1\e[A" => 5,
      "\eP>|kitty(0.51)\e\\" => 17, "\e_Gi=1;OK\e\\" => 11
    }.each do |buf, size|
      shown = (buf.size > 40) ? "#{buf.size} characters" : buf.inspect
      it "#{shown}: #{size.inspect}" do
        expect(relay_class.unit_size(buf.b)).to eq(size)
      end
    end
  end

  # The join of the thread is the only wait of mark_closed!: a Ctrl-C there must not leave the registry busy, nor the
  # thread without the request to stop (at the exit Ruby would wait for it forever).
  {
    "Context" => NcHelpers::CONTEXT_OPTIONS,
    "Direct" => {output: "/dev/null", termtype: "xterm-256color", drain_input: true}
  }.each do |name, options|
    it "#{name}#close interrupted while it waits for the thread has already freed the registry and stopped the thread" do
      nc = Notcurses.const_get(name).new(**options)
      steps = []
      relay = instance_double(relay_class)
      allow(relay).to receive(:stop) { steps << [:stop, Notcurses.active_context] }
      allow(relay).to receive(:close) do
        steps << [:close, Notcurses.active_context]
        raise Interrupt
      end
      nc.instance_variable_set(:@init_relay, relay)
      expect { nc.close }.to raise_error(Interrupt)
      expect(steps).to eq([[:stop, nc], [:close, nil]])
      expect(nc.closed?).to be(true)
    end
  end

  describe "with a test pty" do
    # the terminal: what is written to @keyboard reaches @tty; @fd takes the place of fd 0
    around do |example|
      @keyboard, @tty = PTY.open
      @tty.raw!
      @fd = @tty.dup
      example.run
    ensure
      @relay&.finish(false)
      @relay&.close
      [@keyboard, @tty, @fd].each(&:close)
    end

    def start = @relay = relay_class.start(fd: @fd.fileno)

    # what happens while the example reads or waits
    def meanwhile(&) = Thread.new(&) # rubocop:disable ThreadSafety/NewThread

    # A read like the one of notcurses: it waits for the data, then does a single read. nil if no data arrives in the
    # given seconds.
    def read_once(seconds = 2) = IO.select([@fd], nil, nil, seconds) && @fd.readpartial(8192)

    # Reads up to size bytes
    def read_all(size)
      chunks = []
      while chunks.sum(&:bytesize) < size && (data = read_once)
        chunks << data
      end
      chunks
    end

    # true if data ends at the end of a sequence
    def whole?(data)
      rest = data.b
      while (size = relay_class.unit_size(rest))
        rest.slice!(0, size)
      end
      rest.empty?
    end

    def relay_threads = Thread.list.select { |t| t.name == "notcurses-relay" }

    it "passes the same bytes in the same order, and each read ends with a whole sequence" do
      replies = "\e[5;7Rq\e\e[A" + (0...80).map { |i| "\e]4;#{i};rgb:d7d7/afaf/d7d7\e\\" }.join + "\e_Gi=1;OK\e\\\e[?62;22c"
      [1, 2, 3].each do |seed|
        random = Random.new(seed)
        start
        pieces = replies.dup
        typist = meanwhile { @keyboard.write(pieces.slice!(0, random.rand(1..60))) && sleep(0.0005) until pieces.empty? }
        chunks = read_all(replies.bytesize)
        typist.join
        expect(chunks.join).to eq(replies)
        expect(chunks.reject { |data| whole?(data) }).to eq([])
        @relay.finish(true)
        @relay.close
      end
    end

    it "splits a burst of sequences into writes of at most 1024 bytes" do
      start
      sizes = []
      allow(@relay.instance_variable_get(:@master)).to receive(:write_nonblock).and_wrap_original do |write, data, **opts|
        sizes << data.bytesize
        write.call(data, **opts)
      end
      burst = "\e]4;200;rgb:d7d7/afaf/d7d7\e\\" * 100
      @keyboard.write(burst)
      expect(read_all(burst.bytesize).join).to eq(burst)
      expect(sizes.max).to be_between(900, 1024)
    end

    it "a lone Esc passes after 50 ms; a longer incomplete sequence waits for its rest" do
      start
      @keyboard.write("\e")
      expect(read_once(0.02)).to be_nil
      expect(read_once).to eq("\e")
      @keyboard.write("\e]4;1")
      expect(read_once(0.15)).to be_nil
      @keyboard.write(";rgb:0/0/0\a")
      expect(read_once).to eq("\e]4;1;rgb:0/0/0\a")
    end

    it "finish(true) puts the terminal back, passes the sequence that has started and wakes up the reader waiting on the pty" do
      @fd.close_on_exec = true
      start
      expect(File.readlink("/proc/self/fd/#{@fd.fileno}")).not_to eq(@tty.path)
      # a wait that started before the swap, like the ppoll of notcurses
      waiter = meanwhile { read_once(5) }
      sleep 0.01 until waiter.stop?
      @keyboard.write("\e[5;")
      sleep 0.02
      rest = meanwhile do
        sleep 0.01 # after the start of finish
        @keyboard.write("7R")
      end
      @relay.finish(true)
      rest.join
      expect(waiter.value).to eq("\e[5;7R")
      expect(File.readlink("/proc/self/fd/#{@fd.fileno}")).to eq(@tty.path)
      expect(@fd.close_on_exec?).to be(true)

      late = meanwhile { read_once(5) }
      @keyboard.write("x")
      expect(late.value).to eq("x")
      # once the waiting reader has left the pty, the thread finishes by itself, without close
      expect(relay_threads.map { |t| t.join(2) }).to all(be_a(Thread))
    end

    it "finish(true) waits for a late reader: the bytes in the pty are not lost" do
      start
      @keyboard.write("ab")
      late = meanwhile do
        sleep 0.8
        read_once(0.5)
      end
      @relay.finish(true)
      expect(late.value).to eq("ab")
    end

    it "leaves O_NONBLOCK on the terminal as the init left it" do
      [true, false].each do |nonblock|
        start
        IO.for_fd(@fd.fileno, autoclose: false).nonblock = nonblock
        @relay.finish(true)
        @relay.close
        expect(@tty.nonblock?).to be(nonblock)
      end
    end

    it "after a failed init it discards the rest of the sequence that has started, not what comes after it" do
      start
      @keyboard.write("\e]4;1;rgb:0")
      sleep 0.02
      @relay.finish(false)
      @keyboard.write("/0/0\e\\")
      @relay.close
      @keyboard.write("x")
      expect(read_once).to eq("x")
    end

    # ICH-886: a late error of the init discards the input (TCSAFLUSH, notcurses.c:147), also between the select of the
    # relay and its read. The path is the one of Util.tty_reopen_path; :real = the terminal is reopened.
    {
      "with the terminal reopened" => :real,
      "with a terminal that has no path to reopen it" => nil,
      "with a terminal that the process cannot open" => "/proc/self/fd/none"
    }.each do |name, path|
      describe name do
        before { allow(Notcurses::Util).to receive(:tty_reopen_path).and_return(path) unless path == :real }

        # Starts the relay; its first select sees a key, which is discarded before the read.
        def start_and_discard_a_key
          discarded = false
          allow(IO).to receive(:select).and_wrap_original do |select, *args|
            ready = select.call(*args)
            if !discarded && Thread.current.name == "notcurses-relay"
              @tty.iflush
              discarded = true
            end
            ready
          end
          start
          @keyboard.write("a")
          200.times { discarded ? break : sleep(0.01) } # without a relay (start gives nil) the example fails in 2 seconds
          expect(discarded).to be(true)
        end

        it "finish and close return if the input seen by the select is gone" do
          start_and_discard_a_key
          closing = meanwhile do
            @relay.finish(false)
            @relay.close
          end
          expect(closing.join(2)).to be_a(Thread)
        ensure
          @keyboard.write("z") # a read that waits ends here, and does not stop the suite
          closing&.join
        end

        it "passes what comes after the input that is gone" do
          start_and_discard_a_key
          @keyboard.write("\e[5;7R")
          expect(read_once).to eq("\e[5;7R")
        end

        # stdin and stdout of a terminal share the open file, and so the flag
        it "has O_NONBLOCK of the terminal #{(path == :real) ? "off also" : "on only"} during the read" do
          start
          during = []
          allow(@relay.instance_variable_get(:@input)).to receive(:read_nonblock).and_wrap_original do |read, *args|
            during << @tty.nonblock?
            read.call(*args)
          end
          @keyboard.write("a")
          expect(read_once).to eq("a")
          expect([during, @tty.nonblock?]).to eq([[path != :real], false])
        end
      end
    end

    it "a child process does not inherit the fds of the relay" do
      start
      # the terminal, its reopened copy, the pty and the pipe. By number: to describe a failure RSpec would read an open IO
      # to its end
      flags = @relay.instance_variable_get(:@ios).to_h { |io| [io.fileno, io.close_on_exec?] }
      expect(flags.values).to eq([true] * 6)
    end

    # ICH-874: after a late error of the init notcurses leaves its input thread, which would read what comes to fd 0
    describe "after a failed init, with the reader that notcurses leaves" do
      # in.c:1973, before the start of the input thread
      def nonblock!
        IO.for_fd(@fd.fileno, autoclose: false).nonblock = true
      end

      def seconds_of_finish
        start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        @relay.finish(false)
        Process.clock_gettime(Process::CLOCK_MONOTONIC) - start
      end

      it "gives it the end of the input before the terminal is back, with its flags" do
        start
        nonblock!
        @keyboard.write("\e[?62;22c")
        expect(read_once).to eq("\e[?62;22c")
        reader = meanwhile do
          read_once(5)
        rescue EOFError
          :eof
        end
        sleep 0.01 until reader.stop?
        @relay.finish(false)
        expect(reader.value).to eq(:eof)
        expect(File.readlink("/proc/self/fd/#{@fd.fileno}")).to eq(@tty.path)
        expect(@tty.nonblock?).to be(false)
        @keyboard.write("x")
        expect(read_once).to eq("x")
      end

      it "gives it the end of the input also if a key has just arrived, and the reader has not read it yet" do
        start
        nonblock!
        @keyboard.write("\e[?62;22c")
        expect(read_once).to eq("\e[?62;22c")
        @keyboard.write("x")
        expect(IO.select([@fd], nil, nil, 2)).not_to be_nil
        reads = []
        # the reader has its turn while the relay waits
        allow(@relay).to receive(:sleep) { reads << @fd.read_nonblock(10, exception: false) }
        @relay.finish(false)
        expect(reads).to eq(["x", nil]) # nil: end of the input
      end

      # the wait for a reader has a limit of 5 seconds
      it "does not wait if the terminal has not answered: the reader has never started" do
        start
        nonblock!
        expect(seconds_of_finish).to be < 2
      end

      it "does not wait if nobody has read the answers: the reader has not started" do
        start
        nonblock!
        @keyboard.write("\e[?62;22c")
        expect(IO.select([@fd], nil, nil, 2)).not_to be_nil
        expect(seconds_of_finish).to be < 2
      end

      it "does not wait if O_NONBLOCK is off: notcurses has stopped the reader" do
        start
        @keyboard.write("\e[?62;22c")
        expect(read_once).to eq("\e[?62;22c")
        expect(seconds_of_finish).to be < 2
      end
    end

    it "close and stop can be repeated, and leave no fd and no thread" do
      fds = NcHelpers.open_fd_count
      start
      @relay.finish(true)
      2.times { @relay.close }
      @relay.stop
      expect([NcHelpers.open_fd_count, relay_threads]).to eq([fds, []])
    end

    it "stop does not raise while the thread, finished by itself, closes its fds" do
      start
      @relay.finish(true)
      stop_w = @relay.instance_variable_get(:@stop_w)
      [Errno::EPIPE, IOError].each do |error|
        allow(stop_w).to receive(:write_nonblock).and_raise(error)
        expect { @relay.stop }.not_to raise_error
      end
    end

    it "in a child of a fork stop does not write to the pipe shared with the parent" do
      start
      allow(Process).to receive(:pid).and_return(Process.pid + 1)
      @relay.stop
      allow(Process).to receive(:pid).and_call_original
      sleep 0.02
      @keyboard.write("x")
      expect(read_once).to eq("x") # the pump of the parent is still running
    end

    it "in a child of a fork close closes the copies of the fds, without waiting for the thread of the parent" do
      start
      pid = fork do
        @relay.close
        exit!(@relay.instance_variable_get(:@ios).count { |io| !io.closed? })
      ensure
        exit!(99) # an exception: without the at_exit hooks of rspec
      end
      expect(Process.wait2(pid).last.exitstatus).to eq(0)
      @keyboard.write("x")
      expect(read_once).to eq("x") # the pump of the parent is still running
    end

    it "after finish, if nobody waits on the pty, the thread finishes by itself" do
      start
      @relay.finish(true)
      expect(relay_threads.map { |t| t.join(2) }).to all(be_a(Thread))
    end

    it "around returns the pointer of the init; with NULL or with an exception the init has failed" do
      relay = instance_double(relay_class, finish: nil)
      pointer = FFI::Pointer.new(8)
      expect(relay_class.around(relay) { pointer }).to equal(pointer)
      expect(relay_class.around(nil) { pointer }).to equal(pointer)
      relay_class.around(relay) { FFI::Pointer::NULL }
      expect { relay_class.around(relay) { raise "init" } }.to raise_error("init")
      expect(relay).to have_received(:finish).with(true).once
      expect(relay).to have_received(:finish).with(false).twice
    end

    describe "if it cannot be set up, start returns nil and changes nothing" do
      def expect_untouched
        fds = NcHelpers.open_fd_count
        expect(start).to be_nil
        expect([NcHelpers.open_fd_count, relay_threads]).to eq([fds, []])
        expect(File.readlink("/proc/self/fd/#{@fd.fileno}")).to eq(@tty.path)
        @keyboard.write("x")
        expect(read_once).to eq("x")
      end

      it "without a free pty (Ruby raises RuntimeError)" do
        allow(PTY).to receive(:open).and_raise(RuntimeError, "can't get Master/Slave device")
        expect_untouched
      end

      it "without a free pipe" do
        allow(IO).to receive(:pipe).and_raise(Errno::EMFILE)
        expect_untouched
      end

      it "if dup2 fails" do
        allow(Notcurses::FFI).to receive(:dup2).and_return(-1)
        expect_untouched
      end

      it "outside Linux and MRI" do
        allow(relay_class).to receive(:supported?).and_return(false)
        expect_untouched
      end

      it "with an fd that is not a terminal, or is closed" do
        reader, writer = IO.pipe
        expect(relay_class.start(fd: reader.fileno)).to be_nil
        closed = reader.fileno
        [reader, writer].each(&:close)
        expect(relay_class.start(fd: closed)).to be_nil
      end
    end

    it "finish does not raise if the swap fails: the pointer of the init is not lost" do
      start
      allow(Notcurses::FFI).to receive(:dup2).and_return(-1)
      expect { @relay.finish(true) }.not_to raise_error
      allow(Notcurses::FFI).to receive(:dup2).and_call_original
      expect(relay_threads.map { |t| t.join(1) }).to all(be_a(Thread))
    end
  end
end
