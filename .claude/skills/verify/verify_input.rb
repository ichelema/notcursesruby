# Esempio dell'input con ncvt: un tasto e un clic del mouse letti con Context#get.
# Uso: ncvt -p 10x20 -i IN -- ruby -I<lib> verify_input.rb IN OUT
# Senza -p notcurses scarta il clic (pixel a 0 nella winsize): OUT ha un solo evento.
# OUT riceve un evento per riga; lo schermo di ncvt non serve.
require "notcurses"

input_file, out_file = ARGV
log = File.open(out_file, "w")

# Il file compare con un rename, come il file di controllo di -s; ncvt lo cancella dopo l'invio.
def send_bytes(file, bytes)
  tmp = "#{file}.tmp"
  File.binwrite(tmp, bytes)
  File.rename(tmp, file)
  sleep 0.05 while File.exist?(file)
end

Notcurses::Context.open(termtype: "xterm-256color", suppress_banners: true) do |nc|
  nc.mice_enable
  # tasto "a", poi pressione e rilascio del tasto 1 al centro della cella y=3, x=5 (pixel 1-based, celle 10x20)
  send_bytes(input_file, "a")
  send_bytes(input_file, "\e[<0;56;71M\e[<0;56;71m")
  events = 0
  while events < 3 && (ev = nc.get(timeout: 2))
    events += 1
    log.puts "id=#{ev.id} mouse=#{ev.mouse?} evtype=#{ev.evtype} y=#{ev.y} x=#{ev.x}"
  end
  log.puts "eventi=#{events}"
end
log.close
