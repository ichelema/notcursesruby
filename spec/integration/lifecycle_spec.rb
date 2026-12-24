# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require "open3"
require "rbconfig"
require_relative "../support/nc_helpers"

# Lifecycle of the wrapper objects together: context, planes, piles, visuals,
# fade snapshots, GC, exclusive contexts, process exit.
RSpec.describe "Lifecycle (integration)" do
  LIB = File.expand_path("../../lib", __dir__)

  # Planes of the pile of plane, counted by walking the z-order.
  def pile_count(plane)
    count = 0
    cur = plane.pile_top
    while cur
      count += 1
      cur = cur.below
    end
    count
  end

  def rgba_visual
    Notcurses::Visual.from_rgba(([255, 0, 0, 255] * 4).pack("C*"), rows: 2, cols: 2)
  end

  def run_child(script, timeout:) = NcHelpers.run_child(script, timeout:, env: {"TERM" => "xterm-256color"})

  # Common start of the child scripts: name is the FFI function that raises
  # Interrupt on return, the way Ruby delivers a SIGINT that arrived during the
  # C call, when $interrupt contains :raise.
  def interrupt_prelude(name) = <<~RUBY
    at_exit { puts "calls at exit=\#{$calls}" } # runs after the at_exit of the wrapper
    require 'notcurses'
    $stdout.sync = true
    $calls = 0
    $interrupt = []
    Notcurses::FFI.singleton_class.prepend(Module.new do
      def #{name}(ptr) = super.tap { $calls += 1; raise Interrupt if $interrupt.delete(:raise) }
    end)
    OPTS = { output: '/dev/null', termtype: 'xterm-256color', drain_input: true }.freeze
  RUBY

  it "Context.open with a block closes the context and invalidates planes, piles and visuals, also after an exception" do
    kept = {}
    expect do
      NcHelpers.open_context do |nc|
        kept[:child] = nc.stdplane.create_child(rows: 2, cols: 2)
        kept[:grandchild] = kept[:child].create_child(rows: 1, cols: 1)
        kept[:pile] = nc.create_pile(rows: 2, cols: 2)
        kept[:borrowed] = kept[:grandchild].pile_top
        kept[:visual] = rgba_visual
        kept[:std] = nc.stdplane
        raise "boom"
      end
    end.to raise_error(RuntimeError, "boom")
    kept.each do |name, obj|
      expect(obj).to be_closed, "#{name} should be closed"
    end
    expect { kept[:child].dims }.to raise_error(Notcurses::ClosedError)
    expect(Notcurses.active_context).to be_nil
  end

  it "drop_planes destroys the planes of all the piles except the stdplane" do
    NcHelpers.open_context do |nc|
      std = nc.stdplane
      before = pile_count(std)
      a = std.create_child(rows: 1, cols: 1)
      b = a.create_child(rows: 1, cols: 1)
      pile = nc.create_pile(rows: 1, cols: 1)
      pile.create_child(rows: 1, cols: 1)
      expect(pile_count(std)).to eq(before + 2)
      expect(nc.drop_planes).to equal(nc)
      expect([a, b, pile]).to all(be_closed)
      expect(std).not_to be_closed
      expect(pile_count(std)).to eq(1)
      expect(std.create_child(rows: 1, cols: 1)).not_to be_closed
    end
  end

  it "drop_planes and close close all the children even if a close raises, then raise the exception again" do
    failing = Struct.new(:ctx) do
      def close
        ctx.disown(self)
        raise SystemExit, "exit saved by the block of a child"
      end
    end
    NcHelpers.open_context do |nc|
      bar = Notcurses::ProgBar.new(nc.stdplane.create_child(rows: 1, cols: 10))
      nc.adopt(failing.new(nc)) # adopted later: it is closed first
      expect { nc.drop_planes }.to raise_error(SystemExit)
      expect(bar).to be_closed
      bar = Notcurses::ProgBar.new(nc.stdplane.create_child(rows: 1, cols: 10))
      nc.adopt(failing.new(nc))
      expect { nc.close }.to raise_error(SystemExit)
      expect(bar).to be_closed
      expect(nc).to be_closed
      expect(Notcurses.active_context).to be_nil
    end
  end

  it "the GC does not destroy the planes: they stay in the C code until the context destroys them" do
    NcHelpers.open_context do |nc|
      std = nc.stdplane
      before = pile_count(std)
      10.times { std.create_child(rows: 1, cols: 1) }
      GC.start(full_mark: true, immediate_sweep: true)
      expect(pile_count(std)).to eq(before + 10)
      nc.drop_planes
      expect(pile_count(std)).to eq(1)
    end
  end

  it "Context and Direct exclude each other" do
    NcHelpers.open_context do
      expect { Notcurses::Direct.new(output: "/dev/null", termtype: "xterm-256color") }
        .to raise_error(Notcurses::InitError, /already active/)
    end
    Notcurses::Direct.open(output: "/dev/null", termtype: "xterm-256color", drain_input: true) do
      expect { NcHelpers.open_context }.to raise_error(Notcurses::InitError, /already active/)
    end
    NcHelpers.open_context { |nc| expect(nc).not_to be_closed }
  end

  it "closed resources raise ClosedError and close is idempotent" do
    NcHelpers.open_context do |nc|
      plane = nc.stdplane.create_child(rows: 1, cols: 3)
      plane.putstr("abc", y: 0, x: 0)
      resources = [plane.fade_context, rgba_visual, nc.palette, plane]
      resources.each do |res|
        expect(res.close).to be_nil
        expect(res.close).to be_nil
        expect(res).to be_closed
        expect { res.to_ptr }.to raise_error(Notcurses::ClosedError)
      end
    end
  end

  it "inside a resize callback planes cannot be destroyed: the error leaves the resize" do
    NcHelpers.open_context do |nc|
      parent = nc.stdplane.create_child(rows: 4, cols: 4)
      victim = parent.create_child(rows: 1, cols: 1)
      child = parent.create_child(rows: 2, cols: 2, resize: ->(_plane) { victim.close })
      expect { parent.resize(5, 5) }.to raise_error(Notcurses::PlaneError, /callback/)
      expect(victim).not_to be_closed
      expect(child).not_to be_closed
      victim.close
      expect(victim).to be_closed
    end
  end

  it "a context left open is closed at the exit of the process" do
    # the at_exit hooks run in reverse order: this one, registered before the
    # require, runs after the one of the wrapper
    script = <<~RUBY
      at_exit { warn($nc.closed? ? 'context closed' : 'context open') }
      require 'notcurses'
      $nc = Notcurses::Context.new(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true)
      $nc.stdplane.create_child(rows: 1, cols: 1)
    RUBY
    out, status = Open3.capture2e({"TERM" => "xterm-256color"}, RbConfig.ruby, "-I", LIB, "-e", script, stdin_data: "")
    expect(status).to be_success
    expect(out).to include("context closed")
  end

  it "Context#close interrupted on return from notcurses_stop leaves the context closed and the registry free" do
    script = interrupt_prelude("notcurses_stop") + <<~'RUBY'
      nc = Notcurses::Context.new(**OPTS, suppress_banners: true)
      plane = nc.stdplane.create_child(rows: 1, cols: 1)
      $interrupt << :raise
      begin
        nc.close
        puts 'no Interrupt'
      rescue Interrupt
        puts "closed=#{nc.closed?} active=#{Notcurses.active_context.inspect}"
      end
      [-> { nc.stdplane }, -> { plane.dims }].each do |use|
        use.call
        puts 'usable'
      rescue Notcurses::ClosedError
        puts 'ClosedError'
      end
      nc.close
      puts "calls after close=#{$calls}"
      Notcurses::Context.open(**OPTS, suppress_banners: true) { puts 'reopened' }
    RUBY
    out, status, timed_out = run_child(script, timeout: 30)
    expect(timed_out).to be(false), out
    expect(out).to include("closed=true active=nil", "calls after close=1", "reopened", "calls at exit=2")
    expect(out.scan("ClosedError").size).to eq(2), out
    expect(status).to be_success, out
  end

  it "Direct#close interrupted on return from ncdirect_stop leaves the context closed and the registry free" do
    script = interrupt_prelude("ncdirect_stop") + <<~'RUBY'
      d = Notcurses::Direct.new(**OPTS)
      $interrupt << :raise
      begin
        d.close
        puts 'no Interrupt'
      rescue Interrupt
        puts "closed=#{d.closed?} active=#{Notcurses.active_context.inspect}"
      end
      begin
        d.dims
        puts 'usable'
      rescue Notcurses::ClosedError
        puts 'ClosedError'
      end
      d.close
      puts "calls after close=#{$calls}"
      Notcurses::Direct.open(**OPTS) { puts 'reopened' }
    RUBY
    out, status, timed_out = run_child(script, timeout: 30)
    expect(timed_out).to be(false), out
    expect(out).to include("closed=true active=nil", "ClosedError", "calls after close=1", "reopened",
      "calls at exit=2")
    expect(status).to be_success, out
  end

  it "drop_planes interrupted after an ncplane_destroy invalidates only the destroyed planes" do
    script = interrupt_prelude("ncplane_destroy") + <<~'RUBY'
      nc = Notcurses::Context.new(**OPTS, suppress_banners: true)
      planes = Array.new(3) { nc.stdplane.create_child(rows: 1, cols: 1) }
      generation = nc.generation
      $interrupt << :raise
      begin
        nc.drop_planes
        puts 'no Interrupt'
      rescue Interrupt
        puts "closed=#{planes.map(&:closed?).join(',')} generation grown=#{nc.generation > generation}"
      end
      planes.last.close # the destroyed plane: without the invalidation it is a double free
      planes.first.dims
      puts 'still usable'
      nc.drop_planes
      puts "after drop closed=#{planes.map(&:closed?).join(',')}"
      nc.close
      puts 'context closed'
    RUBY
    out, status, timed_out = run_child(script, timeout: 30)
    expect(timed_out).to be(false), out
    expect(out).to include("closed=false,false,true generation grown=true", "still usable",
      "after drop closed=true,true,true", "context closed")
    expect(status).to be_success, out
  end

  it "drop_planes interrupted on return from notcurses_drop_planes considers all the planes destroyed" do
    script = interrupt_prelude("notcurses_drop_planes") + <<~'RUBY'
      nc = Notcurses::Context.new(**OPTS, suppress_banners: true)
      planes = Array.new(3) { nc.stdplane.create_child(rows: 1, cols: 1) }
      generation = nc.generation
      $interrupt << :raise
      begin
        nc.drop_planes
        puts 'no Interrupt'
      rescue Interrupt
        puts "closed=#{planes.map(&:closed?).join(',')} generation grown=#{nc.generation > generation}"
      end
      nc.stdplane.dims
      nc.drop_planes
      nc.close
      puts 'context closed'
    RUBY
    out, status, timed_out = run_child(script, timeout: 30)
    expect(timed_out).to be(false), out
    expect(out).to include("closed=true,true,true generation grown=true", "context closed")
    expect(status).to be_success, out
  end

  it "in a fork child Context#close and Direct#close do not call notcurses and do not hang" do
    script = <<~'RUBY'
      $parent = Process.pid
      at_exit { puts "grandchild active=#{Notcurses.active_context.inspect} calls=#{$calls}" unless Process.pid == $parent }
      require 'notcurses'
      $stdout.sync = true
      # C calls that the close of the grandchild must not make
      $calls = Hash.new(0)
      Notcurses::FFI.singleton_class.prepend(Module.new do
        def notcurses_stop(ptr) = super.tap { $calls[:notcurses_stop] += 1 }
        def ncdirect_stop(ptr) = super.tap { $calls[:ncdirect_stop] += 1 }
        def ncdirect_flush(ptr) = super.tap { $calls[:ncdirect_flush] += 1 }
        def ncdirect_set_fg_default(ptr) = super.tap { $calls[:ncdirect_set_fg_default] += 1 }
        def ncdirect_set_bg_default(ptr) = super.tap { $calls[:ncdirect_set_bg_default] += 1 }
        def ncdirect_set_styles(ptr, styles) = super.tap { $calls[:ncdirect_set_styles] += 1 }
      end)
      opts = { output: '/dev/null', termtype: 'xterm-256color', drain_input: true }
      [[Notcurses::Context, { suppress_banners: true }], [Notcurses::Direct, {}]].each do |klass, extra|
        klass.open(**opts, **extra) do
          t0 = Process.clock_gettime(Process::CLOCK_MONOTONIC)
          pid = fork
          $calls.clear if pid.nil? # the counts copied from the parent do not matter
          raise 'error in the grandchild' if pid.nil? # the grandchild leaves open through its ensure, that is, close
          deadline = t0 + 3
          until (done = Process.wait2(pid, Process::WNOHANG))
            break if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
            sleep 0.05
          end
          if done
            elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - t0
            puts "#{klass}: grandchild exited with #{done.last.exitstatus} #{elapsed < 1 ? 'within 1 s' : "in #{elapsed.round(1)} s"}"
          else
            puts "#{klass}: grandchild hung"
            Process.kill(:KILL, pid)
            Process.wait(pid)
          end
        end
      end
      puts 'fine'
    RUBY
    out, status, timed_out = run_child(script, timeout: 30)
    expect(timed_out).to be(false), out
    expect(out).to include("Notcurses::Context: grandchild exited with 1 within 1 s", "Notcurses::Direct: grandchild exited with 1 within 1 s",
      "fine")
    expect(out.scan("grandchild active=nil calls={}").size).to eq(2), out
    expect(status).to be_success, out
  end

  it "with output nil the text of Direct not flushed before a fork goes out only once on stdout" do
    script = <<~RUBY
      require 'notcurses'
      Notcurses::Direct.open(termtype: 'xterm-256color', drain_input: true) do |d|
        d.flush
        d.putstr('PENDING_TOKEN')
        pid = fork
        raise 'error in the grandchild' if pid.nil? # the grandchild leaves open through its ensure, that is, close
        Process.wait(pid)
      end
      puts 'fine'
    RUBY
    out, status, timed_out = run_child(script, timeout: 30)
    expect(timed_out).to be(false), out
    expect(out.scan("PENDING_TOKEN").size).to eq(1), out
    expect(out).to include("fine")
    expect(status).to be_success, out
  end

  it "with nested forks the text of Direct written by the intermediate child goes out only once" do
    script = <<~'RUBY'
      require 'notcurses'
      require 'tempfile'
      path = Tempfile.create('direct') { |f| f.path }
      Notcurses::Direct.open(output: path, termtype: 'xterm-256color', drain_input: true) do |d|
        d.flush
        d.putstr('FROM_ORIGINAL')
        pid = fork
        if pid.nil?
          d.putstr('FROM_INTERMEDIATE')
          inner = fork # the grandchild and the intermediate child close the inherited Direct and exit normally
          d.close
          Process.wait(inner) if inner
          exit 0
        end
        Process.wait(pid)
      end
      text = File.read(path)
      File.delete(path)
      puts "FROM_ORIGINAL=#{text.scan('FROM_ORIGINAL').size} FROM_INTERMEDIATE=#{text.scan('FROM_INTERMEDIATE').size}"
    RUBY
    out, status, timed_out = run_child(script, timeout: 30)
    expect(timed_out).to be(false), out
    expect(out).to include("FROM_ORIGINAL=1 FROM_INTERMEDIATE=1")
    expect(status).to be_success, out
  end

  # Ruby forbids Mutex#lock in a trap handler: close must free the registry anyway.
  {"Notcurses::Context" => "**OPTS, suppress_banners: true", "Notcurses::Direct" => "**OPTS"}.each do |klass, args|
    it "#{klass}#close works inside a trap handler and frees the registry" do
      script = <<~RUBY
        require 'notcurses'
        $stdout.sync = true
        OPTS = { output: '/dev/null', termtype: 'xterm-256color', drain_input: true }.freeze
        first = #{klass}.new(#{args})
        trap('USR1') { first.close }
        Process.kill(:USR1, Process.pid)
        sleep 0.3
        puts "after USR1 closed=\#{first.closed?} active=\#{Notcurses.active_context.inspect}"
        second = #{klass}.new(#{args})
        trap('TERM') do
          second.close
          puts "active=\#{Notcurses.active_context.inspect}"
          exit 0
        end
        Process.kill(:TERM, Process.pid)
        sleep 5
        puts 'the handler did not exit'
      RUBY
      out, status, timed_out = run_child(script, timeout: 30)
      expect(timed_out).to be(false), out
      expect(out).to include("after USR1 closed=true active=nil", "active=nil")
      expect(out).not_to include("the handler did not exit")
      expect(status).to be_success, out
    end
  end
end
