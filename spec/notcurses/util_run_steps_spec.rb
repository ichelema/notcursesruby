# Generated from notcurses 3.0.17
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require_relative "../support/nc_helpers"

RSpec.describe "Notcurses::Util.run_steps" do
  def run_steps(...) = Notcurses::Util.run_steps(...)

  it "rilancia la prima eccezione anche se due passi dopo escono con throw (ICH-459)" do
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

  it "un Thread#kill durante un passo ferma il thread anche dopo un'eccezione raccolta (ICH-459)" do
    log = []
    ready = Queue.new
    # rubocop:disable ThreadSafety/NewThread -- il thread da fermare
    thread = Thread.new do
      run_steps(-> { raise "primo" }, lambda {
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
    expect(log).to eq([:terzo]) # i passi rimasti girano, poi il thread muore
  end
end
