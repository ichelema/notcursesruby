# Generated from notcurses 3.0.18
# Source: notcurses/src/lib/in.c
# frozen_string_literal: true

# Application of benchmark/ractor/run.rb (study ICH-601), in a child process:
# run.rb starts it, it is not meant to be run by hand.
#
#   ruby -Ilib benchmark/ractor/app.rb MODEL LOAD TTY
#
# The g key starts JOBS jobs of the workload LOAD (Segment, PlotData, Pixels of
# jobs.rb). MODEL: inline (the jobs run in the handler, as today), thread (one
# Thread per job, the result goes to the loop with post) or ractor
# (App#background, lib/notcurses/ui/job.rb). Each result updates the screen: a
# line of text and, with Pixels, the image with Visual.blit_rgba. When run
# exits, the jobs that are still at work receive cancel: the result is
# discarded, and run does not wait for them. The a key records the time of
# arrival (latency of the keys during the computation), q stops. The process
# becomes a session leader and takes TTY as its controlling terminal. fd 3:
# lines for run.rb ("ready", "go T", "done", "result JSON"). stderr: run.rb
# reads it, and counts the bytes written (on the screen, in a real application).

require "json"
require "notcurses"
require_relative "jobs"

model, load, tty_path = ARGV

TIOCSCTTY = 0x540E # Linux
JOBS = Integer(ENV.fetch("JOBS"))

def now = Process.clock_gettime(Process::CLOCK_MONOTONIC, :nanosecond)

Process.setsid
tty = File.open(tty_path, File::RDWR)
tty.ioctl(TIOCSCTTY, 0)
$stdin.reopen(tty)
results = IO.new(3, "w")
results.sync = true

job = Jobs.const_get(load)
args = Jobs.inputs.fetch(job)

Notcurses::Context.open(output: tty_path, termtype: "xterm-256color", suppress_banners: true) do |nc|
  app = Notcurses::UI::App.new(nc)
  image = nc.stdplane.create_child(rows: 20, cols: 40, y: 2, x: 0)
  keys = []
  out = {}
  done = 0
  renders0 = nil

  show = lambda do |value|
    done += 1
    text = case job.name
    when "Jobs::Pixels"
      data, rows, cols = value
      Notcurses::Visual.blit_rgba(data, plane: image, rows: rows, cols: cols, scale: :stretch)
      "#{cols}x#{rows} px"
    when "Jobs::PlotData" then "#{value.size} campioni, ultimo #{value.last.round(2)}"
    else "#{value} grapheme"
    end
    nc.stdplane.putstr("#{done}/#{JOBS} #{text}".ljust(60), y: 0, x: 0)
    next unless done == JOBS

    out[:t_done] = now
    out[:renders] = nc.stats.renders - renders0
    results.puts "done"
  end

  app.on_input do |input|
    case input.id
    when 103 # g
      renders0 = nc.stats.renders
      results.puts "go #{now}"
      case model
      when "inline"
        JOBS.times { show.call(job.call(*args)) }
      when "thread"
        JOBS.times do
          Thread.new do # rubocop:disable ThreadSafety/NewThread -- the measured model
            value = job.call(*args)
            app.post { show.call(value) }
          end
        end
      when "ractor"
        JOBS.times { app.background(job, *args, &show) }
      end
    when 97 # a
      keys << now
    when 113 # q
      app.stop
    end
  end
  app.post { results.puts "ready" }
  out[:reason] = app.run
  out[:keys] = keys
  results.puts "result #{JSON.generate(out)}"
end
