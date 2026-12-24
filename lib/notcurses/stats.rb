# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

module Notcurses
  # Statistics of a context (+ncstats+), copied into an immutable object.
  #
  # The C struct is allocated with +notcurses_stats_alloc+ and freed with +free+
  # right after the copy: Stats holds no C memory.
  #
  # @example
  #   s = nc.stats
  #   puts "#{s.renders} renders, #{s.failed_renders} failed"
  class Stats
    # Value that notcurses puts in the minimums until it has a sample.
    MIN_SENTINEL = 1 << 62
    private_constant :MIN_SENTINEL

    # Names of the fields, in the order of the C struct.
    FIELDS = %i[
      renders writeouts failed_renders failed_writeouts raster_bytes raster_max_bytes raster_min_bytes
      render_ns render_max_ns render_min_ns raster_ns raster_max_ns raster_min_ns writeout_ns
      writeout_max_ns writeout_min_ns cellelisions cellemissions fgelisions fgemissions bgelisions
      bgemissions defaultelisions defaultemissions refreshes sprixelemissions sprixelelisions sprixelbytes
      appsync_updates input_errors input_events hpa_gratuitous cell_geo_changes pixel_geo_changes fbbytes
      planes
    ].freeze

    # @return [Integer] successful renders
    attr_reader :renders
    # @return [Integer] successful writes to the terminal
    attr_reader :writeouts
    # @return [Integer] failed renders
    attr_reader :failed_renders
    # @return [Integer] failed writes
    attr_reader :failed_writeouts
    # @return [Integer] bytes emitted by the rasterization
    attr_reader :raster_bytes
    # @return [Integer] maximum bytes in one rasterization
    attr_reader :raster_max_bytes
    # @return [Integer, nil] minimum bytes in one rasterization (nil without samples)
    attr_reader :raster_min_bytes
    # @return [Integer] total nanoseconds of the renders
    attr_reader :render_ns
    # @return [Integer] maximum nanoseconds in one render
    attr_reader :render_max_ns
    # @return [Integer, nil] minimum nanoseconds in one render (nil without samples)
    attr_reader :render_min_ns
    # @return [Integer] total nanoseconds of the rasterizations
    attr_reader :raster_ns
    # @return [Integer] maximum nanoseconds in one rasterization
    attr_reader :raster_max_ns
    # @return [Integer, nil] minimum nanoseconds in one rasterization (nil without samples)
    attr_reader :raster_min_ns
    # @return [Integer] total nanoseconds of the writes
    attr_reader :writeout_ns
    # @return [Integer] maximum nanoseconds in one write
    attr_reader :writeout_max_ns
    # @return [Integer, nil] minimum nanoseconds in one write (nil without samples)
    attr_reader :writeout_min_ns
    # @return [Integer] cells not emitted again because they are unchanged
    attr_reader :cellelisions
    # @return [Integer] cells emitted
    attr_reader :cellemissions
    # @return [Integer] foreground color changes avoided
    attr_reader :fgelisions
    # @return [Integer] foreground color changes emitted
    attr_reader :fgemissions
    # @return [Integer] background color changes avoided
    attr_reader :bgelisions
    # @return [Integer] background color changes emitted
    attr_reader :bgemissions
    # @return [Integer] returns to the default color avoided
    attr_reader :defaultelisions
    # @return [Integer] returns to the default color emitted
    attr_reader :defaultemissions
    # @return [Integer] full refreshes of the terminal
    attr_reader :refreshes
    # @return [Integer] sprixels emitted
    attr_reader :sprixelemissions
    # @return [Integer] sprixels not emitted again
    attr_reader :sprixelelisions
    # @return [Integer] sprixel bytes emitted
    attr_reader :sprixelbytes
    # @return [Integer] synchronized updates of the application
    attr_reader :appsync_updates
    # @return [Integer] input errors
    attr_reader :input_errors
    # @return [Integer] input events
    attr_reader :input_events
    # @return [Integer] unnecessary horizontal moves of the cursor
    attr_reader :hpa_gratuitous
    # @return [Integer] changes of the cell geometry
    attr_reader :cell_geo_changes
    # @return [Integer] changes of the pixel geometry
    attr_reader :pixel_geo_changes
    # @return [Integer] framebuffer bytes (current value)
    attr_reader :fbbytes
    # @return [Integer] existing planes (current value)
    attr_reader :planes

    # Reads the statistics of a context.
    #
    # @api private
    # @param context [Context]
    # @param reset [Boolean] true = +notcurses_stats_reset+ (copies them, then
    #   resets the cumulative counters), false = +notcurses_stats+
    # @return [Stats]
    # @raise [TypeError] if context is not a Context
    # @raise [ContextError] if +notcurses_stats_alloc+ returns NULL
    # @raise [ClosedError] if the context is closed
    def self.collect(context, reset:)
      Guard.run do
        ptr = Util.ptr_of(context, Context, "context")
        st = FFI.notcurses_stats_alloc(ptr)
        raise ContextError, "notcurses_stats_alloc ha restituito NULL" if st.null?

        begin
          reset ? FFI.notcurses_stats_reset(ptr, st) : FFI.notcurses_stats(ptr, st)
          new(st)
        ensure
          Util.free(st.to_ptr)
        end
      end
    end

    # Copies the fields of an ncstats struct.
    #
    # @param st [FFI::NcStats]
    # @raise [TypeError] if st is not an FFI::NcStats
    def initialize(st)
      raise TypeError, "st deve essere Notcurses::FFI::NcStats, non #{Util.class_name(st)}" unless FFI::NcStats === st

      @renders = st[:renders]
      @writeouts = st[:writeouts]
      @failed_renders = st[:failed_renders]
      @failed_writeouts = st[:failed_writeouts]
      @raster_bytes = st[:raster_bytes]
      @raster_max_bytes = st[:raster_max_bytes]
      @raster_min_bytes = minimum(st[:raster_min_bytes])
      @render_ns = st[:render_ns]
      @render_max_ns = st[:render_max_ns]
      @render_min_ns = minimum(st[:render_min_ns])
      @raster_ns = st[:raster_ns]
      @raster_max_ns = st[:raster_max_ns]
      @raster_min_ns = minimum(st[:raster_min_ns])
      @writeout_ns = st[:writeout_ns]
      @writeout_max_ns = st[:writeout_max_ns]
      @writeout_min_ns = minimum(st[:writeout_min_ns])
      @cellelisions = st[:cellelisions]
      @cellemissions = st[:cellemissions]
      @fgelisions = st[:fgelisions]
      @fgemissions = st[:fgemissions]
      @bgelisions = st[:bgelisions]
      @bgemissions = st[:bgemissions]
      @defaultelisions = st[:defaultelisions]
      @defaultemissions = st[:defaultemissions]
      @refreshes = st[:refreshes]
      @sprixelemissions = st[:sprixelemissions]
      @sprixelelisions = st[:sprixelelisions]
      @sprixelbytes = st[:sprixelbytes]
      @appsync_updates = st[:appsync_updates]
      @input_errors = st[:input_errors]
      @input_events = st[:input_events]
      @hpa_gratuitous = st[:hpa_gratuitous]
      @cell_geo_changes = st[:cell_geo_changes]
      @pixel_geo_changes = st[:pixel_geo_changes]
      @fbbytes = st[:fbbytes]
      @planes = st[:planes]
      freeze
    end

    # @return [Hash{Symbol => Integer, nil}] the fields, in the order of
    #   {FIELDS}
    def to_h
      {
        renders: @renders, writeouts: @writeouts, failed_renders: @failed_renders,
        failed_writeouts: @failed_writeouts, raster_bytes: @raster_bytes, raster_max_bytes: @raster_max_bytes,
        raster_min_bytes: @raster_min_bytes, render_ns: @render_ns, render_max_ns: @render_max_ns,
        render_min_ns: @render_min_ns, raster_ns: @raster_ns, raster_max_ns: @raster_max_ns,
        raster_min_ns: @raster_min_ns, writeout_ns: @writeout_ns, writeout_max_ns: @writeout_max_ns,
        writeout_min_ns: @writeout_min_ns, cellelisions: @cellelisions, cellemissions: @cellemissions,
        fgelisions: @fgelisions, fgemissions: @fgemissions, bgelisions: @bgelisions, bgemissions: @bgemissions,
        defaultelisions: @defaultelisions, defaultemissions: @defaultemissions, refreshes: @refreshes,
        sprixelemissions: @sprixelemissions, sprixelelisions: @sprixelelisions, sprixelbytes: @sprixelbytes,
        appsync_updates: @appsync_updates, input_errors: @input_errors, input_events: @input_events,
        hpa_gratuitous: @hpa_gratuitous, cell_geo_changes: @cell_geo_changes,
        pixel_geo_changes: @pixel_geo_changes, fbbytes: @fbbytes, planes: @planes
      }
    end

    # @param other [Object] object to compare
    # @return [Boolean]
    def ==(other) = Stats === other && other.to_h == to_h
    alias_method :eql?, :==

    # @return [Integer]
    def hash = [Stats, to_h].hash

    # @return [String]
    def inspect = "#<Notcurses::Stats renders=#{@renders} writeouts=#{@writeouts} planes=#{@planes}>"

    private

    def minimum(value) = (value == MIN_SENTINEL) ? nil : value
  end

  class << self
    # Name of the user (+notcurses_accountname+): +LOGNAME+ or the name in the
    # user database. The original name, byte by byte, stays in +ENV['LOGNAME']+.
    # @return [String, nil] the bytes that are not valid UTF-8 become U+FFFD
    def accountname = Util.take_string(FFI.notcurses_accountname)

    # Name of the host (+notcurses_hostname+).
    # @return [String, nil] the bytes that are not valid UTF-8 become U+FFFD
    def hostname = Util.take_string(FFI.notcurses_hostname)

    # Description of the operating system (+notcurses_osversion+).
    # @return [String, nil] the bytes that are not valid UTF-8 become U+FFFD
    def osversion = Util.take_string(FFI.notcurses_osversion)
  end
end
