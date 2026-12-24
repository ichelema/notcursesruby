# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

module Notcurses
  # Starts a program and passes its output (stdout and stderr together) to a
  # block, which writes it on a plane: the equivalent of +ncsubproc+, written in
  # pure Ruby with +Process.spawn+ and the reading thread of {FdPlane}.
  #
  # Why not the C version: in 3.0.18 +ncsubproc_destroy+ with the child still
  # alive deadlocks with Ruby (it waits for a C thread that waits for the GVL),
  # leaves 3 fds open per process, the child inherits the stdin of notcurses, a
  # failed exec is not reported, the SIGKILL of the destroy can hit a recycled
  # PID and +restart_period+ is ignored. Here:
  # - a failed exec raises at once (Errno::ENOENT, Errno::EACCES, ...);
  # - the stdin of the child is /dev/null and the child does not inherit other
  #   fds;
  # - {#close} kills the child only if it has not been reaped yet (SIGKILL, as
  #   in C), reaps it and closes all the fds.
  #
  # Differences from C: on_done: arrives when the output has ended (EOF of the
  # pipe) and the child has exited, with the Process::Status; the C code calls
  # it at the exit of the child, even with data still to read, without the
  # status. A grandchild that keeps the pipe open delays on_done: until its own
  # exit (or until {#close}).
  #
  # Threads, plane, errors of the block: as in {FdPlane}.
  #
  # @example
  #   plane = nc.stdplane.create_child(rows: 10, cols: 60)
  #   done = Queue.new
  #   sub = Notcurses::Subprocess.new(plane, 'ls', '-l', on_done: ->(_s, status) { done << status }) do |s, bytes|
  #     s.plane.putstr(bytes.force_encoding('UTF-8').scrub('?').gsub(/[\x00-\x09\x0b-\x1f\x7f]/, ' '))
  #   end
  #   status = done.pop(timeout: 5) # Queue#pop(timeout:) requires Ruby 3.2
  #   nc.render
  #   sub.close
  class Subprocess < FdPlane
    # Seconds of wait for the child after the SIGKILL of {#close}: after that,
    # close returns nil (a child blocked in the kernel, state D).
    KILL_TIMEOUT = 5.0

    # Starts program with the arguments args (pure Ruby: replaces
    # +ncsubproc_createv+, +ncsubproc_createvp+ and +ncsubproc_createvpe+) and a
    # thread that reads its output. The program runs without a shell: the
    # arguments are not interpreted.
    #
    # @param plane [Plane] plane on which the block writes: it still belongs to
    #   the caller (it is not destroyed); the wrapper turns on its scrolling
    # @param program [String] program to run, not empty
    # @param args [Array<String>] arguments (argv[1..]); argv[0] is program
    # @param env [Hash{String => String}, nil] nil = the child inherits the
    #   environment; a Hash = the only environment of the child (like
    #   +execvpe+). If the Hash contains PATH, the search for program uses that
    #   PATH (the C code uses that of the process)
    # @param path [Boolean] true = searches for program in the PATH if it does
    #   not contain "/" (+execvp+); false = program is a path, relative to the
    #   current directory if it does not contain "/" (+execv+)
    # @param on_data [#call, nil] alternative to the block, useful with +open+:
    #   +call(subprocess, bytes)+
    # @param on_done [#call, nil] called once, in the reading thread, when the
    #   output has ended and the child has exited: +call(subprocess, status)+,
    #   with status a Process::Status, or nil if other code has reaped the child
    #   (for example +Process.wait+ without a pid). It is not called after
    #   {#close} nor after an exception in the block
    # @yieldparam subprocess [Subprocess] this object
    # @yieldparam bytes [String] bytes read, as in {FdPlane#initialize}
    # @raise [SystemCallError] if the program cannot be run (Errno::ENOENT,
    #   Errno::EACCES, ...)
    # @raise [ArgumentError] if the data block is missing, if both the block and
    #   on_data: are given, if program is empty, if a name in env is empty or
    #   contains "=", if a text is not valid UTF-8 or contains NUL
    # @raise [TypeError] if an argument does not have the right type
    # @raise [ClosedError] if the plane is closed
    # @raise [ThreadError] if the thread cannot be created (the child is killed)
    def initialize(plane, program, *args, env: nil, path: true, on_data: nil, on_done: nil, &block)
      callbacks = callbacks!(on_data, on_done, block)
      Util.ptr_of(plane, Plane, "plane")
      argv = [Util.string!(program, "program")] + args.each_with_index.map { |a, i| Util.string!(a, "args[#{i}]") }
      raise ArgumentError, "program è vuoto" if argv.first.empty?

      # execv: a name without "/" is relative to the current directory (fd.c:205)
      command = (Util.bool!(path, "path") || argv.first.include?("/")) ? argv.first : "./#{argv.first}"
      environment = (NilClass === env) ? nil : env!(env)
      reader = spawn!(environment, [command, argv.first], argv.drop(1))
      begin
        start!(plane, reader, false, callbacks)
      rescue Exception # rubocop:disable Lint/RescueException
        kill_child
        @waiter.join(KILL_TIMEOUT)
        reader.close
        raise
      end
    end

    # @return [Integer] PID of the child (for example to send it a signal with
    #   +Process.kill+ before {#close})
    # @raise [ClosedError] if the subprocess is closed
    def pid
      to_ptr
      @pid
    end

    # @return [Boolean] true when the output has ended and the child has exited
    #   (or after an exception in the block)
    # @raise [ClosedError] if the subprocess is closed
    def done? = super

    # Stops the reading, kills the child with SIGKILL if it has not been reaped
    # yet, reaps it and closes the pipe (pure Ruby: replaces
    # +ncsubproc_destroy+). For the reading thread, what {FdPlane#close} says
    # applies. It does not destroy the plane. Idempotent.
    #
    # @return [Process::Status, nil] exit status of the child (also on later
    #   calls); nil if other code has reaped the child or if it has not exited
    #   within {KILL_TIMEOUT} seconds of the SIGKILL
    # @raise [Exception] the first exception raised by the block or by on_done:
    #   (only once)
    def close = super
    alias_method :destroy, :close

    private

    # @return [Hash{String => String}]
    def env!(env)
      Util.hash!(env, "env").to_h do |key, value|
        name = Util.string!(key, "nome di env")
        if name.empty? || name.include?("=")
          raise ArgumentError, "nome di env #{Util.shown(key)} non valido (vuoto o con \"=\")"
        end

        [name, Util.string!(value, "env[#{name.inspect}]")]
      end
    end

    # Starts the child with stdout and stderr on the pipe and stdin from
    # /dev/null.
    # @return [IO] read end of the pipe
    def spawn!(environment, command, args)
      reader, writer = IO.pipe
      begin
        spawn_args = environment ? [environment, command, *args] : [command, *args]
        @pid = Process.spawn(*spawn_args, in: File::NULL, out: writer, err: writer, close_others: true,
          unsetenv_others: !environment.nil?)
      rescue Exception # rubocop:disable Lint/RescueException
        reader.close
        raise
      ensure
        writer.close # the child has a copy of it: if it is not closed here the pipe never reaches EOF
      end
      @waiter = Process.detach(@pid) # the only one that reaps the child: no kill to a recycled PID
      reader
    end

    # End of the output: waits for the exit of the child and calls on_done:.
    def finish(_error)
      status = Thread.handle_interrupt(Object => :immediate) { @waiter.value }
      @on_done&.call(self, status) unless @stopping
    end

    # @return [Process::Status, nil] the value of {#close}
    def shutdown
      kill_child
      super
      @waiter.join(KILL_TIMEOUT)&.value
    end

    # SIGKILL only to a child that has not been reaped yet: as long as the
    # waiter is alive the PID cannot be recycled.
    def kill_child
      Process.kill(:KILL, @pid) if @waiter.alive?
    rescue SystemCallError
      nil # exited in the meantime (ESRCH) or no longer ours (EPERM)
    end
  end
end
