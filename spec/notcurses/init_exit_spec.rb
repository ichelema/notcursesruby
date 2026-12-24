# Generated from notcurses 3.0.18
# Source: notcurses/src/lib/termdesc.c
# frozen_string_literal: true

require "notcurses"
require "fcntl"
require "io/console"
require "pty"

# ICH-576: the parts of the exit with an init stuck in the C code that run in
# the rspec process. The integration spec (spec/integration/pty_spec.rb) tests
# them in a child process, which SimpleCov does not count.
RSpec.describe "Exit with an init stuck in the C code (ICH-576)" do
  let(:util) { Notcurses::Util }

  describe "save_init_tty and restore_init_tty" do
    it "save the termios of the output tty and put it back, after the sequences" do
      master, slave = PTY.open
      tty = util.save_init_tty(slave.path, "\e[<u")
      expect(tty).not_to be_nil
      slave.raw! # like cbreak_mode of the init: no echo, non-canonical mode
      expect(slave.echo?).to be(false)
      util.restore_init_tty(tty)
      expect(slave.echo?).to be(true)
      master.wait_readable(1)
      expect(master.read_nonblock(64)).to eq("\e[<u")
    ensure
      util.close_init_tty(tty)
      [master, slave].each { |io| io&.close }
    end

    it "without a tty it returns nil, and restore_init_tty and close_init_tty do nothing" do
      allow(File).to receive(:open).and_call_original
      allow(File).to receive(:open).with("/dev/tty", any_args).and_raise(Errno::ENXIO)
      tty = util.save_init_tty(File::NULL, "")
      expect(tty).to be_nil
      expect { util.restore_init_tty(tty) }.not_to raise_error
      expect { util.close_init_tty(tty) }.not_to raise_error
    end
  end

  # rubocop:disable ThreadSafety/NewThread -- fake init threads
  describe "watch_init" do
    it "with an init that has already finished it does not start the watchdog thread" do
      pending_init = util::PendingInit.new(Thread.new {}.tap(&:join))
      expect(util.watch_init(pending_init, nil)).to be_nil
      expect(util.watch_init(nil, nil)).to be_nil
    end

    it "with the init still stuck after the deadline it restores the terminal and ends the process with the error" do
      stuck = Queue.new
      init = Thread.new { stuck.pop }
      pending_init = util::PendingInit.new(init, util.monotonic - 2, :tty)
      error = Interrupt.new
      expect(util).to receive(:restore_init_tty).with(:tty)
      expect(util).to receive(:force_exit).with(error)
      util.watch_init(pending_init, error).join(5)
    ensure
      stuck << true
      init&.join
    end

    it "does not end the process if the init finishes before the deadline" do
      stuck = Queue.new
      init = Thread.new { stuck.pop }
      pending_init = util::PendingInit.new(init, util.monotonic + 5, nil)
      expect(util).not_to receive(:force_exit)
      watcher = util.watch_init(pending_init, nil)
      stuck << true
      expect(watcher.join(5)).to equal(watcher)
    end
  end
  # rubocop:enable ThreadSafety/NewThread

  describe "force_exit" do
    before do
      allow(Process).to receive(:exit!) { |status| throw :exited, status }
      allow(Process).to receive(:kill)
      allow(Signal).to receive(:trap)
      allow(util).to receive(:sleep)
    end

    def exit_status(error) = catch(:exited) { util.force_exit(error) }

    it "without an error it exits with 0, with a SystemExit it exits with its status" do
      expect([exit_status(nil), exit_status(SystemExit.new(3))]).to eq([0, 3])
    end

    it "with a SignalException it restores the default of the signal and sends the signal to the process; Interrupt goes to stderr" do
      status = nil
      expect { status = exit_status(Interrupt.new) }.to output(/Interrupt/).to_stderr
      expect(Signal).to have_received(:trap).with(Signal.list["INT"], "SYSTEM_DEFAULT")
      expect(Process).to have_received(:kill).with(Signal.list["INT"], Process.pid)
      expect(status).to eq(128 + Signal.list["INT"]) # if the default of the signal does not end the process
      expect { exit_status(SignalException.new("TERM")) }.not_to output.to_stderr
    end

    it "with another exception it writes the message to stderr and exits with 1" do
      status = nil
      expect { status = exit_status(RuntimeError.new("boom")) }.to output(/boom/).to_stderr
      expect(status).to eq(1)
    end
  end
end
