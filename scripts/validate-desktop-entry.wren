#!/usr/bin/env wren
// Podstawowa walidacja pliku hacker-mode.desktop bez zależności od
// `desktop-file-validate` (może nie być zainstalowane) — sprawdza obecność
// wymaganych kluczy zgodnie ze specyfikacją freedesktop.org dla plików sesji
// w /usr/share/wayland-sessions/.
//
// Uruchomienie: wren scripts/validate-desktop-entry.wren   (wymaga `dirt install`: std)
import "io" for File
import "os" for Process
import "std/sys" for Sys
import "std/path" for Path

var Fail = Fn.new {|message|
  Sys.err(message + "\n")
  Sys.exit(1)
}

var scriptPath = File.realPath(Process.allArguments[1])
var file = Path.join(Path.dirname(scriptPath), "hacker-mode.desktop")

// Brak pliku zachowuje się jak w oryginale (grep bez dopasowania):
// pierwszy wymagany klucz zostanie zgłoszony jako brakujący.
var lines = File.exists(file) ? File.read(file).split("\n") : []

var RequireKey = Fn.new {|key|
  var prefix = key + "="
  if (!lines.any {|line| line.startsWith(prefix) }) {
    Fail.call("BRAK wymaganego klucza: %(key)")
  }
}

Sys.out("Walidacja %(file) ...\n")
RequireKey.call("Name")
RequireKey.call("Exec")
RequireKey.call("Type")

if (!lines.contains("Type=Application")) {
  Fail.call("Type musi być 'Application'")
}

Sys.out("OK — plik zawiera wymagane klucze (Name, Exec, Type=Application).\n")
Sys.out("Uwaga: to tylko walidacja składni. Realne działanie z SDDM/GDM/LightDM\n")
Sys.out("trzeba sprawdzić na docelowym systemie — patrz docs/TESTING_SESSION.md.\n")
