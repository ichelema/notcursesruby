# Generated from notcurses 3.0.18
# Source: notcurses/src/lib/in.c
# frozen_string_literal: true

# Application of benchmark/fiber/run.rb (study ICH-600), in a child process:
# run.rb starts it, it is not meant to be run by hand.
#
#   ruby -Ilib benchmark/fiber/app.rb MODEL BENCH TTY
#
# MODEL: threads (Notcurses::UI::App without tasks: timer, FdPlane and post),
# fibers (App with the tasks of the Fiber scheduler of EventLoop, ICH-606: sleep
# and the read of the pipe in a task) or fibers-pass (pipe bench: the task
# yields to the loop with sleep(0) after each chunk). With all the models the
# input thread reads the input. BENCH: keys, pipe, ctrlc. The process becomes a
# session leader and takes TTY as its controlling terminal. fd 3: lines for
# run.rb ("ready", "busy T", "lat-done", "result JSON"); fd 4, only in the pipe
# bench: the pipe of the data. PIPE_MODE: append (LogView#append of each chunk)
# or read (only the read).

require "io/nonblock"
require "json"
require "notcurses"

model, bench, tty_path = ARGV

TIOCSCTTY = 0x540E # Linux
KEYS = Integer(ENV.fetch("KEYS"))

def now = Process.clock_gettime(Process::CLOCK_MONOTONIC, :nanosecond)

def cpu = Process.clock_gettime(Process::CLOCK_PROCESS_CPUTIME_ID, :nanosecond)

Process.setsid
tty = File.open(tty_path, File::RDWR)
tty.ioctl(TIOCSCTTY, 0)
$stdin.reopen(tty)
results = IO.new(3, "w")
results.sync = true

Notcurses::Context.open(output: tty_path, termtype: "xterm-256color", suppress_banners: true) do |nc|
  app = Notcurses::UI::App.new(nc)
  out = {}

  case bench
  when "keys"
    stamps = []
    marks = {}
    app.on_input do |input|
      case input.id
      when 97 # a
        t = now
        marks[:first] ||= [t, cpu, nc.stats.renders]
        stamps << t
        nc.stdplane.putstr(stamps.size.to_s, y: 0, x: 0)
      when 113 # q
        marks[:end] = [now, cpu, nc.stats.renders]
        app.stop
      end
    end
    # Idle loop, without input: three marks after 0.2 s, IDLE_S / 4 and IDLE_S, with a timer (threads) or a sleep in a
    # task (fibers). Each of the two windows between the marks contains a wake-up and the render of an unchanged screen:
    # run.rb removes this fixed cost with the difference between the two windows.
    waits = [0.2, Float(ENV.fetch("IDLE_S")) / 4, Float(ENV.fetch("IDLE_S"))]
    idle = []
    chain = lambda do |rest|
      app.after(rest.first) do
        idle << [now, cpu]
        (rest.size > 1) ? chain.call(rest.drop(1)) : results.puts("idle-done")
      end
    end
    app.post do
      results.puts "ready"
      if model == "threads"
        chain.call(waits)
      else
        Fiber.schedule do
          waits.each do |wait|
            sleep wait
            idle << [now, cpu]
          end
          results.puts "idle-done"
        end
      end
    end
    out[:reason] = app.run
    out.merge!(t1: stamps, idle: idle, load_cpu: marks[:end][1] - marks[:first][1],
      renders: marks[:end][2] - marks[:first][2])

  when "pipe"
    log = Notcurses::UI::LogView.new(app.root, weight: 1)
    data = IO.new(4, "rb")
    expected = Integer(ENV.fetch("PIPE_BYTES"))
    append = ENV.fetch("PIPE_MODE") == "append"
    lat = []
    tp = nil
    handle = lambda do |bytes|
      t_in = now
      log.append(bytes) if append
      t = now
      if tp.nil?
        bytes.scan(/^L \d+$/) { lat << t }
        if lat.size >= KEYS
          tp = {bytes: 0, chunks: 0}
          results.puts "lat-done"
        end
      else
        tp.merge!(t: t_in, cpu: cpu, renders: nc.stats.renders) if tp[:chunks].zero?
        tp[:bytes] += bytes.bytesize
        tp[:chunks] += 1
        if tp[:bytes] >= expected
          out.merge!(tp_wall: now - tp[:t], tp_cpu: cpu - tp[:cpu], tp_renders: nc.stats.renders - tp[:renders],
            tp_chunks: tp[:chunks])
          app.stop
        end
      end
    end
    if model == "threads"
      # as in fase3-design.md, section 5: the reader thread passes the data to the loop with post
      Notcurses::FdPlane.new(log.plane, data) { |_f, bytes| app.post { handle.call(bytes) unless log.closed? } }
    else
      data.nonblock = true # a blocking read would stop the thread, not only the task
      pass = model == "fibers-pass"
      app.post do # Fiber.schedule only during run
        Fiber.schedule do
          loop do
            handle.call(data.readpartial(Notcurses::FdPlane::CHUNK_SIZE))
            sleep(0) if pass # yields to the loop: render and input
          end
        rescue EOFError
          nil
        end
      end
    end
    app.post { results.puts "ready" }
    out[:reason] = app.run
    out[:t1] = lat

  when "ctrlc"
    busy_ns = Integer(ENV.fetch("BUSY_MS")) * 1_000_000
    app.on_input do |input|
      next unless input.id == 98 # b

      t = now
      results.puts "busy #{t}"
      deadline = t + busy_ns
      begin
        nil while now < deadline
      rescue Interrupt
        out[:t_int] ||= now
        raise
      end
    end
    app.post do
      Fiber.schedule { sleep } if model == "fibers" # a waiting task: the scheduler does not change Ctrl+C
      results.puts "ready"
    end
    out[:reason] = app.run
    out[:t_int] ||= now
  end

  results.puts "result #{JSON.generate(out)}"
end
