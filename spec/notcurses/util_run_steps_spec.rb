# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require_relative "../support/nc_helpers"

RSpec.describe "Notcurses::Util.run_steps" do
  def run_steps(...) = Notcurses::Util.run_steps(...)

  it "raises the first exception again even if two later steps exit with throw (ICH-459)" do
    error = SystemExit.new(7)
    ran = []
    expect do
      catch(:b) do
        catch(:a) do
          run_steps(-> { raise error }, -> { throw :a, :va }, -> { throw :b, :vb }, -> { ran << :ultimo })
        end
      end
    end.to raise_error { |e| expect(e).to equal(error) }
    expect(ran).to eq([:ultimo])
  end

  it "with two throws the first one goes on, and the remaining steps run (ICH-459)" do
    ran = []
    result = catch(:a) do
      inner = catch(:b) { run_steps(-> { throw :a, :va }, -> { throw :b, :vb }, -> { ran << :ultimo }) }
      [:dopo_b, inner]
    end
    expect(result).to eq(:va)
    expect(ran).to eq([:ultimo])
  end

  it "after a throw the exception of a remaining step is lost, even an Interrupt: the first exit wins (ICH-459)" do
    ran = []
    result = catch(:a) { run_steps(-> { throw :a, :va }, -> { raise Interrupt }, -> { ran << :ultimo }) }
    expect(result).to eq(:va)
    expect(ran).to eq([:ultimo])
  end

  it "a Thread#kill during a step stops the thread even after a collected exception (ICH-459)" do
    log = []
    ready = Queue.new
    # rubocop:disable ThreadSafety/NewThread -- the thread to stop
    thread = Thread.new do
      run_steps(-> { raise "first" }, lambda {
        ready << true
        sleep
      }, -> { log << :terzo })
    rescue => e
      log << e.message
      :sopravvissuto
    end
    # rubocop:enable ThreadSafety/NewThread
    ready.pop
    sleep 0.01 until thread.status == "sleep"
    thread.kill
    expect(thread.value).to be_nil
    expect(log).to eq([:terzo]) # the remaining steps run, then the thread dies
  end
end
