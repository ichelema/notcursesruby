# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
require "rspec"
require "notcurses/ffi"
require "fileutils"
require "open3"
require "rbconfig"
require "tmpdir"
require_relative "support/nc_helpers"

RSpec.describe Notcurses::FFI do
  it "loads the library without error" do
    expect { Notcurses::FFI }.not_to raise_error
  end

  it "returns a version string" do
    version = Notcurses::FFI.notcurses_version
    expect(version).to be_a(String)
    expect(version).to match(/\d+\.\d+\.\d+/)
  end

  # ICH-684: Menu.new searches the shortcut as ncmenu_create does, with towlower(wint_t) of libc (menu.c:43-61).
  it "binds towlower of libc and keeps the 32 bits of the argument" do
    expect(Notcurses::FFI.towlower(0x41)).to eq(0x61)
    expect(Notcurses::FFI.towlower(0x61)).to eq(0x61)
    expect(Notcurses::FFI.towlower(0xFFFF_FFFF)).to eq(0xFFFF_FFFF) # WEOF comes back unchanged
  end

  it "can init and stop without crash" do
    # uses /dev/null as the output, so that it does not take the terminal
    opts = Notcurses::FFI::NotcursesOptions.new
    fp = Notcurses::FFI.fopen("/dev/null", "w")
    nc = Notcurses::FFI.notcurses_init(opts, fp)
    expect(nc).not_to be_null
    result = Notcurses::FFI.notcurses_stop(nc)
    expect(result).to eq(0)
    Notcurses::FFI.fclose(fp)
  end

  # On FreeBSD, NetBSD, OpenBSD and Linux i386/ppc64/riscv64/s390x the
  # types.conf of ffi has no wchar_t and uintmax_t. A copy of the ffi gem
  # without the two typedefs simulates those platforms in a child process.
  it "works when the ffi types.conf has no wchar_t and uintmax_t" do
    Dir.mktmpdir do |dir|
      FileUtils.cp_r(File.join(Gem.loaded_specs["ffi"].full_gem_path, "lib"), dir)
      conf = File.join(dir, "lib", "ffi", "platform", FFI::Platform::NAME, "types.conf")
      File.write(conf, File.readlines(conf).grep_v(/^rbx\.platform\.typedef\.(wchar_t|uintmax_t) /).join)
      ffi_c_dir = File.dirname($LOADED_FEATURES.grep(/ffi_c\./).first) # also with an ffi gem compiled from source
      script = <<~RUBY
        require 'notcurses'
        raise 'wcwidth' unless Notcurses::FFI.wcwidth(0x4e00) == 2
        raise 'metric' unless Notcurses.metric(1234) == '1.23K'
        Notcurses::Direct.open(output: '/dev/null', termtype: 'xterm-256color') do |d|
          d.box(3, 3)
          d.box(3, 3, set: '┌┐└┘─│')
          d.box(3, 3, set: :heavy)
          d.box(3, 3, set: :ascii)
        end
        Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true,
                                drain_input: true) do |nc|
          raise 'putwc_stained' unless Notcurses::FFI.ncplane_putwc_stained(nc.stdplane.to_ptr, 0x4e00) == 2
        end
        puts 'ok'
      RUBY
      lib = File.expand_path("../lib", __dir__)
      cmd = [RbConfig.ruby, "--disable-gems", "-I", File.join(dir, "lib"), "-I", ffi_c_dir, "-I", lib, "-e", script]
      out, status = Open3.capture2e({"RUBYOPT" => nil}, *cmd, stdin_data: "")
      expect(status.exitstatus).to eq(0), out
      expect(out).to include("ok")
    end
  end

  # ICH-483: FFI.free frees with the allocator of the process, also the one of
  # LD_PRELOAD, the memory of strdup (ncwcsrtombs, and therefore
  # ncplane_putwegc) and the memory allocated by notcurses (ncplane_contents).
  # The string of 2000 bytes makes the free of glibc abort at the first call:
  # below 1032 bytes glibc puts the block in the tcache without checks, and the
  # abort depends on the heap.
  it "FFI.free frees the memory of the C code also with an allocator in LD_PRELOAD" do
    skip "needs libc_malloc_debug from glibc" unless File.exist?(NcHelpers::MALLOC_DEBUG)
    script = <<~'RUBY'
      require 'notcurses'
      F = Notcurses::FFI
      wide = lambda do |str|
        FFI::MemoryPointer.new(:int32, str.size + 1).tap { |buf| buf.write_array_of_int32(str.codepoints + [0]) }
      end
      Notcurses::Context.open(output: '/dev/null', termtype: 'xterm-256color', suppress_banners: true) do |nc|
        plane = nc.stdplane.create_child(rows: 2, cols: 10).to_ptr
        sbytes = FFI::MemoryPointer.new(:size_t)
        long = wide.('a' * 2000)
        kan = wide.('漢')
        200.times do
          rc = F.ncplane_putwegc_yx(plane, 0, 0, long, sbytes)
          raise "putwegc_yx: #{rc}" unless rc == 1
        end
        2000.times do
          F.ncplane_cursor_move_yx(plane, 0, 0)
          rc = F.ncplane_putwegc(plane, kan, sbytes)
          raise "putwegc: #{rc}" unless rc == 2
        end
        # direct frees of blocks above 1032 bytes: they fail even if putwegc
        # freed the memory in another way
        20.times { F.free(F.ncwcsrtombs(long)) }
        full = nc.stdplane.create_child(rows: 30, cols: 80).to_ptr
        30.times { |y| F.ncplane_putstr_yx(full, y, 0, 'x' * 80) }
        20.times { F.free(F.ncplane_contents(full, 0, 0, 0, 0)) }
      end
      puts 'ok'
    RUBY
    expect(NcHelpers.heap_check(script, timeout: 60)).to eq([0, "ok\n"])
  end
end
