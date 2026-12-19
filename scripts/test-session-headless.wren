#!/usr/bin/env wren-hm
// Test sesji bez GPU i bez monitora: labwc w trybie headless + atrapa powłoki.
// Sprawdza REALNY cykl życia: wybór kompozytora z config.json, kopiowanie
// rc.xml, start labwc, uruchomienie klienta z WAYLAND_DISPLAY i zakończenie
// kompozytora po wyjściu powłoki (`labwc --exit`).
//
// Wymaga: labwc (>= 0.7), runnera wren-hm (patrz tools/wren-hm), coreutils
// (rm, mkdir). Użycie: wren-hm scripts/test-session-headless.wren
import "io" for File, Directory
import "os" for Process
import "sys" for Sys

class Test {
  static tmp { __tmp }
  static tmp=(value) { __tmp = value }

  static dirName(path) {
    var parts = path.split("/")
    parts.removeAt(-1)
    var dir = parts.join("/")
    return dir == "" ? "/" : dir
  }

  // Odpowiednik `trap 'rm -rf "$TMP"' EXIT` + `exit`.
  static finish(code) {
    if (__tmp != null && __tmp != "" && __tmp != "/") {
      Sys.run(["rm", "-rf", __tmp], 0, false, false)
    }
    Sys.exit(code)
  }

  static fail(message) {
    Sys.err("FAIL: %(message)\n")
    finish(1)
  }

  static pass(message) { Sys.out("ok:   %(message)\n") }

  // `[ warunek ] && pass "..." || fail "..."`
  static check(condition, okMessage, failMessage) {
    if (condition) pass(okMessage) else fail(failMessage)
  }

  static mkdirp(path) {
    var current = path.startsWith("/") ? "" : "."
    for (part in path.split("/")) {
      if (part == "") continue
      current = current + "/" + part
      if (!Directory.exists(current)) Directory.create(current)
    }
  }

  static write(path, text) {
    File.create(path) {|f| f.writeBytes(text) }
  }

  static lines(path) { File.read(path).split("\n") }

  // Izolowane HOME/XDG.
  static newEnv() {
    Sys.run(["rm", "-rf", tmp + "/home"], 0, false, false)
    mkdirp(tmp + "/home")
    mkdirp(tmp + "/run")
    Sys.chmod(tmp + "/run", 448)  // 0700
    Sys.setenv("HOME", tmp + "/home")
    Sys.setenv("XDG_RUNTIME_DIR", tmp + "/run")
    for (name in ["XDG_CONFIG_HOME", "XDG_STATE_HOME", "HACKER_MODE_COMPOSITOR",
                  "DBUS_SESSION_BUS_ADDRESS"]) {
      Sys.unsetenv(name)
    }
  }

  // Polecenie uruchamiające skrypt sesji. Gdy plik nie ma bitu wykonywalności
  // (np. po rozpakowaniu archiwum, które gubi uprawnienia), uruchamiamy go
  // przez bash zamiast kończyć test błędem "Permission denied".
  static command(session, args) {
    var argv = Sys.isExecutable(session) ? [session] : ["bash", session]
    return argv + args
  }

  // `$("$SESSION" --print-compositor)` — stdout bez końcowych newline'ów.
  static compositor(session, quietErr) {
    var result = Sys.run(command(session, ["--print-compositor"]), 0, true, quietErr)
    return result[1].trimEnd("\n")
  }

  static run() {
    var scriptPath = File.realPath(Process.allArguments[1])
    var here = dirName(scriptPath)
    var session = here + "/hacker-mode-session"
    var baseTmp = Sys.getenv("TMPDIR")
    if (baseTmp == null || baseTmp == "") baseTmp = "/tmp"
    tmp = Sys.mkdtemp(baseTmp + "/hm-session-test.XXXXXX")

    // --- 1. rozstrzyganie kompozytora ---------------------------------------
    newEnv()
    check(compositor(session, false) == "labwc",
          "domyślnie labwc", "domyślny kompozytor")

    var home = Sys.getenv("HOME")
    var config = home + "/.config/Hacker-Mode/config.json"
    mkdirp(home + "/.config/Hacker-Mode")

    write(config, "{\"compositor\": \"comphwde\"}\n")
    check(compositor(session, false) == "comphwde",
          "config.json -> comphwde", "config.json")

    write(config, "{\"compositor\": \"COMPHWDE\", \"theme\":\"dark\"}\n")
    check(compositor(session, false) == "comphwde",
          "wielkość liter ignorowana", "case")

    Sys.setenv("HACKER_MODE_COMPOSITOR", "labwc")
    var fromEnv = compositor(session, false)
    Sys.unsetenv("HACKER_MODE_COMPOSITOR")
    check(fromEnv == "labwc",
          "zmienna środowiskowa ma pierwszeństwo", "env")

    write(config, "{\"compositor\": \"sway\"}\n")
    check(compositor(session, true) == "labwc",
          "nieznana wartość -> labwc", "nieznana wartość")

    newEnv()
    home = Sys.getenv("HOME")
    mkdirp(home + "/.config/hacker-mode")
    write(home + "/.config/hacker-mode/config.json",
          "{\"compositor\": \"comphwde\"}\n")
    check(compositor(session, false) == "comphwde",
          "stary config.json (migracja)", "legacy")

    // --- 2. pełny cykl życia labwc (headless) -------------------------------
    if (Sys.which("labwc") == null) {
      Sys.out("SKIP: brak labwc - pomijam test cyklu życia\n")
      finish(0)
    }

    newEnv()
    home = Sys.getenv("HOME")
    config = home + "/.config/Hacker-Mode/config.json"
    var fakeShell = tmp + "/fake-shell"
    var shellEnv = tmp + "/shell-env.txt"

    // Atrapa powłoki: zapisuje środowisko, które dostała od sesji.
    write(fakeShell, [
      "#!/bin/sh",
      "{",
      "  echo \"compositor=$HACKER_MODE_COMPOSITOR\"",
      "  echo \"wayland=$WAYLAND_DISPLAY\"",
      "  echo \"session_type=$XDG_SESSION_TYPE\"",
      "} > \"%(shellEnv)\"",
      "sleep 1",
      "exit 0",
      ""
    ].join("\n"))
    Sys.chmod(fakeShell, 493)  // 0755

    Sys.setenv("WLR_BACKENDS", "headless")
    Sys.setenv("WLR_LIBINPUT_NO_DEVICES", "1")
    Sys.setenv("WLR_RENDERER", "pixman")
    Sys.setenv("HACKER_MODE_SHELL_BIN", fakeShell)
    Sys.setenv("HACKER_MODE_TEMPLATE_DIR", here + "/labwc")
    Sys.setenv("HACKER_MODE_DBUS_WRAPPED", "1")  // bez dbus-run-session w teście

    var start = Sys.time()
    var rc = Sys.run(command(session, []), 40, false, false)[0]
    var elapsed = Sys.time() - start
    if (rc == 124) {
      fail("sesja nie zakończyła się po wyjściu powłoki (timeout) - labwc --exit nie zadziałał")
    }
    pass("sesja zakończyła się sama po wyjściu powłoki (%(elapsed)s)")

    if (!File.exists(shellEnv)) {
      fail("powłoka nigdy nie wystartowała (log: %(home)/.local/state/hacker-mode/compositor.log)")
    }
    var env = lines(shellEnv)
    check(env.contains("compositor=labwc"),
          "powłoka widzi HACKER_MODE_COMPOSITOR=labwc", "brak HACKER_MODE_COMPOSITOR")
    check(env.any {|line| line.startsWith("wayland=") && line.count > "wayland=".count },
          "powłoka dostała WAYLAND_DISPLAY", "brak WAYLAND_DISPLAY")
    check(File.exists(config),
          "utworzono domyślny config.json", "config.json")
    check(Sys.fileMode(config) == 384,  // 0600
          "config.json ma uprawnienia 600", "uprawnienia config.json")

    var rcXml = home + "/.config/Hacker-Mode/labwc/rc.xml"
    check(File.exists(rcXml) && File.read(rcXml).contains("hacker-mode:generated"),
          "skopiowano rc.xml", "rc.xml")

    // własny rc.xml (bez znacznika) nie może być nadpisany
    write(rcXml, "<labwc_config/>\n")
    File.delete(shellEnv)
    Sys.run(command(session, []), 40, false, true)
    check(File.exists(rcXml) && lines(rcXml).contains("<labwc_config/>"),
          "własny rc.xml zachowany", "własny rc.xml został nadpisany")

    Sys.out("WSZYSTKIE TESTY SESJI PRZESZŁY\n")
    finish(0)
  }
}

// Nieprzechwycony błąd w skrypcie = porażka, ale z posprzątaniem katalogu.
var main = Fiber.new { Test.run() }
main.try()
if (main.error != null) {
  Sys.err("BŁĄD: %(main.error)\n")
  Test.finish(1)
}
