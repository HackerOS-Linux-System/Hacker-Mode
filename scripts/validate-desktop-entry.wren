#!/usr/bin/env wren-hm
// Podstawowa walidacja pliku hacker-mode.desktop bez zależności od
// `desktop-file-validate` (może nie być zainstalowane) — sprawdza obecność
// wymaganych kluczy zgodnie ze specyfikacją freedesktop.org dla plików sesji
// w /usr/share/wayland-sessions/.
//
// Uruchomienie: wren-hm scripts/validate-desktop-entry.wren
import "io" for File
import "os" for Process
import "sys" for Sys

// Odpowiednik `dirname` dla ścieżki bezwzględnej.
var DirName = Fn.new {|path|
  var parts = path.split("/")
  parts.removeAt(-1)
  var dir = parts.join("/")
  return dir == "" ? "/" : dir
}

var Fail = Fn.new {|message|
  Sys.err(message + "\n")
  Sys.exit(1)
}

var scriptPath = File.realPath(Process.allArguments[1])
var file = DirName.call(scriptPath) + "/hacker-mode.desktop"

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
