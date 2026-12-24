# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require "json"
require "rbconfig"
require "tmpdir"

# Graphics specs on a real terminal (Phase 5). They run only with NC_GRAPHICS=1,
# inside Kitty or Ghostty, with the TERM of the terminal:
#
#   NC_GRAPHICS=1 bundle exec rspec spec/graphics
#   NC_GRAPHICS=1 NC_GRAPHICS_HOLD=3 bundle exec rspec spec/graphics  # by eye
#
# Without the variable RSpec excludes the group (if: metadata), so the normal
# suite and the CI do not see it. Each test runs in a child process (probe.rb)
# that inherits the terminal: a single context per process. The child stays in
# the foreground process group: in the background (for example under timeout
# without --foreground) the kernel would stop it with SIGTTOU.
RSpec.describe "Blitters and keys on a real terminal (Kitty, Ghostty)", if: ENV["NC_GRAPHICS"] == "1" do
  # Expected values for notcurses 3.0.18: heuristics of termdesc.c:735-765
  # (Kitty) and termdesc.c:930-934 (Ghostty); Ghostty gets the pixels from the
  # kitty graphics query (termdesc.c:1527-1535). The octants exist only in foot
  # >= 1.20.
  def expected
    caps = {quadrants: true, sextants: true, octants: false, braille: true, halfblocks: true}
    {
      kitty: {prefix: "Kitty ", pixel_support: "kitty_animated", caps: caps},
      ghostty: {prefix: "ghostty ", pixel_support: "kitty_static", caps: caps}
    }.fetch(terminal)
  end

  def terminal
    return :kitty if ENV["TERM"] == "xterm-kitty"

    :ghostty if ENV["TERM"] == "xterm-ghostty" || ENV["TERM_PROGRAM"] == "ghostty"
  end

  def lib_dir = File.expand_path("../../lib", __dir__)

  # Runs probe.rb in the given mode. The block runs while the child is alive (to
  # send the keys) and receives the path of the outcome.
  # @return [Hash] the JSON outcome of the child
  def run_probe(mode, timeout: 60)
    Dir.mktmpdir("nc-graphics") do |dir|
      out = File.join(dir, "#{mode}.json")
      pid = spawn(RbConfig.ruby, "-I", lib_dir, File.expand_path("probe.rb", __dir__), mode, out)
      begin
        yield out if block_given?
        deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
        until Process.wait2(pid, Process::WNOHANG)
          raise "probe.rb #{mode} hung after #{timeout} s" if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline

          sleep 0.05
        end
        pid = nil
      ensure
        if pid
          Process.kill(:KILL, pid)
          Process.wait(pid)
          restore_terminal
        end
      end
      raise "probe.rb #{mode} did not write the outcome" unless File.exist?(out)

      JSON.parse(File.read(out), symbolize_names: true)
    end
  end

  # After a killed child: tty mode, normal screen, visible cursor, kitty images
  # deleted (rule 16 of Phase 5).
  def restore_terminal
    system("stty", "sane")
    $stdout.write("\e[?1049l\e[?25h\e_Ga=d\e\\")
    $stdout.flush
  end

  def wait_ready(out, n)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 10
    sleep 0.05 until File.exist?("#{out}.ready.#{n}") || Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
    raise "probe.rb is not ready for the keys (step #{n})" unless File.exist?("#{out}.ready.#{n}")
  end

  # kitty @ with the socket of KITTY_LISTEN_ON and stdin from /dev/null: without
  # a socket kitty @ would talk to Kitty on the tty, where the child also reads.
  # @return [String, nil] the output of the command, nil if it fails
  def kitty(*args)
    output = IO.popen(["kitty", "@", "--to", ENV.fetch("KITTY_LISTEN_ON"), *args], in: File::NULL, err: File::NULL,
      &:read)
    output if $?.success?
  rescue SystemCallError
    nil
  end

  def send_key(*keys) = kitty("send-key", "--match", "id:#{ENV.fetch("KITTY_WINDOW_ID")}", *keys)

  def skip_without_kitty_remote
    skip "only in Kitty" unless terminal == :kitty
    skip "needs the remote control of Kitty with a socket (KITTY_LISTEN_ON)" unless ENV["KITTY_LISTEN_ON"] &&
      ENV["KITTY_WINDOW_ID"] && kitty("ls")
  end

  before do
    skip "needs a terminal: stdin and stdout must be a tty" unless $stdin.tty? && $stdout.tty?
    skip "terminal not supported (TERM=#{ENV["TERM"].inspect}): it needs Kitty or Ghostty" unless terminal
  end

  it "detects the terminal and the capabilities, and each available blitter draws with no_degrade: true" do
    res = run_probe("context")
    aggregate_failures do
      expect(res[:error]).to be_nil
      expect(res[:detected_terminal]).to start_with(expected[:prefix])
      expect(res[:pixel_support]).to eq(expected[:pixel_support])
      expect(res[:caps]).to eq(expected[:caps])
      expect(res[:pixel_geom]).to include(cell_pixel_y: be_positive, cell_pixel_x: be_positive, pixel_y: be_positive)
      expect(res[:blits].except(:octant)).to eq(pixel: "ok", quad: "ok", sextant: "ok", braille: "ok", half: "ok",
        ascii: "ok")
      expect(res[:blits][:octant]).to start_with("Notcurses::VisualError")
    end
  end

  it "Direct#render_image with the :pixel blitter" do
    res = run_probe("direct")
    expect(res).to include(can_pixel: true, render_image: "ok")
    expect(res[:detected_terminal]).to start_with(expected[:prefix])
  end

  it "Direct#stream draws each frame over the previous one with :half, :quad and :pixel (ICH-284)" do
    res = run_probe("stream")
    expect(res[:error]).to be_nil
    aggregate_failures do
      {half: 4, quad: 4, pixel: nil}.each do |blitter, rows|
        run = res[:runs].fetch(blitter)
        before_row = run[:before][0]
        expect(run[:after].size).to eq(4), "#{blitter}: frame #{run[:after].size}"
        expect(run[:after].uniq.size).to eq(1), "#{blitter}: the cursor moves between the frames #{run[:after]}"
        expect(run[:after][0][0]).to eq(before_row + rows) if rows
        expect(run[:after][0][0]).to be > before_row
      end
    end
  end

  it "Ctrl+C with CapsLock, with NumLock and alone is a signal in EventLoop#run (kitty @ send-key, ICH-280)" do
    skip_without_kitty_remote
    keys = %w[ctrl+caps_lock+c ctrl+num_lock+c ctrl+c]
    res = run_probe("signals") do |out|
      keys.each.with_index(1) do |key, n|
        wait_ready(out, n)
        send_key(key)
      end
    end
    expect(res[:error]).to be_nil
    expect(res[:runs]).to eq([{reason: "interrupt", on_key: []}] * 3)
  end

  it "the wide glyph under the cursor stays whole in the last column of the TextInput (kitty @ send-key, ICH-281)" do
    skip_without_kitty_remote
    screen = nil
    res = run_probe("wide") do |out|
      wait_ready(out, 1)
      send_key("left")
      sleep 0.5
      screen = kitty("get-text", "--match", "id:#{ENV.fetch("KITTY_WINDOW_ID")}", "--extent", "screen")
      send_key("ctrl+x")
    end
    expect(res[:error]).to be_nil
    expect(res).to include(reason: "stop", position: res[:cols] - 1, cursor: [0, res[:cols] - 2])
    expect(screen.to_s.lines.first.to_s.rstrip).to end_with("a漢")
  end
end
