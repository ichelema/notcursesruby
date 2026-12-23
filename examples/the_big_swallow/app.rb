# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

# The Big Swallow (1901) by James Williamson, presented by Notcurses for Ruby.
# A show of about 100 seconds, in five acts:
#
#   ruby -Ilib examples/the_big_swallow/app.rb
#
# Watch it to the end before you read the code. q leaves the show.
#
# The film is in the public domain. For a real player see examples/video.

require "io/console"
require "notcurses"

class Show
  Quit = Class.new(StandardError)

  FILM = File.join(__dir__, "the_big_swallow.webm")
  GEM = File.join(__dir__, "../markdown/images/gem.png")

  # Frames of the film, from 1.
  SWALLOWED = 405 # the camera and the cameraman are gone, the screen is black
  CHEWING = 463 # the mouth closes
  LAST = 590

  WHITE = Notcurses::Channels.rgb(0xd8, 0xd8, 0xd8, 0, 0, 0)
  RED = Notcurses::Channels.rgb(0xe0, 0x1b, 0x3c, 0, 0, 0)
  BAR = Notcurses::Channels.rgb(0xff, 0xe4, 0xe8, 0x5a, 0x08, 0x18)

  TYPING = 0.032 # seconds for each character
  BLINK = 0.4
  FALL = 0.65 # seconds
  TIP = 13 # the row under the tip of the gem
  BOUNCE = [0, 1, 2, 3, 3, 4, 4, 4, 3, 3, 2, 1, 0, 0, 1, 1, 1, 0].freeze # rows, after the fall

  # Returns the reason if the show cannot start.
  def run
    on_stage do
      return "notcurses was built without video support" unless @context.can_open_videos?

      achievement
      demonstration
    end
    incident
    on_stage do
      play(CHEWING, LAST)
      aftermath
      manifesto
    end
    nil
  end

  private

  def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

  def on_stage
    Notcurses::Context.open(suppress_banners: true) do |context|
      @context = context
      @stage = context.stdplane
      @stage.set_base(channels: WHITE)
      yield
    end
  end

  # --- the five acts ---

  def achievement
    page(rows: 11, cols: 52) do |page|
      blink(page, 0, 0, 1.6)
      type(page, 0, "In 1901, James Williamson made a film.", hold: 1.6)
      type(page, 2, "125 years later, after decades of research,", hold: 0.8)
      type(page, 3, "billions of dollars in hardware development,", hold: 0.8)
      type(page, 4, "and countless breakthroughs in computer science...", hold: 1.6)
      type(page, 6, "We can finally watch it in a fucking terminal.", hold: 1.6)
      type(page, 8, "In Ruby.", hold: 2.8, color: RED)
      type(page, 10, "You're welcome.", hold: 1.6)
    end
  end

  def demonstration
    page(rows: 6, cols: 52) do |page|
      check(page, 0, "Initializing Notcurses", "OK")
      check(page, 1, "Loading video", "OK")
      check(page, 2, "Allocating memory", "OK")
      check(page, 3, "Justifying this project", "FAILED", color: RED, work: 1.6)
      pause(1)
      put(page, 5, 0, "Proceeding anyway.")
      pause(1.6)
    end
    play(1, SWALLOWED)
  end

  # Outside notcurses, on the screen of the shell.
  def incident
    quote = (RUBY_VERSION < "3.4") ? "`" : "'" # as this Ruby writes it
    report <<~BUG, 3.5
      player.rb:42: [BUG] Segmentation fault at 0x0000000000000000
      #{RUBY_DESCRIPTION}

      -- Control frame information -----------------------------------------------
      c:0005 p:---- s:0025 e:000024 l:y b:0001 CFUNC  :ncvisual_blit
      c:0004 p:0031 s:0018 e:000016 l:y b:0001 METHOD player.rb:42
      c:0003 p:0012 s:0012 e:000011 l:y b:0001 METHOD player.rb:41
      c:0002 p:0009 s:0006 e:000005 l:y b:0001 METHOD player.rb:40 [FINISH]
      c:0001 p:0000 s:0003 E:000a70 l:y b:---- DUMMY  [FINISH]

    BUG
    report <<~BACKTRACE, 2.6
      -- Ruby level backtrace information ----------------------------------------
      player.rb:42:in #{quote}render'
      player.rb:41:in #{quote}play'
      player.rb:40:in #{quote}swallow'

    BACKTRACE
    # a real message of notcurses, from notcurses.c
    report "notcurses_core_init:1398:alas, you will not be going to space today.\n\n", 1.6
    report "[ERROR] Video decoder missing.\n", 0.9
    report "[ERROR] Camera missing.\n", 0.9
    report "[ERROR] Cameraman missing.\n\n", 2.5
    report "[WARN] Something is chewing.\n", 2.2
  end

  def aftermath
    page(rows: 9, cols: 52) do |page|
      pause(1)
      put(page, 0, 0, "Playback completed successfully.")
      pause(1.2)
      put(page, 2, 0, "Frames dropped:       0")
      pause(0.5)
      put(page, 3, 0, "Cameras consumed:     1")
      pause(0.5)
      put(page, 4, 0, "Cameramen consumed:   1")
      pause(1.6)
      put(page, 6, 0, "Running garbage collector...")
      blink(page, 6, 28, 3.2)
      put(page, 8, 0, "[WARN] Garbage collector refuses to get involved.", RED)
      pause(2.6)
    end
  end

  def manifesto
    page(rows: 20, cols: 50) do |page|
      drop_gem(page)
      page.on_styles(:bold)
      open_title(page, 17, "NOTCURSES FOR RUBY".chars.join(" "))
      page.off_styles(:bold)
      pause(0.6)
      type(page, 19, "Because a terminal is a terrible thing to waste.", hold: 2.4)
      @context.can_fade? ? page.fadeout(1.5) : pause(1.5)
    end
    page(rows: 1, cols: 45) do |page|
      pause(1)
      type(page, 0, "The graphical user interface was a mistake.", hold: 3)
    end
  end

  # notcurses 2.3.12 is "drop a gem on 'em".
  def drop_gem(page)
    pause(0.8)
    y, x = page.yx
    gem = @stage.create_child(rows: 16, cols: 32, y: -16, x: x + 9)
    draw_gem(gem, 0)
    start = now
    while (time = (now - start) / FALL) < 1
      gem.move(((y + 16) * time * time).round - 16, x + 9)
      pause(0.015)
    end
    land(gem, y, x + 9)
    draw_gem(page, 9) # on the page, for the fadeout
    gem.close
  end

  # The gem bounces, and a wave runs from it to the sides of the screen.
  def land(gem, y, x)
    cols = @stage.dim_x
    wave = @stage.create_child(rows: 1, cols: cols, y: y + TIP, x: 0)
    [BOUNCE.size, (cols / 8) + 6].max.times do |step|
      gem.move(y - BOUNCE.fetch(step, 0), x)
      front = step * 4
      put(wave, 0, 0, Array.new(cols) { |col| (col - (cols / 2)).abs.between?(front - 24, front) ? "━" : " " }.join, RED)
      pause(0.025)
    end
    wave.close
  end

  def draw_gem(plane, column)
    Notcurses::Visual.open(GEM) do |gem|
      gem.resize_noninterpolative(32, 32)
      gem.blit(plane: plane, blitter: :half, y: 0, x: column)
    end
  end

  # --- the film ---

  # Shows the frames from first to last. The times are the ones of the file: on
  # a slow terminal the late frames are skipped, so the show keeps its rhythm.
  def play(first, last)
    Notcurses::Visual.open(FILM) do |film|
      (first - 1).times { film.decode }
      screen = create_screen
      frame = first - 1
      drawn = 0
      film.stream(plane: screen, blitter: pixel? ? :pixel : :half, scale: :scale, y: :center, x: :center,
        no_interpolate: pixel?) do |_plane, deadline|
        frame += 1
        next :stop if frame > last
        next if now > deadline && now - drawn < 0.25

        draw_player(frame)
        pause([deadline - now, 0].max)
        drawn = now
      end
      screen.close
    end
    @stage.erase
  end

  def pixel? = @context.can_pixel?

  # Between the first and the last row, at most 960x720 pixels.
  def create_screen
    rows, cols = @context.dims
    rows -= 2
    if pixel?
      cell = @stage.pixel_geom
      rows = [720 / cell[:cell_pixel_y], rows].min
      cols = [960 / cell[:cell_pixel_x], cols].min
    end
    @stage.create_child(rows: rows, cols: cols, y: :center, x: :center)
  end

  def draw_player(frame)
    rows, cols = @context.dims
    put(@stage, 0, 0, format("frame %06d", frame), RED)
    put(@stage, rows - 1, 0, " ▶ The Big Swallow (1901)  James Williamson".ljust(cols)[0, cols], BAR)
  end

  # --- the text ---

  # A black page in the middle of the screen.
  def page(rows:, cols:)
    @stage.create_child(rows: rows, cols: cols, y: :center, x: :center) do |page|
      page.set_base(channels: WHITE)
      yield page
    end
  end

  def put(plane, row, column, text, color = WHITE)
    plane.channels = color
    plane.putstr(text, y: row, x: column)
  end

  def type(page, row, text, hold:, color: WHITE)
    text.each_char.with_index do |char, column|
      put(page, row, column, char, color)
      put(page, row, column + 1, "█", RED)
      pause(TYPING)
    end
    blink(page, row, text.size, hold)
  end

  # A blinking cursor.
  def blink(page, row, column, seconds)
    (seconds / BLINK).round.times do |count|
      put(page, row, column, count.even? ? "█" : " ", RED)
      pause(BLINK)
    end
    put(page, row, column, " ")
  end

  def check(page, row, label, result, color: WHITE, work: 0.5)
    label.ljust(35, ".").each_char.with_index do |char, column|
      put(page, row, column, char)
      pause(work / 35) if column >= label.size
    end
    pause(0.2)
    put(page, row, 36, result, color)
    pause(0.3)
  end

  # Opens the title from its middle.
  def open_title(page, row, title)
    middle = title.size / 2
    left = (page.dim_x - title.size) / 2
    0.upto(middle) do |half|
      put(page, row, left + middle - half, title[(middle - half)..(middle + half)], RED)
      pause(0.05)
    end
  end

  # The pause outside notcurses: q leaves the show here too, but not Esc, because here an
  # arrow key also begins with an Esc.
  def report(text, seconds)
    $stderr.print(text)
    finish = now + seconds
    while (left = finish - now).positive?
      raise Quit if IO.console.getch(min: 0, time: left, intr: true) == "q"
    end
  end

  # Shows what is on the stage for some seconds. q or Esc leaves the show.
  def pause(seconds)
    @context.render
    finish = now + seconds
    while (left = finish - now).positive?
      input = @context.get(timeout: left)
      raise Quit if input && ["q".ord, Notcurses::Key::ESC, Notcurses::Key::EOF].include?(input.id)
    end
  end
end

abort "The film is not in the gem: run the show from a checkout" unless File.exist?(Show::FILM)

console = IO.console
abort "The show needs a terminal" unless console

rows, cols = console.winsize
abort "The show needs a terminal of at least 24 rows and 80 columns" if rows < 24 || cols < 80

# Without echo the screen of the shell stays clean between the two halves of the show.
error = console.noecho do
  Show.new.run
rescue Show::Quit, Interrupt
  nil
ensure
  console.iflush
end
abort error if error
