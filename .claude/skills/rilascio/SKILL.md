---
name: rilascio
description: Regole di notcursesruby per il rilascio della gem con trinity:github-pr-release (changelog già scritto dai lotti, CI di master, spec del gemspec, run Release del tag). Usala insieme a trinity:github-pr-release quando l'utente chiede un rilascio («rilascia»), un bump di versione o il tag.
---

# Rilascio di notcursesruby

Il flusso è quello della skill `trinity:github-pr-release`. Questo file aggiunge le regole del
progetto ai suoi passi.

- **Verifica** (passo 3): vale la CI di `master`, verde sull'ultimo commit con codice. Non serve
  la suite in locale.
- **Changelog** (passo 4): le voci di `[Unreleased]` le scrive ogni lotto (regole 11 e 15).
  Controllale, ma non generarle dai commit.
- **Bump** (passo 6): dopo `git bumpversion <X.Y.Z>` esegui
  `bundle exec rspec spec/gemspec_spec.rb`, che controlla che la versione e la prima voce di
  `CHANGELOG.md` coincidano.
- **Pubblicazione** (passo 7): il tag `vX.Y.Z` avvia `.github/workflows/release.yml`, che pubblica
  la gem su RubyGems.org con il trusted publisher. Oltre alla CI del commit di bump, segui fino alla
  fine la run `Release` del tag (`gh run list --workflow release.yml --limit 5`) e la run `Docs`
  dello stesso tag, che pubblica la documentazione su GitHub Pages (`--workflow docs.yml`). Se il
  classificatore dei permessi blocca il push, lo lancia l'utente. Un
  `gem push notcursesruby-<versione>.gem` a mano serve solo per una versione che il tag non ha
  pubblicato: con la MFA dell'account RubyGems chiede il codice OTP.

Credenziali: il trusted publisher di RubyGems.org ha owner `ichelema`, repository `notcursesruby`,
workflow `release.yml` e ambiente vuoto. La gem è firmata con il certificato `certs/gems.pem`, che
ha una copia pubblica in https://ichelema.it/gems.pem (`/srv/ichelema.it/gems.pem` sulla VPS). La
chiave privata è `~/.gem/gem-private_key.pem` dell'utente, con passphrase; in CI chiave e
passphrase arrivano dai secret `GEM_SIGNING_KEY` e `GEM_PRIVATE_KEY_PASSPHRASE`.
