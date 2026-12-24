# Generated from notcurses 3.0.18
# Source: notcurses/src/media/shim.c
# frozen_string_literal: true

# Study ICH-601: the facts about the Ractors that the design uses, tested on the
# version of Ruby that runs the script. Prints a markdown table. The facts about
# EventLoop#background test the final code of ICH-608 (lib/notcurses/ui/job.rb);
# the facts about the second thread stopped in Ractor.receive, the cancellation
# of the prototype, are the reason for the flag in native memory that replaces
# it.
#
# Usage, from the root of the repository:
#
#   ruby -Ilib benchmark/ractor/facts.rb
#
# Each fact runs in a child Ruby process, with a timeout of TIMEOUT_S seconds: a
# case that hangs writes "hung" and does not stop the others, and each case
# starts from a process without Ractors (the warning comes out only at the first
# Ractor.new of the process). The child prints one line, the result.

require "open3"
# IO#wait_readable has been in the core since Ruby 3.2: on 4.0 require "io/wait" prints a warning (as in context.rb)
require "io/wait" unless IO.method_defined?(:wait_readable)
require "rbconfig"

ROOT = File.expand_path("../..", __dir__)
TIMEOUT_S = 5

# The path of an image, searched for like NcHelpers.image_path of the specs. It runs in the child: without the file only
# the facts that read it give an error, not the whole table.
IMAGE = <<~RUBY
  path = [#{File.join(ROOT, "notcurses/data").dump}, "/usr/share/notcurses", "/usr/local/share/notcurses",
    "/opt/homebrew/share/notcurses"].map { |dir| File.join(dir, "changes.jpg") }.find { |file| File.file?(file) } ||
    abort("changes.jpg is missing: install the images of notcurses (package notcurses on Arch, notcurses-data on Debian)")
RUBY

PRELUDE = <<~RUBY
  $stdout.sync = true
  WAIT = Ractor.method_defined?(:value) ? ->(r) { r.value } : ->(r) { r.take }
  def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  # a computation of ms milliseconds that holds the GVL of its Ractor (a module: a proc in a constant is not shareable)
  module Busy; def self.call(ms) = (t = Process.clock_gettime(Process::CLOCK_MONOTONIC); 0 while Process.clock_gettime(Process::CLOCK_MONOTONIC) - t < ms / 1000.0; ms); end
  # stderr of the block, as text
  def stderr_of
    r, w = IO.pipe
    saved = $stderr.dup
    $stderr.reopen(w)
    yield
    $stderr.reopen(saved)
    w.close
    r.read
  end
RUBY

# A Fiber counts a tick every 5 ms while another one waits for a Ractor of 200
# ms under the ProtoScheduler of benchmark/fiber: 0 ticks = the wait stops the
# loop.
FIBER_WAIT = <<~RUBY
  require "#{ROOT}/benchmark/fiber/scheduler"
  Warning[:experimental] = false
  s = ProtoScheduler.new
  Fiber.set_scheduler(s)
  ticks = 0
  done = false
  Fiber.schedule { until done; sleep 0.005; ticks += 1; end }
  Fiber.schedule do
    sleep 0.02
    ticks = 0
    WAIT_UNDER_TEST.call
    done = true
  end
  s.run { done }
  puts "\#{ticks} ticks in 200 ms"
RUBY

# The final code: with_loop passes a real Notcurses::UI::EventLoop to the block,
# on a context that writes to /dev/null, and returns the value of the block.
BACKGROUND = <<~RUBY
  require "notcurses"
  require "#{ROOT}/benchmark/ractor/jobs"
  def with_loop
    Notcurses::Context.open(output: File::NULL, termtype: "xterm-256color", suppress_banners: true, drain_input: true) do |nc|
      yield Notcurses::UI::EventLoop.new(nc)
    end
  end
RUBY

FACTS = [
  ["API of the Ractors", <<~RUBY],
    puts %w[take value].select { |m| Ractor.method_defined?(m) }.map { |m| "Ractor#" + m }
      .push(defined?(Ractor::Port) ? "Ractor::Port" : nil, Ractor.respond_to?(:shareable_proc) ? "Ractor.shareable_proc" : nil)
      .compact.join(", ")
  RUBY
  ["Warning at the first Ractor.new", <<~RUBY],
    out = stderr_of { WAIT.(Ractor.new { 1 }) }
    puts out.empty? ? "none" : out[/warning: .*?\\./]
  RUBY
  ["Warning with Warning[:experimental] = false at the first Ractor.new, then on", <<~RUBY],
    Warning[:experimental] = false
    a = stderr_of { WAIT.(Ractor.new { 1 }) }
    Warning[:experimental] = true
    b = stderr_of { WAIT.(Ractor.new { 1 }) }
    puts "\#{a.bytesize} bytes, then \#{b.bytesize} bytes on stderr"
  RUBY
  ["Warning on: a second Ractor.new after the end of the first one (Ractor.count back to 1)", <<~RUBY],
    a = stderr_of { WAIT.(Ractor.new { 1 }) }
    sleep 0.05
    count = Ractor.count
    b = stderr_of { WAIT.(Ractor.new { 1 }) }
    puts "\#{a.bytesize} bytes, then with Ractor.count = \#{count} \#{b.bytesize} bytes on stderr"
  RUBY
  ["Warning off at a first Ractor.new that fails (argument that cannot be copied), then on", <<~RUBY],
    Warning[:experimental] = false
    a = stderr_of { Ractor.new(Thread.current) { 1 } rescue nil }
    Warning[:experimental] = true
    b = stderr_of { WAIT.(Ractor.new { 1 }) }
    puts "\#{a.bytesize} bytes, then \#{b.bytesize} bytes on stderr"
  RUBY
  ["Unhandled exception in the Ractor", <<~RUBY],
    Warning[:experimental] = false
    e = nil
    err = stderr_of do
      WAIT.(Ractor.new { raise ArgumentError, "x" })
    rescue => e
      nil
    end
    puts "\#{e.class} (cause \#{e.cause.class}); \#{err.bytesize} bytes on stderr (\#{err[/terminated with exception/]})"
  RUBY
  ["Exception sent by the Ractor: backtrace, NoMethodError, move: true", <<~RUBY],
    Warning[:experimental] = false
    out = []
    Ractor.new { begin; raise ArgumentError, "x"; rescue => e; Ractor.main.send(e); end }
    out << "ArgumentError with backtrace \#{Ractor.receive.backtrace.inspect}"
    out << WAIT.(Ractor.new { begin; nil.foo; rescue => e; begin; Ractor.main.send(e); "NoMethodError copied"; rescue => x; "NoMethodError: \#{x.class}: \#{x.message}"; end; end })
    Ractor.receive if out.last == "NoMethodError copied"
    out << WAIT.(Ractor.new { begin; raise ArgumentError, "x"; rescue => e; begin; Ractor.main.send(e, move: true); "move ok"; rescue => x; "move: \#{x.class}: \#{x.message}"; end; end })
    Ractor.receive if out.last == "move ok"
    puts out.join("; ")
  RUBY
  ["Wait with take or value in a task (Fiber scheduler)", <<~RUBY + FIBER_WAIT],
    WAIT_UNDER_TEST = -> { WAIT.(Ractor.new(200) { |ms| Busy.call(ms) }) }
  RUBY
  ["Wait with Ractor::Port#receive in a task (Ruby 4.0 only)", <<~RUBY + FIBER_WAIT],
    abort "Ractor::Port is missing" unless defined?(Ractor::Port)
    WAIT_UNDER_TEST = -> { port = Ractor::Port.new; Ractor.new(port) { |p| p << Busy.call(200) }; port.receive }
  RUBY
  ["Wait with Queue#pop for a thread that waits for the Ractor, in a task", <<~RUBY + FIBER_WAIT],
    WAIT_UNDER_TEST = -> { q = Thread::Queue.new; Thread.new { q << WAIT.(Ractor.new(200) { |ms| Busy.call(ms) }) }; q.pop }
  RUBY
  ["Two threads of the main Ractor wait at the same time (take or value) for two Ractors", <<~RUBY],
    Warning[:experimental] = false
    rs = [200, 210].map { |ms| Ractor.new(ms) { |m| Busy.call(m) } }
    puts rs.map { |r| Thread.new { WAIT.(r) } }.map(&:value).inspect
  RUBY
  ["One thread in Ractor.receive, another one in take or value", <<~RUBY],
    Warning[:experimental] = false
    rx = Thread.new { Ractor.receive }
    sleep 0.05
    puts WAIT.(Ractor.new(200) { |ms| Busy.call(ms) }).inspect
  RUBY
  ["A delivery thread in Ractor.receive, the Ractors send to Ractor.main (move: true)", <<~RUBY],
    Warning[:experimental] = false
    rx = Thread.new { Array.new(4) { Ractor.receive.bytesize } }
    sleep 0.05
    t0 = now
    4.times { |i| Ractor.new(200 + i) { |ms| Busy.call(ms); Ractor.main.send("x" * (16 << 20), move: true) } }
    puts "\#{rx.value.size} results of 16 MB in \#{((now - t0) * 1000).round} ms"
  RUBY
  ["Ractor.select wakes up with a message (Ractor.current on 3.x, a Port on 4.0)", <<~RUBY],
    Warning[:experimental] = false
    wake = defined?(Ractor::Port) ? Ractor::Port.new : Ractor.current
    slow = Ractor.new { sleep 0.3; :slow }
    got = Thread.new { Ractor.select(wake, slow) }
    sleep 0.05
    t0 = now
    defined?(Ractor::Port) ? wake << :wake : Ractor.current.send(:wake)
    r, v = got.value
    puts "\#{r.equal?(slow) ? 'the Ractor' : 'the wake-up'} (\#{v.inspect}) after \#{((now - t0) * 1000).round(1)} ms"
  RUBY
  ["The block of Ractor.new uses an outer variable", <<~RUBY],
    Warning[:experimental] = false
    x = 1
    begin; Ractor.new { x }; rescue => e; puts "\#{e.class}: \#{e.message}"; end
  RUBY
  ["A lambda of the program as an argument", <<~RUBY],
    Warning[:experimental] = false
    begin; WAIT.(Ractor.new(->(v) { v }) { |j| j.(1) }); puts "ok"; rescue => e; puts "\#{(e.cause || e).class}: \#{(e.cause || e).message}"; end
  RUBY
  ["Ractor.make_shareable of a lambda of the program (self = main)", <<~RUBY],
    begin; Ractor.make_shareable(->(v) { v }); puts "ok"; rescue => e; puts "\#{e.class}: \#{e.message[0, 60]}"; end
  RUBY
  ["A module with self.call, and a lambda made shareable inside a module", <<~RUBY],
    Warning[:experimental] = false
    module Job; def self.call(v) = v + 1; end
    module Jobs; INC = Ractor.make_shareable(->(v) { v + 1 }); end
    puts [WAIT.(Ractor.new(Job) { |j| j.(1) }), WAIT.(Ractor.new(Jobs::INC) { |j| j.(1) })].inspect
  RUBY
  ["require of a standard library (json) in the Ractor", <<~RUBY],
    Warning[:experimental] = false
    begin; puts WAIT.(Ractor.new { require "json"; JSON.parse("[1]") }).inspect; rescue => e; puts "\#{(e.cause || e).class}: \#{(e.cause || e).message[0, 90]}"; end
  RUBY
  ["json loaded earlier in the main Ractor, used in the Ractor", <<~RUBY],
    Warning[:experimental] = false
    require "json"
    puts WAIT.(Ractor.new { JSON.parse("[1]") }).inspect
  RUBY
  ["A constant that is not frozen, read by the Ractor", <<~RUBY],
    Warning[:experimental] = false
    TABLE = {a: 1}
    begin; WAIT.(Ractor.new { TABLE[:a] }); rescue => e; puts (e.cause || e).class; end
  RUBY
  ["Notcurses::FFI.ncstrwidth and Notcurses.strwidth in the Ractor", <<~RUBY],
    require "notcurses"
    Warning[:experimental] = false
    puts WAIT.(Ractor.new { [Notcurses::FFI.ncstrwidth("漢a", nil, nil), Notcurses.strwidth("漢a")] }).inspect
  RUBY
  ["ncvisual_from_file without a context, in the main Ractor", IMAGE + <<~RUBY],
    require "notcurses"
    v = Notcurses::FFI.ncvisual_from_file(path)
    puts v.null? ? "NULL: notcurses_init installs the image engine (media/shim.c:12)" : "an ncvisual"
  RUBY
  ["ncvisual_from_file in a Ractor, with a Context open in the main Ractor", IMAGE + <<~RUBY],
    require "notcurses"
    Warning[:experimental] = false
    Notcurses::Context.open(output: File::NULL, termtype: "xterm-256color", suppress_banners: true) do
      ok = WAIT.(Ractor.new(path) { |p| v = Notcurses::FFI.ncvisual_from_file(p); r = !v.null?; Notcurses::FFI.ncvisual_destroy(v) if r; r })
      $stdout.puts ok ? "an ncvisual: it works, but rule 3 wants notcurses in only one thread at a time" : "NULL"
    end
  RUBY
  ["Cancellation: a thread in the Ractor receives a message and sets a flag (message after 0, 20, 50, 80 ms)", <<~RUBY],
    Warning[:experimental] = false
    lat = [0, 20, 50, 80].map do |ms|
      r = Ractor.new do
        Thread.new { Ractor.receive; Ractor.current[:cancel] = true }
        n = 0
        n += 1 until Ractor.current[:cancel]
        :cancelled
      end
      sleep ms / 1000.0
      t0 = now
      r.send(:cancel)
      WAIT.(r)
      ((now - t0) * 1000).round
    end
    puts "flag set after \#{lat.join(', ')} ms"
  RUBY
  ["exit with a Ractor in an endless computation", <<~RUBY],
    Warning[:experimental] = false
    rd, wr = IO.pipe
    pid = fork { Ractor.new { loop {} }; sleep 0.05; wr.puts now; exit 0 }
    wr.close
    Process.wait(pid)
    puts "status \#{$?.exitstatus}, \#{((now - rd.read.to_f) * 1000).round} ms after the exit"
  RUBY
  ["exit with a Ractor in an endless computation and a second thread stopped in Ractor.receive (the cancellation of the prototype)", <<~RUBY],
    Warning[:experimental] = false
    rd, wr = IO.pipe
    pid = fork { Ractor.new { Thread.new { Ractor.receive }; loop {} }; sleep 0.05; wr.puts now; exit 0 }
    wr.close
    Process.wait(pid)
    puts "status \#{$?.exitstatus}, \#{((now - rd.read.to_f) * 1000).round} ms after the exit"
  RUBY
  ["Ractors alive 50 ms after the end of 20 Ractors with a second thread stopped in Ractor.receive", <<~RUBY],
    Warning[:experimental] = false
    20.times.map { Ractor.new { Thread.new { Ractor.receive }; :ok } }.each { |r| WAIT.(r) }
    sleep 0.05
    puts "\#{Ractor.count - 1} alive out of 20"
  RUBY
  ["kill and join of the second thread stopped in Ractor.receive, in 100 Ractors", <<~RUBY],
    Warning[:experimental] = false
    rs = Array.new(100) { Ractor.new { t = Thread.new { Ractor.receive }; t.kill; t.join; :ok } }
    puts "\#{rs.map { |r| WAIT.(r) }.size} Ractors finished"
  RUBY
  ["A Ractor with a second thread stopped in Ractor.receive waits for a nested Ractor and sends the value to Ractor.main, received by a thread (the prototype)", <<~RUBY],
    Warning[:experimental] = false
    rx = Thread.new { Ractor.receive }
    sleep 0.05
    Ractor.new do
      Thread.new { Ractor.receive }
      begin
        inner = Ractor.new { 42 }
        Ractor.main.send("value \#{inner.respond_to?(:value) ? inner.value : inner.take}")
      rescue => e
        Ractor.main.send("\#{e.class}: \#{e.message}")
      end
    end
    puts rx.join(3) ? rx.value : "no value in 3 s"
  RUBY
  ["Native flag: frozen FFI::Pointer on the memory of an FFI::MemoryPointer, read and written in a Ractor", <<~RUBY],
    require "ffi"
    Warning[:experimental] = false
    mem = FFI::MemoryPointer.new(:uint8, 1)
    flag = Ractor.make_shareable(FFI::Pointer.new(mem.address))
    mem.put_uint8(0, 7)
    read = WAIT.(Ractor.new(flag) { |f| f.get_uint8(0) })
    write = WAIT.(Ractor.new(flag) { |f| begin; f.put_uint8(0, 1); "written"; rescue => e; "\#{e.class}: \#{e.message.sub(/ at address=\\S+/, "")}"; end })
    puts "shareable: \#{Ractor.shareable?(flag)}; read in the Ractor: \#{read}; write from the Ractor: \#{write}"
  RUBY
  ["EventLoop#background: from the cancel to the end of the Ractor, with a job that checks Job.cancelled? (cancel after 0, 20, 50, 80 ms)", BACKGROUND + <<~RUBY],
    module Watch
      def self.call
        n = 0
        n += 1 until (n % 1000).zero? && Notcurses::UI::Job.cancelled?
        n
      end
    end
    lat = with_loop do |lp|
      [0, 20, 50, 80].map do |ms|
        job = lp.background(Watch) { nil }
        sleep ms / 1000.0
        t0 = now
        job.cancel
        nil until Ractor.count == 1
        ((now - t0) * 1000).round(3)
      end
    end
    puts "Ractor finished after \#{lat.join(', ')} ms"
  RUBY
  ["EventLoop#background: Ractors alive 50 ms after the delivery of 20 jobs", BACKGROUND + <<~RUBY],
    module Quick; def self.call = :ok; end
    done = 0
    alive = with_loop do |lp|
      20.times { lp.background(Quick) { lp.stop if (done += 1) == 20 } }
      lp.after(3) { lp.stop }
      lp.run
      sleep 0.05
      Ractor.count - 1
    end
    puts "\#{alive} alive out of 20, \#{done} delivered"
  RUBY
  ["EventLoop#background: exit with a job at work that does not check Job.cancelled?", BACKGROUND + <<~RUBY],
    module Forever; def self.call = loop {}; end
    rd, wr = IO.pipe
    pid = fork { with_loop { |lp| lp.background(Forever) { nil } }; sleep 0.05; wr.puts now; exit 0 }
    wr.close
    Process.wait(pid)
    puts "status \#{$?.exitstatus}, \#{((now - rd.read.to_f) * 1000).round} ms after the exit"
  RUBY
  ["EventLoop#background: after a delivered job, the application waits for a Ractor of its own with take or value", BACKGROUND + <<~RUBY],
    with_loop do |lp|
      lp.background(Jobs::Fail, on_error: ->(_) { lp.stop }) { lp.stop }
      lp.run
    end
    WAIT.(Ractor.new(200) { |ms| Busy.call(ms) })
    puts "take or value returned"
  RUBY
  ["EventLoop#background: after a delivered job, the application uses Ractor.select on a Ractor of its own", BACKGROUND + <<~RUBY],
    with_loop do |lp|
      lp.background(Jobs::Fail, on_error: ->(_) { lp.stop }) { lp.stop }
      lp.run
    end
    Ractor.select(Ractor.new(200) { |ms| Busy.call(ms) })
    puts "select returned"
  RUBY
  ["EventLoop#background: a job creates a nested Ractor and waits for its value", BACKGROUND + <<~RUBY]
    module Nested
      def self.call = (r = Ractor.new { 42 }; r.respond_to?(:value) ? r.value : r.take)
    end
    got = nil
    err = stderr_of do
      with_loop do |lp|
        lp.background(Nested, on_error: ->(e) { got = "on_error: \#{e.class}: \#{e.message}"; lp.stop }) { |v| got = "delivered \#{v}"; lp.stop }
        lp.after(3) { got ||= "no delivery in 3 s"; lp.stop }
        lp.run
      end
    end
    puts "\#{got}; \#{err.bytesize} bytes on stderr"
  RUBY
].freeze

# Runs the fact in a child process: the result is the last line written. If the
# child does not finish within TIMEOUT_S, stops it and reports the last line
# written before the hang (for example a take that returns and a process that
# then does not exit).
def run_fact(code)
  cmd = [RbConfig.ruby, "-I", File.join(ROOT, "lib"), "-e", PRELUDE + code]
  Open3.popen2e(*cmd) do |stdin, out, wait|
    stdin.close
    reader = Thread.new { out.read } # rubocop:disable ThreadSafety/NewThread -- reads the child while waiting for its end
    finished = wait.join(TIMEOUT_S)
    Process.kill(:KILL, wait.pid) unless finished
    last = reader.value.strip.lines.last.to_s.strip
    next "hung (stopped after #{TIMEOUT_S} s)#{", after: #{last}" unless last.empty?}" unless finished

    wait.value.success? ? last : "error: #{last}"
  end
end

puts "Ruby #{RUBY_VERSION}", ""
puts "| Fact | Result |"
puts "| --- | --- |"
FACTS.each { |label, code| puts "| #{label} | #{run_fact(code).gsub("|", "\\|")} |" }
puts
