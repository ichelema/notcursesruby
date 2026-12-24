# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require "timeout"
require_relative "../support/nc_helpers"

RSpec.describe Notcurses::Subprocess do
  # each example uses processes and threads: a hang of the wrapper must not stop the suite
  around { |example| Timeout.timeout(20) { example.run } }

  def open_fds = NcHelpers.open_fd_count

  def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

  # Queue#pop with a limit (Queue#pop(timeout:) requires Ruby 3.2).
  def pop(queue, seconds = 5) = Timeout.timeout(seconds) { queue.pop }

  def wait_until(seconds = 5)
    deadline = now + seconds
    until yield
      raise "condition not reached in time" if now > deadline

      sleep 0.01
    end
  end

  # true if the process still exists (even as a zombie).
  def process_exists?(pid)
    Process.kill(0, pid)
    true
  rescue Errno::ESRCH
    false
  end

  # Full output and status of a command: [output, status].
  def run_command(plane, *argv, **opts)
    out = +""
    done = Queue.new
    sub = described_class.new(plane, *argv, on_done: ->(_s, status) { done << status }, **opts) do |_s, bytes|
      out << bytes
    end
    status = pop(done)
    [out, status, sub]
  end

  describe "with a shared context" do
    include_context "with a notcurses context"

    let(:plane) { nc.stdplane.create_child(rows: 5, cols: 40) }

    after { plane.close }

    it "runs the program, passes stdout and stderr to the block and the status to on_done:" do
      before = open_fds
      events = Queue.new
      sub = described_class.new(plane, "sh", "-c", "echo ciao; echo errore >&2; exit 3",
        on_done: ->(s, status) { events << [:done, s, status] }) do |s, bytes|
        events << [:data, s, bytes, Thread.current == Thread.main]
        s.plane.putstr(bytes)
      end
      expect(plane).to be_scrolling
      expect(sub.pid).to be_a(Integer)
      expect(sub.plane).to equal(plane)
      expect(sub).to be_a(Notcurses::FdPlane)
      out = +""
      status = nil
      until status
        kind, obj, payload, main = pop(events)
        expect(obj).to equal(sub)
        if kind == :data
          expect(main).to be(false)
          out << payload
        else
          status = payload
        end
      end
      expect(out).to eq("ciao\nerrore\n")
      expect(status).to be_a(Process::Status)
      expect(status.exitstatus).to eq(3)
      wait_until { sub.done? }
      expect(sub.close).to equal(status)
      expect(sub.close).to equal(status) # idempotent, it still returns the status
      expect(open_fds).to eq(before)
      expect(plane.contents(rows: 1)).to start_with("ciao")
    end

    it "the child reads from /dev/null, not from the stdin of the process, and does not inherit other fds" do
      # the specs run with stdin on /dev/null: the check is on the options passed to spawn
      allow(Process).to receive(:spawn).and_call_original
      expect(Process).to receive(:spawn)
        .with(["cat", "cat"], hash_including(in: File::NULL, close_others: true)).and_call_original
      out, status, sub = run_command(plane, "cat")
      expect(out).to eq("")
      expect(status.exitstatus).to eq(0)
      sub.close
      # ls opens 1 fd to read the folder (GNU) or 2 (BSD, macOS): the reference is the same ls with only 0, 1 and 2
      list = ["sh", "-c", "ls #{NcHelpers::FD_DIR}"]
      baseline = IO.popen(list, in: File::NULL, err: File::NULL, close_others: true, &:read).split.size
      expect(baseline).to be_between(4, 5)
      out, _status, sub = run_command(plane, *list)
      expect(out.split.map(&:to_i).sort.first(3)).to eq([0, 1, 2])
      expect(out.split.size).to be <= baseline
      sub.close
    end

    it "path: searches the PATH (execvp) or uses the path (execv)" do
      out, status, sub = run_command(plane, "echo", "a b", "$HOME") # no shell
      expect([out, status.exitstatus]).to eq(["a b $HOME\n", 0])
      sub.close
      echo = ENV.fetch("PATH").split(":").map { |dir| File.join(dir, "echo") }.find { |f| File.executable?(f) }
      out, _status, sub = run_command(plane, echo, "x", path: false)
      expect(out).to eq("x\n")
      sub.close
      expect { described_class.new(plane, "echo", path: false) { nil } }.to raise_error(Errno::ENOENT)
    end

    it "env: is the only environment of the child (like execvpe)" do
      env = ENV.fetch("PATH").split(":").map { |dir| File.join(dir, "env") }.find { |f| File.executable?(f) }
      out, status, sub = run_command(plane, env, env: {"V" => "42"})
      expect([out, status.exitstatus]).to eq(["V=42\n", 0])
      sub.close
    end

    it "a failed exec raises at once and leaves no open fds" do
      before = open_fds
      expect { described_class.new(plane, "/percorso/inesistente") { nil } }.to raise_error(Errno::ENOENT)
      expect(open_fds).to eq(before)
      expect(plane).not_to be_scrolling # like the C code: the plane is touched only after the start
    end

    it "validates the arguments before it starts the process" do
      expect { described_class.new(plane, "true") }.to raise_error(ArgumentError, /block/)
      expect { described_class.new(plane, "") { nil } }.to raise_error(ArgumentError, /empty/)
      expect { described_class.new(plane, :true) { nil } }.to raise_error(TypeError)
      expect { described_class.new(plane, "echo", 1) { nil } }.to raise_error(TypeError)
      expect { described_class.new(plane, "echo", "a\0b") { nil } }.to raise_error(ArgumentError)
      expect { described_class.new(plane, "true", env: ["V=1"]) { nil } }.to raise_error(TypeError)
      expect { described_class.new(plane, "true", env: {"A=B" => "1"}) { nil } }.to raise_error(ArgumentError)
      expect { described_class.new(plane, "true", env: {"" => "1"}) { nil } }.to raise_error(ArgumentError)
      expect { described_class.new(plane, "true", env: {V: "1"}) { nil } }.to raise_error(TypeError)
      expect { described_class.new(plane, "true", path: "no") { nil } }.to raise_error(TypeError)
      expect { described_class.new(:piano, "true") { nil } }.to raise_error(TypeError)
      closed = plane.create_child(rows: 1, cols: 1)
      closed.close
      expect { described_class.new(closed, "true") { nil } }.to raise_error(Notcurses::ClosedError)
    end

    # ICH-789: plane.is_a?(Plane), env.nil?/env.is_a?(Hash), key.inspect are code of the argument; the pointer of the
    # plane is read with Util.ptr_of, and the Hash of env is copied with Util.hash!.
    it "rejects hostile plane, env and env keys without calling their methods" do
      liar = NcHelpers::Hostile.new(is_a?: true, nil?: true)
      expect { described_class.new(liar, "true") { nil } }
        .to raise_error(TypeError, "plane must be Notcurses::Plane, not NcHelpers::Hostile")
      expect(liar.calls).to be_empty
      expect { described_class.new(plane, "true", env: liar) { nil } }
        .to raise_error(TypeError, "env must be Hash, not NcHelpers::Hostile")
      expect(liar.calls).to be_empty
      key = +"A=B"
      key.instance_variable_set(:@seen, [])
      key.singleton_class.module_eval("def inspect\n  @seen << :inspect\n  super\nend", __FILE__, __LINE__)
      expect { described_class.new(plane, "true", env: {key => "1"}) { nil } }
        .to raise_error(ArgumentError, 'env name "A=B" is not valid (empty, or with "=")')
      expect(key.instance_variable_get(:@seen)).to be_empty
    end

    it "env: copies a Hash of the user without calling its to_h" do
      env_class = Class.new(Hash) do
        def to_h(*) = raise("user to_h")
      end
      env = env_class.new.update("V" => "1")
      sub = described_class.new(plane, "true", env: env) { nil }
      expect(sub.close).to be_a(Process::Status).or be_nil
    end

    # ICH-789: Subprocess goes through FdPlane#start!, which enabled scrolling with plane.scrolling = true and called
    # the to_ptr (and closed?) redefined on the received plane; now the C call uses the pointer of Util.ptr_of.
    it "new does not call to_ptr or closed? redefined on the plane" do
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
      sub = described_class.new(plane, "true") { nil }
      begin
        expect(calls).to be_empty
      ensure
        sub.close
      end
    end

    it "close with the child alive kills it, reaps it and closes the fds in less than a second" do
      before = open_fds
      sub = described_class.new(plane, "sleep", "30") { nil }
      pid = sub.pid
      started = now
      status = sub.close
      expect(now - started).to be < 1
      expect(status.termsig).to eq(9) # SIGKILL, like ncsubproc_destroy
      expect(process_exists?(pid)).to be(false)
      expect(open_fds).to eq(before)
    end

    it "close with yes that writes on the plane finishes in less than a second (the C code deadlocks)" do
      before = open_fds
      chunks = Queue.new
      sub = described_class.new(plane, "yes") do |s, bytes|
        s.plane.putstr(bytes)
        chunks << true
      end
      pop(chunks)
      started = now
      status = sub.close
      expect(now - started).to be < 1
      expect(status.termsig).to eq(9)
      expect(open_fds).to eq(before)
    end

    it "close from the block returns the status without waiting for itself" do
      events = Queue.new
      sub = described_class.new(plane, "yes") { |s, _bytes| events << s.close }
      status = pop(events)
      expect(status.termsig).to eq(9)
      expect(sub).to be_closed
      expect(sub.close).to equal(status)
    end

    it "a grandchild that keeps the pipe open does not block close" do
      lines = Queue.new
      sub = described_class.new(plane, "sh", "-c", "sleep 3 & echo started") { |_s, bytes| lines << bytes }
      expect(pop(lines)).to eq("started\n")
      sleep 0.2
      expect(sub).not_to be_done # sh has exited, but the pipe is still open
      started = now
      expect(sub.close.exitstatus).to eq(0)
      expect(now - started).to be < 1
    end

    it "an exception in the block is raised again by close, which kills the child anyway" do
      before = open_fds
      sub = described_class.new(plane, "yes") { raise KeyError, "in the block" }
      pid = sub.pid
      wait_until { sub.done? }
      expect { sub.close }.to raise_error(KeyError, "in the block")
      expect(process_exists?(pid)).to be(false)
      expect(sub.close.termsig).to eq(9)
      expect(open_fds).to eq(before)
    end

    it "open with a block closes the subprocess at the end" do
      kept = nil
      result = described_class.open(plane, "sleep", "30", on_data: ->(*) {}) do |sub|
        kept = sub
        sub.pid
      end
      expect(result).to be_a(Integer)
      expect(kept).to be_closed
      expect(process_exists?(result)).to be(false)
    end

    it "close is idempotent, destroy is an alias, and after the close the methods raise ClosedError" do
      sub = described_class.new(plane, "sleep", "30") { nil }
      status = sub.destroy
      expect(status).to be_a(Process::Status)
      expect(sub.close).to equal(status)
      expect(sub).to be_closed
      expect(sub.inspect).to include("closed")
      expect { sub.pid }.to raise_error(Notcurses::ClosedError)
      expect { sub.done? }.to raise_error(Notcurses::ClosedError)
      expect { sub.plane }.to raise_error(Notcurses::ClosedError)
      expect { sub.to_ptr }.to raise_error(Notcurses::ClosedError)
      expect(plane).not_to be_closed
    end

    it "drop_planes closes it before it destroys the planes, without a hang" do
      sub = described_class.new(plane, "yes") { |s, bytes| s.plane.putstr(bytes) }
      pid = sub.pid
      sleep 0.05
      started = now
      nc.drop_planes
      expect(now - started).to be < 1
      expect(sub).to be_closed
      expect(process_exists?(pid)).to be(false)
    end

    it "if the start of the reading fails it kills and reaps the child and raises the error again" do
      pids = []
      allow_any_instance_of(described_class).to receive(:start!) do |sub, *|
        pids << sub.pid
        raise "start failed"
      end
      before = open_fds
      expect { described_class.new(plane, "sleep", "30") { nil } }.to raise_error(RuntimeError, "start failed")
      expect(pids.size).to eq(1)
      expect(process_exists?(pids.first)).to be(false)
      expect(open_fds).to eq(before)
      expect(plane).not_to be_closed
    end
  end

  describe "closing the context" do
    it "Context#close kills and reaps a live child before notcurses_stop" do
      before = open_fds
      sub = nil
      started = nil
      NcHelpers.open_context do |ctx|
        pl = ctx.stdplane.create_child(rows: 3, cols: 10)
        sub = described_class.new(pl, "yes") { |s, bytes| s.plane.putstr(bytes) }
        sleep 0.05
        started = now
      end
      expect(now - started).to be < 1
      expect(sub).to be_closed
      expect(process_exists?(sub.close.pid)).to be(false)
      expect(open_fds).to eq(before)
    end
  end
end
