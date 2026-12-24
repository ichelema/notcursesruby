# Generated from notcurses 3.0.18
# Source: notcurses/include/notcurses/notcurses.h
# frozen_string_literal: true

require "open3"

RSpec.describe "bin/gate" do
  # L'uso è un intervallo di righe dell'intestazione dello script: una riga in più o in meno sopra lo sposta (ICH-833).
  # Il testo conta quanto lo stato: con 2 il gate esce anche per un'altra suite in corso o fuori da un repository.
  it "con un argomento sconosciuto esce con 2 e stampa l'uso" do
    out, err, status = Open3.capture3(File.expand_path("../bin/gate", __dir__), "--boh")
    expect(status.exitstatus).to eq(2)
    expect(out).to be_empty
    expect(err.lines).to match([/\AUso: bin\/gate /, /\A  --light /, /\A  --rand SEME /])
  end
end
